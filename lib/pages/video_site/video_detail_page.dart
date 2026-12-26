import 'dart:async';

import 'package:flutter/material.dart';
import 'package:pica_comic/components/components.dart';
import 'package:pica_comic/foundation/app.dart';
import 'package:pica_comic/foundation/app_page_route.dart';
import 'package:pica_comic/pages/video_site/video_author_page.dart';
import 'package:pica_comic/pages/video_site/video_favorites.dart';
import 'package:pica_comic/pages/video_site/video_followed_authors.dart';
import 'package:pica_comic/pages/video_site/video_followed_authors_page.dart';
import 'package:pica_comic/pages/video_site/video_history.dart';
import 'package:pica_comic/pages/video_site/video_list_page.dart';
import 'package:pica_comic/pages/video_site/video_player_page.dart';
import 'package:pica_comic/pages/video_site/video_site_api.dart';
import 'package:pica_comic/pages/video_site/video_widgets.dart';
import 'package:pica_comic/utils/app_url_launcher.dart';
import 'package:pica_comic/utils/translations.dart';

/// 视频详情页：封面、标题、标签、简介、分段列表（全部为原生 UI）
class VideoDetailPage extends StatefulWidget {
  const VideoDetailPage({super.key, required this.item});

  final VideoItem item;

  @override
  State<VideoDetailPage> createState() => _VideoDetailPageState();
}

class _VideoDetailPageState extends State<VideoDetailPage> {
  VideoDetail? _detail;
  bool _loading = true;
  String? _error;
  bool _isFav = false;

  @override
  void initState() {
    super.initState();
    _load();
    _loadFavorite();
  }

  Future<void> _loadFavorite() async {
    await VideoFavorites.ensureLoaded();
    await VideoFollowedAuthors.ensureLoaded();
    await VideoHistory.ensureLoaded();
    if (!mounted) {
      return;
    }
    setState(() => _isFav = VideoFavorites.containsItem(widget.item));
  }

  String _fmtPosition(int ms) {
    final d = Duration(milliseconds: ms < 0 ? 0 : ms);
    final h = d.inHours;
    final m = d.inMinutes.remainder(60);
    final sec = d.inSeconds.remainder(60);
    String two(int v) => v.toString().padLeft(2, '0');
    return h > 0 ? '$h:${two(m)}:${two(sec)}' : '${two(m)}:${two(sec)}';
  }

  /// 详情加载后用详情页的标题/封面/日期补全列表项（从搜索进入时列表项可能没有标题）
  VideoItem _resolvedItem(VideoDetail detail) {
    final item = detail.item;
    final cover = item.cover.isNotEmpty
        ? item.cover
        : (detail.cover.isNotEmpty ? detail.cover : item.cover);
    return VideoItem(
      path: item.path,
      title: item.title.isNotEmpty ? item.title : detail.title,
      cover: cover,
      date: item.date ?? detail.date,
      site: item.site,
      authorName: detail.author?.name ?? item.authorName,
      authorPath: detail.author?.path ?? item.authorPath,
    );
  }

  Future<void> _toggleFav() async {
    final detail = _detail;
    final fav = await VideoFavorites.toggle(
      detail != null ? _resolvedItem(detail) : widget.item,
    );
    if (!mounted) {
      return;
    }
    setState(() => _isFav = fav);
    showToast(
      message: fav ? '已加入视频收藏，可在主页「视频收藏」查看'.tl : '已取消视频收藏'.tl,
    );
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    VideoDetail? detail;
    try {
      detail = await VideoSiteApi.fetchDetail(widget.item);
    } catch (_) {
      detail = null;
    }
    if (!mounted) {
      return;
    }
    if (detail == null) {
      setState(() {
        _loading = false;
        _error = '加载失败，请检查网络后重试'.tl;
      });
      return;
    }
    setState(() {
      _loading = false;
      _detail = detail;
    });
    // 浏览帖子即记入浏览历史（不只是播放视频）
    unawaited(VideoHistory.recordView(_resolvedItem(detail)));
  }

