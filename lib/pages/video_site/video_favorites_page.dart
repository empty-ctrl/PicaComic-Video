import 'package:flutter/material.dart';
import 'package:pica_comic/components/components.dart';
import 'package:pica_comic/foundation/app.dart';
import 'package:pica_comic/pages/video_site/video_detail_page.dart';
import 'package:pica_comic/pages/video_site/video_favorites.dart';
import 'package:pica_comic/pages/video_site/video_site_api.dart';
import 'package:pica_comic/pages/video_site/video_widgets.dart';
import 'package:pica_comic/utils/translations.dart';

/// 视频收藏页（从主页「视频收藏」进入）
class VideoFavoritesPage extends StatefulWidget {
  const VideoFavoritesPage({super.key});

  @override
  State<VideoFavoritesPage> createState() => _VideoFavoritesPageState();
}

class _VideoFavoritesPageState extends State<VideoFavoritesPage> {
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    await VideoFavorites.ensureLoaded();
    if (!mounted) {
      return;
    }
    setState(() => _loading = false);
  }

  Future<void> _remove(VideoItem item) async {
    await VideoFavorites.remove(item.path);
    if (!mounted) {
      return;
    }
    setState(() {});
    showToast(message: '已取消视频收藏'.tl);
  }

  Future<void> _confirmClear() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('清空视频收藏'.tl),
        content: Text('确定要清空全部视频收藏吗？'.tl),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text('取消'.tl),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text('清空'.tl),
          ),
        ],
      ),
    );
    if (ok != true) {
      return;
    }
    await VideoFavorites.clear();
    if (!mounted) {
      return;
    }
    setState(() {});
  }

  void _openDetail(VideoItem item) {
    context.to(() => VideoDetailPage(item: item));
  }

  @override
  Widget build(BuildContext context) {
    final items = VideoFavorites.items;
    return Scaffold(
      appBar: Appbar(
        title: Text('视频收藏'.tl),
        actions: [
          if (items.isNotEmpty)
            IconButton(
              icon: const Icon(Icons.delete_sweep_outlined),
              tooltip: '清空收藏'.tl,
              onPressed: _confirmClear,
            ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : items.isEmpty
              ? _buildEmpty(context)
              : LayoutBuilder(
                  builder: (context, constraints) {
                    final columns = (constraints.maxWidth / 190)
                        .floor()
                        .clamp(2, 6)
                        .toInt();
                    return GridView.builder(
                      padding: const EdgeInsets.fromLTRB(10, 10, 10, 24),
                      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: columns,
                        mainAxisSpacing: 12,
                        crossAxisSpacing: 10,
                        childAspectRatio: 0.9,
                      ),
                      itemCount: items.length,
                      itemBuilder: (context, index) {
                        final item = items[index];
                        return VideoCard(
                          item: item,
                          onTap: () => _openDetail(item),
                          onRemove: () => _remove(item),
                        );
                      },
                    );
                  },
                ),
    );
  }

  Widget _buildEmpty(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.star_border_rounded, size: 52, color: scheme.outline),
            const SizedBox(height: 10),
            Text(
              '还没有收藏的视频'.tl,
              style: TextStyle(fontSize: 15, color: scheme.onSurfaceVariant),
            ),
            const SizedBox(height: 6),
            Text(
              '在「视频」页长按视频卡片，或在视频详情页点右上角星标即可收藏'.tl,
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 12.5, color: scheme.outline),
            ),
          ],
        ),
      ),
    );
  }
}
