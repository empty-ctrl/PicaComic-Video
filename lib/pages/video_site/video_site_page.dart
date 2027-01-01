import 'dart:async';

import 'package:flutter/material.dart';
import 'package:pica_comic/components/components.dart';
import 'package:pica_comic/foundation/app.dart';
import 'package:pica_comic/pages/video_site/video_author_page.dart';
import 'package:pica_comic/pages/video_site/video_detail_page.dart';
import 'package:pica_comic/pages/video_site/video_favorites.dart';
import 'package:pica_comic/pages/video_site/video_site_api.dart';
import 'package:pica_comic/pages/video_site/video_widgets.dart';
import 'package:pica_comic/pages/webview.dart';
import 'package:pica_comic/utils/translations.dart';

/// 「视频」标签页：顶部网站大分类（51视频 / 海角网）+ 站点内分类栏 + 视频封面网格
/// （原生 UI，无网页、无广告）。每次进入页面都会自动发现线路并测速选最快线路。
class VideoSitePage extends StatefulWidget {
  const VideoSitePage({super.key});

  @override
  State<VideoSitePage> createState() => _VideoSitePageState();
}

class _VideoSitePageState extends State<VideoSitePage>
    with AutomaticKeepAliveClientMixin {
  final ScrollController _scrollController = ScrollController();
  final Map<String, List<GlobalKey>> _chipKeys = {};
  String _site = kVideoSite51;
  bool _initialized = false;
  bool _switchingSite = false;

  /// 每个站点各自的瀑布流状态（切换站点时保留已加载的内容）
  final Map<String, List<VideoItem>> _siteItems = {};
  final Map<String, int> _sitePage = {};
  final Map<String, int> _siteTotalPages = {};
  final Map<String, int> _siteSelected = {};
  final Map<String, int> _siteSeq = {};
  bool _loading = true;
  bool _loadingMore = false;
  String? _error;
  bool _refreshingLines = false;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
    _bootstrap();
  }

  @override
  void dispose() {
    _scrollController.removeListener(_onScroll);
    _scrollController.dispose();
    super.dispose();
  }

  Future<void> _bootstrap() async {
    await VideoSiteState.ensureLoaded();
    _site = VideoSiteState.lastSite;
    for (final s in kVideoSites) {
      _chipKeys[s] = List.generate(
          videoSiteEntriesOf(s).length + 1, (_) => GlobalKey());
      _siteItems[s] = [];
      _sitePage[s] = 1;
      _siteTotalPages[s] = 1;
      _siteSelected[s] = VideoSiteState.entryIndexOf(s);
      _siteSeq[s] = 0;
    }
    if (!mounted) {
      return;
    }
    setState(() => _initialized = true);
    // 每次进入视频页：先发出首屏请求（用已有线路），同时后台重新发现并测速线路，
    // 发现更快线路后自动切换并刷新当前列表，这样不用等测速把页面卡住
    _loadFirstPage();
    _refreshLines(initial: true);
  }

  /// 重新发现并测速当前站点的线路，选出最快线路并应用；
  /// 若线路发生变化（或首次进入尚无内容），刷新当前列表。
  Future<void> _refreshLines({bool initial = false}) async {
    if (_refreshingLines) {
      return;
    }
    _refreshingLines = true;
    final site = _site;
    final oldBase = VideoSiteState.baseUrlFor(site);
    try {
      final budget = Duration(seconds: initial ? 16 : 12);
      if (site == kVideoSiteHj) {
        final discovered = await HjLineDiscovery.discover(force: true)
            .timeout(budget);
        VideoSiteState.applyDiscoveredLines(site, discovered);
      } else {
        final discovered = await VideoSiteLineDiscovery.discover(force: true)
            .timeout(budget);
        VideoSiteState.applyDiscoveredLines(site, discovered);
      }
    } catch (_) {
      // 发现失败或超时：使用现有候选线路
    } finally {
      _refreshingLines = false;
    }
    if (!mounted) {
      return;
    }
    final newBase = VideoSiteState.baseUrlFor(site);
    final changed = oldBase != newBase;
    if (site == _site && changed) {
      // 发现了新的最快线路：用新线路刷新当前列表（失败时自动重试）
      unawaited(_loadFirstPage(silent: true));
    } else if (site == _site && _error != null) {
      // 仍在报错：换完线路后再重试一次
      unawaited(_loadFirstPage(silent: true));
    }
  }

  int get _currentSelected => _siteSelected[_site] ?? 0;

  Future<void> _loadFirstPage({bool silent = false}) async {
    final site = _site;
    final seq = (_siteSeq[site] ?? 0) + 1;
    _siteSeq[site] = seq;
    if (!silent) {
      setState(() {
        _loading = true;
        _loadingMore = false;
        _error = null;
        _siteItems[site] = [];
        _sitePage[site] = 1;
        _siteTotalPages[site] = 1;
      });
    }
    final entries = videoSiteEntriesOf(site);
    final idx = (_siteSelected[site] ?? 0).clamp(0, entries.length - 1).toInt();
    final slug = videoEntryKey(site, entries[idx]);
    final listing =
        await VideoSiteApi.fetchListing(slug: slug, page: 1, site: site);
    if (!mounted || seq != _siteSeq[site]) {
      return;
    }
    if (listing == null) {
      setState(() {
        _loading = false;
        _error = '加载失败，请检查网络后重试'.tl;
      });
      return;
    }
    setState(() {
      _loading = false;
      _error = null;
      _siteItems[site] = listing.items;
      _sitePage[site] = listing.page;
      _siteTotalPages[site] = listing.totalPages;
    });
  }

  Future<void> _loadMore() async {
    final site = _site;
    if (_loading ||
        _loadingMore ||
        _error != null ||
        _switchingSite ||
        (_sitePage[site] ?? 1) >= (_siteTotalPages[site] ?? 1)) {
      return;
    }
    final seq = _siteSeq[site] ?? 0;
    setState(() => _loadingMore = true);
    final entries = videoSiteEntriesOf(site);
    final idx = (_siteSelected[site] ?? 0).clamp(0, entries.length - 1).toInt();
    final slug = videoEntryKey(site, entries[idx]);
    final listing = await VideoSiteApi.fetchListing(
        slug: slug, page: (_sitePage[site] ?? 1) + 1, site: site);
    if (!mounted || seq != _siteSeq[site]) {
      return;
    }
    if (listing == null) {
      setState(() => _loadingMore = false);
      return;
    }
    setState(() {
      _loadingMore = false;
      _sitePage[site] = listing.page;
      _siteTotalPages[site] = listing.totalPages;
      final current = _siteItems[site] ?? const [];
      final existing = current.map((e) => e.path).toSet();
      _siteItems[site] = [
        ...current,
        ...listing.items.where((e) => !existing.contains(e.path)),
      ];
    });
  }

  void _onScroll() {
    if (!_scrollController.hasClients) {
      return;
    }
    final pos = _scrollController.position;
    if (pos.maxScrollExtent - pos.pixels < 600) {
      _loadMore();
    }
  }

  Future<void> _onRefresh() async {
    await _refreshLines();
    if (!mounted) {
      return;
    }
    await _loadFirstPage();
  }

  Future<void> _retry() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    await _refreshLines();
    if (!mounted) {
      return;
    }
    await _loadFirstPage();
  }

  Future<void> _selectSite(String site) async {
    if (site == _site) {
      return;
    }
    VideoSiteState.setLastSite(site);
    setState(() {
      _site = site;
      _switchingSite = false;
      _loadingMore = false;
      _error = null;
    });
    if (_scrollController.hasClients) {
      _scrollController.jumpTo(0);
    }
    final list = _siteItems[site] ?? const [];
    if (list.isEmpty) {
      await _loadFirstPage();
    } else {
      setState(() => _loading = false);
    }
    // 切换站点时后台重新测速该站点线路
    unawaited(_refreshLines());
  }

  Future<void> _selectCategory(int index) async {
    final site = _site;
    if (index == (_siteSelected[site] ?? 0) && _error == null) {
      return;
    }
    _siteSelected[site] = index;
    VideoSiteState.setEntryIndex(site, index);
    setState(() {});
    final keys = _chipKeys[site];
    if (keys != null && index < keys.length) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final chipContext = keys[index].currentContext;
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
    if (_scrollController.hasClients) {
      _scrollController.jumpTo(0);
    }
    await _loadFirstPage();
  }

  void _openHomeway() {
    final url = _site == kVideoSiteHj
        ? (HjLineDiscovery.lastWorkingHomewayUrl ?? kVideoHjHomewayUrls.first)
        : (VideoSiteLineDiscovery.lastWorkingHomewayUrl ??
            kVideoSiteHomewayUrls.first);
    context.to(() => AppWebview(initialUrl: url));
  }

  void _openDetail(VideoItem item) {
    context.to(() => VideoDetailPage(item: item));
  }

  Future<void> _toggleFavorite(VideoItem item) async {
    final fav = await VideoFavorites.toggle(item);
    if (!mounted) {
      return;
    }
    showToast(
      message: fav ? '已加入视频收藏，可在主页「视频收藏」查看'.tl : '已取消视频收藏'.tl,
    );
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
        _buildSiteTabs(context),
        _buildCategoryBar(context),
        Expanded(child: _buildBody(context)),
      ],
    );
  }

  /// 顶层「大分类」：按网站分组（参考漫画板块不同漫画源的分类方式）
  Widget _buildSiteTabs(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      height: 46,
      decoration: BoxDecoration(
        color: scheme.surface,
        border: Border(
          bottom: BorderSide(
            color: scheme.outlineVariant.withValues(alpha: 0.25),
            width: 0.5,
          ),
        ),
      ),
      child: Row(
        children: [
          for (final site in kVideoSites)
            Expanded(
              child: InkWell(
                onTap: () => _selectSite(site),
                child: Container(
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    border: Border(
                      bottom: BorderSide(
                        color: site == _site
                            ? scheme.primary
                            : Colors.transparent,
                        width: 2.5,
                      ),
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        site == kVideoSiteHj
                            ? Icons.local_fire_department_outlined
                            : Icons.smart_display_outlined,
                        size: 17,
                        color: site == _site
                            ? scheme.primary
                            : scheme.onSurfaceVariant,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        videoSiteName(site).tl,
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: site == _site
                              ? FontWeight.w700
                              : FontWeight.w500,
                          color: site == _site
                              ? scheme.primary
                              : scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildCategoryBar(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final entries = videoSiteEntriesOf(_site);
    final selected = _currentSelected;
    final keys = _chipKeys[_site]!;
    return Container(
      height: 46,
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
            for (var i = 0; i < entries.length; i++)
              Padding(
                key: keys[i],
                padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 6),
                child: ChoiceChip(
                  label: Text(entries[i].name.tl),
                  selected: i == selected,
                  onSelected: (_) => _selectCategory(i),
                  showCheckmark: false,
                  visualDensity: VisualDensity.compact,
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  labelPadding: const EdgeInsets.symmetric(horizontal: 4),
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  labelStyle: TextStyle(
                    fontSize: 13,
                    fontWeight:
                        i == selected ? FontWeight.w600 : FontWeight.normal,
                  ),
                ),
              ),
            if (_site == kVideoSiteHj)
              Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 3, vertical: 6),
                child: ChoiceChip(
                  label: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.people_alt_outlined, size: 15),
                      const SizedBox(width: 3),
                      Text('热门UP主'.tl),
                    ],
                  ),
                  selected: false,
                  onSelected: (_) =>
                      context.to(() => const VideoAuthorListPage()),
                  showCheckmark: false,
                  visualDensity: VisualDensity.compact,
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  labelPadding: const EdgeInsets.symmetric(horizontal: 4),
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  labelStyle: const TextStyle(fontSize: 13),
                ),
              ),
            Padding(
              key: keys[entries.length],
              padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 6),
              child: ChoiceChip(
                label: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.home_outlined, size: 15),
                    const SizedBox(width: 3),
                    Text('回家的路'.tl),
                  ],
                ),
                selected: false,
                onSelected: (_) => _openHomeway(),
                showCheckmark: false,
                visualDensity: VisualDensity.compact,
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                labelPadding: const EdgeInsets.symmetric(horizontal: 4),
                padding: const EdgeInsets.symmetric(horizontal: 6),
                labelStyle: const TextStyle(fontSize: 13),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBody(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final items = _siteItems[_site] ?? const <VideoItem>[];
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error != null && items.isEmpty) {
      return _buildErrorView(context);
    }
    if (items.isEmpty) {
      return RefreshIndicator(
        onRefresh: _onRefresh,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          children: [
            const SizedBox(height: 140),
            Center(
              child: Text(
                '暂无内容，下拉刷新试试'.tl,
                style: TextStyle(color: scheme.onSurfaceVariant),
              ),
            ),
          ],
        ),
      );
    }
    final bottomInset = bottomOverlayInsetOf(context);
    return RefreshIndicator(
      onRefresh: _onRefresh,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final columns = (constraints.maxWidth / 190).floor().clamp(2, 6).toInt();
          return GridView.builder(
            controller: _scrollController,
            physics: const AlwaysScrollableScrollPhysics(),
            padding: EdgeInsets.fromLTRB(10, 10, 10, 24 + bottomInset),
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: columns,
              mainAxisSpacing: 12,
              crossAxisSpacing: 10,
              childAspectRatio: 0.9,
            ),
            itemCount: items.length + (_loadingMore ? columns : 0),
            itemBuilder: (context, index) {
              if (index >= items.length) {
                return const Center(
                  child: SizedBox(
                    width: 22,
                    height: 22,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                );
              }
              final item = items[index];
              return VideoCard(
                item: item,
                onTap: () => _openDetail(item),
                onLongPress: () => _toggleFavorite(item),
              );
            },
          );
        },
      ),
    );
  }

  Widget _buildErrorView(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final base = VideoSiteState.baseUrlFor(_site);
    final host = Uri.tryParse(base)?.host ?? base;
    return Center(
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
              '已尝试所有线路仍无法打开，请检查网络后重试。'.tl,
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
                  onPressed: _retry,
                  icon: const Icon(Icons.refresh_rounded, size: 18),
                  label: Text('重试'.tl),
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
              style: theme.textTheme.labelSmall?.copyWith(color: scheme.outline),
            ),
          ],
        ),
      ),
    );
  }
}
