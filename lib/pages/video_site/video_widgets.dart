import 'dart:async';
import 'dart:convert';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:pica_comic/pages/video_site/video_site_api.dart';
import 'package:pointycastle/api.dart' show KeyParameter, ParametersWithIV;
import 'package:pointycastle/block/aes.dart';
import 'package:pointycastle/block/modes/cbc.dart';

/// 封面图加载器：带浏览器请求头、较长超时、失败重试与内存缓存。
///
/// 站点封面 CDN（pic.utukdp.cn 等）下发的图片文件是 AES-128-CBC(PKCS7) 加密后的
/// 二进制（扩展名仍为 .jpeg/.gif），网页端由 /usr/plugins/tbxw/js/zzz.js 里的
/// decryptImage() 解密后再显示；这里在下载后做同样的解密，再交给 Image.memory。
/// 如果以后站点取消加密或更换密钥，会自动识别原图 / 从 zzz.js 重新提取密钥。
class CoverCache {
  static const int _maxEntries = 150;

  /// 内存缓存总字节上限：详情页正文图片体积较大，只按条数限制会把内存撑爆导致卡顿
  static const int _maxBytes = 48 * 1024 * 1024;

  /// 默认密钥与 IV（来自 zzz.js：key = 102_53_... 解码，iv = 57_55_... 解码）
  static const String _defaultKey = 'f5d965df75336270';
  static const String _defaultIv = '97b60394abc2fbe1';

  /// 候选 [key, iv] 组合，解密成功的一对会被提到最前
  static final List<List<String>> _pairs = <List<String>>[
    <String>[_defaultKey, _defaultIv],
  ];

  static DateTime _lastKeyRefresh = DateTime.fromMillisecondsSinceEpoch(0);

  static final Map<String, Uint8List> _memory = <String, Uint8List>{};
  static final Map<String, Future<Uint8List?>> _inflight = {};
  static int _memoryBytes = 0;

  /// 同时下载的图片数量上限：详情页图片多，避免一次性并发几十个请求把网络和 UI 线程拖垮
  static const int _maxConcurrent = 4;
  static int _active = 0;
  static final List<Completer<void>> _queue = <Completer<void>>[];

  static Uint8List? get(String url) => _memory[url];

  static Future<void> _acquire() async {
    if (_active < _maxConcurrent) {
      _active++;
      return;
    }
    final c = Completer<void>();
    _queue.add(c);
    await c.future;
  }

  static void _release() {
    if (_queue.isNotEmpty) {
      // 名额直接转交给队列中下一个等待者
      _queue.removeAt(0).complete();
    } else {
      _active--;
      if (_active < 0) {
        _active = 0;
      }
    }
  }

  static void _putMemory(String url, Uint8List data) {
    final old = _memory.remove(url);
    if (old != null) {
      _memoryBytes -= old.length;
    }
    _memory[url] = data;
    _memoryBytes += data.length;
    while (_memory.isNotEmpty &&
        (_memoryBytes > _maxBytes || _memory.length > _maxEntries)) {
      final key = _memory.keys.first;
      final removed = _memory.remove(key);
      if (removed != null) {
        _memoryBytes -= removed.length;
      }
    }
    if (_memoryBytes < 0) {
      _memoryBytes = 0;
    }
  }

  static Future<Uint8List?> fetch(String url, {String site = kVideoSite51}) {
    final cached = _memory[url];
    if (cached != null) {
      return Future.value(cached);
    }
    final running = _inflight[url];
    if (running != null) {
      return running;
    }
    final future = _fetchLimited(url, site);
    _inflight[url] = future;
    return future;
  }

  static Future<Uint8List?> _fetchLimited(String url, String site) async {
    await _acquire();
    try {
      return await _doFetch(url, site);
    } finally {
      _release();
      _inflight.remove(url);
    }
  }

  /// 大图（>96KB）的 AES 解密放到后台 isolate，避免纯 Dart 逐块解密阻塞 UI 线程
  static Future<Uint8List?> _decodeMaybeBackground(Uint8List raw) async {
    if (raw.length < 96 * 1024) {
      return _decode(raw);
    }
    try {
      final dec = await Isolate.run(() => _decode(raw));
      if (dec != null) {
        return dec;
      }
    } catch (_) {
      // 忽略，回退到当前 isolate 解密
    }
    return _decode(raw);
  }

