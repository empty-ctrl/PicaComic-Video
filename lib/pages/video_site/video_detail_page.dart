import 'package:flutter/material.dart';
import 'package:pica_comic/components/components.dart';
import 'package:pica_comic/foundation/app.dart';
import 'package:pica_comic/foundation/app_page_route.dart';
import 'package:pica_comic/pages/video_site/video_favorites.dart';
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
    if (!mounted) {
      return;
    }
    setState(() => _isFav = VideoFavorites.contains(widget.item.path));
  }

  Future<void> _toggleFav() async {
    final fav = await VideoFavorites.toggle(widget.item);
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
    final detail = await VideoSiteApi.fetchDetail(widget.item);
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
      item: detail.item,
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
    final url = '${VideoSiteState.baseUrl}${widget.item.path}';
    await AppUrlLauncher.launchExternalUrl(url);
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
    return ListView(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 28),
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: SizedBox(
                width: 132,
                height: 84,
                child: VideoCover(url: widget.item.cover, iconSize: 26),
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
                    style: theme.textTheme.titleMedium
                        ?.copyWith(fontWeight: FontWeight.w600, height: 1.3),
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
        if (detail.tags.isNotEmpty) ...[
          const SizedBox(height: 12),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final tag in detail.tags)
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: scheme.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Text(
                    '#$tag',
                    style: TextStyle(
                      fontSize: 11.5,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ),
            ],
          ),
        ],
        if (detail.description.isNotEmpty) ...[
          const SizedBox(height: 16),
          Text(
            '简介'.tl,
            style: theme.textTheme.titleSmall
                ?.copyWith(fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 6),
          Text(
            detail.description,
            style: theme.textTheme.bodyMedium
                ?.copyWith(height: 1.55, color: scheme.onSurfaceVariant),
          ),
        ],
        const SizedBox(height: 18),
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
            Container(
              margin: const EdgeInsets.only(bottom: 8),
              decoration: BoxDecoration(
                color: scheme.surfaceContainerLow,
                borderRadius: BorderRadius.circular(12),
              ),
              child: ListTile(
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
                leading: Icon(
                  Icons.play_circle_outline,
                  color: scheme.primary,
                  size: 28,
                ),
                title: Text(
                  detail.parts.length == 1 ? '播放视频'.tl : '第 ${i + 1} 段',
                  style: const TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                subtitle: detail.parts.length > 1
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
            ),
      ],
    );
  }
}
