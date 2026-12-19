/// 51视频网数据层：从网站 HTML 解析出原生数据（分类列表、视频详情、m3u8 播放地址）。
///
/// 网站域名会不定期轮换，这里通过"回家的路"地址发布页自动发现当前可用线路，
/// 请求失败时自动切换到下一条候选线路。
library;

import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:html/parser.dart' as html_parser;
import 'package:shared_preferences/shared_preferences.dart';

/// "回家的路"地址发布页（按优先级排列）
const List<String> kVideoSiteHomewayUrls = [
  'https://d2zewynuu6v93d.cloudfront.net/homeway.html',
  'https://d3aoa10o0410wd.zmwpncwd.cc/homeway.html',
];

/// 内置候选线路（自动发现失败时使用；发现成功时以发现结果为准）
const List<String> kVideoSiteBaseCandidates = [
  'https://d2zewynuu6v93d.cloudfront.net',
  'https://d1mpo7hcskrpu0.cloudfront.net',
  'https://line5f9c4460.tvwmkuvby.cc',
  'https://lined0d4b5eb.tvwmkuvby.cc',
  'https://auto.gmtygoib.cc',
  'https://qwe1.gmtygoib.cc',
  'https://afford.tvwmkuvby.cc',
  'https://linee79b3869.tvwmkuvby.cc',
];

/// 网站的一个分类入口
class VideoSiteEntry {
  const VideoSiteEntry(this.name, {this.slug = ''});

  /// 分类名称（与网站导航一致）
  final String name;

  /// 分类路径标识；空字符串表示网站首页
  final String slug;
}

/// 与网站导航一致的分类列表（顺序、名称、链接均取自网站本身）
const List<VideoSiteEntry> kVideoSiteEntries = [
  VideoSiteEntry('首页', slug: ''),
  VideoSiteEntry('今日推荐', slug: 'wpcz'),
  VideoSiteEntry('撸片精品', slug: 'lpjp'),
  VideoSiteEntry('每日大赛', slug: 'meiridasai'),
  VideoSiteEntry('吃瓜爆料', slug: 'rdsj'),
  VideoSiteEntry('AI短剧', slug: 'aisj'),
  VideoSiteEntry('PMV混剪', slug: 'pmv'),
  VideoSiteEntry('51原创', slug: '51yc'),
  VideoSiteEntry('体育男大', slug: 'tynd'),
  VideoSiteEntry('学生校园', slug: 'xsxy'),
  VideoSiteEntry('伦理精选', slug: 'lljx'),
  VideoSiteEntry('色漫天堂', slug: 'smtt'),
  VideoSiteEntry('网红黑料', slug: 'whhl'),
  VideoSiteEntry('看片娱乐', slug: 'ysyl'),
  VideoSiteEntry('超前点播', slug: 'cqdb'),
  VideoSiteEntry('奇趣百科', slug: 'qubk'),
  VideoSiteEntry('短剧影视', slug: 'dyds'),
  VideoSiteEntry('网黄合集', slug: 'whhj'),
  VideoSiteEntry('明星黑料', slug: 'mxhl'),
  VideoSiteEntry('精品AV', slug: 'jpav'),
];

/// 列表中的一个视频
class VideoItem {
  VideoItem({
    required this.path,
    required this.title,
    required this.cover,
    this.date,
  });

  /// 详情页路径，形如 `/archives/205641/`
  final String path;

  final String title;

  final String cover;

  /// ISO 时间字符串（UTC）
  final String? date;

  String get displayDate {
    final d = date ?? '';
    return d.length >= 10 ? d.substring(0, 10) : '';
  }
}

/// 一页视频列表
class VideoListing {
  VideoListing({
    required this.items,
    required this.page,
    required this.totalPages,
  });

  final List<VideoItem> items;

  final int page;

  final int totalPages;

  bool get hasMore => page < totalPages;
}

/// 一个可播放的分段（m3u8）
class VideoPart {
  VideoPart({required this.title, required this.url, this.type = 'hls'});

  final String title;

  final String url;

  final String type;
}

