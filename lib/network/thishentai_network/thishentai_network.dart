/// thisHentai（https://thishentai.org/zh-Hans/）漫画源网络层：
/// 解析首页/列表/搜索/详情/阅读页 HTML，返回 PicaComic 通用数据模型。
library;

import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:html/parser.dart' as html_parser;
import 'package:pica_comic/foundation/comic_source/comic_source.dart';
import 'package:pica_comic/network/base_comic.dart';
import 'package:pica_comic/network/res.dart';

const String kThisHentaiSourceKey = 'thishentai';
const String kThisHentaiSourceName = 'thisHentai';
const String kThisHentaiBaseUrl = 'https://thishentai.org';
const String kThisHentaiImageBase = 'https://pic.maplelogs.com';

/// 列表/详情/阅读的统一解析与请求
class ThisHentaiNetwork {
  static const String mobileUA =
      'Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) '
      'AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 '
      'Mobile/15E148 Safari/604.1';

  /// 每页展示数量
  static const int perPage = 24;

  /// 详情页缩略图每批数量
  static const int thumbChunk = 20;

  /// 阅读页图片列表缓存（comicId -> 图片地址）
  static final Map<String, List<String>> _pagesCache = {};

  static Dio _newDio() => Dio(BaseOptions(
        connectTimeout: const Duration(seconds: 8),
        receiveTimeout: const Duration(seconds: 12),
        followRedirects: true,
        maxRedirects: 4,
        validateStatus: (_) => true,
        headers: const {
          'User-Agent': mobileUA,
          'Accept':
              'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8',
          'Accept-Language': 'zh-CN,zh;q=0.9',
        },
      ));

  /// 把图片地址统一到国内可直连的镜像域名（img.thishentai.org -> pic.maplelogs.com）
  static String normalizeImageUrl(String raw) {
    var s = raw.trim();
    if (s.isEmpty) {
      return s;
    }
    if (s.startsWith('//')) {
      s = 'https:$s';
    }
    s = s.replaceFirst(RegExp(r'^https?://img\.thishentai\.org'),
        kThisHentaiImageBase);
    return s;
  }

  static Future<String?> _getHtml(String path) async {
    final dio = _newDio();
    final url = path.startsWith('http')
        ? path
        : (path.startsWith('/') ? '$kThisHentaiBaseUrl$path' : '$kThisHentaiBaseUrl/$path');
    try {
      final res = await dio
          .get<String>(url, options: Options(responseType: ResponseType.plain))
          .timeout(const Duration(seconds: 15));
      final body = res.data ?? '';
      if (res.statusCode == 200 && body.isNotEmpty) {
        return body;
      }
    } catch (_) {
      // 忽略，返回 null 由调用方处理
    }
    return null;
  }

  static String _cleanText(String? text) {
    return (text ?? '').replaceAll(RegExp(r'\s+'), ' ').trim();
  }

