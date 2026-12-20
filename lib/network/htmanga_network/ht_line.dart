/// 绅士漫画线路发现与测速：
/// 从官方发布页 https://wnacglink.com/ 的 `window.__INITIAL_CONFIG__`（sites 列表）
/// 解析所有可用线路，并并发测速显示每条线路的速度（延迟 ms / 失败）；
/// 应用启动时自动选择当前最快的线路写入 `appdata.settings[31]`（HtmangaNetwork.baseUrl）。
library;

import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:pica_comic/base.dart';
import 'package:pica_comic/network/update.dart';

/// 绅士漫画官方线路发布页（主 + 备用）
const List<String> kHtReleasePageUrls = [
  'https://wnacglink.com/',
  'https://wnacglink.net/',
];

/// 发布页内置默认线路（发布页不可达时的兜底）
const List<HtLine> kHtFallbackLines = [
  HtLine(name: '线路一', url: 'https://www.wnadult.shop'),
  HtLine(name: '线路二', url: 'https://www.westnote.shop'),
  HtLine(name: '线路三', url: 'https://www.wnacgfan.shop'),
  HtLine(name: '线路四', url: 'https://www.cloudwn.shop'),
];

/// 一条绅士漫画线路
class HtLine {
  const HtLine({
    required this.name,
    required this.url,
    this.probePath = '/favicon.ico',
    this.note = '',
  });

  /// 线路名称（发布页上的名字，如「最新線路一」）
  final String name;

  /// 线路根地址（形如 `https://www.xxx.shop`）
  final String url;

  /// 测速路径（发布页 probePath，默认 /favicon.ico）
  final String probePath;

  /// 备注（如「本週新增 · 推薦」）
  final String note;

  String get host => Uri.tryParse(url)?.host ?? url;

  /// 域名（去掉 https:// 用于展示）
  String get displayHost => url.replaceFirst(RegExp(r'^https?://'), '');

  @override
  bool operator ==(Object other) => other is HtLine && other.url == url;

  @override
  int get hashCode => url.hashCode;
}

/// 一次测速的结果（ms；失败为 null）
class HtLineProbe {
  const HtLineProbe(this.line, this.ms);

  final HtLine line;

  /// 响应耗时（毫秒）；null 表示失败/超时
  final int? ms;

  bool get ok => ms != null;
}

/// 绅士漫画线路发现 + 测速
class HtLineDiscovery {
  static const String _ua =
      'Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) '
      'AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 '
      'Mobile/15E148 Safari/604.1';

  static const Duration _cacheTtl = Duration(minutes: 10);

  static List<HtLine> _cached = const [];
  static DateTime? _cachedAt;
  static Future<List<HtLine>>? _running;

  /// 最近一次测速结果（供设置页/调试查看）
  static List<HtLineProbe> lastProbes = const [];

  /// 自动选最快是否已经在本次启动执行过
  static bool autoSelectedThisSession = false;

  /// 本次启动自动选择的次数（最多自动尝试 2 次，之后交给用户手动选择）
  static int autoSelectCount = 0;

  static Dio _newDio() => Dio(BaseOptions(
        connectTimeout: const Duration(seconds: 6),
        receiveTimeout: const Duration(seconds: 8),
        followRedirects: true,
        maxRedirects: 4,
        validateStatus: (_) => true,
        headers: const {
          'User-Agent': _ua,
          'Accept': 'text/html,application/xhtml+xml,*/*;q=0.8',
        },
      ));