  static bool _isImage(Uint8List d) {
    if (d.length < 12) {
      return false;
    }
    // JPEG
    if (d[0] == 0xFF && d[1] == 0xD8 && d[2] == 0xFF) {
      return true;
    }
    // PNG
    if (d[0] == 0x89 && d[1] == 0x50 && d[2] == 0x4E && d[3] == 0x47) {
      return true;
    }
    // GIF
    if (d[0] == 0x47 && d[1] == 0x49 && d[2] == 0x46 && d[3] == 0x38) {
      return true;
    }
    // WebP (RIFF....WEBP)
    if (d[0] == 0x52 &&
        d[1] == 0x49 &&
        d[2] == 0x46 &&
        d[3] == 0x46 &&
        d[8] == 0x57 &&
        d[9] == 0x45 &&
        d[10] == 0x42 &&
        d[11] == 0x50) {
      return true;
    }
    // BMP
    if (d[0] == 0x42 && d[1] == 0x4D) {
      return true;
    }
    // AVIF / HEIC (....ftyp)
    if (d[4] == 0x66 && d[5] == 0x74 && d[6] == 0x79 && d[7] == 0x70) {
      return true;
    }
    return false;
  }

  static Uint8List? _aesDecrypt(Uint8List data, String keyStr, String ivStr) {
    if (data.isEmpty || data.length % 16 != 0) {
      return null;
    }
    try {
      final key = Uint8List.fromList(utf8.encode(keyStr));
      final iv = Uint8List.fromList(utf8.encode(ivStr));
      if (key.length != 16 || iv.length != 16) {
        return null;
      }
      final cipher = CBCBlockCipher(AESEngine())
        ..init(false, ParametersWithIV<KeyParameter>(KeyParameter(key), iv));
      final out = Uint8List(data.length);
      for (var off = 0; off < data.length; off += 16) {
        cipher.processBlock(data, off, out, off);
      }
      // 去除 PKCS7 填充
      final pad = out.last;
      if (pad < 1 || pad > 16 || pad > out.length) {
        return null;
      }
      for (var i = out.length - pad; i < out.length; i++) {
        if (out[i] != pad) {
          return null;
        }
      }
      return out.sublist(0, out.length - pad);
    } catch (_) {
      return null;
    }
  }

  static Uint8List? _decode(Uint8List raw) {
    if (_isImage(raw)) {
      return raw;
    }
    for (final pair in _pairs) {
      final dec = _aesDecrypt(raw, pair[0], pair[1]);
      if (dec != null && _isImage(dec)) {
        if (!identical(_pairs.first, pair)) {
          _pairs.remove(pair);
          _pairs.insert(0, pair);
        }
        return dec;
      }
    }
    return null;
  }

  /// 从站点脚本 zzz.js 中重新提取密钥/IV（形如 '57_55_98_...' 的十进制字符码串）
  static Future<void> _refreshKey(Dio dio, String base) async {
    final now = DateTime.now();
    if (now.difference(_lastKeyRefresh) < const Duration(minutes: 10)) {
      return;
    }
    _lastKeyRefresh = now;
    try {
      final res = await dio.get<String>(
        '$base/usr/plugins/tbxw/js/zzz.js?v=1',
        options: Options(responseType: ResponseType.plain),
      );
      final body = res.data ?? '';
      if (res.statusCode != 200 || body.isEmpty) {
        return;
      }
      final found = RegExp(r"""['"](\d{2,3}(?:_\d{2,3}){15})['"]""")
          .allMatches(body)
          .map((m) => m.group(1)!)
          .toSet()
          .toList();
      if (found.length < 2) {
        return;
      }
      String decode(String s) => String.fromCharCodes(
            s.split('_').map((e) => int.tryParse(e) ?? 0),
          );
      final decoded = found.take(4).map(decode).toList();
      final fresh = <List<String>>[];
      for (var i = 0; i < decoded.length; i++) {
        for (var j = 0; j < decoded.length; j++) {
          if (i != j) {
            fresh.add(<String>[decoded[i], decoded[j]]);
          }
        }
      }
      // 保持已有候选在前，新候选追加在后（已成功的组合会因 _decode 提到最前）
      for (final p in fresh) {
        final exists = _pairs.any((e) => e[0] == p[0] && e[1] == p[1]);
        if (!exists) {
          _pairs.add(p);
        }
      }
      while (_pairs.length > 8) {
        _pairs.removeLast();
      }
    } catch (_) {
      // 忽略：继续使用现有密钥
    }
  }