/// 视频详情
class VideoDetail {
  VideoDetail({
    required this.item,
    required this.title,
    this.date,
    this.description = '',
    this.category,
    this.tags = const [],
    this.parts = const [],
  });

  final VideoItem item;

  final String title;

  final String? date;

  final String description;

  final String? category;

  final List<String> tags;

  final List<VideoPart> parts;

  String get displayDate {
    final d = date ?? '';
    return d.length >= 10 ? d.substring(0, 10) : '';
  }
}

/// 从"回家的路"地址发布页自动发现当前可用线路。
class VideoSiteLineDiscovery {
  static const String mobileUA =
      'Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) '
      'AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 '
      'Mobile/15E148 Safari/604.1';

  static const Duration _cacheTtl = Duration(minutes: 20);

  static List<String> _cached = const [];
  static DateTime? _cachedAt;

  /// 最近一次成功访问的"回家的路"地址
  static String? lastWorkingHomewayUrl;

  static final RegExp _urlRe = RegExp(r'''https?://[^\s"'<>\\]+''');
  static final RegExp _hrefRe = RegExp(r'''href=["'](https?://[^"']+)["']''');
  static final RegExp _categoryLinkRe =
      RegExp(r'''https?://([^/"'\s<>]+)/category/''');
  static final RegExp _shipEntryRe = RegExp(r'^51ship\d+\.com$');

  static bool _isExcludedHost(String host) {
    if (_shipEntryRe.hasMatch(host)) {
      return true;
    }
    const excluded = [
      '51sptv.com',
      '51shipin1.com',
      '51sp.co',
      '51baoyang.cc',
      'telegram.me',
      't.me',
      'gitlab.com',
      'x.com',
      'twitter.com',
      'zydjznect.cc',
      'browsehappy.com',
      'google.com',
      'googletagmanager.com',
      'google-analytics.com',
      'addtoany.com',
      'smartxreco.com',
      'proton.me',
    ];
    for (final e in excluded) {
      if (host == e || host.endsWith('.$e')) {
        return true;
      }
    }
    return false;
  }

