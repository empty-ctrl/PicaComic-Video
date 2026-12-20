/// 51视频网数据层：从网站 HTML 解析出原生数据（分类列表、视频详情、m3u8 播放地址）。
///
/// 网站域名会不定期轮换，这里通过"回家的路"地址发布页自动发现当前可用线路，
/// 请求失败时自动切换到下一条候选线路。
library;

import 'dart:async';
import 'dart:convert';
import 'dart:isolate';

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

/// 正文内容块的类型
enum VideoBlockType { paragraph, heading, image, video }

/// 正文内容块：段落文字 / 小标题 / 正文图片 / 视频分段（对应 [VideoDetail.parts] 的下标）
class VideoBlock {
  VideoBlock.paragraph(this.text)
      : type = VideoBlockType.paragraph,
        url = '',
        partIndex = -1;

  VideoBlock.heading(this.text)
      : type = VideoBlockType.heading,
        url = '',
        partIndex = -1;

  VideoBlock.image(this.url)
      : type = VideoBlockType.image,
        text = '',
        partIndex = -1;

  VideoBlock.video(this.partIndex)
      : type = VideoBlockType.video,
        text = '',
        url = '';

  final VideoBlockType type;

  final String text;

  /// 正文图片的真实地址（绝对 URL）
  final String url;

  /// 视频分段在 [VideoDetail.parts] 中的下标
  final int partIndex;
}

/// 视频标签（带标签列表页链接）
class VideoTag {
  VideoTag({required this.name, required this.path});

  final String name;

  /// 标签列表页路径，形如 `/tag/%E9%BB%91%E4%B8%9D/`
  final String path;
}

/// 视频详情
class VideoDetail {
  VideoDetail({
    required this.item,
    required this.title,
    this.date,
    this.description = '',
    this.cover = '',
    this.category,
    this.tags = const [],
    this.blocks = const [],
    this.parts = const [],
  });

  final VideoItem item;

  final String title;

  final String? date;

  /// 摘要（JSON-LD / meta description，正文块为空时兜底显示）
  final String description;

  /// 详情页封面（列表封面为空时兜底）
  final String cover;

  final String? category;

  final List<VideoTag> tags;

  /// 完整正文（按原页面顺序：段落文字、小标题、正文图片、视频分段）
  final List<VideoBlock> blocks;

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

  /// 标签列表页路径：`/tag/<urlencoded>/`（第 2 页起为 `/tag/<urlencoded>/<page>/`）
  static String tagPath(String tag, int page) {
    final base = '/tag/${Uri.encodeComponent(tag)}/';
    return page <= 1 ? base : '$base$page/';
  }

  /// 搜索结果页路径：`/search/<urlencoded>/`（第 2 页起为 `/search/<urlencoded>/<page>/`）
  static String searchPath(String keyword, int page) {
    final base = '/search/${Uri.encodeComponent(keyword)}/';
    return page <= 1 ? base : '$base$page/';
  }

  /// 按站点搜索脚本（/usr/search/search.js）的规则清洗关键词：
  /// 仅保留中文（最多 20 个）和字母数字（最多 30 个）。
  static String sanitizeSearchKeyword(String keyword) {
    final out = StringBuffer();
    var cn = 0;
    var en = 0;
    for (final rune in keyword.runes) {
      if (rune >= 0x4e00 && rune <= 0x9fa5) {
        if (cn < 20) {
          out.writeCharCode(rune);
          cn++;
        }
      } else if ((rune >= 0x30 && rune <= 0x39) ||
          (rune >= 0x41 && rune <= 0x5a) ||
          (rune >= 0x61 && rune <= 0x7a)) {
        if (en < 30) {
          out.writeCharCode(rune);
          en++;
        }
      }
    }
    return out.toString();
  }

  /// 拉取标签对应的视频列表（与分类列表结构一致）
  static Future<VideoListing?> fetchTagListing({
    required String tag,
    required int page,
  }) async {
    final html = await _getHtml(tagPath(tag, page));
    if (html == null) {
      return null;
    }
    return parseListing(html, page);
  }