  /// 解析漫画卡片列表（首页/列表/搜索共用）
  static List<CustomComic> parseComics(String htmlText) {
    final doc = html_parser.parse(htmlText);
    final comics = <CustomComic>[];
    final seen = <String>{};
    for (final card in doc.querySelectorAll('div.card')) {
      String id = '';
      final onclick = card.attributes['onclick'] ?? '';
      final m = RegExp(r'/comics/(\d+)/detail').firstMatch(onclick);
      if (m != null) {
        id = m.group(1)!;
      }
      final link =
          card.querySelector('a.title-a') ?? card.querySelector('a.cov-a');
      if (id.isEmpty && link != null) {
        final mm = RegExp(r'/comics/(\d+)/detail')
            .firstMatch(link.attributes['href'] ?? '');
        if (mm != null) {
          id = mm.group(1)!;
        }
      }
      if (id.isEmpty || !seen.add(id)) {
        continue;
      }
      final img = card.querySelector('div.thumb img') ?? card.querySelector('img');
      String cover = '';
      if (img != null) {
        for (final key in const ['src', 'data-src', 'data-original', 'data-lazy-src']) {
          final v = img.attributes[key];
          if (v != null && v.trim().isNotEmpty) {
            cover = normalizeImageUrl(v);
            break;
          }
        }
      }
      final titleEl = card.querySelector('h3.title a.title-a') ?? card.querySelector('h3.title');
      var title = _cleanText(titleEl?.text);
      if (title.isEmpty) {
        title = _cleanText(card.querySelector('h3.title')?.attributes['title'] ?? img?.attributes['alt']);
      }
      if (title.isEmpty) {
        title = id;
      }
      final subEl = card.querySelector('div.sub');
      final subText = _cleanText(subEl?.text);
      int? pages;
      final pm = RegExp(r'(\d+)\s*页').firstMatch(subText);
      if (pm != null) {
        pages = int.tryParse(pm.group(1)!);
      }
      var author = '';
      final tags = <String>[];
      for (final pill in card.querySelectorAll('div.overlay a.pill')) {
        final tk = pill.attributes['data-tk'] ?? '';
        final name = _cleanText(pill.text);
        if (name.isEmpty) {
          continue;
        }
        if (tk.startsWith('artist:')) {
          if (author.isEmpty) {
            author = name;
          }
        } else {
          if (!tags.contains(name)) {
            tags.add(name);
          }
        }
      }
      comics.add(CustomComic(
        title,
        author,
        cover,
        id,
        tags,
        subText,
        kThisHentaiSourceKey,
        pages: pages,
      ));
    }
    return comics;
  }

  /// 解析总页数（分页器 data-max）
  static int parseTotalPages(String htmlText, int page) {
    try {
      final doc = html_parser.parse(htmlText);
      final jump = doc.querySelector('span.pjump');
      final max = int.tryParse(jump?.attributes['data-max'] ?? '');
      if (max != null && max > 0) {
        return max;
      }
      int result = page;
      for (final a in doc.querySelectorAll('nav.pagination a')) {
        final t = int.tryParse(_cleanText(a.text));
        if (t != null && t > result) {
          result = t;
        }
      }
      return result;
    } catch (_) {
      return page;
    }
  }

  /// 拉取列表/排序/筛选结果（query 形如 `sort=hot_desc` 或 `sort=added_desc&len=s`）
  static Future<Res<List<BaseComic>>> fetchListing({
    String? query,
    int page = 1,
  }) async {
    final q = (query == null || query.trim().isEmpty)
        ? 'sort=added_desc'
        : query.trim();
    final path = '/zh-Hans/comics?$q&per_page=$perPage&page=$page';
    final html = await _getHtml(path);
    if (html == null) {
      return const Res<List<BaseComic>>.error('加载失败，请检查网络后重试');
    }
    final comics = parseComics(html);
    final total = parseTotalPages(html, page);
    return Res<List<BaseComic>>(comics, subData: total);
  }

  /// 搜索：关键词匹配标题/作者/标签文字；点击标签进入搜索时去掉 "作者:" 等前缀
  static Future<Res<List<BaseComic>>> search(String keyword, int page) async {
    var kw = keyword.trim();
    final idx = kw.indexOf(':');
    if (idx > 0 && idx <= 3) {
      const prefixes = {
        '作者',
        '标签',
        '分类',
        '女孩',
        '男孩',
        '语言',
        '原作',
        '角色',
        '社团',
        '其他',
      };
      final prefix = kw.substring(0, idx).trim();
      if (prefixes.contains(prefix)) {
        kw = kw.substring(idx + 1).trim();
      }
    }
    if (kw.isEmpty) {
      return const Res<List<BaseComic>>([]);
    }
    final path = '/zh-Hans/comics?q=${Uri.encodeComponent(kw)}'
        '&per_page=$perPage&sort=added_desc&page=$page';
    final html = await _getHtml(path);
    if (html == null) {
      return const Res<List<BaseComic>>.error('加载失败，请检查网络后重试');
    }
    final comics = parseComics(html);
    final total = parseTotalPages(html, page);
    return Res<List<BaseComic>>(comics, subData: total);
  }