  /// 返回当前可用的线路（形如 `https://host`），失败时返回空列表。
  static Future<List<String>> discover({bool force = false}) async {
    if (!force &&
        _cached.isNotEmpty &&
        _cachedAt != null &&
        DateTime.now().difference(_cachedAt!) < _cacheTtl) {
      return _cached;
    }

    final dio = Dio(BaseOptions(
      connectTimeout: const Duration(seconds: 6),
      receiveTimeout: const Duration(seconds: 8),
      followRedirects: true,
      maxRedirects: 3,
      validateStatus: (_) => true,
      headers: const {'User-Agent': mobileUA},
    ));

    Future<String?> fetch(String url) async {
      try {
        final res = await dio
            .get<String>(url,
                options: Options(responseType: ResponseType.plain))
            .timeout(const Duration(seconds: 10));
        if (res.statusCode == 200 && res.data != null && res.data!.isNotEmpty) {
          return res.data;
        }
      } catch (_) {
        // 忽略单次请求失败
      }
      return null;
    }

    // 1) 回家的路地址发布页
    //    - 页面里的"最新地址/备用地址"（形如 51ship4.com）是入口页
    //    - 页面里指向 /category/ 的链接，其域名本身就是一条可用线路
    final entryPages = <String>[];
    final directCandidates = <String>[];
    void addEntryHost(String host) {
      if (!_shipEntryRe.hasMatch(host)) {
        return;
      }
      final u = 'https://$host/';
      if (!entryPages.contains(u)) {
        entryPages.add(u);
      }
    }

    final homeHtmls = await Future.wait(kVideoSiteHomewayUrls.map(fetch));
    for (var i = 0; i < kVideoSiteHomewayUrls.length; i++) {
      final html = homeHtmls[i];
      if (html == null) {
        continue;
      }
      lastWorkingHomewayUrl ??= kVideoSiteHomewayUrls[i];
      for (final m in _categoryLinkRe.allMatches(html)) {
        final host = m.group(1)!.toLowerCase();
        if (_isExcludedHost(host)) {
          continue;
        }
        final base = 'https://$host';
        if (!directCandidates.contains(base)) {
          directCandidates.add(base);
        }
      }
      for (final m in _urlRe.allMatches(html)) {
        final host = Uri.tryParse(m.group(0)!)?.host.toLowerCase() ?? '';
        addEntryHost(host);
      }
    }
    addEntryHost('51ship4.com');
    addEntryHost('51ship1.com');

    // 2) 入口页 -> 线路选择页（入口页通常是 JS 跳转页，页面里带有目标链接）
    final linePages = <String>[];
    final entryHtmls = await Future.wait(entryPages.take(3).map(fetch));
    for (final html in entryHtmls) {
      if (html == null) {
        continue;
      }
      for (final m in _hrefRe.allMatches(html)) {
        final uri = Uri.tryParse(m.group(1)!);
        if (uri == null || uri.host.isEmpty) {
          continue;
        }
        final host = uri.host.toLowerCase();
        if (_isExcludedHost(host)) {
          continue;
        }
        final u = '${uri.scheme}://$host/';
        if (!linePages.contains(u)) {
          linePages.add(u);
        }
      }
    }

    // 3) 线路选择页 -> 线路地址列表
    final candidates = <String>[...directCandidates];
    final linePageHtmls = await Future.wait(linePages.take(3).map(fetch));
    for (final html in linePageHtmls) {
      if (html == null) {
        continue;
      }
      for (final m in _urlRe.allMatches(html)) {
        final uri = Uri.tryParse(m.group(0)!);
        if (uri == null || uri.host.isEmpty) {
          continue;
        }
        final host = uri.host.toLowerCase();
        if (_isExcludedHost(host)) {
          continue;
        }
        final base = '${uri.scheme}://$host';
        if (!candidates.contains(base)) {
          candidates.add(base);
        }
      }
    }

    // 4) 逐条验证线路是否真正能打开站点
    final checkList = candidates.take(12).toList();
    final checks = await Future.wait(checkList.map((base) async {
      final html = await fetch('$base/');
      if (html == null) {
        return null;
      }
      if (html.contains('51视频网') || html.contains('/category/')) {
        return base;
      }
      return null;
    }));
    final working = <String>[];
    for (final base in checks) {
      if (base != null && !working.contains(base)) {
        working.add(base);
      }
    }
    if (working.isNotEmpty) {
      _cached = working;
      _cachedAt = DateTime.now();
    }
    return working;
  }
}

/// 线路与分类记忆（跨 Tab 切换、跨启动）
class VideoSiteState {
  static const String _prefBase = 'video_site_base_url';
  static const String _prefIndex = 'video_site_entry_index';

  static String baseUrl = kVideoSiteBaseCandidates.first;

  static int entryIndex = 0;

  static bool _loaded = false;

  static List<String> _discoveredLines = const [];

  /// 当前使用的候选线路（自动发现结果优先）
  static List<String> get lines =>
      _discoveredLines.isNotEmpty ? _discoveredLines : kVideoSiteBaseCandidates;

  /// 应用自动发现的结果：新线路放到最前面，若当前线路不在可用列表则切换
  static void applyDiscoveredLines(List<String> discovered) {
    if (discovered.isEmpty) {
      return;
    }
    final merged = <String>[...discovered];
    for (final line in kVideoSiteBaseCandidates) {
      if (!merged.contains(line)) {
        merged.add(line);
      }
    }
    _discoveredLines = merged;
    if (!discovered.contains(baseUrl)) {
      baseUrl = discovered.first;
      unawaited(save());
    }
  }

  /// 记住一个可用的站点域名
  static void rememberBase(String base) {
    final changed = base != baseUrl;
    baseUrl = base;
    if (_discoveredLines.isNotEmpty && !_discoveredLines.contains(base)) {
      _discoveredLines = [base, ..._discoveredLines];
    }
    if (changed) {
      unawaited(save());
    }
  }