  /// 拉取搜索结果列表（与分类列表结构一致）
  static Future<VideoListing?> fetchSearchListing({
    required String keyword,
    required int page,
  }) async {
    final sanitized = sanitizeSearchKeyword(keyword);
    if (sanitized.isEmpty) {
      return VideoListing(items: const [], page: 1, totalPages: 1);
    }
    final html = await _getHtml(searchPath(sanitized, page));
    if (html == null) {
      return null;
    }
    return parseListing(html, page);
  }

  /// 拉取视频详情（标题、完整正文、标签、全部分段的 m3u8 地址）
  static Future<VideoDetail?> fetchDetail(VideoItem item) async {
    final html = await _getHtml(item.path);
    if (html == null) {
      return null;
    }
    try {
      return await parseDetailInBackground(html, item);
    } catch (_) {
      // isolate 不可用时降级到当前 isolate 解析
      return parseDetail(html, item);
    }
  }

  /// 规范化正文图片地址：优先取真实地址属性（data-xkrkllgl / z-image-loader-url），
  /// 跳过站点素材（/usr/...）与空值；返回绝对 URL，无效时返回空字符串。
  static String _resolveBodyImage(dynamic img) {
    if (img == null) {
      return '';
    }
    String pick(String? v) {
      final s = (v ?? '').trim();
      if (s.isEmpty) {
        return '';
      }
      if (s.startsWith('//')) {
        return 'https:$s';
      }
      if (s.startsWith('http://') || s.startsWith('https://')) {
        return s;
      }
      return '';
    }

    final attrs = img.attributes as Map? ?? const {};
    for (final key in const [
      'data-xkrkllgl',
      'z-image-loader-url',
      'data-src',
      'data-original',
      'data-lazy-src',
      'src',
    ]) {
      final v = pick(attrs[key]?.toString());
      if (v.isNotEmpty) {
        return v;
      }
    }
    return '';
  }

  /// 解析一个 dplayer 节点为视频分段；解析失败返回 null
  static VideoPart? _parseDPlayer(dynamic dp) {
    final raw = dp.attributes['data-config']?.toString();
    if (raw == null || raw.isEmpty) {
      return null;
    }
    try {
      final cfg = jsonDecode(raw);
      if (cfg is! Map) {
        return null;
      }
      final video = cfg['video'];
      if (video is! Map) {
        return null;
      }
      final url = (video['url'] ?? '').toString().trim();
      if (url.isEmpty) {
        return null;
      }
      final type = (video['type'] ?? 'hls').toString();
      var partTitle = (dp.attributes['data-video_title'] ?? '').toString().trim();
      if (partTitle.isEmpty) {
        partTitle = '视频';
      }
      return VideoPart(title: partTitle, url: url, type: type);
    } catch (_) {
      return null;
    }
  }

  /// 判断节点是否是需要跳过的非正文区域（广告面板、推荐列表、分享、版权、标签、脚本等）
  static bool _isExcludedNode(dynamic node) {
    final name = node.localName;
    if (name == 'table' || name == 'style' || name == 'script') {
      return true;
    }
    if (name != 'div' && name != 'section' && name != 'p') {
      return false;
    }
    final cls = (node.attributes['class'] ?? '').toString();
    final parts = cls.split(RegExp(r'\s+')).toSet();
    if (name == 'p') {
      return parts.contains('content-copyright') ||
          parts.contains('detail-address-tip') ||
          parts.contains('share-box');
    }
    if (name == 'section') {
      return parts.contains('detail-top') ||
          parts.contains('detail-address-panel') ||
          parts.contains('detail-bottom');
    }
    const excludedClasses = {
      'txt-apps',
      'detail-address-card',
      'detail-address-panel',
      'detail-top',
      'detail-bottom',
      'share-box',
      'share-box--wishwall',
      'xqbj-recommand-list-cotainer',
      'tags',
      'content-copyright',
    };
    if (parts.any(excludedClasses.contains)) {
      return true;
    }
    if (parts.any((e) => e.startsWith('xqbj-recommand'))) {
      return true;
    }
    return false;
  }