  /// 解析阅读页图片地址列表（PAGE_URLS 数组，含每页真实扩展名）
  static List<String> parseReaderPages(String htmlText) {
    final m = RegExp(r'PAGE_URLS\s*=\s*(\[[^\]]*\])').firstMatch(htmlText);
    if (m != null) {
      try {
        final data = jsonDecode(m.group(1)!);
        if (data is List) {
          final urls = <String>[];
          for (final e in data) {
            final u = normalizeImageUrl(e.toString());
            if (u.isNotEmpty) {
              urls.add(u);
            }
          }
          if (urls.isNotEmpty) {
            return urls;
          }
        }
      } catch (_) {
        // 继续用 DOM 兜底
      }
    }
    // 兜底：解析页面里已渲染的 img.page-img
    final doc = html_parser.parse(htmlText);
    final urls = <String>[];
    for (final img in doc.querySelectorAll('img.page-img')) {
      final src = img.attributes['src'] ?? '';
      final u = normalizeImageUrl(src);
      if (u.isNotEmpty) {
        urls.add(u);
      }
    }
    return urls;
  }

  /// 获取某漫画的全部阅读图片地址（带内存缓存）
  static Future<List<String>?> getPages(String id) async {
    final cached = _pagesCache[id];
    if (cached != null && cached.isNotEmpty) {
      return cached;
    }
    final html = await _getHtml('/zh-Hans/comics/$id');
    if (html == null) {
      return null;
    }
    final urls = parseReaderPages(html);
    if (urls.isEmpty) {
      return null;
    }
    _pagesCache[id] = urls;
    return urls;
  }

  /// 详情页解析结果
  static ThisHentaiComicInfo parseDetail(
      String htmlText, String id, List<String> pages) {
    final doc = html_parser.parse(htmlText);
    var title = _cleanText(doc.querySelector('h1.title')?.text);
    if (title.isEmpty) {
      final ogTitle = doc.querySelector('meta[property="og:title"]')?.attributes['content'] ?? '';
      title = _cleanText(ogTitle.split('｜').first);
    }
    if (title.isEmpty) {
      title = id;
    }
    var cover = '';
    final ogImage = doc.querySelector('meta[property="og:image"]')?.attributes['content'] ??
        doc.querySelector('meta[name="twitter:image"]')?.attributes['content'];
    if (ogImage != null && ogImage.trim().isNotEmpty) {
      cover = normalizeImageUrl(ogImage);
    } else if (pages.isNotEmpty) {
      cover = pages.first;
    }
    final metaText = _cleanText(doc.querySelector('div.meta-row')?.text);
    int totalPages = pages.length;
    final pageBadge = RegExp(r'页数：\s*(\d+)').firstMatch(metaText);
    if (pageBadge != null) {
      totalPages = int.tryParse(pageBadge.group(1)!) ?? totalPages;
    }
    if (totalPages <= 0) {
      totalPages = pages.length;
    }
    double? stars;
    final rateMatch = RegExp(r'评分：\s*([\d.]+)').firstMatch(metaText);
    if (rateMatch != null) {
      stars = double.tryParse(rateMatch.group(1)!);
    }
    // 简介
    var description = '';
    final blurb = doc.querySelector('#blurb');
    if (blurb != null) {
      final parts = <String>[];
      for (final p in blurb.querySelectorAll('p')) {
        final t = _cleanText(p.text);
        if (t.isNotEmpty) {
          parts.add(t);
        }
      }
      description = parts.isNotEmpty ? parts.join('\n') : _cleanText(blurb.text);
    }
    if (description.isEmpty) {
      description = _cleanText(doc.querySelector('meta[name="description"]')?.attributes['content']);
    }
    // 标签（div.section > h2=标签 -> div.groups > div.group）
    final tags = <String, List<String>>{};
    final groups = doc.querySelectorAll('div.section');
    for (final section in groups) {
      final h2 = _cleanText(section.querySelector('h2')?.text);
      if (h2 != '标签') {
        continue;
      }
      for (final group in section.querySelectorAll('div.group')) {
        var groupName = _cleanText(group.querySelector('.ghead')?.text);
        if (groupName.isEmpty) {
          groupName = '标签';
        }
        final list = tags.putIfAbsent(groupName, () => <String>[]);
        for (final pill in group.querySelectorAll('a.pill')) {
          final name = _cleanText(pill.text);
          if (name.isNotEmpty && !list.contains(name)) {
            list.add(name);
          }
        }
      }
      break;
    }
    final category = RegExp(r'分类：\s*([^\s]+)').firstMatch(metaText)?.group(1);
    if (category != null && category.isNotEmpty) {
      tags.putIfAbsent('分类', () => <String>[]);
      if (!tags['分类']!.contains(category)) {
        tags['分类']!.add(category);
      }
    }
    if (tags.isEmpty && description.isNotEmpty) {
      // 没解析到标签区块时至少保留来源信息
      tags['来源'] = [kThisHentaiSourceName];
    }
    var author = '';
    final artistList = tags['作者'];
    if (artistList != null && artistList.isNotEmpty) {
      author = artistList.join(' / ');
    }
    return ThisHentaiComicInfo(
      id: id,
      title: title,
      author: author,
      cover: cover,
      description: description,
      tags: tags,
      pages: totalPages,
      pageUrls: pages,
      stars: stars,
    );
  }

