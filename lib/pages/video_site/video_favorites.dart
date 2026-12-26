import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:pica_comic/pages/video_site/video_site_api.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 视频收藏（本地持久化，主页入口 + 视频详情页收藏按钮）
class VideoFavorites {
  static const String _prefKey = 'video_favorites_v1';

  static final List<VideoItem> _items = [];

  /// 收藏变化通知（数量/内容变化时自增）
  static final ValueNotifier<int> revision = ValueNotifier(0);

  static bool _loaded = false;

  static List<VideoItem> get items => List.unmodifiable(_items);

  static int get length => _items.length;

  static bool contains(String path, {String site = kVideoSite51}) =>
      _items.any((e) => e.path == path && e.site == site);

  static bool containsItem(VideoItem item) =>
      _items.any((e) => e.key == item.key);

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
              final path = (e['path'] ?? '').toString();
              final title = (e['title'] ?? '').toString();
              if (path.isEmpty) {
                continue;
              }
              final site = (e['site'] ?? '').toString();
              _items.add(VideoItem(
                path: path,
                title: title,
                cover: (e['cover'] ?? '').toString(),
                date: e['date']?.toString(),
                site: kVideoSites.contains(site) ? site : kVideoSite51,
                authorName: e['authorName']?.toString(),
                authorPath: e['authorPath']?.toString(),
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
                'path': e.path,
                'title': e.title,
                'cover': e.cover,
                'date': e.date,
                'site': e.site,
                if (e.authorName != null) 'authorName': e.authorName,
                if (e.authorPath != null) 'authorPath': e.authorPath,
              })
          .toList();
      await prefs.setString(_prefKey, jsonEncode(data));
    } catch (_) {
      // 忽略持久化失败
    }
  }

  /// 切换收藏状态，返回切换后是否已收藏
  static Future<bool> toggle(VideoItem item) async {
    await ensureLoaded();
    final idx = _items.indexWhere((e) => e.key == item.key);
    final bool fav;
    if (idx >= 0) {
      _items.removeAt(idx);
      fav = false;
    } else {
      _items.insert(
        0,
        VideoItem(
          path: item.path,
          title: item.title,
          cover: item.cover,
          date: item.date,
          site: item.site,
          authorName: item.authorName,
          authorPath: item.authorPath,
        ),
      );
      fav = true;
    }
    revision.value++;
    await _persist();
    return fav;
  }

  static Future<void> remove(String path, {String site = kVideoSite51}) async {
    await ensureLoaded();
    final before = _items.length;
    _items.removeWhere((e) => e.path == path && e.site == site);
    if (_items.length != before) {
      revision.value++;
      await _persist();
    }
  }

  static Future<void> removeItem(VideoItem item) async {
    await ensureLoaded();
    final before = _items.length;
    _items.removeWhere((e) => e.key == item.key);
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