  void _play(int index) {
    final detail = _detail;
    if (detail == null || detail.parts.isEmpty) {
      return;
    }
    final page = VideoPlayerPage(
      parts: detail.parts,
      initialIndex: index,
      title: detail.title,
      item: _resolvedItem(detail),
    );
    // 播放页推到根导航器，盖住主页的底部导航栏，全屏横屏时才是真正的全屏
    final rootNav = App.navigatorKey.currentState;
    if (rootNav != null) {
      rootNav.push(AppPageRoute(builder: (_) => page));
    } else {
      context.to(() => page);
    }
  }

  Future<void> _openInBrowser() async {
    final url =
        '${VideoSiteState.baseUrlFor(widget.item.site)}${widget.item.path}';
    await AppUrlLauncher.launchExternalUrl(url);
  }

  void _openTag(VideoTag tag) {
    final site = widget.item.site;
    context.to(
      () => VideoListPage(
        title: '#${tag.name}',
        loader: (page) =>
            VideoSiteApi.fetchTagListing(tag: tag.name, page: page, site: site),
      ),
    );
  }

  /// 打开UP主主页（查看该UP主发布的历史内容）
  void _openAuthor(VideoAuthor author) {
    context.to(() => VideoAuthorPage(author: author));
  }

  VideoAuthor? _detailAuthor(VideoDetail detail) {
    final a = detail.author;
    if (a != null && a.id.isNotEmpty) {
      return a;
    }
    return authorOfItem(detail.item);
  }

