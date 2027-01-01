/// 视频站数据层：支持 51视频网 与 海角网 两个站点，从网站 HTML 解析出原生数据
/// （分类列表、视频详情、m3u8 播放地址、UP主主页）。
///
/// 两个站点域名都会不定期轮换：每次进入视频页都会重新从"回家的路"发布页发现可用线路、
/// 并发测速并按耗时选出当前最快的线路；请求失败时自动切换到下一条候选线路。
library;

import 'dart:async';
import 'dart:convert';
import 'dart:isolate';

import 'package:dio/dio.dart';
import 'package:html/parser.dart' as html_parser;
import 'package:shared_preferences/shared_preferences.dart';

/// 站点标识（同时作为主页搜索源 key）
const String kVideoSite51 = 'video51';
const String kVideoSiteHj = 'videohj';

/// 所有视频站点（视频板块顶层「大分类」顺序）
const List<String> kVideoSites = [kVideoSite51, kVideoSiteHj];

/// 站点的展示名称（视频板块大分类标签）
String videoSiteName(String site) => site == kVideoSiteHj ? '海角网' : '51视频';

/// "回家的路"地址发布页（按优先级排列）
const List<String> kVideoSiteHomewayUrls = [
  'https://d2zewynuu6v93d.cloudfront.net/homeway.html',
  'https://d3aoa10o0410wd.zmwpncwd.cc/homeway.html',
];

/// 内置候选线路（自动发现失败时使用；发现成功时以发现结果为准）
const List<String> kVideoSiteBaseCandidates = [
  // 2026-12-28 换线后的最新线路（入口 51ship5.com -> 中转页）
  'https://basic.cftbtoaxx.cc',
  'https://advise.cftbtoaxx.cc',
  'https://amazing.cftbtoaxx.cc',
  'https://d2jnvjc04u1wtv.cloudfront.net',
  'https://line36014829.zckjhvwtg.cc',
  'https://line0c9bf052.zckjhvwtg.cc',
  'https://linef814998e.zckjhvwtg.cc',
  // 旧线路（保留作兜底）
  'https://d2zewynuu6v93d.cloudfront.net',
  'https://d1mpo7hcskrpu0.cloudfront.net',
  'https://line5f9c4460.tvwmkuvby.cc',
  'https://lined0d4b5eb.tvwmkuvby.cc',
  'https://auto.gmtygoib.cc',
  'https://qwe1.gmtygoib.cc',
  'https://afford.tvwmkuvby.cc',
  'https://linee79b3869.tvwmkuvby.cc',
];

/// 海角网"回家的路"入口页（hjdl.html）
const List<String> kVideoHjHomewayUrls = [
  'https://author.byxruiwyn.cc/hjdl.html',
  'https://www.byxruiwyn.cc/hjdl.html',
];

/// 海角网内置候选线路（自动发现失败时使用）
const List<String> kVideoHjBaseCandidates = [
  'https://d142h349pgbi53.cloudfront.net',
  'https://author.byxruiwyn.cc',
  'https://www.byxruiwyn.cc',
  'https://jh7xr.byxruiwyn.cc',
  'https://hjwang49.com',
  'https://hjwang28.com',
  'https://hjwang48.com',
];

/// 网站的一个分类入口
class VideoSiteEntry {
  const VideoSiteEntry(this.name, {this.slug = '', this.path = ''});

  /// 分类名称（与网站导航一致）
  final String name;

  /// 51视频分类路径标识；空字符串表示网站首页
  final String slug;

  /// 海角网分类基础路径（如 `/category/hjll/`、`/order/hot/`、首页 `/`）
  final String path;
}

/// 51视频网：与网站导航一致的分类列表（顺序、名称、链接均取自网站本身）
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

/// 海角网：分类列表（取自网站顶部导航）
const List<VideoSiteEntry> kVideoHjEntries = [
  VideoSiteEntry('首页', path: '/'),
  VideoSiteEntry('海角热门', path: '/order/hot/'),
  VideoSiteEntry('今日更新', path: '/order/today/'),
  VideoSiteEntry('海角原创', path: '/category/hjyc/'),
  VideoSiteEntry('海角乱伦', path: '/category/hjll/'),
  VideoSiteEntry('热门吃瓜', path: '/category/hjcg/'),
  VideoSiteEntry('网黄精品', path: '/category/hjwh/'),
  VideoSiteEntry('AI短剧', path: '/category/hjaidj/'),
  VideoSiteEntry('绿帽淫妻', path: '/category/lmyq/'),
  VideoSiteEntry('主题合集', path: '/category/zthj/'),
  VideoSiteEntry('看片娱乐', path: '/category/hjkp/'),
  VideoSiteEntry('探花合集', path: '/category/hjth/'),
  VideoSiteEntry('成人动漫', path: '/category/hjdm/'),
  VideoSiteEntry('海角搬运', path: '/category/hjby/'),
];

/// 获取某站点的分类列表
List<VideoSiteEntry> videoSiteEntriesOf(String site) =>
    site == kVideoSiteHj ? kVideoHjEntries : kVideoSiteEntries;

/// 分类入口对应的列表路径标识（51 用 slug；海角用完整基础路径）
String videoEntryKey(String site, VideoSiteEntry entry) =>
    site == kVideoSiteHj ? entry.path : entry.slug;

/// 列表中的一个视频
class VideoItem {
  VideoItem({
    required this.path,
    required this.title,
    required this.cover,
    this.date,
    this.site = kVideoSite51,
    this.authorName,
    this.authorPath,
  });

  /// 详情页路径，形如 `/archives/205641/`
  final String path;

  final String title;

  final String cover;

  /// 列表页显示的日期/时间文本（ISO 时间或站点原始文本）
  final String? date;

  /// 所属站点（[kVideoSite51] / [kVideoSiteHj]）；旧收藏/历史数据缺省为 51视频
  final String site;

  /// UP主名称（海角网列表卡片带作者）
  final String? authorName;

  /// UP主主页路径（形如 `/author/<id>/new/`）
  final String? authorPath;

  /// 收藏/历史去重用的唯一键（两个站点都用 `/archives/<id>/`，必须带上站点）
  String get key => '$site:$path';