  static Future<Uint8List?> _doFetch(String url, String site) async {
    final base = VideoSiteState.baseUrlFor(site);
    final dio = Dio(BaseOptions(
      connectTimeout: const Duration(seconds: 8),
      receiveTimeout: const Duration(seconds: 20),
      followRedirects: true,
      maxRedirects: 5,
      validateStatus: (_) => true,
      responseType: ResponseType.bytes,
      headers: {
        'User-Agent': VideoSiteLineDiscovery.mobileUA,
        'Accept': 'image/avif,image/webp,image/apng,image/*,*/*;q=0.8',
        'Referer': '$base/',
      },
    ));
    for (var attempt = 0; attempt < 2; attempt++) {
      try {
        final res = await dio
            .get<List<int>>(url)
            .timeout(const Duration(seconds: 25));
        final data = res.data;
        if (res.statusCode == 200 && data != null && data.isNotEmpty) {
          final raw = Uint8List.fromList(data);
          var decoded = await _decodeMaybeBackground(raw);
          if (decoded == null) {
            // 可能是站点更换了密钥，重新从 zzz.js 提取后重试
            await _refreshKey(dio, base);
            decoded = _decode(raw);
          }
          if (decoded != null) {
            _putMemory(url, decoded);
            return decoded;
          }
        }
      } catch (_) {
        // 重试一次
      }
    }
    return null;
  }
}

/// 视频封面（带占位与失败占位，使用 [CoverCache] 加载）
class VideoCover extends StatefulWidget {
  const VideoCover({
    super.key,
    required this.url,
    this.iconSize = 30,
    this.site = kVideoSite51,
  });

  final String url;

  final double iconSize;

  /// 所属站点（决定图片请求的 Referer 与密钥刷新地址）
  final String site;

  @override
  State<VideoCover> createState() => _VideoCoverState();
}