  /// 获取漫画详情（同时拉取阅读页图片列表用于页数/缩略图/阅读）
  static Future<Res<ComicInfoData>> fetchComicInfo(String id) async {
    final results = await Future.wait([
      _getHtml('/zh-Hans/comics/$id/detail'),
      getPages(id),
    ]);
    final html = results[0] as String?;
    final pages = (results[1] as List<String>?) ?? const <String>[];
    if (html == null) {
      return const Res<ComicInfoData>.error('加载失败，请检查网络后重试');
    }
    try {
      final info = parseDetail(html, id, pages);
      final initialThumbs = info.pageUrls.take(thumbChunk).toList();
      final maxThumbPage = info.pageUrls.isEmpty
          ? 1
          : ((info.pageUrls.length + thumbChunk - 1) ~/ thumbChunk);
      final data = ComicInfoData(
        info.title,
        info.author.isEmpty ? null : info.author,
        info.cover,
        info.description,
        info.tags,
        null,
        initialThumbs,
        (comicId, page) async {
          final all = await getPages(comicId) ?? const <String>[];
          final start = (page - 1) * thumbChunk;
          if (start >= all.length) {
            return const Res(<String>[]);
          }
          final end = (start + thumbChunk).clamp(0, all.length).toInt();
          return Res(all.sublist(start, end));
        },
        maxThumbPage,
        null,
        kThisHentaiSourceKey,
        id,
        pages: info.pages,
        stars: info.stars,
        url: '$kThisHentaiBaseUrl/zh-Hans/comics/$id/detail',
      );
      return Res(data);
    } catch (e) {
      return Res(null, errorMessage: e.toString());
    }
  }

  /// 阅读页图片列表（ComicSource.loadComicPages）
  static Future<Res<List<String>>> fetchPages(String id, String? ep) async {
    final pages = await getPages(id);
    if (pages == null || pages.isEmpty) {
      return const Res<List<String>>.error('加载失败，请检查网络后重试');
    }
    return Res(List<String>.from(pages));
  }
}

/// thisHentai 详情模型
class ThisHentaiComicInfo {
  ThisHentaiComicInfo({
    required this.id,
    required this.title,
    required this.author,
    required this.cover,
    required this.description,
    required this.tags,
    required this.pages,
    required this.pageUrls,
    this.stars,
  });

  final String id;
  final String title;
  final String author;
  final String cover;
  final String description;
  final Map<String, List<String>> tags;
  final int pages;
  final List<String> pageUrls;
  final double? stars;
}
