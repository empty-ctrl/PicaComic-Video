import 'dart:async';

import 'package:flutter/material.dart';
import 'package:pica_comic/components/components.dart';
import 'package:pica_comic/foundation/app.dart';
import 'package:pica_comic/pages/video_site/video_detail_page.dart';
import 'package:pica_comic/pages/video_site/video_favorites.dart';
import 'package:pica_comic/pages/video_site/video_site_api.dart';
import 'package:pica_comic/pages/video_site/video_widgets.dart';
import 'package:pica_comic/pages/webview.dart';
import 'package:pica_comic/utils/translations.dart';

/// 「视频」标签页：顶部分类栏 + 视频封面网格（原生 UI，无网页、无广告）
class VideoSitePage extends StatefulWidget {
  const VideoSitePage({super.key});

  @override
  State<VideoSitePage> createState() => _VideoSitePageState();
}

class _VideoSitePageState extends State<VideoSitePage>
    with AutomaticKeepAliveClientMixin {
  final ScrollController _scrollController = ScrollController();
  final List<GlobalKey> _chipKeys =
      List.generate(kVideoSiteEntries.length + 1, (_) => GlobalKey());

  int _selected = 0;
  bool _initialized = false;
  bool _loading = true;
  bool _loadingMore = false;
  String? _error;
  List<VideoItem> _items = [];
  int _page = 1;
  int _totalPages = 1;
  int _requestSeq = 0;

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
    // 每次打开页面都重新从"回家的路"发现当前可用线路
    await _refreshLines();
    if (!mounted) {
      return;
    }
    setState(() {
      _selected = VideoSiteState.entryIndex;
      _initialized = true;
    });
    await _loadFirstPage();
  }

  /// 重新发现最新可用线路；超过 [budget] 未完成则先使用现有候选线路加载。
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

  Future<void> _loadFirstPage() async {
    final seq = ++_requestSeq;
    setState(() {
      _loading = true;
      _loadingMore = false;
      _error = null;
      _items = [];
      _page = 1;
      _totalPages = 1;
    });
    final slug = kVideoSiteEntries[_selected].slug;
    final listing = await VideoSiteApi.fetchListing(slug: slug, page: 1);
    if (!mounted || seq != _requestSeq) {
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
      _items = listing.items;
      _page = listing.page;
      _totalPages = listing.totalPages;
    });
  }

  Future<void> _loadMore() async {
    if (_loading || _loadingMore || _error != null || _page >= _totalPages) {
      return;
    }
    final seq = _requestSeq;
    setState(() => _loadingMore = true);
    final slug = kVideoSiteEntries[_selected].slug;
    final listing = await VideoSiteApi.fetchListing(slug: slug, page: _page + 1);
    if (!mounted || seq != _requestSeq) {
      return;
    }
    if (listing == null) {
      setState(() => _loadingMore = false);
      return;
    }
    setState(() {
      _loadingMore = false;
      _page = listing.page;
      _totalPages = listing.totalPages;
      final existing = _items.map((e) => e.path).toSet();
      _items = [
        ..._items,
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
    await _refreshLines(budget: const Duration(seconds: 6));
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
    await _refreshLines(budget: const Duration(seconds: 8));
    if (!mounted) {
      return;
    }
    await _loadFirstPage();
  }

  Future<void> _selectCategory(int index) async {
    if (index == _selected && _error == null) {
      return;
    }
    VideoSiteState.entryIndex = index;
    unawaited(VideoSiteState.save());
    setState(() => _selected = index);
    _scrollChipIntoView(index);
    if (_scrollController.hasClients) {
      _scrollController.jumpTo(0);
    }
    await _loadFirstPage();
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

  void _openHomeway() {
    final url =
        VideoSiteLineDiscovery.lastWorkingHomewayUrl ?? kVideoSiteHomewayUrls.first;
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
        _buildCategoryBar(context),
        Expanded(child: _buildBody(context)),
      ],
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
                  onSelected: (_) => _selectCategory(i),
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
            Padding(
              key: _chipKeys[kVideoSiteEntries.length],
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
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error != null && _items.isEmpty) {
      return _buildErrorView(context);
    }
    if (_items.isEmpty) {
      return RefreshIndicator(
        onRefresh: _onRefresh,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          children: [
            SizedBox(height: 140),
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
            itemCount: _items.length + (_loadingMore ? columns : 0),
            itemBuilder: (context, index) {
              if (index >= _items.length) {
                return const Center(
                  child: SizedBox(
                    width: 22,
                    height: 22,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                );
              }
              final item = _items[index];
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
    final host = Uri.tryParse(VideoSiteState.baseUrl)?.host ??
        VideoSiteState.baseUrl;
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
