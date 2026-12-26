import 'dart:convert';

import 'package:pica_comic/pages/video_site/video_favorites.dart';
import 'package:pica_comic/pages/video_site/video_followed_authors.dart';
import 'package:pica_comic/pages/video_site/video_history.dart';
import 'package:pica_comic/pages/video_site/video_site_api.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 视频功能数据备份（导出/导入用户数据时一并带上）：
/// 浏览历史、视频收藏、关注作者、视频站点线路/分类记忆
class VideoDataBackup {
  static const List<String> prefKeys = [
    'video_history_v1',
    'video_favorites_v1',
    'video_followed_authors_v1',
    'video_site_base_url',
    'video_site_base_url_videohj',
    'video_site_entry_index',
    'video_site_entry_index_videohj',
    'video_site_last_site',
  ];

  /// 导出为 JSON 字符串
  static Future<String> exportJson() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final data = <String, dynamic>{};
      for (final key in prefKeys) {
        final value = prefs.get(key);
        if (value != null) {
          data[key] = value;
        }
      }
      return jsonEncode({
        'version': 1,
        'exportedAt': DateTime.now().toIso8601String(),
        'prefs': data,
      });
    } catch (_) {
      return jsonEncode({'version': 1, 'prefs': {}});
    }
  }

  /// 从 JSON 字符串导入，并刷新内存中的视频数据
  static Future<bool> importJson(String raw) async {
    try {
      final data = jsonDecode(raw);
      if (data is! Map) {
        return false;
      }
      final prefsMap = data['prefs'];
      if (prefsMap is! Map) {
        return false;
      }
      final prefs = await SharedPreferences.getInstance();
      for (final key in prefKeys) {
        if (!prefsMap.containsKey(key)) {
          continue;
        }
        final value = prefsMap[key];
        if (value is String) {
          await prefs.setString(key, value);
        } else if (value is int) {
          await prefs.setInt(key, value);
        } else if (value is bool) {
          await prefs.setBool(key, value);
        } else if (value is double) {
          await prefs.setDouble(key, value);
        } else if (value is List) {
          await prefs.setStringList(
              key, value.map((e) => e.toString()).toList());
        }
      }
      await VideoHistory.reload();
      await VideoFavorites.reload();
      await VideoFollowedAuthors.reload();
      await VideoSiteState.reload();
      return true;
    } catch (_) {
      return false;
    }
  }
}