class _VideoCoverState extends State<VideoCover> {
  Uint8List? _bytes;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant VideoCover oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.url != widget.url || oldWidget.site != widget.site) {
      _bytes = null;
      _failed = false;
      _load();
    }
  }

  Future<void> _load() async {
    final url = widget.url;
    if (url.isEmpty) {
      if (mounted) {
        setState(() => _failed = true);
      }
      return;
    }
    final cached = CoverCache.get(url);
    if (cached != null) {
      if (mounted) {
        setState(() {
          _bytes = cached;
          _failed = false;
        });
      }
      return;
    }
    final bytes = await CoverCache.fetch(url, site: widget.site);
    if (!mounted || widget.url != url) {
      return;
    }
    setState(() {
      _bytes = bytes;
      _failed = bytes == null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final placeholder = Container(
      color: scheme.surfaceContainerHighest,
      alignment: Alignment.center,
      child: Icon(
        _failed ? Icons.broken_image_outlined : Icons.movie_outlined,
        size: widget.iconSize,
        color: scheme.outline,
      ),
    );
    final bytes = _bytes;
    if (bytes == null) {
      return placeholder;
    }
    // 按实际显示宽度降采样解码，避免大图按原始分辨率解码占用大量内存
    final dpr = MediaQuery.of(context).devicePixelRatio;
    return LayoutBuilder(
      builder: (context, constraints) {
        final rawW = constraints.maxWidth.isFinite
            ? constraints.maxWidth * dpr
            : 400.0;
        final cacheWidth = rawW.round().clamp(96, 1200).toInt();
        return Image.memory(
          bytes,
          fit: BoxFit.cover,
          width: double.infinity,
          height: double.infinity,
          cacheWidth: cacheWidth,
          gaplessPlayback: true,
          errorBuilder: (context, error, stackTrace) => placeholder,
        );
      },
    );
  }
}

/// 正文图片：按原始比例撑满宽度显示（同样经 [CoverCache] 解密），点击可全屏查看
class VideoBodyImage extends StatefulWidget {
  const VideoBodyImage({
    super.key,
    required this.url,
    this.site = kVideoSite51,
  });

  final String url;

  /// 所属站点（决定图片请求的 Referer 与密钥刷新地址）
  final String site;

  @override
  State<VideoBodyImage> createState() => _VideoBodyImageState();
}

class _VideoBodyImageState extends State<VideoBodyImage> {
  Uint8List? _bytes;
  bool _failed = false;
  int _attempt = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant VideoBodyImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.url != widget.url || oldWidget.site != widget.site) {
      _bytes = null;
      _failed = false;
      _load();
    }
  }

  Future<void> _load() async {
    final url = widget.url;
    if (url.isEmpty) {
      if (mounted) {
        setState(() => _failed = true);
      }
      return;
    }
    final cached = CoverCache.get(url);
    if (cached != null) {
      if (mounted) {
        setState(() {
          _bytes = cached;
          _failed = false;
        });
      }
      return;
    }
    final bytes = await CoverCache.fetch(url, site: widget.site);
    if (!mounted || widget.url != url) {
      return;
    }
    setState(() {
      _bytes = bytes;
      _failed = bytes == null;
    });
  }

  void _openViewer() {
    final bytes = _bytes;
    if (bytes == null) {
      return;
    }
    showDialog<void>(
      context: context,
      barrierColor: Colors.black,
      builder: (dialogContext) => GestureDetector(
        onTap: () => Navigator.of(dialogContext).pop(),
        child: Scaffold(
          backgroundColor: Colors.black,
          body: Stack(
            children: [
              Positioned.fill(
                child: InteractiveViewer(
                  minScale: 1,
                  maxScale: 4,
                  child: Center(
                    child: Image.memory(bytes, fit: BoxFit.contain),
                  ),
                ),
              ),
              Positioned(
                top: MediaQuery.of(dialogContext).padding.top + 6,
                right: 6,
                child: IconButton(
                  icon: const Icon(Icons.close_rounded, color: Colors.white),
                  onPressed: () => Navigator.of(dialogContext).pop(),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final bytes = _bytes;
    if (bytes != null) {
      // 按屏幕宽度降采样解码：正文图片多为长图/大图，原图解码会占几十 MB 内存导致卡顿
      final dpr = MediaQuery.of(context).devicePixelRatio;
      final screenW = MediaQuery.of(context).size.width;
      final cacheWidth = (screenW * dpr).round().clamp(240, 1600).toInt();
      return GestureDetector(
        onTap: _openViewer,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(10),
          child: Image.memory(
            bytes,
            key: ValueKey('${widget.url}-$_attempt'),
            width: double.infinity,
            fit: BoxFit.fitWidth,
            cacheWidth: cacheWidth,
            gaplessPlayback: true,
            errorBuilder: (context, error, stackTrace) => _placeholder(scheme),
          ),
        ),
      );
    }
    return _placeholder(scheme);
  }

  Widget _placeholder(ColorScheme scheme) {
    return Container(
      width: double.infinity,
      height: _failed ? 120 : 180,
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(10),
      ),
      alignment: Alignment.center,
      child: _failed
          ? InkWell(
              onTap: () {
                setState(() {
                  _failed = false;
                  _bytes = null;
                  _attempt++;
                });
                _load();
              },
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.broken_image_outlined,
                      size: 30, color: scheme.outline),
                  const SizedBox(height: 6),
                  Text(
                    '图片加载失败，点击重试',
                    style: TextStyle(fontSize: 12, color: scheme.outline),
                  ),
                ],
              ),
            )
          : SizedBox(
              width: 24,
              height: 24,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: scheme.outline,
              ),
            ),
    );
  }
}

/// 视频卡片：封面 + 标题 + 日期；可选右上角移除按钮（收藏页使用）
class VideoCard extends StatelessWidget {
  const VideoCard({
    super.key,
    required this.item,
    required this.onTap,
    this.onLongPress,
    this.onRemove,
  });

  final VideoItem item;

  final VoidCallback onTap;

  final VoidCallback? onLongPress;

  /// 非空时在封面右上角显示移除按钮
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: onTap,
      onLongPress: onLongPress,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: AspectRatio(
              aspectRatio: 16 / 10,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  VideoCover(url: item.cover, site: item.site),
                  if (onRemove != null)
                    Positioned(
                      top: 4,
                      right: 4,
                      child: GestureDetector(
                        onTap: onRemove,
                        child: Container(
                          width: 28,
                          height: 28,
                          decoration: const BoxDecoration(
                            color: Color(0x99000000),
                            shape: BoxShape.circle,
                          ),
                          child: const Icon(
                            Icons.close_rounded,
                            size: 17,
                            color: Colors.white,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            item.title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 13.5,
              height: 1.25,
              fontWeight: FontWeight.w500,
              color: scheme.onSurface,
            ),
          ),
          const SizedBox(height: 3),
          Text(
            item.displayDate,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 11, color: scheme.outline),
          ),
        ],
      ),
    );
  }
}