  String get displayDate {
    final d = date ?? '';
    return d.length >= 10 ? d.substring(0, 10) : d;
  }
}

/// UP主信息（海角网）
class VideoAuthor {
  VideoAuthor({
    required this.id,
    required this.name,
    this.avatar = '',
    this.fans = '',
    this.likes = '',
    this.bio = '',
  });

  final String id;

  final String name;

  final String avatar;

  /// 粉丝数显示文本
  final String fans;

  /// 获赞数显示文本
  final String likes;

  /// 个性签名
  final String bio;

  String get path => '/author/$id/new/';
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

/// UP主主页一页数据（头部信息 + 该UP主发布的历史内容）
class VideoAuthorListing {
  VideoAuthorListing({
    required this.author,
    required this.items,
    required this.page,
    required this.totalPages,
  });

  final VideoAuthor author;

  final List<VideoItem> items;

  final int page;

  final int totalPages;

  bool get hasMore => page < totalPages;
}

/// 热门UP主列表一页数据
class VideoAuthorListResult {
  VideoAuthorListResult({
    required this.authors,
    required this.page,
    required this.totalPages,
  });

  final List<VideoAuthor> authors;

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
    this.author,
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

  /// UP主（海角网）
  final VideoAuthor? author;

  final List<VideoTag> tags;

  /// 完整正文（按原页面顺序：段落文字、小标题、正文图片、视频分段）
  final List<VideoBlock> blocks;

  final List<VideoPart> parts;

  String get displayDate {
    final d = date ?? '';
    return d.length >= 10 ? d.substring(0, 10) : d;
  }
}

/// 从"回家的路"地址发布页自动发现当前可用线路（51视频网），并并发测速按最快排序。
class VideoSiteLineDiscovery {
  static const String mobileUA =
      'Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) '
      'AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 '
      'Mobile/15E148 Safari/604.1';

  static const Duration _cacheTtl = Duration(minutes: 20);

  static List<String> _cached = const [];
  static DateTime? _cachedAt;
  static Future<List<String>>? _running;

  /// 最近一次成功访问的"回家的路"地址
  static String? lastWorkingHomewayUrl;

  static final RegExp _urlRe = RegExp(r'''https?://[^\s"'<>\\]+''');
  static final RegExp _hrefRe = RegExp(r'''href=["'](https?://[^"']+)["']''');
  static final RegExp _jsRedirectRe = RegExp(
      r'''(?:location\.(?:replace|assign)\s*\(\s*|location\.href\s*=\s*|window\.location\s*=\s*)["'](https?://[^"']+)["']''');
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

  /// 返回当前可用线路（形如 `https://host`），按测速耗时从快到慢排序；失败时返回空列表。
  static Future<List<String>> discover({bool force = false}) {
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

  static Future<List<String>> _run() async {
    final dio = Dio(BaseOptions(
      connectTimeout: const Duration(seconds: 4),
      receiveTimeout: const Duration(seconds: 5),
      followRedirects: true,
      maxRedirects: 4,
      validateStatus: (_) => true,
      headers: const {'User-Agent': mobileUA},
    ));

    Future<String?> fetch(String url,
        {Duration timeout = const Duration(seconds: 5)}) async {
      try {
        final res = await dio
            .get<String>(url, options: Options(responseType: ResponseType.plain))
            .timeout(timeout);
        if (res.statusCode == 200 && res.data != null && res.data!.isNotEmpty) {
          return res.data;
        }
      } catch (_) {
        // 忽略单次请求失败
      }
      return null;
    }

    // 1) "回家的路"地址发布页 + 内置入口页（官方最新/备用地址）并发抓取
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

    void addDirect(String base) {
      if (!directCandidates.contains(base)) {
        directCandidates.add(base);
      }
    }

    addEntryHost('51ship5.com');
    addEntryHost('51ship4.com');
    addEntryHost('51ship1.com');
    final builtinEntryFutures = <String, Future<String?>>{
      for (final u in entryPages)
        u: fetch(u, timeout: const Duration(seconds: 4)),
    };

    final homeHtmls = await Future.wait(
        kVideoSiteHomewayUrls.map((u) => fetch(u, timeout: const Duration(seconds: 4))));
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
        addDirect('https://$host');
      }
      for (final m in _urlRe.allMatches(html)) {
        final host = Uri.tryParse(m.group(0)!)?.host.toLowerCase() ?? '';
        addEntryHost(host);
      }
    }

    // 2) 入口页：可能是 JS 跳转壳（51ship5.com 等）或线路选择页，提取其中链接
    final entryUrls = entryPages.take(4).toList();
    final entryHtmls = await Future.wait(entryUrls.map((u) async {
      final f = builtinEntryFutures[u];
      if (f != null) {
        return await f;
      }
      return await fetch(u, timeout: const Duration(seconds: 4));
    }));
    final linePages = <String>[];
    final lineCandidates = <String>[];
    for (final html in entryHtmls) {
      if (html == null) {
        continue;
      }
      final targets = <String>[];
      for (final m in _jsRedirectRe.allMatches(html)) {
        targets.add(m.group(1)!);
      }
      for (final m in _hrefRe.allMatches(html)) {
        targets.add(m.group(1)!);
      }
      for (final t in targets) {
        final uri = Uri.tryParse(t);
        if (uri == null || uri.host.isEmpty) {
          continue;
        }
        final host = uri.host.toLowerCase();
        if (_isExcludedHost(host)) {
          continue;
        }
        final base = '${uri.scheme}://$host';
        final u = '$base/';
        if (!linePages.contains(u)) {
          linePages.add(u);
        }
        if (!lineCandidates.contains(base)) {
          lineCandidates.add(base);
        }
      }
    }

    // 3) 线路选择页 -> 线路域名列表
    final candidates = <String>[...directCandidates, ...lineCandidates];
    final linePageHtmls =
        await Future.wait(linePages.take(4).map((u) => fetch(u)));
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
    if (candidates.isEmpty) {
      candidates.addAll(kVideoSiteBaseCandidates);
    }