  /// 播放列表项（正文中的视频分段、底部「播放列表」共用）
  Widget _buildPartTile(BuildContext context, VideoDetail detail, int i,
      {bool compact = false}) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      margin: EdgeInsets.only(bottom: compact ? 6 : 8),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(12),
      ),
      child: ListTile(
        dense: compact,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
        ),
        leading: Icon(
          Icons.play_circle_outline,
          color: scheme.primary,
          size: compact ? 26 : 28,
        ),
        title: Text(
          compact
              ? detail.parts[i].title
              : (detail.parts.length == 1 ? '播放视频'.tl : '第 ${i + 1} 段'),
          maxLines: compact ? 2 : 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: compact ? 13.5 : 14.5,
            fontWeight: FontWeight.w500,
          ),
        ),
        subtitle: !compact && detail.parts.length > 1
            ? Text(
                detail.parts[i].title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12,
                  color: scheme.onSurfaceVariant,
                ),
              )
            : null,
        trailing: Icon(Icons.chevron_right_rounded, color: scheme.outline),
        onTap: () => _play(i),
      ),
    );
  }

  /// UP主信息行：点击进入UP主主页查看其发布的历史内容
  Widget _buildAuthorRow(BuildContext context, VideoAuthor author) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.surfaceContainerLow,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () => _openAuthor(author),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          child: Row(
            children: [
              ClipOval(
                child: SizedBox(
                  width: 34,
                  height: 34,
                  child: VideoCover(
                    url: author.avatar,
                    iconSize: 16,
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
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '查看TA发布的历史内容'.tl,
                      style: TextStyle(fontSize: 11, color: scheme.outline),
                    ),
                  ],
                ),
              ),
              FollowAuthorButton(author: author, compact: true),
              const SizedBox(width: 2),
              Icon(Icons.chevron_right_rounded, size: 18, color: scheme.primary),
            ],
          ),
        ),
      ),
    );
  }

  /// 正文内容块：段落文字 / 小标题 / 正文图片（解密后显示）/ 嵌入式视频分段
  Widget _buildBlock(
      BuildContext context, VideoDetail detail, VideoBlock block) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    switch (block.type) {
      case VideoBlockType.heading:
        return Padding(
          padding: const EdgeInsets.only(top: 14, bottom: 6),
          child: Text(
            block.text,
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w700,
              height: 1.35,
            ),
          ),
        );
      case VideoBlockType.paragraph:
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Text(
            block.text,
            style: theme.textTheme.bodyMedium
                ?.copyWith(height: 1.6, color: scheme.onSurface),
          ),
        );
      case VideoBlockType.image:
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: VideoBodyImage(url: block.url, site: detail.item.site),
        );
      case VideoBlockType.video:
        final idx = block.partIndex;
        if (idx < 0 || idx >= detail.parts.length) {
          return const SizedBox.shrink();
        }
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: _buildPartTile(context, detail, idx, compact: true),
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: Appbar(
        title: Text('视频详情'.tl),
        actions: [
          IconButton(
            icon: Icon(
              _isFav ? Icons.star_rounded : Icons.star_border_rounded,
              color: _isFav ? Colors.amber : null,
            ),
            tooltip: _isFav ? '取消收藏'.tl : '收藏'.tl,
            onPressed: _toggleFav,
          ),
        ],
      ),
      body: _buildBody(context),
    );
  }

  Widget _buildBody(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    final detail = _detail;
    if (detail == null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.error_outline_rounded, size: 44, color: scheme.outline),
              const SizedBox(height: 10),
              Text(_error ?? '加载失败，请检查网络后重试'.tl,
                  textAlign: TextAlign.center,
                  style: TextStyle(color: scheme.onSurfaceVariant)),
              const SizedBox(height: 14),
              Wrap(
                spacing: 10,
                children: [
                  FilledButton.icon(
                    onPressed: _load,
                    icon: const Icon(Icons.refresh_rounded, size: 18),
                    label: Text('重试'.tl),
                  ),
                  OutlinedButton.icon(
                    onPressed: _openInBrowser,
                    icon: const Icon(Icons.open_in_browser_rounded, size: 18),
                    label: Text('在浏览器中打开'.tl),
                  ),
                ],
              ),
            ],
          ),
        ),
      );
    }

    final metaParts = <String>[
      if (detail.category != null && detail.category!.isNotEmpty)
        detail.category!,
      if (detail.displayDate.isNotEmpty) detail.displayDate,
    ];
    final author = _detailAuthor(detail);
    final coverUrl = _resolvedItem(detail).cover;
    // 正文改为按需构建的 SliverList：长文/大量图片时只构建可见区域，
    // 滚动流畅、进入页面不再一次性解码全部图片（比网页还卡的主因）
    return CustomScrollView(
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 0),
          sliver: SliverList(
            delegate: SliverChildListDelegate([
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(10),
                    child: SizedBox(
                      width: 132,
                      height: 84,
                      child: VideoCover(
                        url: coverUrl,
                        iconSize: 26,
                        site: detail.item.site,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          detail.title,
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.w600, height: 1.3),
                        ),
                        const SizedBox(height: 6),
                        if (metaParts.isNotEmpty)
                          Text(
                            metaParts.join(' · '),
                            style: theme.textTheme.bodySmall
                                ?.copyWith(color: scheme.onSurfaceVariant),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
              if (author != null) ...[
                const SizedBox(height: 12),
                _buildAuthorRow(context, author),
              ],
              if (detail.parts.isNotEmpty) ...[
                const SizedBox(height: 14),
                // 主播放按钮：有上次进度时显示「继续播放 · 第 N 段 mm:ss」并从上次位置续播
                ValueListenableBuilder<int>(
                  valueListenable: VideoHistory.revision,
                  builder: (context, _, __) {
                    final found = VideoHistory.find(_resolvedItem(detail));
                    final saved = (found != null &&
                            found.partIndex >= 0 &&
                            found.partIndex < detail.parts.length &&
                            (found.positionMs > 0 || found.partIndex > 0))
                        ? found
                        : null;
                    final String label;
                    if (saved != null) {
                      final pos = _fmtPosition(saved.positionMs);
                      label = detail.parts.length > 1
                          ? '继续播放 · 第 ${saved.partIndex + 1} 段 $pos'
                          : '继续播放 · $pos';
                    } else {
                      label = detail.parts.length == 1
                          ? '立即播放'.tl
                          : '从第 1 段开始播放'.tl;
                    }
                    return SizedBox(
                      width: double.infinity,
                      child: FilledButton.icon(
                        onPressed: () => _play(saved?.partIndex ?? 0),
                        icon: const Icon(Icons.play_arrow_rounded),
                        label: Text(label),
                      ),
                    );
                  },
                ),
              ],
              if (detail.tags.isNotEmpty) ...[
                const SizedBox(height: 12),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final tag in detail.tags)
                      ActionChip(
                        label: Text(
                          '#${tag.name}',
                          style: TextStyle(
                            fontSize: 11.5,
                            color: scheme.onSecondaryContainer,
                          ),
                        ),
                        visualDensity: VisualDensity.compact,
                        materialTapTargetSize:
                            MaterialTapTargetSize.shrinkWrap,
                        labelPadding:
                            const EdgeInsets.symmetric(horizontal: 2),
                        padding: const EdgeInsets.symmetric(horizontal: 6),
                        backgroundColor: scheme.surfaceContainerHighest,
                        side: BorderSide.none,
                        tooltip: '查看同类标签'.tl,
                        onPressed: () => _openTag(tag),
                      ),
                  ],
                ),
              ],
              const SizedBox(height: 16),
              Text(
                '简介'.tl,
                style: theme.textTheme.titleSmall
                    ?.copyWith(fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 6),
              if (detail.blocks.isEmpty && detail.description.isEmpty)
                Text(
                  '暂无简介'.tl,
                  style: theme.textTheme.bodyMedium
                      ?.copyWith(color: scheme.onSurfaceVariant),
                ),
              if (detail.blocks.isEmpty && detail.description.isNotEmpty)
                Text(
                  detail.description,
                  style: theme.textTheme.bodyMedium?.copyWith(
                      height: 1.55, color: scheme.onSurfaceVariant),
                ),
            ]),
          ),
        ),
        // 完整正文：按需构建（懒加载），只渲染可见区域的文字块/图片/视频分段
        if (detail.blocks.isNotEmpty)
          SliverPadding(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            sliver: SliverList.builder(
              itemCount: detail.blocks.length,
              itemBuilder: (context, index) =>
                  _buildBlock(context, detail, detail.blocks[index]),
            ),
          ),
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(14, 18, 14, 28),
          sliver: SliverList(
            delegate: SliverChildListDelegate([
              Row(
                children: [
                  Text(
                    '播放列表'.tl,
                    style: theme.textTheme.titleSmall
                        ?.copyWith(fontWeight: FontWeight.w600),
                  ),
                  const Spacer(),
                  Text(
                    '共 ${detail.parts.length} 段',
                    style: theme.textTheme.bodySmall
                        ?.copyWith(color: scheme.onSurfaceVariant),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              if (detail.parts.isEmpty)
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: scheme.surfaceContainerLow,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Column(
                    children: [
                      Icon(Icons.videocam_off_outlined, color: scheme.outline),
                      const SizedBox(height: 8),
                      Text(
                        '未找到可播放的视频源'.tl,
                        style: TextStyle(color: scheme.onSurfaceVariant),
                      ),
                      const SizedBox(height: 10),
                      OutlinedButton.icon(
                        onPressed: _openInBrowser,
                        icon: const Icon(Icons.open_in_browser_rounded, size: 18),
                        label: Text('在浏览器中打开'.tl),
                      ),
                    ],
                  ),
                )
              else
                for (var i = 0; i < detail.parts.length; i++)
                  _buildPartTile(context, detail, i),
            ]),
          ),
        ),
      ],
    );
  }
}
