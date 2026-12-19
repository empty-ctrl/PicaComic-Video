/// 51视频网（含"回家的路"地址发布页）内置页面。
///
/// 顶部保留网站的全部分类（首页 + 19 个分类 + 回家的路），
/// 下方使用内置 WebView 加载对应页面，视频在页面内直接播放。
///
/// 网站域名会不定期轮换，因此页面启动时会通过"回家的路"地址发布页
/// 自动发现当前可用线路（地址发布页 -> 最新地址 -> 线路选择页 -> 逐条验证），
/// 加载失败时还会自动切换到下一条候选线路。
import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:pica_comic/components/components.dart';
import 'package:pica_comic/utils/app_url_launcher.dart';
import 'package:pica_comic/utils/translations.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// "回家的路"地址发布页（按优先级排列，第一条失败会自动尝试下一条）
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
  const VideoSiteEntry(this.name, {this.slug, this.fixedUrls});

  /// 分类名称（与网站导航一致）
  final String name;

  /// 分类路径标识；空字符串表示网站首页
  final String? slug;

  /// 固定地址（如"回家的路"地址发布页），设置后忽略 [slug]
  final List<String>? fixedUrls;

  bool get isFixed => fixedUrls != null && fixedUrls!.isNotEmpty;

  String urlOf(String baseUrl) {
    if (isFixed) {
      return fixedUrls!.first;
    }
    if (slug == null || slug!.isEmpty) {
      return '$baseUrl/';
    }
    return '$baseUrl/category/$slug/';
  }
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
  VideoSiteEntry('回家的路', fixedUrls: kVideoSiteHomewayUrls),
];

/// 从"回家的路"地址发布页自动发现当前可用线路。
class VideoSiteLineDiscovery {
  static const String _mobileUA =
      'Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) '
      'AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 '
      'Mobile/15E148 Safari/604.1';

  static const Duration _cacheTtl = Duration(minutes: 20);