    // 4) 并发访问每条候选线路：校验是否是真正的站点首页（含文章列表结构），
    //    同时记录耗时，按最快的排前面（线路选择页/中转页不含文章列表，会被排除）
    final checkList = candidates.take(16).toList();
    final checks = await Future.wait(checkList.map((base) async {
      final sw = Stopwatch()..start();
      String? html;
      try {
        html = await fetch('$base/', timeout: const Duration(seconds: 5));
      } catch (_) {
        html = null;
      }
      sw.stop();
      if (html == null) {
        return null;
      }
      final ok = html.contains('blog-background') ||
          (html.contains('itemscope') && html.contains('/archives/'));
      if (!ok) {
        return null;
      }
      return MapEntry(base, sw.elapsedMilliseconds);
    }));
    final ranked = checks.whereType<MapEntry<String, int>>().toList()
      ..sort((a, b) => a.value.compareTo(b.value));
    final working = <String>[];
    for (final e in ranked) {
      if (!working.contains(e.key)) {
        working.add(e.key);
      }
    }
    if (working.isNotEmpty) {
      _cached = working;
      _cachedAt = DateTime.now();
    }
    return working;
  }
}

/// 海角网线路发现：从 hjdl.html 入口页 → 跳转壳/导航页 → 线路域名，并并发测速按最快排序。
class HjLineDiscovery {
  static const Duration _cacheTtl = Duration(minutes: 20);

  static List<String> _cached = const [];
  static DateTime? _cachedAt;
  static Future<List<String>>? _running;

  /// 最近一次成功访问的"回家的路"入口页地址
  static String? lastWorkingHomewayUrl;

  static final RegExp _hrefRe = RegExp(r'''href=["'](https?://[^"']+)["']''');
  static final RegExp _jsRedirectRe = RegExp(
      r'''(?:location\.(?:replace|assign)\s*\(\s*|location\.href\s*=\s*|window\.location\s*=\s*)["'](https?://[^"']+)["']''');
  static final RegExp _lineTargetRe =
      RegExp(r'''\bline\d*Target\s*=\s*["']([^"']+)["']''');
  static final RegExp _cloudfrontRe =
      RegExp(r'''["']([a-z0-9][a-z0-9-]*\.cloudfront\.net)["']''');
  static final RegExp _hostRe = RegExp(r'^[a-z0-9][a-z0-9.-]*\.[a-z]{2,}$');

  static bool _isExcludedHost(String host) {
    const excluded = [
      'gitlab.com',
      't.me',
      'telegram.me',
      'google.com',
      'googletagmanager.com',
      'google-analytics.com',
      'mc.yandex.ru',
      'yandex.ru',
      'schema.org',
      'w3.org',
      'github.com',
      'twitter.com',
      'x.com',
      'proton.me',
      'dc-report1.cc',
      'browsehappy.com',
      'addtoany.com',
      'smartxreco.com',
    ];
    for (final e in excluded) {
      if (host == e || host.endsWith('.$e')) {
        return true;
      }
    }
    return false;
  }

  /// 返回当前可用线路（形如 `https://host`），按测速耗时从快到慢排序；失败时返回空列表。
  static Future<List<String>> discover({bool force = false}) {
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

  static Future<List<String>> _run() async {
    final dio = Dio(BaseOptions(
      connectTimeout: const Duration(seconds: 4),
      receiveTimeout: const Duration(seconds: 5),
      followRedirects: true,
      maxRedirects: 3,
      validateStatus: (_) => true,
      headers: const {'User-Agent': VideoSiteLineDiscovery.mobileUA},
    ));

    Future<String?> fetch(String url,
        {Duration timeout = const Duration(seconds: 5)}) async {
      try {
        final res = await dio
            .get<String>(url, options: Options(responseType: ResponseType.plain))
            .timeout(timeout);
        if (res.statusCode == 200 && res.data != null && res.data!.isNotEmpty) {
          return res.data;
        }
      } catch (_) {
        // 忽略单次请求失败
      }
      return null;
    }

    final candidates = <String>[];
    void addHost(String raw) {
      var s = raw.trim();
      if (s.isEmpty) {
        return;
      }
      if (!s.startsWith('http://') && !s.startsWith('https://')) {
        s = 'https://$s';
      }
      final uri = Uri.tryParse(s);
      if (uri == null || uri.host.isEmpty) {
        return;
      }
      final host = uri.host.toLowerCase();
      if (!_hostRe.hasMatch(host) || _isExcludedHost(host)) {
        return;
      }
      final base = '${uri.scheme}://$host';
      if (!candidates.contains(base)) {
        candidates.add(base);
      }
    }

    for (final c in kVideoHjBaseCandidates) {
      addHost(c);
    }

    // 1) 回家的路入口页（hjdl.html）：提取最新地址/备用地址/永久地址
    final entryPages = <String>[];
    final homeHtmls = await Future.wait(
        kVideoHjHomewayUrls.map((u) => fetch(u, timeout: const Duration(seconds: 4))));
    for (var i = 0; i < kVideoHjHomewayUrls.length; i++) {
      final html = homeHtmls[i];
      if (html == null) {
        continue;
      }
      if (!html.contains('海角') && !html.contains('hjdl')) {
        continue;
      }
      lastWorkingHomewayUrl ??= kVideoHjHomewayUrls[i];
      for (final m in _hrefRe.allMatches(html)) {
        final uri = Uri.tryParse(m.group(1)!);
        if (uri == null || uri.host.isEmpty) {
          continue;
        }
        final host = uri.host.toLowerCase();
        final isLineHost = host.endsWith('byxruiwyn.cc') ||
            host.startsWith('hjwang') ||
            host == 'hjw01.com' ||
            host == 'www.hjw01.com' ||
            host == 'hjw2026.com' ||
            host == 'haijiaowang.com';
        if (!isLineHost) {
          continue;
        }
        final u = '${uri.scheme}://$host/';
        if (!entryPages.contains(u)) {
          entryPages.add(u);
        }
        addHost(u);
      }
    }

    // 2) 入口页：可能是 JS 跳转壳（跳去导航页），也可能是直接可用的站点
    final navPages = <String>[];
    final entryHtmls = await Future.wait(
        entryPages.take(6).map((u) => fetch(u, timeout: const Duration(seconds: 4))));
    for (final html in entryHtmls) {
      if (html == null) {
        continue;
      }
      if (html.length < 4000) {
        // JS 跳转壳页：提取 location.replace / href 里的目标地址
        final targets = <String>[];
        for (final m in _jsRedirectRe.allMatches(html)) {
          targets.add(m.group(1)!);
        }
        for (final m in _hrefRe.allMatches(html)) {
          targets.add(m.group(1)!);
        }
        for (final t in targets) {
          final uri = Uri.tryParse(t);
          if (uri == null || uri.host.isEmpty) {
            continue;
          }
          final host = uri.host.toLowerCase();
          if (_isExcludedHost(host)) {
            continue;
          }
          final u = '${uri.scheme}://$host/';
          if (!navPages.contains(u)) {
            navPages.add(u);
          }
          addHost(u);
        }
      }
    }

    // 3) 导航页里提取线路域名（line4Target / *.cloudfront.net 等）
    final navHtmls = await Future.wait(
        navPages.take(4).map((u) => fetch(u, timeout: const Duration(seconds: 5))));
    for (final html in navHtmls) {
      if (html == null) {
        continue;
      }
      for (final m in _lineTargetRe.allMatches(html)) {
        addHost(m.group(1)!);
      }
      for (final m in _cloudfrontRe.allMatches(html)) {
        addHost(m.group(1)!);
      }
    }

    // 4) 并发访问每条候选线路：校验是否真正是海角站点，同时记录耗时，按最快排序
    final probeList = candidates.take(16).toList();
    final results = await Future.wait(probeList.map((base) async {
      final sw = Stopwatch()..start();
      String? html;
      try {
        html = await fetch('$base/', timeout: const Duration(milliseconds: 4500));
      } catch (_) {
        html = null;
      }
      sw.stop();
      if (html == null) {
        return null;
      }
      final ok = html.contains('xqbj-list-rows') ||
          html.contains('xqbj-list') ||
          (html.contains('海角') && html.contains('/category/'));
      if (!ok) {
        return null;
      }
      return MapEntry(base, sw.elapsedMilliseconds);
    }));
    final ranked = results.whereType<MapEntry<String, int>>().toList()
      ..sort((a, b) => a.value.compareTo(b.value));
    final working = <String>[];
    for (final e in ranked) {
      if (!working.contains(e.key)) {
        working.add(e.key);
      }
    }
    if (working.isNotEmpty) {
      _cached = working;
      _cachedAt = DateTime.now();
    }
    return working;
  }
}

/// 线路与分类记忆（跨 Tab 切换、跨启动；按站点分别保存）
class VideoSiteState {
  static const String _prefBase = 'video_site_base_url';
  static const String _prefIndex = 'video_site_entry_index';
  static const String _prefLastSite = 'video_site_last_site';