  /// 解析发布页 HTML 里的线路列表：
  /// 1) `window.__INITIAL_CONFIG__ = {...}` 里的 sites（最新）
  /// 2) 页面脚本里 `DEFAULT_CONFIG` 的 sites（兜底）
  static List<HtLine> parseLines(String html) {
    final out = <HtLine>[];
    final seen = <String>{};

    void addSite(String? name, String? url, String? probePath, String? note) {
      var u = (url ?? '').trim();
      if (u.isEmpty) {
        return;
      }
      if (!u.startsWith('http://') && !u.startsWith('https://')) {
        u = 'https://$u';
      }
      u = u.replaceFirst(RegExp(r'/+$'), '');
      final uri = Uri.tryParse(u);
      if (uri == null || uri.host.isEmpty) {
        return;
      }
      if (!seen.add(u)) {
        return;
      }
      var p = (probePath ?? '').trim();
      if (p.isEmpty) {
        p = '/favicon.ico';
      }
      if (!p.startsWith('/')) {
        p = '/$p';
      }
      var n = (name ?? '').trim();
      if (n.isEmpty) {
        n = uri.host;
      }
      out.add(HtLine(
        name: n,
        url: u,
        probePath: p,
        note: (note ?? '').trim(),
      ));
    }

    void readJsonSites(dynamic sites) {
      if (sites is! List) {
        return;
      }
      for (final s in sites) {
        if (s is Map) {
          addSite(
            s['name']?.toString(),
            s['url']?.toString(),
            s['probePath']?.toString(),
            s['note']?.toString(),
          );
        }
      }
    }

    // 1) window.__INITIAL_CONFIG__ = {...};
    final cfgMatch = RegExp(
      r'window\.__INITIAL_CONFIG__\s*=\s*(\{.*?\})\s*;?\s*</script>',
      dotAll: true,
    ).firstMatch(html);
    if (cfgMatch != null) {
      try {
        final data = jsonDecode(cfgMatch.group(1)!);
        if (data is Map) {
          readJsonSites(data['sites']);
        }
      } catch (_) {
        // 忽略，继续尝试其它方式
      }
    }

    // 2) 脚本里的 DEFAULT_CONFIG sites: [ { name: '...', url: '...', ... } ]
    if (out.isEmpty) {
      final sitesBlock = RegExp(r'sites\s*:\s*\[(.*?)\]', dotAll: true)
          .firstMatch(html);
      if (sitesBlock != null) {
        final block = sitesBlock.group(1)!;
        for (final m in RegExp(r'\{[^{}]*\}').allMatches(block)) {
          final obj = m.group(0)!;
          String pick(String key) {
            final mm = RegExp("$key\\s*:\\s*['\"]([^'\"]*)['\"]").firstMatch(obj);
            return mm?.group(1) ?? '';
          }

          addSite(pick('name'), pick('url'), pick('probePath'), pick('note'));
        }
      }
    }
    return out;
  }

  /// 从发布页拉取线路列表（带缓存；force=true 强制重新拉取）
  static Future<List<HtLine>> discover({bool force = false}) {
    if (!force &&
        _cached.isNotEmpty &&
        _cachedAt != null &&
        DateTime.now().difference(_cachedAt!) < _cacheTtl) {
      return Future.value(_cached);
    }
    final running = _running;
    if (running != null) {
      return running;
    }
    final f = _run();
    _running = f;
    return f.whenComplete(() {
      if (identical(_running, f)) {
        _running = null;
      }
    });
  }

  static Future<List<HtLine>> _run() async {
    final dio = _newDio();
    final lines = <HtLine>[];
    for (final page in kHtReleasePageUrls) {
      try {
        final res = await dio
            .get<String>(page, options: Options(responseType: ResponseType.plain))
            .timeout(const Duration(seconds: 9));
        final body = res.data ?? '';
        if (res.statusCode == 200 && body.isNotEmpty) {
          final parsed = parseLines(body);
          for (final l in parsed) {
            if (!lines.contains(l)) {
              lines.add(l);
            }
          }
          if (lines.isNotEmpty) {
            break;
          }
        }
      } catch (_) {
        // 尝试备用发布页
      }
    }
    // 发布页失败：退回旧的 API 分流列表
    if (lines.isEmpty) {
      try {
        final res = await dio
            .get<String>(kHtApiListUrl,
                options: Options(responseType: ResponseType.plain))
            .timeout(const Duration(seconds: 8));
        final body = res.data ?? '';
        if (res.statusCode == 200 && body.isNotEmpty) {
          for (final raw in body.split('\n')) {
            var e = raw.trim();
            if (e.isEmpty) {
              continue;
            }
            try {
              e = utf8.decode(base64.decode(e)).trim();
            } catch (_) {}
            if (e.isEmpty) {
              continue;
            }
            var u = e;
            if (!u.startsWith('http://') && !u.startsWith('https://')) {
              u = 'https://$u';
            }
            final uri = Uri.tryParse(u);
            if (uri == null || uri.host.isEmpty) {
              continue;
            }
            final line = HtLine(
              name: uri.host,
              url: u.replaceFirst(RegExp(r'/+$'), ''),
            );
            if (!lines.contains(line)) {
              lines.add(line);
            }
          }
        }
      } catch (_) {
        // 忽略
      }
    }
    if (lines.isEmpty) {
      lines.addAll(kHtFallbackLines);
    }
    _cached = lines;
    _cachedAt = DateTime.now();
    return lines;
  }