  static Future<void> ensureLoaded() async {
    if (_loaded) {
      return;
    }
    _loaded = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final base = prefs.getString(_prefBase);
      if (base != null && base.startsWith('https://')) {
        baseUrl = base;
      }
      final index = prefs.getInt(_prefIndex);
      if (index != null && index >= 0 && index < kVideoSiteEntries.length) {
        entryIndex = index;
      }
    } catch (_) {
      // 读取失败时使用默认值
    }
  }

  static Future<void> save() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefBase, baseUrl);
      await prefs.setInt(_prefIndex, entryIndex);
    } catch (_) {
      // 忽略持久化失败
    }
  }
}

/// 51视频网接口（HTML 解析 + 线路自动切换）
class VideoSiteApi {
  static final RegExp _idRe = RegExp(r'/archives/(\d+)/');

  static Dio _newDio() => Dio(BaseOptions(
        connectTimeout: const Duration(seconds: 8),
        receiveTimeout: const Duration(seconds: 12),
        followRedirects: true,
        maxRedirects: 5,
        validateStatus: (_) => true,
        headers: const {
          'User-Agent': VideoSiteLineDiscovery.mobileUA,
          'Accept':
              'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8',
          'Accept-Language': 'zh-CN,zh;q=0.9',
        },
      ));

  /// 依次尝试各条线路请求同一个路径，成功返回页面 HTML；全部失败返回 null。
  static Future<String?> _getHtml(String path) async {
    if (path.startsWith('http')) {
      final dio = _newDio();
      try {
        final res = await dio
            .get<String>(path, options: Options(responseType: ResponseType.plain))
            .timeout(const Duration(seconds: 15));
        if (res.statusCode == 200 && res.data != null && res.data!.isNotEmpty) {
          return res.data;
        }
      } catch (_) {}
      return null;
    }

    final dio = _newDio();
    final tried = <String>{};
    var current = VideoSiteState.baseUrl;
    while (!tried.contains(current)) {
      tried.add(current);
      try {
        final res = await dio
            .get<String>('$current$path',
                options: Options(responseType: ResponseType.plain))
            .timeout(const Duration(seconds: 15));
        final body = res.data ?? '';
        if (res.statusCode == 200 && body.isNotEmpty) {
          if (current != VideoSiteState.baseUrl) {
            VideoSiteState.rememberBase(current);
          }
          return body;
        }
      } catch (_) {
        // 尝试下一条线路
      }
      String? next;
      for (final line in VideoSiteState.lines) {
        if (!tried.contains(line)) {
          next = line;
          break;
        }
      }
      if (next == null) {
        break;
      }
      current = next;
    }
    return null;
  }

  static String _listingPath(String slug, int page) {
    if (slug.isEmpty) {
      return page <= 1 ? '/' : '/page/$page/';
    }
    return page <= 1 ? '/category/$slug/' : '/category/$slug/$page/';
  }

  /// 拉取分类列表的某一页
  static Future<VideoListing?> fetchListing({
    required String slug,
    required int page,
  }) async {
    final html = await _getHtml(_listingPath(slug, page));
    if (html == null) {
      return null;
    }
    return parseListing(html, page);
  }

  static VideoListing parseListing(String htmlText, int page) {
    final doc = html_parser.parse(htmlText);
    final items = <VideoItem>[];
    for (final article in doc.querySelectorAll('article[itemscope]')) {
      var path = article
              .querySelector('meta[itemprop="url mainEntityOfPage"]')
              ?.attributes['content']
              ?.trim() ??
          '';
      if (path.isEmpty) {
        continue;
      }
      // 首页的链接是绝对地址，统一转成相对路径（/archives/xxx/），
      // 这样线路切换后仍然有效，收藏去重也一致
      if (path.startsWith('http')) {
        final uri = Uri.tryParse(path);
        if (uri == null || uri.path.isEmpty) {
          continue;
        }
        path = uri.path.endsWith('/') ? uri.path : '${uri.path}/';
      }
      final img = article.querySelector('img.blog-background');
      var title = (img?.attributes['alt'] ?? '').trim();
      var cover = article
              .querySelector('meta[itemprop="image"]')
              ?.attributes['content']
              ?.trim() ??
          '';
      if (cover.isEmpty) {
        cover = img?.attributes['z-image-loader-url']?.trim() ?? '';
      }
      if (title.isEmpty) {
        title = img?.attributes['title']?.trim() ?? '';
      }
      if (title.isEmpty) {
        title = article.querySelector('a')?.attributes['title']?.trim() ?? '';
      }
      final date = article
          .querySelector('meta[itemprop="dateModified"]')
          ?.attributes['content']
          ?.trim();
      items.add(VideoItem(
        path: path,
        title: title,
        cover: cover,
        date: (date == null || date.isEmpty) ? null : date,
      ));
    }
    var totalPages = page;
    final info = doc.querySelector('span.page-info');
    if (info != null) {
      final total = int.tryParse(info.attributes['data-total'] ?? '');
      if (total != null && total > 0) {
        totalPages = total;
      }
    }
    return VideoListing(items: items, page: page, totalPages: totalPages);
  }

