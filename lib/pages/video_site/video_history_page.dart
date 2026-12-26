import 'package:flutter/material.dart';
import 'package:pica_comic/components/components.dart';
import 'package:pica_comic/foundation/app.dart';
import 'package:pica_comic/pages/video_site/video_detail_page.dart';
import 'package:pica_comic/pages/video_site/video_history.dart';
import 'package:pica_comic/pages/video_site/video_site_api.dart';
import 'package:pica_comic/pages/video_site/video_widgets.dart';
import 'package:pica_comic/utils/translations.dart';

/// 浏览历史页（从主页「浏览历史」进入）：记录浏览过的帖子/播放过的视频
class VideoHistoryPage extends StatefulWidget {
  const VideoHistoryPage({super.key});

  @override
  State<VideoHistoryPage> createState() => _VideoHistoryPageState();
}

class _VideoHistoryPageState extends State<VideoHistoryPage> {
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    await VideoHistory.ensureLoaded();
    if (!mounted) {
      return;
    }
    setState(() => _loading = false);
  }

  Future<void> _remove(VideoHistoryEntry entry) async {
    await VideoHistory.remove(entry.item.path, site: entry.item.site);
    if (!mounted) {
      return;
    }
    setState(() {});
  }

  Future<void> _confirmClear() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('清空浏览历史'.tl),
        content: Text('确定要清空全部浏览记录吗？'.tl),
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
    await VideoHistory.clear();
    if (!mounted) {
      return;
    }
    setState(() {});
  }

  String _fmt(DateTime t) {
    String two(int v) => v.toString().padLeft(2, '0');
    return '${t.year}-${two(t.month)}-${two(t.day)} ${two(t.hour)}:${two(t.minute)}';
  }

  String _fmtPosition(int ms) {
    final d = Duration(milliseconds: ms < 0 ? 0 : ms);
    final h = d.inHours;
    final m = d.inMinutes.remainder(60);
    final sec = d.inSeconds.remainder(60);
    String two(int v) => v.toString().padLeft(2, '0');
    return h > 0 ? '$h:${two(m)}:${two(sec)}' : '${two(m)}:${two(sec)}';
  }

  @override
  Widget build(BuildContext context) {
    final items = VideoHistory.items;
    return Scaffold(
      appBar: Appbar(
        title: Text('浏览历史'.tl),
        actions: [
          if (items.isNotEmpty)
            IconButton(
              icon: const Icon(Icons.delete_sweep_outlined),
              tooltip: '清空历史'.tl,
              onPressed: _confirmClear,
            ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ValueListenableBuilder<int>(
              valueListenable: VideoHistory.revision,
              builder: (context, _, __) {
                final list = VideoHistory.items;
                if (list.isEmpty) {
                  return _buildEmpty(context);
                }
                return ListView.separated(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
                  itemCount: list.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 8),
                  itemBuilder: (context, index) {
                    final entry = list[index];
                    final site = videoSiteName(entry.item.site);
                    final watched = entry.partTitle.isNotEmpty ||
                        entry.partIndex > 0 ||
                        entry.positionMs > 0;
                    final posText = entry.positionMs > 0
                        ? ' ${_fmtPosition(entry.positionMs)}'
                        : '';
                    final subtitle = watched
                        ? '$site · 看到第 ${entry.partIndex + 1} 段$posText · ${_fmt(entry.time)}'
                        : '$site · 浏览于 ${_fmt(entry.time)}';
                    return _HistoryTile(
                      entry: entry,
                      subtitle: subtitle,
                      onTap: () => context.to(
                          () => VideoDetailPage(item: entry.item)),
                      onRemove: () => _remove(entry),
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
            Icon(Icons.history_rounded, size: 52, color: scheme.outline),
            const SizedBox(height: 10),
            Text(
              '还没有浏览记录'.tl,
              style: TextStyle(fontSize: 15, color: scheme.onSurfaceVariant),
            ),
            const SizedBox(height: 6),
            Text(
              '浏览过的帖子会自动记录在这里'.tl,
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 12.5, color: scheme.outline),
            ),
          ],
        ),
      ),
    );
  }
}

class _HistoryTile extends StatelessWidget {
  const _HistoryTile({
    required this.entry,
    required this.subtitle,
    required this.onTap,
    required this.onRemove,
  });

  final VideoHistoryEntry entry;

  final String subtitle;

  final VoidCallback onTap;

  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.all(8),
        decoration: BoxDecoration(
          color: scheme.surfaceContainerLow,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: SizedBox(
                width: 104,
                height: 64,
                child: VideoCover(url: entry.item.cover, iconSize: 22, site: entry.item.site),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    entry.item.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 13.5,
                      height: 1.25,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 11.5, color: scheme.outline),
                  ),
                ],
              ),
            ),
            IconButton(
              icon: Icon(Icons.close_rounded, size: 18, color: scheme.outline),
              tooltip: '移除'.tl,
              onPressed: onRemove,
            ),
          ],
        ),
      ),
    );
  }
}