  static String _cleanText(String s) =>
      s.replaceAll(RegExp(r'\s+'), ' ').trim();

  /// 过滤正文里的推广小标题（如 "🔥 热门吃瓜"）
  static bool _isPromoText(String t) {
    final s = t.replaceAll(RegExp(r'[\s\uFE0F]'), '');
    return s == '🔥热门吃瓜' || s == '热门吃瓜' || s == '🔥热门';
  }

  static void _addParagraph(List<VideoBlock> blocks, String text) {
    final t = _cleanText(text);
    if (t.isEmpty || _isPromoText(t)) {
      return;
    }
    blocks.add(VideoBlock.paragraph(t));
  }

  static bool _isDPlayer(dynamic node) {
    if (node.localName != 'div') {
      return false;
    }
    final cls = (node.attributes['class'] ?? '').toString();
    return cls.split(RegExp(r'\s+')).contains('dplayer');
  }

  /// 递归遍历正文 DOM，按出现顺序收集：段落文字、小标题、图片、视频分段
  static void _collectBlocks(
    dynamic node,
    List<VideoBlock> blocks,
    List<VideoPart> parts,
    void Function(VideoPart part, dynamic dp) onPart,
  ) {
    final children = node.nodes as List;
    for (final child in children) {
      if (child.nodeType != 1) {
        // 只处理元素节点（直接位于正文容器下的纯文本节点忽略）
        continue;
      }
      if (_isExcludedNode(child)) {
        continue;
      }
      final name = child.localName as String?;
      if (name == 'div' && _isDPlayer(child)) {
        final part = _parseDPlayer(child);
        if (part != null) {
          onPart(part, child);
          parts.add(part);
          blocks.add(VideoBlock.video(parts.length - 1));
        }
        continue;
      }
      if (name == 'h1' || name == 'h2' || name == 'h3' || name == 'h4') {
        final text = _cleanText(child.text as String);
        if (text.isNotEmpty) {
          blocks.add(VideoBlock.heading(text));
        }
        continue;
      }
      if (name == 'img') {
        final url = _resolveBodyImage(child);
        if (url.isNotEmpty) {
          blocks.add(VideoBlock.image(url));
        }
        continue;
      }
      if (name == 'p') {
        // 段落内按子节点顺序拆分：文字 / 图片 / 视频分段
        for (final sub in child.nodes as List) {
          if (sub.nodeType == 3) {
            _addParagraph(blocks, sub.text as String);
            continue;
          }
          if (sub.nodeType != 1) {
            continue;
          }
          final subName = sub.localName as String?;
          if (subName == 'div' && _isDPlayer(sub)) {
            final part = _parseDPlayer(sub);
            if (part != null) {
              onPart(part, sub);
              parts.add(part);
              blocks.add(VideoBlock.video(parts.length - 1));
            }
            continue;
          }
          if (subName == 'img') {
            final url = _resolveBodyImage(sub);
            if (url.isNotEmpty) {
              blocks.add(VideoBlock.image(url));
            }
            continue;
          }
          if (subName == 'br') {
            continue;
          }
          // 段落里的其他内联元素：提取其中的图片，再取纯文字
          var hasImg = false;
          for (final img in sub.querySelectorAll('img')) {
            final url = _resolveBodyImage(img);
            if (url.isNotEmpty) {
              blocks.add(VideoBlock.image(url));
              hasImg = true;
            }
          }
          final inner = _cleanText(sub.text as String);
          if (inner.isNotEmpty) {
            _addParagraph(blocks, inner);
          } else if (hasImg) {
            // 已收集图片
          }
        }
        continue;
      }
      if (name == 'br' || name == 'iframe') {
        continue;
      }
      if (name == 'span') {
        // span#menu_index_N 之类的锚点标记忽略；普通 span 只取文字，避免丢内容
        final id = (child.attributes['id'] ?? '').toString();
        if (id.startsWith('menu_index')) {
          continue;
        }
        final text = _cleanText(child.text as String);
        if (text.isNotEmpty) {
          _addParagraph(blocks, text);
        }
        continue;
      }
      // 其它容器（如包裹正文的 div / article）：递归进去继续收集
      _collectBlocks(child, blocks, parts, onPart);
    }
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
    final cover = doc
            .querySelector('meta[itemprop="image"]')
            ?.attributes['content']
            ?.trim() ??
        '';

    // 摘要兜底（JSON-LD / meta description）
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

    // ---- 1) 完整正文（div.post-content[itemprop="articleBody"]） ----
    final blocks = <VideoBlock>[];
    final parts = <VideoPart>[];
    String? category;
    var tagsFromVideo = <String>[];
    void onPart(VideoPart part, dynamic dp) {
      if (category == null) {
        final tn = (dp.attributes['data-video_type_name'] ?? '').toString().trim();
        if (tn.isNotEmpty) {
          category = tn;
        }
      }
      if (tagsFromVideo.isEmpty) {
        final tagStr = (dp.attributes['data-video_tag_name'] ?? '').toString().trim();
        if (tagStr.isNotEmpty) {
          tagsFromVideo = tagStr
              .split(',')
              .map((String e) => e.trim())
              .where((String e) => e.isNotEmpty)
              .toList();
        }
      }
    }

    final body = doc.querySelector('[itemprop="articleBody"]') ??
        doc.querySelector('div.post-content');
    if (body != null) {
      _collectBlocks(body, blocks, parts, onPart);
    }
    // 兜底：若上面没有解析到任何 dplayer（页面结构变化），直接全页找 dplayer
    if (parts.isEmpty) {
      for (final dp in doc.querySelectorAll('div.dplayer')) {
        final part = _parseDPlayer(dp);
        if (part != null) {
          onPart(part, dp);
          parts.add(part);
          blocks.add(VideoBlock.video(parts.length - 1));
        }
      }
    }
    // 正文块为空时用摘要兜底
    if (blocks.isEmpty && description.isNotEmpty) {
      blocks.add(VideoBlock.paragraph(description));
    }

    // ---- 2) 标签（带链接；取 div.tags a） ----
    final tags = <VideoTag>[];
    final seen = <String>{};
    final tagContainer = doc.querySelector('div.tags') ?? doc.querySelector('div.keywords');
    if (tagContainer != null) {
      for (final a in tagContainer.querySelectorAll('a')) {
        final name = a.text.replaceAll(RegExp(r'\s+'), ' ').trim();
        if (name.isEmpty) {
          continue;
        }
        var href = (a.attributes['href'] ?? '').trim();
        if (href.startsWith('http')) {
          final uri = Uri.tryParse(href);
          href = uri?.path ?? '';
        }
        if (!href.startsWith('/tag/')) {
          href = tagPath(name, 1);
        }
        if (seen.add(name)) {
          tags.add(VideoTag(name: name, path: href));
        }
      }
    }
    // 兜底：用视频 data-video_tag_name 补全
    if (tags.isEmpty) {
      for (final name in tagsFromVideo) {
        if (seen.add(name)) {
          tags.add(VideoTag(name: name, path: tagPath(name, 1)));
        }
      }
    }

    return VideoDetail(
      item: item,
      title: title,
      date: (date == null || date.isEmpty) ? null : date,
      description: description,
      cover: cover,
      category: category,
      tags: tags,
      blocks: blocks,
      parts: parts,
    );
  }

  /// 视频 id（来自 /archives/<id>/）
  static String? idOfPath(String path) => _idRe.firstMatch(path)?.group(1);
}

/// 在后台 isolate 解析详情页 HTML：站点详情页含大量内联脚本/样式，单页 150KB+，
/// 在主 isolate 里用 html 包解析会阻塞 UI 线程 ~100ms+（造成打开详情页明显卡顿）。
Future<VideoDetail> parseDetailInBackground(
    String htmlText, VideoItem item) {
  return Isolate.run(() => VideoSiteApi.parseDetail(htmlText, item));
}