  static List<String> _cached = const [];
  static DateTime? _cachedAt;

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
      headers: const {'User-Agent': _mobileUA},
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
    for (final html in homeHtmls) {
      if (html == null) {
        continue;
      }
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

/// 页面状态（跨 Tab 切换、跨启动记忆上次的分类与可用线路）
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

  /// 记住一个可用的站点域名（例如从"回家的路"点进新地址后学习到）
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

class VideoSitePage extends StatefulWidget {
  const VideoSitePage({super.key});

  @override
  State<VideoSitePage> createState() => _VideoSitePageState();
}

class _VideoSitePageState extends State<VideoSitePage>
    with AutomaticKeepAliveClientMixin {
  static final InAppWebViewSettings _webViewSettings = InAppWebViewSettings(
    useShouldOverrideUrlLoading: true,
    javaScriptEnabled: true,
    domStorageEnabled: true,
    databaseEnabled: true,
    // 需要用户点击后才播放，避免广告自动播放
    mediaPlaybackRequiresUserGesture: true,
    // iPhone 上使用系统原生全屏播放器播放视频
    allowsInlineMediaPlayback: false,
    allowsBackForwardNavigationGestures: true,
    // 新窗口链接由 onCreateWindow 处理：站内链接在当前页面打开，站外弹窗拦截
    supportMultipleWindows: false,
    javaScriptCanOpenWindowsAutomatically: false,
    isInspectable: false,
  );

  /// 单次页面加载的超时时间，超时视为线路不可用
  static const Duration _loadTimeout = Duration(seconds: 18);

  InAppWebViewController? _controller;
  final List<GlobalKey> _chipKeys =
      List.generate(kVideoSiteEntries.length, (_) => GlobalKey());

  int _selected = 0;
  double _progress = 0;
  String _title = '';
  bool _loading = true;
  bool _failed = false;
  String _errorMessage = '';
  bool _canGoBack = false;
  bool _canGoForward = false;
  String? _currentUrl;
  String? _requestedUrl;
  bool _initialized = false;
  bool _autoSwitching = false;
  final Set<String> _tried = {};
  Timer? _watchdog;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _bootstrap();
  }

  @override
  void dispose() {
    _watchdog?.cancel();
    super.dispose();
  }

  Future<void> _bootstrap() async {
    await VideoSiteState.ensureLoaded();
    // 每次打开页面都重新从"回家的路"发现当前可用线路
    await _refreshLines();
    if (!mounted) {
      return;
    }
    setState(() {
      _selected = VideoSiteState.entryIndex;
      _initialized = true;
    });
  }

  /// 重新发现最新可用线路；超过 [budget] 未完成则先使用现有候选线路加载，
  /// 后台继续完成发现并更新缓存。
  Future<void> _refreshLines(
      {Duration budget = const Duration(seconds: 8)}) async {
    try {
      final discovered = await VideoSiteLineDiscovery.discover(force: true)
          .timeout(budget);
      VideoSiteState.applyDiscoveredLines(discovered);
    } catch (_) {
      // 发现失败或超时：使用现有候选线路
    }
  }

  Future<void> _retryWithDiscovery() async {
    setState(() {
      _failed = false;
      _errorMessage = '';
      _progress = 0;
      _loading = true;
    });
    await _refreshLines(budget: const Duration(seconds: 10));
    if (!mounted) {
      return;
    }
    _tried.clear();
    await _openEntry(_selected);
  }

  String get _entryUrl =>
      kVideoSiteEntries[_selected].urlOf(VideoSiteState.baseUrl);

  void _startWatchdog() {
    _watchdog?.cancel();
    _watchdog = Timer(_loadTimeout, () {
      if (!mounted) {
        return;
      }
      if (_loading && !_failed) {
        _handleLoadError('连接超时'.tl);
      }
    });
  }

  void _stopWatchdog() {
    _watchdog?.cancel();
    _watchdog = null;
  }

  String? _nextUntriedLine() {
    for (final line in VideoSiteState.lines) {
      if (!_tried.contains(line)) {
        return line;
      }
    }
    return null;
  }

  Future<void> _openEntry(int index) async {
    final entry = kVideoSiteEntries[index];
    final url = entry.urlOf(VideoSiteState.baseUrl);
    VideoSiteState.entryIndex = index;
    unawaited(VideoSiteState.save());
    _tried.clear();
    setState(() {
      _selected = index;
      _requestedUrl = url;
      _failed = false;
      _errorMessage = '';
      _progress = 0;
      _loading = true;
      _autoSwitching = false;
    });
    _scrollChipIntoView(index);
    _startWatchdog();
    final controller = _controller;
    if (controller != null) {
      await controller.loadUrl(urlRequest: URLRequest(url: WebUri(url)));
    }
  }

  void _scrollChipIntoView(int index) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final chipContext = _chipKeys[index].currentContext;
      if (chipContext != null) {
        Scrollable.ensureVisible(
          chipContext,
          alignment: 0.5,
          duration: const Duration(milliseconds: 250),
          curve: Curves.easeOut,
        );
      }
    });
  }

  Future<void> _reload() async {
    if (_failed) {
      _tried.clear();
      await _openEntry(_selected);
    } else {
      await _controller?.reload();
    }
  }

  Future<void> _switchLine() async {
    final lines = VideoSiteState.lines;
    final index = lines.indexOf(VideoSiteState.baseUrl);
    final next = lines[(index + 1) % lines.length];
    VideoSiteState.baseUrl = next;
    unawaited(VideoSiteState.save());
    _tried.clear();
    if (kVideoSiteEntries[_selected].isFixed) {
      // 固定地址页不依赖线路，切换线路后回到首页
      await _openEntry(0);
    } else {
      await _openEntry(_selected);
    }
  }

  Future<void> _openHomeway() async {
    final index = kVideoSiteEntries.indexWhere((e) => e.isFixed);
    if (index >= 0) {
      await _openEntry(index);
    }
  }

  Future<void> _openInBrowser() async {
    final current = await _controller?.getUrl();
    final url = current?.toString() ?? _currentUrl ?? _entryUrl;
    await AppUrlLauncher.launchExternalUrl(url);
  }

  /// 主页面加载失败（断网、域名失效、超时、5xx）：
  /// 自动切换到下一条未尝试过的线路（或下一个"回家的路"地址），
  /// 全部失败后才显示错误面板。
  void _handleLoadError(String message) {
    _stopWatchdog();
    if (!mounted) {
      return;
    }
    final entry = kVideoSiteEntries[_selected];
    String? nextUrl;
    if (entry.isFixed) {
      _tried.add('fixed:${_requestedUrl ?? entry.urlOf(VideoSiteState.baseUrl)}');
      for (final u in entry.fixedUrls!) {
        if (!_tried.contains('fixed:$u')) {
          nextUrl = u;
          break;
        }
      }
    } else {
      _tried.add(VideoSiteState.baseUrl);
      final next = _nextUntriedLine();
      if (next != null) {
        VideoSiteState.baseUrl = next;
        unawaited(VideoSiteState.save());
        nextUrl = entry.urlOf(next);
      }
    }
    if (nextUrl != null) {
      setState(() {
        _requestedUrl = nextUrl;
        _failed = false;
        _errorMessage = '';
        _progress = 0;
        _loading = true;
        _autoSwitching = true;
      });
      _startWatchdog();
      final controller = _controller;
      if (controller != null) {
        unawaited(controller.loadUrl(
            urlRequest: URLRequest(url: WebUri(nextUrl))));
        return;
      }
    }
    setState(() {
      _failed = true;
      _loading = false;
      _progress = 0;
      _errorMessage = message;
      _autoSwitching = false;
    });
  }

  /// 站内域名判断：用于处理 target=_blank / window.open
  bool _isSiteHost(String host) {
    host = host.toLowerCase();
    if (host.isEmpty) {
      return true;
    }
    const suffixes = [
      'uezzdirq.cc',
      'igxkzazc.cc',
      'zmwpncwd.cc',
      'tvwmkuvby.cc',
      'gmtygoib.cc',
    ];
    for (final suffix in suffixes) {
      if (host == suffix || host.endsWith('.$suffix')) {
        return true;
      }
    }
    final currentHost =
        Uri.tryParse(_currentUrl ?? '')?.host.toLowerCase() ?? '';
    if (currentHost.isNotEmpty && host == currentHost) {
      return true;
    }
    final baseHost =
        Uri.tryParse(VideoSiteState.baseUrl)?.host.toLowerCase() ?? '';
    if (baseHost.isNotEmpty && host == baseHost) {
      return true;
    }
    for (final line in VideoSiteState.lines) {
      if (Uri.tryParse(line)?.host.toLowerCase() == host) {
        return true;
      }
    }
    return false;
  }

  /// 当用户通过"回家的路"等入口进入网站内容页时，自动学习当前可用域名，
  /// 之后分类标签直接使用该域名。
  void _learnBaseFromPage(String? url, String? title) {
    if (url == null || url.isEmpty) {
      return;
    }
    final uri = Uri.tryParse(url);
    if (uri == null || uri.host.isEmpty) {
      return;
    }
    if (uri.scheme != 'https' && uri.scheme != 'http') {
      return;
    }
    final path = uri.path;
    final isHomePage = path.isEmpty || path == '/';
    final looksLikeSite = path.startsWith('/category/') ||
        path.startsWith('/archives/') ||
        (isHomePage && (title ?? '').contains('51视频网-'));
    if (!looksLikeSite) {
      return;
    }
    VideoSiteState.rememberBase('${uri.scheme}://${uri.host}');
  }

  Future<void> _syncHistoryState(InAppWebViewController controller) async {
    final canBack = await controller.canGoBack();
    final canForward = await controller.canGoForward();
    if (!mounted) {
      return;
    }
    setState(() {
      _canGoBack = canBack;
      _canGoForward = canForward;
    });
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final scheme = Theme.of(context).colorScheme;
    if (!_initialized) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const CircularProgressIndicator(),
            const SizedBox(height: 12),
            Text(
              '正在获取最新线路…'.tl,
              style: Theme.of(context)
                  .textTheme
                  .bodySmall
                  ?.copyWith(color: scheme.onSurfaceVariant),
            ),
          ],
        ),
      );
    }
    return Column(
      children: [
        _buildToolbar(context),
        _buildCategoryBar(context),
        Expanded(
          child: ColoredBox(
            color: scheme.surface,
            child: _buildWebviewArea(context),
          ),
        ),
      ],
    );
  }

  Widget _buildToolbar(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final title = _title.isNotEmpty
        ? _title
        : kVideoSiteEntries[_selected].name.tl;
    return Container(
      height: 44,
      padding: const EdgeInsets.symmetric(horizontal: 4),
      decoration: BoxDecoration(
        color: scheme.surface,
        border: Border(
          bottom: BorderSide(
            color: scheme.outlineVariant.withValues(alpha: 0.4),
            width: 0.5,
          ),
        ),
      ),
      child: Row(
        children: [
          _toolbarButton(
            icon: Icons.arrow_back_ios_new_rounded,
            tooltip: '后退'.tl,
            enabled: _canGoBack,
            onTap: () => _controller?.goBack(),
          ),
          _toolbarButton(
            icon: Icons.arrow_forward_ios_rounded,
            tooltip: '前进'.tl,
            enabled: _canGoForward,
            onTap: () => _controller?.goForward(),
          ),
          _toolbarButton(
            icon: Icons.refresh_rounded,
            tooltip: '刷新'.tl,
            enabled: true,
            onTap: _reload,
          ),
          const SizedBox(width: 4),
          Expanded(
            child: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
          ),
          _toolbarButton(
            icon: Icons.open_in_browser_rounded,
            tooltip: '在浏览器中打开'.tl,
            enabled: true,
            onTap: _openInBrowser,
          ),
        ],
      ),
    );
  }

  Widget _toolbarButton({
    required IconData icon,
    required String tooltip,
    required bool enabled,
    required VoidCallback onTap,
  }) {
    return SizedBox(
      width: 40,
      height: 40,
      child: IconButton(
        icon: Icon(icon, size: 18),
        tooltip: tooltip,
        onPressed: enabled ? onTap : null,
        padding: EdgeInsets.zero,
        style: IconButton.styleFrom(
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          minimumSize: const Size(40, 40),
          maximumSize: const Size(40, 40),
          padding: EdgeInsets.zero,
        ),
      ),
    );
  }

  Widget _buildCategoryBar(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      height: 48,
      decoration: BoxDecoration(
        color: scheme.surface,
        border: Border(
          bottom: BorderSide(
            color: scheme.outlineVariant.withValues(alpha: 0.4),
            width: 0.5,
          ),
        ),
      ),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: Row(
          children: [
            for (var i = 0; i < kVideoSiteEntries.length; i++)
              Padding(
                key: _chipKeys[i],
                padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 6),
                child: ChoiceChip(
                  label: Text(kVideoSiteEntries[i].name.tl),
                  selected: i == _selected,
                  onSelected: (_) => _openEntry(i),
                  showCheckmark: false,
                  visualDensity: VisualDensity.compact,
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  labelPadding: const EdgeInsets.symmetric(horizontal: 4),
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  labelStyle: TextStyle(
                    fontSize: 13,
                    fontWeight:
                        i == _selected ? FontWeight.w600 : FontWeight.normal,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildWebviewArea(BuildContext context) {
    final bottomInset = bottomOverlayInsetOf(context);
    final initialUrl = kVideoSiteEntries[_selected].urlOf(VideoSiteState.baseUrl);
    Widget content = Stack(
      children: [
        Positioned.fill(
          child: InAppWebView(
            key: const ValueKey('video-site-webview'),
            initialUrlRequest: URLRequest(url: WebUri(initialUrl)),
            initialSettings: _webViewSettings,
            onWebViewCreated: (controller) {
              _controller = controller;
            },
            onLoadStart: (controller, url) {
              if (!mounted) {
                return;
              }
              _startWatchdog();
              setState(() {
                _loading = true;
                _failed = false;
                _progress = 0;
                _currentUrl = url?.toString() ?? _currentUrl;
              });
            },
            onLoadStop: (controller, url) async {
              _stopWatchdog();
              final title = await controller.getTitle() ?? '';
              if (!mounted) {
                return;
              }
              _tried.clear();
              setState(() {
                _loading = false;
                _progress = 1;
                _failed = false;
                _autoSwitching = false;
                _title = title;
                _currentUrl = url?.toString() ?? _currentUrl;
              });
              _learnBaseFromPage(url?.toString(), title);
              await _syncHistoryState(controller);
            },
            onProgressChanged: (controller, progress) {
              if (!mounted) {
                return;
              }
              setState(() {
                _progress = progress / 100.0;
                if (progress >= 100) {
                  _loading = false;
                }
              });
            },
            onTitleChanged: (controller, title) {
              if (!mounted) {
                return;
              }
              final newTitle = title ?? '';
              setState(() {
                _title = newTitle;
              });
              _learnBaseFromPage(_currentUrl, newTitle);
            },
            onUpdateVisitedHistory: (controller, url, isReload) {
              if (!mounted) {
                return;
              }
              setState(() {
                _currentUrl = url?.toString() ?? _currentUrl;
              });
              _learnBaseFromPage(url?.toString(), _title);
              unawaited(_syncHistoryState(controller));
            },
            shouldOverrideUrlLoading: (controller, action) async {
              final uri = action.request.url;
              if (uri == null) {
                return NavigationActionPolicy.ALLOW;
              }
              final scheme = uri.scheme.toLowerCase();
              if (scheme == 'http' || scheme == 'https') {
                return NavigationActionPolicy.ALLOW;
              }
              // 非网页链接（tg://、mailto: 等）交给系统处理
              unawaited(AppUrlLauncher.launchExternalUrl(uri.toString())
                  .catchError((_) => false));
              return NavigationActionPolicy.CANCEL;
            },
            onCreateWindow: (controller, createWindowAction) async {
              final uri = createWindowAction.request.url;
              if (uri == null) {
                return true;
              }
              final scheme = uri.scheme.toLowerCase();
              if (scheme != 'http' && scheme != 'https') {
                unawaited(AppUrlLauncher.launchExternalUrl(uri.toString())
                    .catchError((_) => false));
                return true;
              }
              if (_isSiteHost(uri.host)) {
                // 站内新窗口链接在当前 WebView 打开
                unawaited(controller
                    .loadUrl(urlRequest: URLRequest(url: uri))
                    .catchError((_) {}));
              }
              // 其余弹窗（站外广告等）直接拦截
              return true;
            },
            onReceivedError: (controller, request, error) {
              final description = error.description;
              if (description.toLowerCase().contains('cancel')) {
                return;
              }
              // iOS 上该回调只针对页面级导航；Android 上过滤子资源错误
              if (request.isForMainFrame != false) {
                _handleLoadError(description);
              }
            },
            onReceivedHttpError: (controller, request, errorResponse) {
              final status = errorResponse.statusCode ?? 0;
              // 5xx 通常说明线路异常，自动切换；4xx 交给网站页面自己展示
              if (request.isForMainFrame == true && status >= 500) {
                _handleLoadError('HTTP $status');
              }
            },
          ),
        ),
        if (_loading && _progress < 1.0)
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: LinearProgressIndicator(
              value: _progress > 0 ? _progress : null,
              minHeight: 2,
            ),
          ),
        if (_autoSwitching && !_failed)
          Positioned(
            top: 10,
            left: 0,
            right: 0,
            child: Center(
              child: Material(
                color: Theme.of(context).colorScheme.secondaryContainer,
                borderRadius: BorderRadius.circular(20),
                elevation: 2,
                child: Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                  child: Text(
                    '当前线路不可用，正在自动切换线路…'.tl,
                    style: TextStyle(
                      fontSize: 12,
                      color: Theme.of(context).colorScheme.onSecondaryContainer,
                    ),
                  ),
                ),
              ),
            ),
          ),
        if (_failed)
          Positioned.fill(
            child: _buildErrorView(context),
          ),
      ],
    );
    if (bottomInset > 0) {
      content = Padding(
        padding: EdgeInsets.only(bottom: bottomInset),
        child: content,
      );
    }
    return content;
  }

  Widget _buildErrorView(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final host = Uri.tryParse(VideoSiteState.baseUrl)?.host ??
        VideoSiteState.baseUrl;
    return ColoredBox(
      color: scheme.surface,
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.wifi_off_rounded, size: 48, color: scheme.outline),
              const SizedBox(height: 12),
              Text('页面加载失败'.tl, style: theme.textTheme.titleMedium),
              const SizedBox(height: 6),
              Text(
                _errorMessage.isEmpty
                    ? '已尝试所有线路仍无法打开，请检查网络后重试，或打开"回家的路"获取最新地址。'.tl
                    : '已尝试所有线路仍无法打开（$_errorMessage），请检查网络后重试，或打开"回家的路"获取最新地址。',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall
                    ?.copyWith(color: scheme.onSurfaceVariant),
              ),
              const SizedBox(height: 16),
              Wrap(
                spacing: 10,
                runSpacing: 10,
                alignment: WrapAlignment.center,
                children: [
                  FilledButton.icon(
                    onPressed: _retryWithDiscovery,
                    icon: const Icon(Icons.refresh_rounded, size: 18),
                    label: Text('重试'.tl),
                  ),
                  OutlinedButton.icon(
                    onPressed: _switchLine,
                    icon: const Icon(Icons.swap_horiz_rounded, size: 18),
                    label: Text('切换线路'.tl),
                  ),
                  OutlinedButton.icon(
                    onPressed: _openHomeway,
                    icon: const Icon(Icons.home_outlined, size: 18),
                    label: Text('回家的路'.tl),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Text(
                '当前线路：$host',
                style: theme.textTheme.labelSmall
                    ?.copyWith(color: scheme.outline),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
