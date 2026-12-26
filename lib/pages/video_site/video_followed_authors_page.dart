import 'package:flutter/material.dart';
import 'package:pica_comic/components/components.dart';
import 'package:pica_comic/foundation/app.dart';
import 'package:pica_comic/pages/video_site/video_author_page.dart';
import 'package:pica_comic/pages/video_site/video_followed_authors.dart';
import 'package:pica_comic/pages/video_site/video_site_api.dart';
import 'package:pica_comic/pages/video_site/video_widgets.dart';
import 'package:pica_comic/utils/translations.dart';

/// 关注/已关注按钮（关注海角网UP主）
class FollowAuthorButton extends StatelessWidget {
  const FollowAuthorButton({
    super.key,
    required this.author,
    this.compact = false,
  });

  final VideoAuthor author;

  /// 紧凑样式（用于列表行/详情页作者行）
  final bool compact;

  Future<void> _toggle(BuildContext context) async {
    final followed = await VideoFollowedAuthors.toggle(author);
    if (!context.mounted) {
      return;
    }
    showToast(
      message: followed
          ? '已关注该UP主，可在主页「关注列表」查看'.tl
          : '已取消关注'.tl,
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ValueListenableBuilder<int>(
      valueListenable: VideoFollowedAuthors.revision,
      builder: (context, _, __) {
        final followed = VideoFollowedAuthors.contains(author.id);
        if (compact) {
          if (followed) {
            return OutlinedButton(
              onPressed: () => _toggle(context),
              style: OutlinedButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 10),
                minimumSize: const Size(0, 30),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              child: Text(
                '已关注'.tl,
                style: TextStyle(fontSize: 12, color: scheme.outline),
              ),
            );
          }
          return FilledButton(
            onPressed: () => _toggle(context),
            style: FilledButton.styleFrom(
              visualDensity: VisualDensity.compact,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              minimumSize: const Size(0, 30),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            child: Text('关注'.tl, style: const TextStyle(fontSize: 12)),
          );
        }
        if (followed) {
          return OutlinedButton.icon(
            onPressed: () => _toggle(context),
            icon: Icon(Icons.check_rounded, size: 16, color: scheme.outline),
            label: Text('已关注'.tl),
          );
        }
        return FilledButton.icon(
          onPressed: () => _toggle(context),
          icon: const Icon(Icons.add_rounded, size: 16),
          label: Text('关注'.tl),
        );
      },
    );
  }
}

/// 关注列表页（从主页「关注列表」进入）：展示已关注的海角网UP主
class VideoFollowedAuthorsPage extends StatefulWidget {
  const VideoFollowedAuthorsPage({super.key});

  @override
  State<VideoFollowedAuthorsPage> createState() =>
      _VideoFollowedAuthorsPageState();
}

class _VideoFollowedAuthorsPageState extends State<VideoFollowedAuthorsPage> {
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    await VideoFollowedAuthors.ensureLoaded();
    if (!mounted) {
      return;
    }
    setState(() => _loading = false);
  }

  Future<void> _confirmClear() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('清空关注列表'.tl),
        content: Text('确定要取消关注全部UP主吗？'.tl),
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
    await VideoFollowedAuthors.clear();
    if (!mounted) {
      return;
    }
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final items = VideoFollowedAuthors.items;
    return Scaffold(
      appBar: Appbar(
        title: Text('关注列表'.tl),
        actions: [
          if (items.isNotEmpty)
            IconButton(
              icon: const Icon(Icons.delete_sweep_outlined),
              tooltip: '清空关注'.tl,
              onPressed: _confirmClear,
            ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ValueListenableBuilder<int>(
              valueListenable: VideoFollowedAuthors.revision,
              builder: (context, _, __) {
                final list = VideoFollowedAuthors.items;
                if (list.isEmpty) {
                  return _buildEmpty(context);
                }
                return ListView.separated(
                  padding: const EdgeInsets.fromLTRB(12, 10, 12, 24),
                  itemCount: list.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 8),
                  itemBuilder: (context, index) {
                    final entry = list[index];
                    return _FollowedAuthorTile(entry: entry);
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
            Icon(Icons.person_add_alt_1_outlined,
                size: 52, color: scheme.outline),
            const SizedBox(height: 10),
            Text(
              '还没有关注的UP主'.tl,
              style: TextStyle(fontSize: 15, color: scheme.onSurfaceVariant),
            ),
            const SizedBox(height: 6),
            Text(
              '在海角网UP主主页或帖子详情页点「关注」即可在这里看到TA'.tl,
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 12.5, color: scheme.outline),
            ),
          ],
        ),
      ),
    );
  }
}

class _FollowedAuthorTile extends StatelessWidget {
  const _FollowedAuthorTile({required this.entry});

  final VideoFollowedAuthor entry;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final author = entry.author;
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
                      style: TextStyle(
                        fontSize: 12,
                        color: scheme.onSurfaceVariant,
                      ),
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
            const SizedBox(width: 8),
            FollowAuthorButton(author: author, compact: true),
          ],
        ),
      ),
    );
  }
}
