import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:pica_comic/pages/video_site/video_site_api.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 一条浏览记录（浏览过的帖子/播放过的视频）
class VideoHistoryEntry {
  VideoHistoryEntry({
    required this.item,
    required this.partIndex,
    required this.partTitle,
    required this.time,
  });

  final VideoItem item;

  /// 看到第几段（从 0 开始）
  final int partIndex;

  final String partTitle;

  final DateTime time;
}

/// 浏览历史（本地持久化，主页「浏览历史」入口）：打开帖子详情即记录，
/// 播放视频时额外记录看到的分段进度
class VideoHistory {
  static const String _prefKey = 'video_history_v1';

  static const int _maxEntries = 200;

  static final List<VideoHistoryEntry> _items = [];

  /// 历史变化通知（数量/内容变化时自增）
  static final ValueNotifier<int> revision = ValueNotifier(0);

  static bool _loaded = false;

  static List<VideoHistoryEntry> get items => List.unmodifiable(_items);

  static int get length => _items.length;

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
              final millis = int.tryParse((e['time'] ?? '').toString()) ?? 0;
              _items.add(VideoHistoryEntry(
                item: VideoItem(
                  path: path,
                  title: title,
                  cover: (e['cover'] ?? '').toString(),
                  date: e['date']?.toString(),
                  site: kVideoSites.contains((e['site'] ?? '').toString())
                      ? (e['site'] ?? '').toString()
                      : kVideoSite51,
                ),
                partIndex: int.tryParse((e['partIndex'] ?? '0').toString()) ?? 0,
                partTitle: (e['partTitle'] ?? '').toString(),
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
                'path': e.item.path,
                'title': e.item.title,
                'cover': e.item.cover,
                'date': e.item.date,
                'site': e.item.site,
                'partIndex': e.partIndex,
                'partTitle': e.partTitle,
                'time': e.time.millisecondsSinceEpoch.toString(),
              })
          .toList();
      await prefs.setString(_prefKey, jsonEncode(data));
    } catch (_) {
      // 忽略持久化失败
    }
  }

  /// 记录一次帖子浏览（打开详情页）：同一帖子只保留最新一条并排在最前，
  /// 已看过的视频保留原分段进度
  static Future<void> recordView(VideoItem item) async {
    await ensureLoaded();
    final oldIdx = _items.indexWhere((e) => e.item.key == item.key);
    int partIndex = 0;
    String partTitle = '';
    if (oldIdx >= 0) {
      partIndex = _items[oldIdx].partIndex;
      partTitle = _items[oldIdx].partTitle;
      _items.removeAt(oldIdx);
    }
    _items.insert(
      0,
      VideoHistoryEntry(
        item: VideoItem(
          path: item.path,
          title: item.title,
          cover: item.cover,
          date: item.date,
          site: item.site,
          authorName: item.authorName,
          authorPath: item.authorPath,
        ),
        partIndex: partIndex,
        partTitle: partTitle,
        time: DateTime.now(),
      ),
    );
    if (_items.length > _maxEntries) {
      _items.removeRange(_maxEntries, _items.length);
    }
    revision.value++;
    await _persist();
  }

  /// 记录一次观看：同一视频只保留最新一条并排在最前
  static Future<void> record(
    VideoItem item, {
    int partIndex = 0,
    String partTitle = '',
  }) async {
    await ensureLoaded();
    _items.removeWhere((e) => e.item.key == item.key);
    _items.insert(
      0,
      VideoHistoryEntry(
        item: VideoItem(
          path: item.path,
          title: item.title,
          cover: item.cover,
          date: item.date,
          site: item.site,
          authorName: item.authorName,
          authorPath: item.authorPath,
        ),
        partIndex: partIndex,
        partTitle: partTitle,
        time: DateTime.now(),
      ),
    );
    if (_items.length > _maxEntries) {
      _items.removeRange(_maxEntries, _items.length);
    }
    revision.value++;
    await _persist();
  }

  static Future<void> remove(String path, {String site = kVideoSite51}) async {
    await ensureLoaded();
    final before = _items.length;
    _items.removeWhere((e) => e.item.path == path && e.item.site == site);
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
