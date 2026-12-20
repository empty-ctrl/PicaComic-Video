import 'package:flutter/material.dart';
import 'package:pica_comic/components/components.dart';
import 'package:pica_comic/foundation/app.dart';
import 'package:pica_comic/pages/video_site/video_detail_page.dart';
import 'package:pica_comic/pages/video_site/video_favorites.dart';
import 'package:pica_comic/pages/video_site/video_site_api.dart';
import 'package:pica_comic/pages/video_site/video_widgets.dart';
import 'package:pica_comic/utils/translations.dart';

/// 通用视频列表页：标签列表（同一标签的视频）、搜索结果列表共用。
///
/// 布局与「视频」标签页一致（分类/标签名称 + 视频封面网格 + 触底加载 + 下拉刷新）。
class VideoListPage extends StatefulWidget {
  const VideoListPage({
    super.key,
    required this.title,
    required this.loader,
    this.showTagHash = false,
  });

  /// 页面标题（已翻译/格式化好的纯文本）
  final String title;

  /// 拉取某一页数据；返回 null 表示网络失败
  final Future<VideoListing?> Function(int page) loader;

  /// 标题前是否显示 `#`
  final bool showTagHash;

  @override
  State<VideoListPage> createState() => _VideoListPageState();
}

class _VideoListPageState extends State<VideoListPage> {
  final ScrollController _scrollController = ScrollController();

  bool _loading = true;
  bool _loadingMore = false;
  String? _error;
  List<VideoItem> _items = [];
  int _page = 1;
  int _totalPages = 1;
  int _requestSeq = 0;

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
    _loadFirstPage();
  }

  @override
  void dispose() {
    _scrollController.removeListener(_onScroll);
    _scrollController.dispose();
    super.dispose();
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
    final listing = await widget.loader(1);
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
    final listing = await widget.loader(_page + 1);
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
    await _loadFirstPage();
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

  void _openDetail(VideoItem item) {
    context.to(() => VideoDetailPage(item: item));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: Appbar(title: Text(widget.title)),
      body: _buildBody(context),
    );
  }

  Widget _buildBody(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error != null && _items.isEmpty) {
      return Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.wifi_off_rounded, size: 48, color: scheme.outline),
              const SizedBox(height: 12),
              Text(
                _error ?? '加载失败，请检查网络后重试'.tl,
                textAlign: TextAlign.center,
                style: TextStyle(color: scheme.onSurfaceVariant),
              ),
              const SizedBox(height: 14),
              FilledButton.icon(
                onPressed: _loadFirstPage,
                icon: const Icon(Icons.refresh_rounded, size: 18),
                label: Text('重试'.tl),
              ),
            ],
          ),
        ),
      );
    }
    if (_items.isEmpty) {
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
}