  /// 对单条线路测速：按发布页 probePath 发起 GET（带随机参数防缓存），
  /// 返回耗时毫秒；失败/超时返回 null。
  static Future<int?> probe(HtLine line,
      {Duration timeout = const Duration(seconds: 6)}) async {
    final dio = _newDio();
    final sep = line.probePath.contains('?') ? '&' : '?';
    final probeUrl =
        '${line.url}${line.probePath}$sep=_t=${DateTime.now().millisecondsSinceEpoch}';
    final sw = Stopwatch()..start();
    try {
      final res = await dio
          .get<List<int>>(probeUrl,
              options: Options(responseType: ResponseType.bytes))
          .timeout(timeout);
      sw.stop();
      final len = res.data?.length ?? 0;
      if (res.statusCode == 200 && len > 0) {
        return sw.elapsedMilliseconds;
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  /// 并发测速所有线路
  static Future<List<HtLineProbe>> probeAll(List<HtLine> lines,
      {Duration timeout = const Duration(seconds: 6)}) async {
    final results = await Future.wait(lines.map((l) async {
      final ms = await probe(l, timeout: timeout);
      return HtLineProbe(l, ms);
    }));
    lastProbes = results;
    return results;
  }

  /// 测速并按速度从快到慢排序（失败的排最后）
  static Future<List<HtLineProbe>> rank(List<HtLine> lines,
      {Duration timeout = const Duration(seconds: 6)}) async {
    final probes = await probeAll(lines, timeout: timeout);
    final sorted = [...probes]..sort((a, b) {
        if (a.ok && b.ok) {
          return a.ms!.compareTo(b.ms!);
        }
        if (a.ok) {
          return -1;
        }
        if (b.ok) {
          return 1;
        }
        return 0;
      });
    lastProbes = sorted;
    return sorted;
  }

  /// 从测速结果中选出最快线路
  static HtLine? fastestOf(List<HtLineProbe> probes) {
    HtLine? best;
    int? bestMs;
    for (final p in probes) {
      if (!p.ok) {
        continue;
      }
      if (bestMs == null || p.ms! < bestMs) {
        bestMs = p.ms;
        best = p.line;
      }
    }
    return best;
  }

  /// 应用启动/进入时自动选择当前最快线路并写入 settings[31]。
  /// 当前线路测速失败时一定会切换；有更快线路时切换到最快线路。
  static Future<HtLine?> autoSelectFastest({bool force = false}) async {
    if (!force && autoSelectedThisSession) {
      return null;
    }
    autoSelectedThisSession = true;
    autoSelectCount++;
    try {
      final lines = await discover(force: force).timeout(const Duration(seconds: 12));
      if (lines.isEmpty) {
        return null;
      }
      final current = appdata.settings[31];
      final currentLine = HtLine(
        name: '当前线路',
        url: current.replaceFirst(RegExp(r'/+$'), ''),
      );
      final toProbe = <HtLine>[...lines];
      if (currentLine.url.startsWith('http') && !toProbe.contains(currentLine)) {
        toProbe.add(currentLine);
      }
      final ranked = await rank(toProbe).timeout(const Duration(seconds: 12));
      final best = fastestOf(ranked);
      if (best == null) {
        return null;
      }
      final currentProbe = ranked.where((e) => e.line.url == currentLine.url);
      final currentOk = currentProbe.isNotEmpty && currentProbe.first.ok;
      if (!currentOk || best.url != current) {
        if (best.url != current) {
          appdata.settings[31] = best.url;
          unawaited(appdata.updateSettings());
        }
        return best;
      }
      return null;
    } catch (_) {
      return null;
    }
  }
}