  /// 拉取视频详情（标题、简介、标签、全部分段的 m3u8 地址）
  static Future<VideoDetail?> fetchDetail(VideoItem item) async {
    final html = await _getHtml(item.path);
    if (html == null) {
      return null;
    }
    return parseDetail(html, item);
  }

  static VideoDetail parseDetail(String htmlText, VideoItem item) {
    final doc = html_parser.parse(htmlText);
    var title = (doc.querySelector('h1')?.text ?? '').trim();
    if (title.isEmpty) {
      title = item.title;
    }
    final date = doc
        .querySelector('meta[itemprop="datePublished"]')
        ?.attributes['content']
        ?.trim();

    // 简介优先取 JSON-LD 里的正文摘要（不含广告）
    var description = '';
    for (final script
        in doc.querySelectorAll('script[type="application/ld+json"]')) {
      try {
        final data = jsonDecode(script.text);
        final first = data is List ? (data.isNotEmpty ? data.first : null) : data;
        if (first is Map && first['description'] is String) {
          description = (first['description'] as String).trim();
          if (description.isNotEmpty) {
            break;
          }
        }
      } catch (_) {
        // 忽略解析失败
      }
    }
    if (description.isEmpty) {
      description = doc
              .querySelector('meta[name="description"]')
              ?.attributes['content']
              ?.trim() ??
          '';
    }

    final parts = <VideoPart>[];
    String? category;
    final tags = <String>[];
    for (final dp in doc.querySelectorAll('div.dplayer')) {
      final raw = dp.attributes['data-config'];
      if (raw == null || raw.isEmpty) {
        continue;
      }
      try {
        final cfg = jsonDecode(raw);
        if (cfg is! Map) {
          continue;
        }
        final video = cfg['video'];
        if (video is! Map) {
          continue;
        }
        final url = (video['url'] ?? '').toString().trim();
        if (url.isEmpty) {
          continue;
        }
        final type = (video['type'] ?? 'hls').toString();
        var partTitle = (dp.attributes['data-video_title'] ?? '').trim();
        if (partTitle.isEmpty) {
          partTitle = '第${parts.length + 1}段';
        }
        parts.add(VideoPart(title: partTitle, url: url, type: type));
        if (category == null) {
          final tn = (dp.attributes['data-video_type_name'] ?? '').trim();
          if (tn.isNotEmpty) {
            category = tn;
          }
        }
        if (tags.isEmpty) {
          final tagStr = (dp.attributes['data-video_tag_name'] ?? '').trim();
          if (tagStr.isNotEmpty) {
            tags.addAll(tagStr
                .split(',')
                .map((e) => e.trim())
                .where((e) => e.isNotEmpty));
          }
        }
      } catch (_) {
        // 单个分段解析失败不影响其它分段
      }
    }

    return VideoDetail(
      item: item,
      title: title,
      date: (date == null || date.isEmpty) ? null : date,
      description: description,
      category: category,
      tags: tags,
      parts: parts,
    );
  }

  /// 视频 id（来自 /archives/<id>/）
  static String? idOfPath(String path) => _idRe.firstMatch(path)?.group(1);
}
