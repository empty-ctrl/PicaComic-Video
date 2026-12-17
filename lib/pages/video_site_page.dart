/// 51视频网（含"回家的路"地址发布页）内置页面。
///
/// 顶部保留网站的全部分类（首页 + 19 个分类 + 回家的路），
/// 下方使用内置 WebView 加载对应页面，视频在页面内直接播放。
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:pica_comic/components/components.dart';
import 'package:pica_comic/utils/app_url_launcher.dart';
import 'package:pica_comic/utils/translations.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// "回家的路"地址发布页（用户指定的入口地址）
const String kVideoSiteHomewayUrl =
    'https://d3aoa10o0410wd.zmwpncwd.cc/homeway.html';

/// 默认线路（网站域名经常更换，可在页面内切换或通过"回家的路"获取最新地址）
const List<String> kVideoSiteBaseCandidates = [
  'https://qwe1.uezzdirq.cc',
  'https://catch.uezzdirq.cc',
  'https://board.uezzdirq.cc',
  'https://adult.uezzdirq.cc',
  'https://line2f6765b9.igxkzazc.cc',
  'https://line9abd09b2.igxkzazc.cc',
  'https://line903761c5.igxkzazc.cc',
  'https://d1mpo7hcskrpu0.cloudfront.net',
];

/// 网站的一个分类入口
class VideoSiteEntry {
  const VideoSiteEntry(this.name, {this.slug, this.fixedUrl});

  /// 分类名称（与网站导航一致）
  final String name;

  /// 分类路径标识；空字符串表示网站首页
  final String? slug;

  /// 固定地址（如"回家的路"地址发布页），设置后忽略 [slug]
  final String? fixedUrl;

  bool get isFixed => fixedUrl != null;

  String urlOf(String baseUrl) {
    if (fixedUrl != null) {
      return fixedUrl!;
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
  VideoSiteEntry('回家的路', fixedUrl: kVideoSiteHomewayUrl),
];

/// 页面状态（跨 Tab 切换、跨启动记忆上次的分类与可用线路）
class VideoSiteState {
  static const String _prefBase = 'video_site_base_url';
  static const String _prefIndex = 'video_site_entry_index';

  static String baseUrl = kVideoSiteBaseCandidates.first;

  static int entryIndex = 0;

  static bool _loaded = false;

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
  bool _initialized = false;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _bootstrap();
  }

  Future<void> _bootstrap() async {
    await VideoSiteState.ensureLoaded();
    if (!mounted) {
      return;
    }
    setState(() {
      _selected = VideoSiteState.entryIndex;
      _initialized = true;
    });
  }

  String get _entryUrl =>
      kVideoSiteEntries[_selected].urlOf(VideoSiteState.baseUrl);

  Future<void> _openEntry(int index, {bool remember = true}) async {
    final url = kVideoSiteEntries[index].urlOf(VideoSiteState.baseUrl);
    if (remember) {
      VideoSiteState.entryIndex = index;
      unawaited(VideoSiteState.save());
    }
    setState(() {
      _selected = index;
      _failed = false;
      _errorMessage = '';
      _progress = 0;
      _loading = true;
    });
    _scrollChipIntoView(index);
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
      await _openEntry(_selected, remember: false);
    } else {
      await _controller?.reload();
    }
  }

  Future<void> _switchLine() async {
    final index = kVideoSiteBaseCandidates.indexOf(VideoSiteState.baseUrl);
    final next = kVideoSiteBaseCandidates[
        (index + 1) % kVideoSiteBaseCandidates.length];
    VideoSiteState.baseUrl = next;
    unawaited(VideoSiteState.save());
    if (kVideoSiteEntries[_selected].isFixed) {
      // 固定地址页不依赖线路，切换线路后回到首页
      await _openEntry(0);
    } else {
      await _openEntry(_selected, remember: false);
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

  void _handleLoadError(String message) {
    if (!mounted) {
      return;
    }
    setState(() {
      _failed = true;
      _loading = false;
      _progress = 0;
      _errorMessage = message;
    });
  }

  /// 站内域名判断：用于处理 target=_blank / window.open
  bool _isSiteHost(String host) {
    host = host.toLowerCase();
    if (host.isEmpty) {
      return true;
    }
    const suffixes = ['uezzdirq.cc', 'igxkzazc.cc', 'zmwpncwd.cc'];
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
    return baseHost.isNotEmpty && host == baseHost;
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
    final newBase = '${uri.scheme}://${uri.host}';
    if (newBase != VideoSiteState.baseUrl) {
      VideoSiteState.baseUrl = newBase;
      unawaited(VideoSiteState.save());
    }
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
      return const Center(child: CircularProgressIndicator());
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
              setState(() {
                _loading = true;
                _failed = false;
                _progress = 0;
                _currentUrl = url?.toString() ?? _currentUrl;
              });
            },
            onLoadStop: (controller, url) async {
              final title = await controller.getTitle() ?? '';
              if (!mounted) {
                return;
              }
              setState(() {
                _loading = false;
                _progress = 1;
                _failed = false;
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
              if (request.isForMainFrame == true) {
                _handleLoadError(description);
              }
            },
            onReceivedHttpError: (controller, request, errorResponse) {
              final status = errorResponse.statusCode ?? 0;
              if (request.isForMainFrame == true && status >= 400) {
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
                    ? '当前线路可能已失效，请尝试切换线路，或打开"回家的路"获取最新地址。'.tl
                    : '${'当前线路可能已失效'.tl}：$_errorMessage',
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
                    onPressed: () => _openEntry(_selected, remember: false),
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
