import 'dart:async';

import 'package:flutter/material.dart';
import 'package:pica_comic/components/components.dart';
import 'package:pica_comic/foundation/app.dart';
import 'package:pica_comic/pages/video_site/video_detail_page.dart';
import 'package:pica_comic/pages/video_site/video_favorites.dart';
import 'package:pica_comic/pages/video_site/video_followed_authors.dart';
import 'package:pica_comic/pages/video_site/video_followed_authors_page.dart';
import 'package:pica_comic/pages/video_site/video_site_api.dart';
import 'package:pica_comic/pages/video_site/video_widgets.dart';
import 'package:pica_comic/utils/translations.dart';

/// 从列表项里提取UP主信息（海角网列表卡片带作者）
VideoAuthor? authorOfItem(VideoItem item) {
  final id = item.authorPath == null
      ? null
      : RegExp(r'/author/(\d+)/').firstMatch(item.authorPath!)?.group(1);
  if (id == null) {
    return null;
  }
  return VideoAuthor(id: id, name: item.authorName ?? '');
}

/// UP主主页（海角网）：头像/昵称/粉丝/获赞/签名 + 最新发布 / 最热内容 历史内容列表
class VideoAuthorPage extends StatefulWidget {
  const VideoAuthorPage({super.key, required this.author});

  final VideoAuthor author;

  @override
  State<VideoAuthorPage> createState() => _VideoAuthorPageState();
}

class _VideoAuthorPageState extends State<VideoAuthorPage> {
  static const _sorts = ['new', 'hot'];
  final ScrollController _scrollController = ScrollController();