  static final Map<String, String> _baseUrls = {
    kVideoSite51: kVideoSiteBaseCandidates.first,
    kVideoSiteHj: kVideoHjBaseCandidates.first,
  };
  static final Map<String, int> _entryIndexes = {kVideoSite51: 0, kVideoSiteHj: 0};
  static final Map<String, List<String>> _lines = {};

  /// 上次选中的大分类（站点）
  static String lastSite = kVideoSite51;

  static bool _loaded = false;

  static List<String> _candidatesOf(String site) =>
      site == kVideoSiteHj ? kVideoHjBaseCandidates : kVideoSiteBaseCandidates;

  static String baseUrlFor(String site) =>
      _baseUrls[site] ?? _candidatesOf(site).first;

  /// 51视频当前线路（兼容旧调用）
  static String get baseUrl => baseUrlFor(kVideoSite51);

  static int entryIndexOf(String site) {
    final entries = videoSiteEntriesOf(site);
    final idx = _entryIndexes[site] ?? 0;
    return (idx >= 0 && idx < entries.length) ? idx : 0;
  }

  static void setEntryIndex(String site, int index) {
    _entryIndexes[site] = index;
    unawaited(saveSite(site));
  }

  /// 当前使用的候选线路（自动发现结果优先，已按最快排序）
  static List<String> linesOf(String site) {
    final d = _lines[site];
    return (d != null && d.isNotEmpty) ? d : _candidatesOf(site);
  }

  /// 兼容旧调用：51视频线路
  static List<String> get lines => linesOf(kVideoSite51);

  /// 应用自动发现的结果：discovered 已按测速耗时升序，第一条即当前最快线路，直接采用；
  /// 其余候选合并到后面，作为请求失败时的备用线路。
  static void applyDiscoveredLines(String site, List<String> discovered) {
    if (discovered.isEmpty) {
      return;
    }
    final merged = <String>[...discovered];
    for (final line in _candidatesOf(site)) {
      if (!merged.contains(line)) {
        merged.add(line);
      }
    }
    _lines[site] = merged;
    if (_baseUrls[site] != discovered.first) {
      _baseUrls[site] = discovered.first;
      unawaited(saveSite(site));
    }
  }

  /// 记住一个可用的站点域名
  static void rememberBase(String site, String base) {
    final changed = _baseUrls[site] != base;
    _baseUrls[site] = base;
    final d = _lines[site];
    if (d != null && !d.contains(base)) {
      _lines[site] = [base, ...d];
    }
    if (changed) {
      unawaited(saveSite(site));
    }
  }

  static void setLastSite(String site) {
    if (lastSite != site) {
      lastSite = site;
      unawaited(_saveLastSite());
    }
  }

  static String _basePref(String site) =>
      site == kVideoSite51 ? _prefBase : '${_prefBase}_$site';

  static String _indexPref(String site) =>
      site == kVideoSite51 ? _prefIndex : '${_prefIndex}_$site';

  static Future<void> ensureLoaded() async {
    if (_loaded) {
      return;
    }
    _loaded = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      for (final site in kVideoSites) {
        final base = prefs.getString(_basePref(site));
        if (base != null && base.startsWith('https://')) {
          _baseUrls[site] = base;
        }
        final index = prefs.getInt(_indexPref(site));
        final entries = videoSiteEntriesOf(site);
        if (index != null && index >= 0 && index < entries.length) {
          _entryIndexes[site] = index;
        }
      }
      final last = prefs.getString(_prefLastSite);
      if (last != null && kVideoSites.contains(last)) {
        lastSite = last;
      }
    } catch (_) {
      // 读取失败时使用默认值
    }
  }

