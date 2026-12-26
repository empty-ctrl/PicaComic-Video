import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:pica_comic/pages/video_site/video_site_api.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 一条关注的 UP主 记录（海角网作者）
class VideoFollowedAuthor {
  VideoFollowedAuthor({required this.author, required this.time});

  final VideoAuthor author;

  /// 关注时间
  final DateTime time;
}

/// 关注的 UP主 列表（本地持久化，主页「关注列表」入口）
class VideoFollowedAuthors {
  static const String _prefKey = 'video_followed_authors_v1';

  static final List<VideoFollowedAuthor> _items = [];

  /// 关注变化通知（数量/内容变化时自增）
  static final ValueNotifier<int> revision = ValueNotifier(0);

  static bool _loaded = false;

  static List<VideoFollowedAuthor> get items => List.unmodifiable(_items);

  static int get length => _items.length;

  static bool contains(String id) => _items.any((e) => e.author.id == id);

  static VideoFollowedAuthor? find(String id) {
    for (final e in _items) {
      if (e.author.id == id) {
        return e;
      }
    }
    return null;
  }

  static Future<void> ensureLoaded() async {
    if (_loaded) {
      return;
    }
    _loaded = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_prefKey);
      if (raw != null && raw.isNotEmpty) {
        final data = jsonDecode(raw);
        if (data is List) {
          _items.clear();
          for (final e in data) {
            if (e is Map) {
              final id = (e['id'] ?? '').toString();
              if (id.isEmpty) {
                continue;
              }
              final millis = int.tryParse((e['time'] ?? '').toString()) ?? 0;
              _items.add(VideoFollowedAuthor(
                author: VideoAuthor(
                  id: id,
                  name: (e['name'] ?? '').toString(),
                  avatar: (e['avatar'] ?? '').toString(),
                  fans: (e['fans'] ?? '').toString(),
                  likes: (e['likes'] ?? '').toString(),
                  bio: (e['bio'] ?? '').toString(),
                ),
                time: DateTime.fromMillisecondsSinceEpoch(millis),
              ));
            }
          }
        }
      }
    } catch (_) {
      // 读取失败时使用空列表
    }
    revision.value++;
  }

  static Future<void> _persist() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final data = _items
          .map((e) => {
                'id': e.author.id,
                'name': e.author.name,
                'avatar': e.author.avatar,
                'fans': e.author.fans,
                'likes': e.author.likes,
                'bio': e.author.bio,
                'time': e.time.millisecondsSinceEpoch.toString(),
              })
          .toList();
      await prefs.setString(_prefKey, jsonEncode(data));
    } catch (_) {
      // 忽略持久化失败
    }
  }

  /// 切换关注状态，返回切换后是否已关注
  static Future<bool> toggle(VideoAuthor author) async {
    await ensureLoaded();
    final idx = _items.indexWhere((e) => e.author.id == author.id);
    final bool followed;
    if (idx >= 0) {
      _items.removeAt(idx);
      followed = false;
    } else {
      _items.insert(
        0,
        VideoFollowedAuthor(author: author, time: DateTime.now()),
      );
      followed = true;
    }
    revision.value++;
    await _persist();
    return followed;
  }

  /// 已关注时更新UP主资料（昵称/头像/粉丝数/获赞/签名）
  static Future<void> update(VideoAuthor author) async {
    await ensureLoaded();
    final idx = _items.indexWhere((e) => e.author.id == author.id);
    if (idx < 0) {
      return;
    }
    final old = _items[idx];
    final merged = VideoAuthor(
      id: author.id,
      name: author.name.isNotEmpty ? author.name : old.author.name,
      avatar: author.avatar.isNotEmpty ? author.avatar : old.author.avatar,
      fans: author.fans.isNotEmpty ? author.fans : old.author.fans,
      likes: author.likes.isNotEmpty ? author.likes : old.author.likes,
      bio: author.bio.isNotEmpty ? author.bio : old.author.bio,
    );
    _items[idx] = VideoFollowedAuthor(author: merged, time: old.time);
    revision.value++;
    await _persist();
  }

  static Future<void> remove(String id) async {
    await ensureLoaded();
    final before = _items.length;
    _items.removeWhere((e) => e.author.id == id);
    if (_items.length != before) {
      revision.value++;
      await _persist();
    }
  }

  static Future<void> clear() async {
    await ensureLoaded();
    if (_items.isEmpty) {
      return;
    }
    _items.clear();
    revision.value++;
    await _persist();
  }

  /// 从 SharedPreferences 重新加载（导入用户数据后调用）
  static Future<void> reload() async {
    _loaded = false;
    _items.clear();
    await ensureLoaded();
  }
}