  VideoAuthor _author = VideoAuthor(id: '', name: '');
  String _sort = 'new';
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
    _author = widget.author;
    _scrollController.addListener(_onScroll);
    unawaited(VideoFollowedAuthors.ensureLoaded());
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
    final listing = await VideoSiteApi.fetchAuthorListing(
      authorId: widget.author.id,
      page: 1,
      sort: _sort,
    );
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
      if (listing.author.name.isNotEmpty) {
        _author = VideoAuthor(
          id: listing.author.id,
          name: listing.author.name,
          avatar: listing.author.avatar.isNotEmpty
              ? listing.author.avatar
              : _author.avatar,
          fans: listing.author.fans,
          likes: listing.author.likes,
          bio: listing.author.bio,
        );
      }
    });
    // 已关注该UP主时同步最新资料（头像/粉丝数/签名等）
    unawaited(VideoFollowedAuthors.update(_author));
  }

  Future<void> _loadMore() async {
    if (_loading || _loadingMore || _error != null || _page >= _totalPages) {
      return;
    }
    final seq = _requestSeq;
    setState(() => _loadingMore = true);
    final listing = await VideoSiteApi.fetchAuthorListing(
      authorId: widget.author.id,
      page: _page + 1,
      sort: _sort,
    );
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

  void _selectSort(String sort) {
    if (sort == _sort) {
      return;
    }
    _sort = sort;
    if (_scrollController.hasClients) {
      _scrollController.jumpTo(0);
    }
    _loadFirstPage();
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
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: Appbar(title: Text('UP主主页'.tl)),
      body: RefreshIndicator(
        onRefresh: _onRefresh,
        child: CustomScrollView(
          controller: _scrollController,
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            SliverToBoxAdapter(child: _buildHeader(context)),
            SliverToBoxAdapter(child: _buildSortBar(context)),
            if (_loading)
              const SliverFillRemaining(
                hasScrollBody: false,
                child: Center(child: CircularProgressIndicator()),
              )
            else if (_error != null && _items.isEmpty)
              SliverFillRemaining(
                hasScrollBody: false,
                child: Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.wifi_off_rounded,
                          size: 44, color: scheme.outline),
                      const SizedBox(height: 10),
                      Text(_error ?? '',
                          style: TextStyle(color: scheme.onSurfaceVariant)),
                      const SizedBox(height: 12),
                      FilledButton.icon(
                        onPressed: _loadFirstPage,
                        icon: const Icon(Icons.refresh_rounded, size: 18),
                        label: Text('重试'.tl),
                      ),
                    ],
                  ),
                ),
              )
            else if (_items.isEmpty)
              SliverFillRemaining(
                hasScrollBody: false,
                child: Center(
                  child: Text(
                    '该UP主还没有发布内容'.tl,
                    style: TextStyle(color: scheme.onSurfaceVariant),
                  ),
                ),
              )
            else
              _buildGrid(context),
          ],
        ),
      ),
    );
  }

  Widget _buildHeader(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final a = _author;
    final stats = <String>[
      if (a.fans.isNotEmpty) '@f 粉丝'.tlParams({'f': a.fans}),
      if (a.likes.isNotEmpty) '@l 获赞'.tlParams({'l': a.likes}),
    ];
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      decoration: BoxDecoration(
        color: scheme.surface,
        border: Border(
          bottom: BorderSide(
            color: scheme.outlineVariant.withValues(alpha: 0.4),
            width: 0.5,
          ),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ClipOval(
                child: SizedBox(
                  width: 56,
                  height: 56,
                  child: VideoCover(
                    url: a.avatar,
                    iconSize: 24,
                    site: kVideoSiteHj,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      a.name.isNotEmpty ? a.name : 'UP主'.tl,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleMedium
                          ?.copyWith(fontWeight: FontWeight.w700),
                    ),
                    if (stats.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        stats.join(' · '),
                        style: theme.textTheme.bodySmall
                            ?.copyWith(color: scheme.onSurfaceVariant),
                      ),
                    ],
                    if (a.id.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        'UID: ${a.id}',
                        style: theme.textTheme.labelSmall
                            ?.copyWith(color: scheme.outline),
                      ),
                    ],
                  ],
                ),
              ),
              if (a.id.isNotEmpty) ...[
                const SizedBox(width: 8),
                FollowAuthorButton(author: a),
              ],
            ],
          ),
          if (a.bio.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              a.bio,
              style: theme.textTheme.bodySmall
                  ?.copyWith(color: scheme.onSurfaceVariant, height: 1.5),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildSortBar(BuildContext context) {
    Widget tab(String sort, String label) {
      final selected = _sort == sort;
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
        child: ChoiceChip(
          label: Text(label.tl),
          selected: selected,
          onSelected: (_) => _selectSort(sort),
          showCheckmark: false,
          visualDensity: VisualDensity.compact,
          materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
          labelStyle: TextStyle(
            fontSize: 13,
            fontWeight: selected ? FontWeight.w600 : FontWeight.normal,
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 0),
      child: Row(
        children: [
          tab('new', '最新发布'),
          tab('hot', '最热内容'),
        ],
      ),
    );
  }

  Widget _buildGrid(BuildContext context) {
    return SliverLayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.crossAxisExtent;
        final columns = (width / 190).floor().clamp(2, 6).toInt();
        final bottomInset = bottomOverlayInsetOf(context);
        return SliverPadding(
          padding: EdgeInsets.fromLTRB(10, 6, 10, 24 + bottomInset),
          sliver: SliverGrid(
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: columns,
              mainAxisSpacing: 12,
              crossAxisSpacing: 10,
              childAspectRatio: 0.9,
            ),
            delegate: SliverChildBuilderDelegate(
              (context, index) {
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
                  onTap: () => context.to(() => VideoDetailPage(item: item)),
                  onLongPress: () => _toggleFavorite(item),
                );
              },
              childCount: _items.length + (_loadingMore ? columns : 0),
            ),
          ),
        );
      },
    );
  }
}

/// 热门UP主榜单页（海角网 /authors/）
class VideoAuthorListPage extends StatefulWidget {
  const VideoAuthorListPage({super.key});

  @override
  State<VideoAuthorListPage> createState() => _VideoAuthorListPageState();
}

