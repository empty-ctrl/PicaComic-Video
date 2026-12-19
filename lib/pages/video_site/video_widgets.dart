import 'dart:async';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:pica_comic/pages/video_site/video_site_api.dart';

/// 封面图加载器：带浏览器请求头、较长超时、失败重试与内存缓存。
///
/// 不直接用 Image.network，避免默认 HttpClient 的短超时/默认 UA 被图片 CDN 拒绝。
class CoverCache {
  static const int _maxEntries = 180;

  static final Map<String, Uint8List> _memory = <String, Uint8List>{};
  static final Map<String, Future<Uint8List?>> _inflight = {};

  static Uint8List? get(String url) => _memory[url];

  static Future<Uint8List?> fetch(String url) {
    final cached = _memory[url];
    if (cached != null) {
      return Future.value(cached);
    }
    final running = _inflight[url];
    if (running != null) {
      return running;
    }
    final future = _doFetch(url).whenComplete(() => _inflight.remove(url));
    _inflight[url] = future;
    return future;
  }

  static Future<Uint8List?> _doFetch(String url) async {
    final base = VideoSiteState.baseUrl;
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
          final bytes = Uint8List.fromList(data);
          _memory[url] = bytes;
          while (_memory.length > _maxEntries) {
            _memory.remove(_memory.keys.first);
          }
          return bytes;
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
  const VideoCover({super.key, required this.url, this.iconSize = 30});

  final String url;

  final double iconSize;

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
    if (oldWidget.url != widget.url) {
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
    final bytes = await CoverCache.fetch(url);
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
    return Image.memory(
      bytes,
      fit: BoxFit.cover,
      width: double.infinity,
      height: double.infinity,
      gaplessPlayback: true,
      errorBuilder: (context, error, stackTrace) => placeholder,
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
                  VideoCover(url: item.cover),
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