  static Future<void> saveSite(String site) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_basePref(site), baseUrlFor(site));
      await prefs.setInt(_indexPref(site), _entryIndexes[site] ?? 0);
    } catch (_) {
      // 忽略持久化失败
    }
  }

  static Future<void> _saveLastSite() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefLastSite, lastSite);
    } catch (_) {
      // 忽略持久化失败
    }
  }

  /// 兼容旧调用
  static Future<void> save() => saveSite(kVideoSite51);

  /// 从 SharedPreferences 重新加载（导入用户数据后调用）
  static Future<void> reload() async {
    _loaded = false;
    _baseUrls[kVideoSite51] = kVideoSiteBaseCandidates.first;
    _baseUrls[kVideoSiteHj] = kVideoHjBaseCandidates.first;
    _entryIndexes[kVideoSite51] = 0;
    _entryIndexes[kVideoSiteHj] = 0;
    lastSite = kVideoSite51;
    await ensureLoaded();
  }
}

/// 视频站接口（HTML 解析 + 线路自动切换）
class VideoSiteApi {
  static final RegExp _idRe = RegExp(r'/archives/(\d+)/');
  static final RegExp _authorRe = RegExp(r'/author/(\d+)/');

  // [net-begin]
  static Dio _newDio() => Dio(BaseOptions(
        connectTimeout: const Duration(seconds: 6),
        receiveTimeout: const Duration(seconds: 9),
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

  /// 重新发现并测速选择当前最快线路（带超时预算）
  static Future<bool> _discoverLines(String site,
      {Duration budget = const Duration(seconds: 15)}) async {
    try {
      final discovered = site == kVideoSiteHj
          ? await HjLineDiscovery.discover(force: true).timeout(budget)
          : await VideoSiteLineDiscovery.discover(force: true).timeout(budget);
      if (discovered.isEmpty) {
        return false;
      }
      VideoSiteState.applyDiscoveredLines(site, discovered);
      return true;
    } catch (_) {
      return false;
    }
  }

  /// 并发请求多条线路，返回最先成功（200 且非空）的一条（线路, HTML）
  static Future<MapEntry<String, String>?> _raceLines(
      Dio dio, List<String> bases, String path) {
    final completer = Completer<MapEntry<String, String>?>();
    var pending = bases.length;
    if (pending == 0) {
      return Future.value(null);
    }
    for (final base in bases) {
      () async {
        try {
          final res = await dio
              .get<String>('$base$path',
                  options: Options(responseType: ResponseType.plain))
              .timeout(const Duration(seconds: 8));
          final body = res.data ?? '';
          if (res.statusCode == 200 && body.isNotEmpty) {
            if (!completer.isCompleted) {
              completer.complete(MapEntry(base, body));
            }
            return;
          }
        } catch (_) {
          // 忽略单条线路失败
        }
        pending--;
        if (pending == 0 && !completer.isCompleted) {
          completer.complete(null);
        }
      }();
    }
    return completer.future;
  }

  /// 依次尝试各条线路请求同一个路径，成功返回页面 HTML；全部失败返回 null。
  /// 先试当前线路（上次测速最快），失败后其余线路并发尝试（谁先成功用谁）；
  /// 全部线路失败时会重新发现/测速一次再重试。
  static Future<String?> _getHtml(String path,
      {String site = kVideoSite51}) async {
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
    for (var round = 0; round < 2; round++) {
      final current = VideoSiteState.baseUrlFor(site);
      final lines = <String>[
        current,
        ...VideoSiteState.linesOf(site).where((e) => e != current),
      ].take(6).toList();
      final won = await _raceLines(dio, lines, path);
      if (won != null) {
        if (won.key != VideoSiteState.baseUrlFor(site)) {
          VideoSiteState.rememberBase(site, won.key);
        }
        return won.value;
      }
      if (round == 0) {
        final ok = await _discoverLines(site);
        if (!ok) {
          break;
        }
      }
    }
    return null;
  }
  // [net-end]

  static String _listingPath(String slug, int page) {
    if (slug.isEmpty) {
      return page <= 1 ? '/' : '/page/$page/';
    }
    return page <= 1 ? '/category/$slug/' : '/category/$slug/$page/';
  }

  /// 海角网列表页路径：首页 `/page/N/`，排序页 `/order/hot/page/N/`，分类/标签 `/category/x/N/`
  static String hjListingPath(String base, int page) {
    if (page <= 1 || base.isEmpty) {
      return base.isEmpty ? '/' : base;
    }
    if (base == '/') {
      return '/page/$page/';
    }
    if (base.startsWith('/order/')) {
      return '${base}page/$page/';
    }
    if (base.startsWith('/author/')) {
      return '${base}page/$page/';
    }
    return '$base$page/';
  }

  static String _listingPathFor(String site, String slug, int page) {
    if (site == kVideoSiteHj) {
      return hjListingPath(slug, page);
    }
    return _listingPath(slug, page);
  }

  /// 拉取分类列表的某一页
  static Future<VideoListing?> fetchListing({
    required String slug,
    required int page,
    String site = kVideoSite51,
  }) async {
    final html = await _getHtml(_listingPathFor(site, slug, page), site: site);
    if (html == null) {
      return null;
    }
    return parseListing(html, page, site: site);
  }

  static VideoListing parseListing(String htmlText, int page,
      {String site = kVideoSite51}) {
    if (site == kVideoSiteHj) {
      return parseHjListing(htmlText, page);
    }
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

  /// 清理图片地址：去掉包裹的反引号/空白，补全协议相对地址
  static String _cleanImageUrl(dynamic raw) {
    if (raw == null) {
      return '';
    }
    var s = raw.toString().trim();
    s = s.replaceAll('`', '').trim();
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

  static String _cleanImg(dynamic img) {
    if (img == null) {
      return '';
    }
    final attrs = img.attributes as Map? ?? const {};
    for (final key in const [
      'z-image-loader-url',
      'data-xkrkllgl',
      'data-src',
      'data-original',
      'data-lazy-src',
      'src',
    ]) {
      final v = _cleanImageUrl(attrs[key]);
      if (v.isNotEmpty) {
        return v;
      }
    }
    return '';
  }

  /// 海角网总页数：优先取分页器最后一页（li#total），否则看是否有下一页（li#next）
  static int _hjTotalPages(dynamic doc, int page) {
    final totalA = doc.querySelector('li#total a');
    if (totalA != null) {
      final href = (totalA.attributes['href'] ?? '').toString().trim();
      final m = RegExp(r'(\d+)/?$').firstMatch(href);
      if (m != null) {
        final t = int.tryParse(m.group(1)!);
        if (t != null && t >= page) {
          return t;
        }
      }
      final txt = int.tryParse(_cleanText(totalA.text));
      if (txt != null && txt >= page) {
        return txt;
      }
    }
    if (doc.querySelector('li#next') != null) {
      return page + 1;
    }
    return page;
  }

  /// 海角网列表解析：div.xqbj-list-rows 里带 /archives/<id>/ 图片链接的才是有效内容行（广告行没有）
  static VideoListing parseHjListing(String htmlText, int page) {
    final doc = html_parser.parse(htmlText);
    final items = <VideoItem>[];
    final seen = <String>{};
    for (final row in doc.querySelectorAll('div.xqbj-list-rows')) {
      final box = row.querySelector('div.xqbj-list-rows-image');
      if (box == null) {
        continue;
      }
      final a = box.querySelector('a[href*="/archives/"]');
      if (a == null) {
        continue;
      }
      final href = (a.attributes['href'] ?? '').trim();
      final m = _idRe.firstMatch(href);
      if (m == null) {
        continue;
      }
      final path = '/archives/${m.group(1)}/';
      if (!seen.add(path)) {
        continue;
      }
      var title = _cleanText(a.attributes['title'] ?? '');
      if (title.isEmpty) {
        title = _cleanText(box.querySelector('h3')?.text ?? '');
      }
      if (title.isEmpty) {
        title = _cleanText(
            box.querySelector('div.xqbj-list-rows-image-title')?.text ?? '');
      }
      if (title.isEmpty) {
        title = _cleanText(a.text);
      }
      final img = box.querySelector('img');
      final cover = _cleanImg(img);

      String? authorName;
      String? authorPath;
      final authorLink = row.querySelector('a[href*="/author/"]');
      if (authorLink != null) {
        final ahref = (authorLink.attributes['href'] ?? '').trim();
        final am = _authorRe.firstMatch(ahref);
        if (am != null) {
          authorPath = '/author/${am.group(1)}/';
        }
        var name = _cleanText(
            authorLink.querySelector('span.blogger-name-text')?.text ?? '');
        if (name.isEmpty) {
          name = _cleanText(authorLink.querySelector('img')?.attributes['alt'] ?? '');
        }
        if (name.isNotEmpty) {
          authorName = name;
        }
      }

      final mobileDate =
          _cleanText(row.querySelector('div.is-mobile')?.text ?? '');
      final desktopDate =
          _cleanText(row.querySelector('div.is-desktop')?.text ?? '');
      final dateStr = mobileDate.isNotEmpty ? mobileDate : desktopDate;

      items.add(VideoItem(
        path: path,
        title: title,
        cover: cover,
        date: dateStr.isEmpty ? null : dateStr,
        site: kVideoSiteHj,
        authorName: authorName,
        authorPath: authorPath,
      ));
    }
    return VideoListing(
      items: items,
      page: page,
      totalPages: _hjTotalPages(doc, page),
    );
  }

  /// 标签列表页路径：`/tag/<urlencoded>/`（第 2 页起为 `/tag/<urlencoded>/<page>/`）
  static String tagPath(String tag, int page) {
    final base = '/tag/${Uri.encodeComponent(tag)}/';
    return page <= 1 ? base : '$base$page/';
  }

  /// 搜索结果页路径：
  /// - 51视频：`/search/<urlencoded>/`（第 2 页起为 `/search/<urlencoded>/<page>/`）
  /// - 海角网：`/search_contents/<urlencoded>/`（第 2 页起为 `/search_contents/<urlencoded>/<page>/`）
  static String searchPath(String keyword, int page,
      {String site = kVideoSite51}) {
    final prefix = site == kVideoSiteHj ? '/search_contents' : '/search';
    final base = '$prefix/${Uri.encodeComponent(keyword)}/';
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

  /// 按站点清洗搜索关键词：51视频走站点搜索脚本规则；海角网直接使用原文（去多余空白）
  static String normalizeSearchKeyword(String keyword,
      {String site = kVideoSite51}) {
    if (site == kVideoSiteHj) {
      return keyword.replaceAll(RegExp(r'\s+'), ' ').trim();
    }
    return sanitizeSearchKeyword(keyword);
  }

  /// 拉取标签对应的视频列表（与分类列表结构一致）
  static Future<VideoListing?> fetchTagListing({
    required String tag,
    required int page,
    String site = kVideoSite51,
  }) async {
    final html = await _getHtml(tagPath(tag, page), site: site);
    if (html == null) {
      return null;
    }
    return parseListing(html, page, site: site);
  }

  /// 拉取搜索结果列表（与分类列表结构一致）
  static Future<VideoListing?> fetchSearchListing({
    required String keyword,
    required int page,
    String site = kVideoSite51,
  }) async {
    final sanitized = normalizeSearchKeyword(keyword, site: site);
    if (sanitized.isEmpty) {
      return VideoListing(items: const [], page: 1, totalPages: 1);
    }
    final html = await _getHtml(searchPath(sanitized, page, site: site), site: site);
    if (html == null) {
      return null;
    }
    return parseListing(html, page, site: site);
  }

  /// 拉取视频详情（标题、完整正文、标签、全部分段的 m3u8 地址）
  static Future<VideoDetail?> fetchDetail(VideoItem item) async {
    final html = await _getHtml(item.path, site: item.site);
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

  /// 拉取 UP主主页某一页（按 sort: 'new' 最新发布 / 'hot' 最热内容）
  static Future<VideoAuthorListing?> fetchAuthorListing({
    required String authorId,
    required int page,
    String sort = 'new',
    String site = kVideoSiteHj,
  }) async {
    final prefix = '/author/$authorId/${sort == 'hot' ? 'hot' : 'new'}';
    final path = page <= 1 ? '$prefix/' : '$prefix/page/$page/';
    final html = await _getHtml(path, site: site);
    if (html == null) {
      return null;
    }
    try {
      return await Isolate.run(() => parseAuthorListing(html, page, authorId));
    } catch (_) {
      return parseAuthorListing(html, page, authorId);
    }
  }

  static VideoAuthorListing parseAuthorListing(
      String htmlText, int page, String authorId) {
    final doc = html_parser.parse(htmlText);
    final author = _parseHjAuthorInfo(doc, authorId);
    final listing = parseHjListing(htmlText, page);
    return VideoAuthorListing(
      author: author,
      items: listing.items,
      page: page,
      totalPages: listing.totalPages,
    );
  }

  static VideoAuthor _parseHjAuthorInfo(dynamic doc, String authorId) {
    final top = doc.querySelector('div.xqbj-main-top-panel-0113') ?? doc;
    var name = _cleanText(top.querySelector('h1 .blogger-name-text')?.text ?? '');
    if (name.isEmpty) {
      name = _cleanText(top.querySelector('.blogger-name-text')?.text ?? '');
    }
    if (name.isEmpty) {
      name = _cleanText(top.querySelector('h1')?.text ?? '');
    }
    final img = top.querySelector('div.rank-card-content-avatar img') ??
        top.querySelector('img');
    final avatar = _cleanImg(img);
    if (name.isEmpty) {
      name = _cleanText(img?.attributes['alt'] ?? '');
    }
    var fans = '';
    var likes = '';
    for (final item
        in top.querySelectorAll('div.rank-card-content-content-fans > div.item')) {
      final t = _cleanText(item.text);
      final numM = RegExp(r'[\d.,]+\s*[万wWkK]?').firstMatch(t);
      final numStr = numM?.group(0)?.trim() ??
          t.replaceAll('粉丝', '').replaceAll('获赞', '').replaceAll('点赞', '').trim();
      if (t.contains('粉丝')) {
        fans = numStr;
      } else if (t.contains('获赞') || t.contains('点赞')) {
        likes = numStr;
      }
    }
    var bio = '';
    final desc = top.querySelector('div.describe');
    if (desc != null) {
      bio = _cleanText(desc.text)
          .replaceFirst(RegExp(r'^签名[:：]\s*'), '')
          .trim();
    }
    return VideoAuthor(
      id: authorId,
      name: name,
      avatar: avatar,
      fans: fans,
      likes: likes,
      bio: bio,
    );
  }

  /// 拉取热门UP主榜单某一页（path: `/authors/` 或 `/authors_up/post-1/` 等）
  static Future<VideoAuthorListResult?> fetchAuthorList({
    String path = '/authors/',
    required int page,
    String site = kVideoSiteHj,
  }) async {
    final p = page <= 1
        ? path
        : (path == '/authors/' ? '/authors_up/post-1/$page/' : '$path$page/');
    final html = await _getHtml(p, site: site);
    if (html == null) {
      return null;
    }
    try {
      return await Isolate.run(() => parseAuthorList(html, page));
    } catch (_) {
      return parseAuthorList(html, page);
    }
  }

  static VideoAuthorListResult parseAuthorList(String htmlText, int page) {
    final doc = html_parser.parse(htmlText);
    final authors = <VideoAuthor>[];
    final seen = <String>{};
    for (final card in doc.querySelectorAll('div.rank-card')) {
      final link = card.querySelector('a.rank-card-link[href*="/author/"]') ??
          (card.querySelector('.blogger-name-text') != null
              ? card.querySelector('a[href*="/author/"]')
              : null);
      if (link == null) {
        continue;
      }
      final am = _authorRe.firstMatch((link.attributes['href'] ?? '').trim());
      if (am == null) {
        continue;
      }
      final id = am.group(1)!;
      if (!seen.add(id)) {
        continue;
      }
      var name = _cleanText(card.querySelector('.blogger-name-text')?.text ?? '');
      if (name.isEmpty) {
        name = _cleanText(card.querySelector('h2')?.text ?? '');
      }
      final img = card.querySelector('div.rank-card-content-avatar img') ??
          card.querySelector('img');
      final avatar = _cleanImg(img);
      if (name.isEmpty) {
        name = _cleanText(img?.attributes['alt'] ?? '');
      }
      var fans = '';
      var likes = '';
      for (final item in card.querySelectorAll(
          'div.rank-card-content-content-fans > div.item')) {
        final t = _cleanText(item.text);
        final numM = RegExp(r'[\d.,]+\s*[万wWkK]?').firstMatch(t);
        final numStr = numM?.group(0)?.trim() ??
            t.replaceAll('粉丝', '').replaceAll('获赞', '').replaceAll('点赞', '').trim();
        if (t.contains('粉丝')) {
          fans = numStr;
        } else if (t.contains('获赞') || t.contains('点赞')) {
          likes = numStr;
        }
      }
      var bio = '';
      final desc = card.querySelector('div.describe');
      if (desc != null) {
        bio = _cleanText(desc.text)
            .replaceFirst(RegExp(r'^签名[:：]\s*'), '')
            .trim();
      }
      authors.add(VideoAuthor(
        id: id,
        name: name,
        avatar: avatar,
        fans: fans,
        likes: likes,
        bio: bio,
      ));
    }
    return VideoAuthorListResult(
      authors: authors,
      page: page,
      totalPages: _hjTotalPages(doc, page),
    );
  }

  /// 规范化正文图片地址：优先取真实地址属性（data-xkrkllgl / z-image-loader-url），
  /// 跳过站点素材（/usr/...）与空值；返回绝对 URL，无效时返回空字符串。
  static String _resolveBodyImage(dynamic img) {
    if (img == null) {
      return '';
    }
    String pick(String? v) {
      final s = _cleanImageUrl(v);
      return s;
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
      'addr-card',
      'recommend-container',
      'recomment-group',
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

  /// 过滤正文里的推广小标题（如 "🔥 热门吃瓜"、海角正文里的关键词/相关视频引导语）
  static bool _isPromoText(String t) {
    final s = t.replaceAll(RegExp(r'[\s\uFE0F]'), '');
    if (s == '🔥热门吃瓜' || s == '热门吃瓜' || s == '🔥热门') {
      return true;
    }
    if (s.startsWith('关键词：') ||
        s.startsWith('关键词:') ||
        s.startsWith('点击下方')) {
      return true;
    }
    return false;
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
    void Function(VideoPart part, dynamic dp) onPart, {
    bool skipArchiveLinks = false,
  }) {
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
          if (subName == 'a') {
            final href = (sub.attributes['href'] ?? '').toString();
            if (skipArchiveLinks && _idRe.hasMatch(href)) {
              // 海角正文里指向其它视频的推荐链接，不算正文
              continue;
            }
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
      _collectBlocks(child, blocks, parts, onPart,
          skipArchiveLinks: skipArchiveLinks);
    }
  }

  static VideoDetail parseDetail(String htmlText, VideoItem item) {
    if (item.site == kVideoSiteHj) {
      return parseHjDetail(htmlText, item);
    }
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

  /// 海角网详情页解析
  static VideoDetail parseHjDetail(String htmlText, VideoItem item) {
    final doc = html_parser.parse(htmlText);
    var title = _cleanText(doc.querySelector('h1.novel-title')?.text ?? '');
    if (title.isEmpty) {
      title = _cleanText(doc.querySelector('h1')?.text ?? '');
    }
    if (title.isEmpty) {
      title = item.title;
    }

    String? date;
    final descBox = doc.querySelector('div.detail-info-desc');
    if (descBox != null) {
      final desktop = _cleanText(descBox.querySelector('span.is-desktop')?.text ?? '');
      final dm = RegExp(r'\d{4}-\d{2}-\d{2}(?:\s+\d{1,2}:\d{2}(?::\d{2})?)?')
          .firstMatch(desktop);
      if (dm != null) {
        date = dm.group(0)!.replaceAll(RegExp(r'\s+'), ' ');
      } else {
        final mobile = _cleanText(descBox.querySelector('span.is-mobile')?.text ?? '');
        final mm = RegExp(r'(\d{4}-)?\d{2}-\d{2}').firstMatch(mobile);
        if (mm != null) {
          date = mm.group(0);
        }
      }
    }

    String? category;
    final catA = descBox?.querySelector('a[href*="/category/"]');
    if (catA != null) {
      final c = _cleanText(catA.text);
      if (c.isNotEmpty) {
        category = c;
      }
    }

    // UP主信息
    VideoAuthor? author;
    final authorA = doc.querySelector('div.novel-info a[href*="/author/"]');
    if (authorA != null) {
      final href = (authorA.attributes['href'] ?? '').toString().trim();
      final am = _authorRe.firstMatch(href);
      if (am != null) {
        var name = _cleanText(
            doc.querySelector('div.novel-info .blogger-name-text')?.text ?? '');
        if (name.isEmpty) {
          name = _cleanText(authorA.querySelector('img')?.attributes['alt'] ?? '');
        }
        if (name.isEmpty) {
          name = _cleanText(authorA.querySelector('.blogger-name')?.text ?? '');
        }
        if (name.isEmpty) {
          name = _cleanText(authorA.text);
        }
        final img = doc.querySelector('div.novel-info img');
        final avatar = _cleanImg(img);
        author = VideoAuthor(
          id: am.group(1)!,
          name: name,
          avatar: avatar,
        );
      }
    }

    var description = _cleanText(
        doc.querySelector('meta[name="description"]')?.attributes['content'] ?? '');

    // ---- 正文（div.text-wrap > div.text.text-content，跳过地址卡/推荐区） ----
    final blocks = <VideoBlock>[];
    final parts = <VideoPart>[];
    String? categoryFromVideo;
    var tagsFromVideo = <String>[];
    void onPart(VideoPart part, dynamic dp) {
      if (categoryFromVideo == null) {
        final tn = (dp.attributes['data-video_type_name'] ?? '').toString().trim();
        if (tn.isNotEmpty) {
          categoryFromVideo = tn;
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

    final body = doc.querySelector('div.text-wrap div.text.text-content') ??
        doc.querySelector('div.text.text-content');
    if (body != null) {
      _collectBlocks(body, blocks, parts, onPart, skipArchiveLinks: true);
    }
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
    if (blocks.isEmpty && description.isNotEmpty) {
      blocks.add(VideoBlock.paragraph(description));
    }
    if (category == null) {
      category = categoryFromVideo;
    }

    // 封面：列表封面优先；详情兜底取正文第一张图（og:image 是站点默认图，不可用）
    var firstImage = '';
    for (final b in blocks) {
      if (b.type == VideoBlockType.image && b.url.isNotEmpty) {
        firstImage = b.url;
        break;
      }
    }

    // ---- 标签（div.tags-group2 a，带 /tag/ 链接） ----
    final tags = <VideoTag>[];
    final seen = <String>{};
    for (final a in doc.querySelectorAll('div.tags-group2 a')) {
      final name = _cleanText(a.text);
      if (name.isEmpty) {
        continue;
      }
      var href = (a.attributes['href'] ?? '').toString().trim();
      if (href.startsWith('http')) {
        href = Uri.tryParse(href)?.path ?? '';
      }
      if (href.isEmpty || !href.startsWith('/tag/')) {
        href = tagPath(name, 1);
      }
      if (seen.add(name)) {
        tags.add(VideoTag(name: name, path: href));
      }
    }
    if (tags.isEmpty) {
      for (final name in tagsFromVideo) {
        if (seen.add(name)) {
          tags.add(VideoTag(name: name, path: tagPath(name, 1)));
        }
      }
    }

    if (firstImage.isEmpty && item.cover.isNotEmpty) {
      firstImage = item.cover;
    }

    return VideoDetail(
      item: item,
      title: title,
      date: (date == null || date.isEmpty) ? null : date,
      description: description,
      cover: firstImage,
      category: category,
      author: author,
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