class _VideoAuthorListPageState extends State<VideoAuthorListPage> {
  final ScrollController _scrollController = ScrollController();
  bool _loading = true;
  bool _loadingMore = false;
  String? _error;
  List<VideoAuthor> _authors = [];
  int _page = 1;
  int _totalPages = 1;
  int _requestSeq = 0;

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
    unawaited(VideoFollowedAuthors.ensureLoaded());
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
      _authors = [];
      _page = 1;
      _totalPages = 1;
    });
    final res = await VideoSiteApi.fetchAuthorList(page: 1);
    if (!mounted || seq != _requestSeq) {
      return;
    }
    if (res == null) {
      setState(() {
        _loading = false;
        _error = '加载失败，请检查网络后重试'.tl;
      });
      return;
    }
    setState(() {
      _loading = false;
      _authors = res.authors;
      _page = res.page;
      _totalPages = res.totalPages;
    });
  }

  Future<void> _loadMore() async {
    if (_loading || _loadingMore || _error != null || _page >= _totalPages) {
      return;
    }
    final seq = _requestSeq;
    setState(() => _loadingMore = true);
    final res = await VideoSiteApi.fetchAuthorList(page: _page + 1);
    if (!mounted || seq != _requestSeq) {
      return;
    }
    if (res == null) {
      setState(() => _loadingMore = false);
      return;
    }
    setState(() {
      _loadingMore = false;
      _page = res.page;
      _totalPages = res.totalPages;
      final existing = _authors.map((e) => e.id).toSet();
      _authors = [
        ..._authors,
        ...res.authors.where((e) => !existing.contains(e.id)),
      ];
    });
  }

  void _onScroll() {
    if (!_scrollController.hasClients) {
      return;
    }
    final pos = _scrollController.position;
    if (pos.maxScrollExtent - pos.pixels < 500) {
      _loadMore();
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: Appbar(title: Text('热门UP主'.tl)),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null && _authors.isEmpty
              ? Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.wifi_off_rounded,
                          size: 44, color: scheme.outline),
                      const SizedBox(height: 10),
                      Text(_error ?? '',
                          style: TextStyle(color: scheme.onSurfaceVariant)),
                      const SizedBox(height: 12),
                      FilledButton.icon(
                        onPressed: _loadFirstPage,
                        icon: const Icon(Icons.refresh_rounded, size: 18),
                        label: Text('重试'.tl),
                      ),
                    ],
                  ),
                )
              : ListView.separated(
                  controller: _scrollController,
                  padding: const EdgeInsets.fromLTRB(12, 10, 12, 24),
                  itemCount: _authors.length + (_loadingMore ? 1 : 0),
                  separatorBuilder: (_, __) => const SizedBox(height: 8),
                  itemBuilder: (context, index) {
                    if (index >= _authors.length) {
                      return const Center(
                        child: Padding(
                          padding: EdgeInsets.all(8),
                          child: SizedBox(
                            width: 22,
                            height: 22,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          ),
                        ),
                      );
                    }
                    final a = _authors[index];
                    return _AuthorTile(author: a);
                  },
                ),
    );
  }
}

class _AuthorTile extends StatelessWidget {
  const _AuthorTile({required this.author});

  final VideoAuthor author;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final stats = <String>[
      if (author.fans.isNotEmpty) '@f 粉丝'.tlParams({'f': author.fans}),
      if (author.likes.isNotEmpty) '@l 获赞'.tlParams({'l': author.likes}),
    ];
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: () => context.to(() => VideoAuthorPage(author: author)),
      child: Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: scheme.surfaceContainerLow,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(
          children: [
            ClipOval(
              child: SizedBox(
                width: 48,
                height: 48,
                child: VideoCover(
                  url: author.avatar,
                  iconSize: 20,
                  site: kVideoSiteHj,
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    author.name.isNotEmpty ? author.name : 'UP主'.tl,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 14.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  if (stats.isNotEmpty) ...[
                    const SizedBox(height: 3),
                    Text(
                      stats.join(' · '),
                      style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
                    ),
                  ],
                  if (author.bio.isNotEmpty) ...[
                    const SizedBox(height: 3),
                    Text(
                      author.bio,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 11.5, color: scheme.outline),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 6),
            FollowAuthorButton(author: author, compact: true),
            Icon(Icons.chevron_right_rounded, color: scheme.outline),
          ],
        ),
      ),
    );
  }
}
