import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:math';

import 'package:dio/dio.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_qjs/flutter_qjs.dart';
import 'package:html/parser.dart';
import 'package:pica_comic/foundation/comic_source/comic_source.dart';
import 'package:pica_comic/foundation/cache_manager.dart';
import 'package:pica_comic/foundation/image_loader/image_recombine.dart';
import 'package:pica_comic/foundation/image_loader/script_image.dart';
import 'package:pica_comic/foundation/log.dart';
import 'package:pica_comic/network/app_dio.dart';
import 'package:pica_comic/network/cloudflare.dart';
import 'package:pica_comic/network/cookie_jar.dart';
import 'package:pica_comic/network/eh_network/eh_models.dart';
import 'package:pica_comic/network/eh_network/get_gallery_id.dart';
import 'package:pica_comic/network/hitomi_network/hitomi_models.dart';
import 'package:pica_comic/utils/extensions.dart';
import 'package:pica_comic/utils/file_type.dart';

import '../base.dart';
import '../network/eh_network/eh_main_network.dart';
import '../network/hitomi_network/image.dart';
import '../network/jm_network/jm_network.dart';
import '../network/jm_network/headers.dart';
import '../network/res.dart';

class BadRequestException {
  final String message;

  const BadRequestException(this.message);

  @override
  String toString() => message;
}

class ImageManager {
  static ImageManager? cache;

  ///用于标记正在加载的项目, 避免出现多个异步函数加载同一张图片
  static Map<String, DownloadProgress> loadingItems = {};

  /// Image cache manager for reader and download manager
  factory ImageManager() => cache ??= ImageManager._create();

  static bool get haveTask => loadingItems.isNotEmpty;

  static void clearTasks() {
    loadingItems.clear();
  }

  ImageManager._create();

  /// 规范化图片地址：去掉空白/反引号，修正协议相对地址与重复协议
  static String normalizeImageUrl(String url) {
    var s = url.trim();
    if (s.isEmpty) {
      return s;
    }
    s = s.replaceAll('`', '').trim();
    if (s.startsWith('//')) {
      s = 'https:$s';
    }
    if (s.startsWith('https:https://')) {
      s = s.substring(6);
    }
    if (s.startsWith('http:https://')) {
      s = 'https://${s.substring('http:https://'.length)}';
    }
    final m = RegExp(r'^(https?:)/{2,}(.*)$').firstMatch(s);
    if (m != null) {
      s = '${m.group(1)}//${m.group(2)}';
    }
    return s;
  }

  /// 校验缓存文件是否真的是图片（避免把 403/HTML 错误页当成图片永久缓存）
  static bool looksLikeImageFile(String? path) {
    if (path == null || path.isEmpty) {
      return false;
    }
    try {
      final file = File(path);
      if (!file.existsSync() || file.lengthSync() < 12) {
        return false;
      }
      final raf = file.openSync();
      try {
        final b = raf.readSync(16);
        if (b.length < 4) {
          return false;
        }
        // JPEG
        if (b[0] == 0xFF && b[1] == 0xD8) {
          return true;
        }
        // PNG
        if (b[0] == 0x89 && b[1] == 0x50 && b[2] == 0x4E && b[3] == 0x47) {
          return true;
        }
        // GIF
        if (b[0] == 0x47 && b[1] == 0x49 && b[2] == 0x46) {
          return true;
        }
        // WEBP: RIFF....WEBP
        if (b.length >= 12 &&
            b[0] == 0x52 &&
            b[1] == 0x49 &&
            b[2] == 0x46 &&
            b[3] == 0x46 &&
            b[8] == 0x57 &&
            b[9] == 0x45 &&
            b[10] == 0x42 &&
            b[11] == 0x50) {
          return true;
        }
        // BMP
        if (b[0] == 0x42 && b[1] == 0x4D) {
          return true;
        }
        // AVIF / HEIC: ....ftyp
        if (b.length >= 8 &&
            b[4] == 0x66 &&
            b[5] == 0x74 &&
            b[6] == 0x79 &&
            b[7] == 0x70) {
          return true;
        }
        return false;
      } finally {
        raf.closeSync();
      }
    } catch (_) {
      return false;
    }
  }

  /// 请求图片流；失败时（如防盗链 403）自动换几种请求头重试：
  /// 原请求头 -> 去掉 Referer -> 用图片域名作为 Referer
  Future<Response<ResponseBody>> _requestImageStream({
    required String url,
    dynamic data,
    String method = 'GET',
    Map<String, dynamic>? headers,
  }) async {
    final baseHeaders = <String, dynamic>{
      'user-agent': webUA,
      ...?headers,
    };
    final variants = <Map<String, dynamic>>[Map.of(baseHeaders)];
    final hasReferer =
        baseHeaders.keys.any((k) => k.toLowerCase() == 'referer');
    if (hasReferer) {
      variants.add(Map<String, dynamic>.from(baseHeaders)
        ..removeWhere((k, v) => k.toLowerCase() == 'referer'));
    }
    final uri = Uri.tryParse(url);
    if (uri != null && uri.host.isNotEmpty) {
      final withRef = Map<String, dynamic>.from(baseHeaders)
        ..removeWhere((k, v) => k.toLowerCase() == 'referer');
      withRef['referer'] = '${uri.scheme}://${uri.host}/';
      if (!hasReferer) {
        variants.add(withRef);
      }
    }
    Object? lastError;
    for (final h in variants) {
      try {
        return await dio.request<ResponseBody>(url,
            data: data,
            options: Options(
                method: method,
                headers: h,
                responseType: ResponseType.stream));
      } catch (e) {
        lastError = e;
      }
    }
    throw lastError!;
  }

  final dio = logDio(BaseOptions())
    ..interceptors.addAll([
      CookieManagerSql(SingleInstanceCookieJar.instance!),
      CloudflareInterceptor(),
    ]);

  int ehgtLoading = 0;

  /// 获取图片, 适用于没有任何限制的图片链接
  Stream<DownloadProgress> getImage(final String rawUrl,
      [Map<String, String>? headers]) async* {
    final url = normalizeImageUrl(rawUrl);
    await wait(url);
    loadingItems[url] = DownloadProgress(0, 1, url, "");
    CachingFile? caching;
    var countedEhgt = false;

    try {
      final key = url;
      var cache = await CacheManager().findCache(key);
      if (cache != null && looksLikeImageFile(cache)) {
        yield DownloadProgress(
            1, 1, url, cache, null, CacheManager().getType(key));
        loadingItems.remove(url);
        return;
      }
      if (cache != null) {
        // 缓存内容不是有效图片（例如之前保存了错误页），删除后重新下载
        await CacheManager().delete(key);
      }

      final cachingFile = await CacheManager().openWrite(key);
      caching = cachingFile;
      final savePath = cachingFile.file.path;
      yield DownloadProgress(0, 100, url, savePath);
      headers = headers ?? {};
      headers["User-Agent"] ??= webUA;
      headers["Connection"] = "Keep-Alive";
      var realUrl = url;
      if (url.contains("s.exhentai.org")) {
        // s.exhentai.org 有严格的加载限制
        realUrl = url.replaceFirst("s.exhentai.org", "ehgt.org");
      }
      if (realUrl.contains("ehgt.org")) {
        if (ehgtLoading < 3) {
          ehgtLoading++;
          countedEhgt = true;
          await Future.delayed(const Duration(milliseconds: 10));
        } else {
          while (ehgtLoading > 2) {
            await Future.delayed(const Duration(milliseconds: 200));
          }
          ehgtLoading++;
          countedEhgt = true;
        }
      }
      var dioRes = await _requestImageStream(
        url: realUrl,
        headers: headers,
      );
      if (dioRes.data == null) {
        throw Exception("Empty Data");
      }
      final imageData = BytesBuilder();
      int? expectedBytes;
      try {
        expectedBytes =
            int.parse(dioRes.data!.headers["Content-Length"]![0]) + 1;
      } catch (e) {
        //忽略
      }
      await for (var res in dioRes.data!.stream) {
        imageData.add(res);
        await cachingFile.writeBytes(res);
        var progress = DownloadProgress(imageData.length,
            (expectedBytes ?? imageData.length + 1), url, savePath);
        yield progress;
        loadingItems[url] = progress;
      }
      await cachingFile.close();
      var ext = getExt(dioRes);
      CacheManager().setType(key, ext);
      var length = imageData.length;
      yield DownloadProgress(
        length,
        length,
        url,
        savePath,
        imageData.takeBytes(),
        ext,
      );
    } catch (e, s) {
      caching?.cancel();
      log("$e\n$s", "Network", LogLevel.error);
      if (e is DioException && e.type == DioExceptionType.badResponse) {
        var statusCode = e.response?.statusCode;
        if (statusCode != null && statusCode >= 400 && statusCode < 500) {
          throw BadRequestException(e.message.toString());
        }
      }
      rethrow;
    } finally {
      if (countedEhgt) {
        ehgtLoading--;
      }
      // Also runs when the listener cancels: drop the partial file.
      caching?.cancel();
      loadingItems.remove(url);
    }
  }

  Stream<DownloadProgress> getEhImageNew(
      final Gallery gallery, final int page) async* {
    final galleryLink = gallery.link;
    final cacheKey = "$galleryLink$page";
    final gid = getGalleryId(galleryLink);

    // check whether this image is loading
    await wait(cacheKey);
    loadingItems[cacheKey] = DownloadProgress(0, 1, cacheKey, "");

    CachingFile? caching;

    try {
      final key = cacheKey;
      var cache = await CacheManager().findCache(key);
      if (cache != null) {
        yield DownloadProgress(
            1, 1, key, cache, null, CacheManager().getType(key));
        loadingItems.remove(key);
        return;
      }

      final cachingFile = await CacheManager().openWrite(key);
      caching = cachingFile;
      final savePath = cachingFile.file.path;
      yield DownloadProgress(0, 100, key, savePath);

      final options = BaseOptions(
          followRedirects: true,
          connectTimeout: const Duration(seconds: 8),
          receiveTimeout: const Duration(seconds: 20),
          headers: {"user-agent": webUA, "cookie": EhNetwork().cookiesStr});

      var dio = logDio(options);

      // Get imgKey
      final readerLink =
          (await EhNetwork().getReaderLink(galleryLink, page)).data;

      Future<void> getShowKey() async {
        while (gallery.auth!["showKey"] == "loading") {
          await Future.delayed(const Duration(milliseconds: 100));
        }
        if (gallery.auth!["showKey"] != null ||
            gallery.auth!["mpvKey"] != null) {
          return;
        }
        gallery.auth!["showKey"] = "loading";
        try {
          var res = await EhNetwork().request(readerLink);

          var html = parse(res.data);
          var script = html
              .querySelectorAll("script")
              .firstWhereOrNull((element) => element.text.contains("showkey"));
          if (script != null) {
            var match = RegExp(r'showkey="(.*?)"').firstMatch(script.text);
            final showKey = match!.group(1)!;
            gallery.auth!["showKey"] = showKey;
          } else {
            final script = html
                .querySelectorAll("script")
                .firstWhereOrNull((element) => element.text.contains("mpvkey"))
                ?.text;
            if (script == null) {
              throw Exception("Failed to get showKey or mpvkey");
            }
            var mpvKey = script
                .split(";")
                .firstWhere((element) => element.contains("mpvkey"));
            gallery.auth!["mpvKey"] = mpvKey.removeAllBlank
                .replaceFirst("varmpvkey=", "")
                .replaceAll('"', "");
            var imageListScript = script
                .split(";")
                .firstWhere((element) => element.contains("imagelist"))
                .removeAllBlank
                .replaceFirst("varimagelist=", "");
            gallery.auth!["imgKey"] =
                jsonDecode(imageListScript).map((e) => e["k"]).join(",");
            gallery.auth!.remove("showKey");
          }
        } catch (e) {
          gallery.auth!.remove("showKey");
          rethrow;
        }
      }

      await getShowKey();
      assert(
          gallery.auth?["showKey"] != null || gallery.auth?["mpvKey"] != null);

      yield DownloadProgress(0, 100, cacheKey, savePath);

      Response<ResponseBody>? res;

      var imgKey = readerLink.split('/')[4];

      int totalBytes = 0;
      final data = BytesBuilder();

      if (gallery.auth?["mpvKey"] != null) {
        Future<(String image, String nl)> getImageFromApi([String? nl]) async {
          Res<String>? apiRes = await EhNetwork().apiRequest({
            "gid": int.parse(gid),
            "imgkey": gallery.auth!["imgKey"]!.split(',')[page - 1],
            "method": "imagedispatch",
            "page": page,
            "mpvkey": gallery.auth!["mpvKey"],
            if (nl != null) "nl": nl
          });
          var apiJson = const JsonDecoder().convert(apiRes.data);
          return (apiJson["i"].toString(), apiJson["s"].toString());
        }

        var (image, nl) = await getImageFromApi();
        int retryTimes = 0;
        while (res == null) {
          try {
            if (image == "") {
              throw "empty url";
            }
            res = await dio.get<ResponseBody>(image,
                options: Options(responseType: ResponseType.stream));
            if (res.data!.headers["Content-Type"]?[0] ==
                    "text/html; charset=UTF-8" ||
                res.data!.headers["content-type"]?[0] ==
                    "text/html; charset=UTF-8") {
              throw ImageExceedError();
            }
          } catch (e) {
            retryTimes++;
            if (retryTimes == 4) {
              throw "Failed to load image.\nMaximum number of retries reached.";
            }
            (image, nl) = await getImageFromApi(nl);
          }
        }
      } else {
        Future<(String, String, String?)> getImageFromApi() async {
          // get image url through api
          Res<String>? apiRes = await EhNetwork().apiRequest({
            "gid": int.parse(gid),
            "imgkey": imgKey,
            "method": "showpage",
            "page": page,
            "showkey": gallery.auth!["showKey"]
          });

          if (apiRes.error && apiRes.errorMessage!.contains("handshake")) {
            throw "Failed to make api request.\n"
                "This may be due to too frequent requests.\n"
                "Try to wait for some time and retry.";
          }

          var apiJson = const JsonDecoder().convert(apiRes.data);

          var i6 = apiJson["i6"] as String;

          RegExp regex = RegExp(r"nl\('(.+?)'\)");
          var nl = regex.firstMatch(i6)?.group(1);

          var originImage = i6.split("<a href=\"").last.split("\">").first;

          var image = apiJson["i3"] as String;

          image = image.substring(
              image.indexOf("src=\"") + 5, image.indexOf("\" style"));

          return (image, originImage, nl);
        }

        Future<(String, String, String?)> getImageFromHtml() async {
          var res = await EhNetwork().request(readerLink);
          if (res.error) {
            throw res.errorMessage ?? "error";
          } else {
            var document = parse(res.data);
            var image =
                document.querySelector("div#i3 > a > img")?.attributes["src"];
            var nl = document
                .querySelector("div#i6 > div > a#loadfail")
                ?.attributes["onclick"]
                ?.split('\'')
                .firstWhereOrNull((element) => element.contains('-'));
            var originImage = document
                    .querySelectorAll("div#i6 > div > a")
                    .firstWhereOrNull(
                        (element) => element.text.contains("original"))
                    ?.attributes["href"] ??
                "";
            return (image ?? "", originImage, nl);
          }
        }

        String image, originImage;
        String? nl;

        try {
          (image, originImage, nl) = await getImageFromApi();
        } catch (e) {
          (image, originImage, nl) = await getImageFromHtml();
        }

        if (image.contains("509.gif")) {
          throw ImageExceedError();
        }

        if (appdata.settings[29] == "1" && originImage.isURL) {
          image = originImage;
        }

        int retryTimes = 0;
        var currentBytes = 0;

        while (true) {
          try {
            data.clear();
            cachingFile.reset();
            if (image == "") {
              throw "empty url";
            }
            res = await dio.get<ResponseBody>(image,
                options: Options(responseType: ResponseType.stream));
            if (res.data!.headers["Content-Type"]?[0] ==
                    "text/html; charset=UTF-8" ||
                res.data!.headers["content-type"]?[0] ==
                    "text/html; charset=UTF-8") {
              throw ImageExceedError();
            }
            var stream = res.data!.stream;
            int? expectedBytes;
            try {
              expectedBytes =
                  int.parse(res.data!.headers["Content-Length"]![0]);
            } catch (e) {
              try {
                expectedBytes =
                    int.parse(res.data!.headers["content-length"]![0]);
              } finally {}
            }

            await for (var b in stream) {
              await cachingFile.writeBytes(b);
              currentBytes += b.length;
              data.add(b);
              var progress = DownloadProgress(
                currentBytes,
                expectedBytes + 1,
                cacheKey,
                savePath,
              );
              yield progress;
              loadingItems[cacheKey] = progress;
            }
            totalBytes = currentBytes;
            break;
          } catch (e) {
            retryTimes++;
            if (retryTimes == 4) {
              throw "Failed to load image.\nMaximum number of retries reached.";
            }
            if (nl == null) {
              rethrow;
            }
            var (newImage, newNl) = await EhNetwork().getImageLinkWithNL(
                getGalleryId(galleryLink), imgKey, page, nl);
            image = newImage;
            if (kDebugMode) {
              print("Get new image: $image, new nl $newNl");
            }
            if (newNl != null) {
              nl = newNl;
            }
          }
        }
      }

      await cachingFile.close();
      var bytes = data.takeBytes();
      var ext = detectFileType(bytes).ext.replaceFirst(('.'), '');
      CacheManager().setType(key, ext);
      yield DownloadProgress(
        totalBytes,
        totalBytes,
        cacheKey,
        savePath,
        bytes,
        ext,
      );
    } catch (e, s) {
      caching?.cancel();
      LogManager.addLog(LogLevel.error, "Network", "$e\n$s");
      if (e is DioException && e.type == DioExceptionType.badResponse) {
        var statusCode = e.response?.statusCode;
        if (statusCode != null && statusCode >= 400 && statusCode < 500) {
          throw BadRequestException(e.message.toString());
        }
      }
      rethrow;
    } finally {
      // Also runs when the listener cancels: drop the partial file.
      caching?.cancel();
      loadingItems.remove(cacheKey);
    }
  }

  ///为Hitomi设计的图片加载函数
  ///
  /// 使用hash标识图片
  Stream<DownloadProgress> getHitomiImage(
      HitomiFile image, String galleryId) async* {
    await wait(image.hash);
    loadingItems[image.hash] = DownloadProgress(0, 1, image.hash, "");
    CachingFile? caching;

    try {
      final key = image.hash;
      var cache = await CacheManager().findCache(key);
      if (cache != null) {
        yield DownloadProgress(
            1, 1, key, cache, null, CacheManager().getType(key));
        loadingItems.remove(key);
        return;
      }

      final cachingFile = await CacheManager().openWrite(key);
      caching = cachingFile;
      final savePath = cachingFile.file.path;
      yield DownloadProgress(0, 100, key, savePath);

      final gg = GG();
      var url = await gg.urlFromUrlFromHash(galleryId, image, 'webp', null);
      int l;
      for (l = url.length - 1; l >= 0; l--) {
        if (url[l] == '.') {
          break;
        }
      }
      var dio = logDio();
      dio.options.headers = {
        "User-Agent": webUA,
        "Referer": "https://hitomi.la/reader/$galleryId.html"
      };

      var res = await dio.get<ResponseBody>(url,
          options: Options(responseType: ResponseType.stream));
      var stream = res.data!.stream;
      int? expectedBytes;
      try {
        expectedBytes = int.parse(res.data!.headers["Content-Length"]![0]);
      } catch (e) {
        try {
          expectedBytes = int.parse(res.data!.headers["content-length"]![0]);
        } catch (e) {
          //忽视
        }
      }
      var currentBytes = 0;
      final data = BytesBuilder();
      await for (var b in stream) {
        data.add(b);
        await cachingFile.writeBytes(b);
        currentBytes += b.length;
        var progress = DownloadProgress(
            currentBytes, (expectedBytes ?? currentBytes + 1), url, savePath);
        yield progress;
        loadingItems[image.hash] = progress;
      }
      await cachingFile.close();
      var ext = getExt(res);
      CacheManager().setType(key, ext);
      yield DownloadProgress(
          currentBytes, currentBytes, url, savePath, data.takeBytes(), ext);
    } catch (e) {
      caching?.cancel();
      if (e is DioException && e.type == DioExceptionType.badResponse) {
        var statusCode = e.response?.statusCode;
        if (statusCode != null && statusCode >= 400 && statusCode < 500) {
          throw BadRequestException(e.message.toString());
        }
      }
      rethrow;
    } finally {
      // Also runs when the listener cancels: drop the partial file.
      caching?.cancel();
      loadingItems.remove(image.hash);
    }
  }

  ///获取禁漫图片, 如果缓存中没有, 则尝试下载
  Stream<DownloadProgress> getJmImage(String url, Map<String, String>? headers,
      {required String epsId,
      required String scrambleId,
      required String bookId}) async* {
    bookId = bookId.replaceAll(RegExp(r"\..+"), "");
    final urlWithoutParam = url.replaceAll(RegExp(r"\?.+"), "");
    await wait(urlWithoutParam);
    loadingItems[urlWithoutParam] = DownloadProgress(0, 1, url, "");
    CachingFile? caching;

    try {
      final key = urlWithoutParam;
      var cache = await CacheManager().findCache(key);
      if (cache != null) {
        yield DownloadProgress(1, 1, url, cache);
        loadingItems.remove(url);
        return;
      }

      final cachingFile = await CacheManager().openWrite(key);
      caching = cachingFile;
      final savePath = cachingFile.file.path;
      yield DownloadProgress(0, 1, url, savePath);

      var dio = logDio();

      final received = BytesBuilder();
      String? ext;
      try {
        var res = await dio.get<ResponseBody>(url,
            options: Options(
                responseType: ResponseType.stream, headers: getImgHeaders()));
        ext = getExt(res);
        var stream = res.data!.stream;
        await for (var b in stream) {
          //不直接写入文件, 因为需要对图片进行重组, 处理完成后再写入
          received.add(b);
          //构建虚假的进度条, 因为无法获取jm文件大小
          var total = max(1 << 20, received.length + 1);
          var progress = DownloadProgress(received.length, total, url, savePath);
          yield progress;
          loadingItems[urlWithoutParam] = progress;
        }
      } catch (e) {
        rethrow;
      }
      var bytes = received.takeBytes();
      var progress = DownloadProgress(
        bytes.length,
        (bytes.length / 0.75).toInt(),
        url,
        savePath,
      );
      yield progress;
      loadingItems[urlWithoutParam] = progress;
      if (url.split('.').last != "gif") {
        bytes = await startRecombineAndWriteImage(
            bytes, epsId, scrambleId, bookId, savePath);
      }
      await cachingFile.writeBytes(bytes);
      await cachingFile.close();
      CacheManager().setType(key, ext);
      progress = DownloadProgress(
        bytes.length,
        bytes.length,
        url,
        savePath,
        bytes,
        ext,
      );
      yield progress;
    } catch (e) {
      caching?.cancel();
      if (e is DioException && e.type == DioExceptionType.badResponse) {
        var statusCode = e.response?.statusCode;
        if (statusCode != null && statusCode >= 400 && statusCode < 500) {
          throw BadRequestException(e.message.toString());
        }
      }
      rethrow;
    } finally {
      // Also runs when the listener cancels: drop the partial file.
      caching?.cancel();
      loadingItems.remove(urlWithoutParam);
    }
  }

  Stream<DownloadProgress> getCustomImage(
      String rawUrl, String comicId, String epId, String sourceKey) async* {
    final url = normalizeImageUrl(rawUrl);
    final source = ComicSource.find(sourceKey) ??
        (throw "Unknown Comic Source $sourceKey");
    final config = source.getImageLoadingConfig == null
        ? <String, dynamic>{}
        : await source.getImageLoadingConfig!(url, comicId, epId);
    final script = config['modifyImage'];
    if (script != null && script is! String) {
      throw 'Invalid Config: onImageLoad.modifyImage must be a string';
    }
    var cacheKey = "$sourceKey$comicId$epId$url";
    if (script != null) {
      // Do not reuse images cached before script processing was supported.
      cacheKey += ':modifyImage:${md5.convert(utf8.encode(script as String))}';
    }
    CachingFile? caching;

    try {
      await wait(cacheKey);
      loadingItems[cacheKey] = DownloadProgress(0, 1, cacheKey, "");
      var cache = await CacheManager().findCache(cacheKey);
      if (cache != null && looksLikeImageFile(cache)) {
        yield DownloadProgress(
            1, 1, cacheKey, cache, null, CacheManager().getType(cacheKey));
        return;
      }
      if (cache != null) {
        await CacheManager().delete(cacheKey);
      }
      caching = await CacheManager().openWrite(cacheKey);
      final savePath = caching.file.path;

      var res = await _requestImageStream(
          url: normalizeImageUrl((config['url'] ?? url).toString()),
          data: config['data'],
          method: config['method'] ?? 'GET',
          headers: config['headers'] is Map
              ? Map<String, dynamic>.from(config['headers'] as Map)
              : null);

      final imageData = BytesBuilder();

      int? expectedBytes = res.data!.contentLength;
      if (expectedBytes == -1) {
        expectedBytes = null;
      }

      bool shouldModifyData = config['onResponse'] != null || script != null;

      await for (var data in res.data!.stream) {
        if (!shouldModifyData) {
          await caching.writeBytes(data);
        }
        imageData.add(data);
        var progress = DownloadProgress(
          imageData.length,
          shouldModifyData
              ? max(expectedBytes ?? 0, imageData.length + 1)
              : (expectedBytes ?? imageData.length + 1),
          url,
          savePath,
        );
        yield progress;
        loadingItems[cacheKey] = progress;
      }

      Uint8List? result;

      if (shouldModifyData) {
        var data = imageData.toBytes();
        imageData.clear();
        if (config['onResponse'] != null) {
          final callback = config['onResponse'] as JSInvokable;
          dynamic response = callback([data]);
          if (response is Future) response = await response;
          if (response is! Uint8List) {
            throw "Invalid Config: onImageLoad.onResponse return invalid type\n"
                "Expected: Uint8List(ArrayBuffer)\n"
                "Got: ${response.runtimeType}";
          }
          data = response;
        }
        if (script != null) {
          data = await modifyImageWithScript(data, script as String);
        }
        result = data;
        await caching.writeBytes(data);
      }

      var ext = script != null ? 'png' : getExt(res);
      CacheManager().setType(cacheKey, ext);
      await caching.close();
      var length = result?.length ?? imageData.length;
      yield DownloadProgress(
        length,
        length,
        url,
        savePath,
        result ?? imageData.takeBytes(),
        ext,
      );
    } catch (e) {
      caching?.cancel();
      if (e is DioException && e.type == DioExceptionType.badResponse) {
        var statusCode = e.response?.statusCode;
        if (statusCode != null && statusCode >= 400 && statusCode < 500) {
          throw BadRequestException(e.message.toString());
        }
      }
      rethrow;
    } finally {
      // Also runs when the listener cancels: drop the partial file.
      caching?.cancel();
      (config['onResponse'] as JSInvokable?)?.free();
      loadingItems.remove(cacheKey);
    }
  }

  Future<void> wait(String cacheKey) {
    int timeout = 50;
    return Future.doWhile(() async {
      await Future.delayed(const Duration(milliseconds: 300));
      timeout--;
      if (timeout == 0) {
        loadingItems.remove(cacheKey);
        return false;
      }
      return loadingItems[cacheKey] != null;
    });
  }

  Stream<DownloadProgress> getCustomThumbnail(String rawUrl, String sourceKey,
      [Map<String, String>? headers]) async* {
    final url = normalizeImageUrl(rawUrl);
    var cacheKey = "$sourceKey$url";
    await wait(cacheKey);
    loadingItems[cacheKey] = DownloadProgress(0, 1, cacheKey, "");

    var cache = await CacheManager().findCache(cacheKey);
    if (cache != null && looksLikeImageFile(cache)) {
      yield DownloadProgress(1, 1, cacheKey, cache);
      loadingItems.remove(cacheKey);
      return;
    }
    if (cache != null) {
      await CacheManager().delete(cacheKey);
    }

    CachingFile? caching;

    var source = ComicSource.find(sourceKey) ??
        (throw "Unknown Comic Source $sourceKey");

    try {
      Map<String, dynamic> config;

      if (source.getThumbnailLoadingConfig == null) {
        config = {};
      } else {
        config = await source.getThumbnailLoadingConfig!(url);
      }

      config['headers'] ??= headers;

      caching = await CacheManager().openWrite(cacheKey);
      final savePath = caching.file.path;

      var res = await _requestImageStream(
          url: normalizeImageUrl((config['url'] ?? url).toString()),
          data: config['data'],
          method: config['method'] ?? 'GET',
          headers: config['headers'] is Map
              ? Map<String, dynamic>.from(config['headers'] as Map)
              : null);

      final imageData = BytesBuilder();

      int? expectedBytes = res.data!.contentLength;
      if (expectedBytes == -1) {
        expectedBytes = null;
      }

      bool shouldModifyData = config['onResponse'] != null;

      await for (var data in res.data!.stream) {
        if (!shouldModifyData) {
          await caching.writeBytes(data);
        }
        imageData.add(data);
        var progress = DownloadProgress(imageData.length,
            expectedBytes ?? (imageData.length + 1), url, savePath);
        yield progress;
        loadingItems[cacheKey] = progress;
      }

      Uint8List? result;

      if (shouldModifyData) {
        var data = (config['onResponse'] as JSInvokable)(imageData.toBytes());
        imageData.clear();
        if (data is! Uint8List) {
          throw "Invalid Config: onImageLoad.onResponse return invalid type\n"
              "Expected: Uint8List(ArrayBuffer)\n"
              "Got: ${data.runtimeType}";
        }
        result = data;
        await caching.writeBytes(data);
      }

      await caching.close();
      yield DownloadProgress(
          1, 1, url, savePath, result ?? imageData.takeBytes());
    } catch (e) {
      Log.error("Network", "Failed to load a image:\nUrl:$url\nError:$e");
      caching?.cancel();
      if (e is DioException && e.type == DioExceptionType.badResponse) {
        var statusCode = e.response?.statusCode;
        if (statusCode != null && statusCode >= 400 && statusCode < 500) {
          throw BadRequestException(e.message.toString());
        }
      }
      rethrow;
    } finally {
      // Also runs when the listener cancels: drop the partial file.
      caching?.cancel();
      loadingItems.remove(cacheKey);
    }
  }

  Future<File?> getFile(String key) async {
    var cache = await CacheManager().findCache(key);
    if (cache != null) {
      return File(cache);
    }
    return null;
  }

  Future<void> clear() async {
    await CacheManager().clear();
  }

  Future<bool> find(String key) async {
    return await CacheManager().findCache(key) != null;
  }

  Future<void> delete(String key) async {
    await CacheManager().delete(key);
  }

  String? getExt(Response res) {
    String? ext;
    var url = res.realUri.toString();
    var contentType =
        (res.headers["Content-Type"] ?? res.headers["content-type"])?[0];
    if (contentType != null) {
      ext = switch (contentType) {
        "image/jpeg" => "jpg",
        "image/png" => "png",
        "image/gif" => "gif",
        "image/webp" => "webp",
        _ => null
      };
    }
    ext ??= url.split('.').last;
    if (!["jpg", "jpeg", "png", "gif", "webp"].contains(ext)) {
      ext = "jpg";
      LogManager.addLog(
          LogLevel.warning,
          "ImageManager",
          "Unknown image extension: \n"
              "Content-Type: $contentType\n"
              "URL: $url");
    }
    return ext;
  }
}

class DownloadProgress {
  final int _currentBytes;
  final int _expectedBytes;
  final String url;
  final String savePath;
  final Uint8List? data;
  final String? ext;

  int get currentBytes => _currentBytes;

  int get expectedBytes => _expectedBytes;

  bool get finished => _currentBytes == _expectedBytes;

  const DownloadProgress(
      this._currentBytes, this._expectedBytes, this.url, this.savePath,
      [this.data, this.ext]);

  File getFile() => File(savePath);
}

class ImageExceedError extends Error {
  @override
  String toString() => "Maximum image loading limit reached.";
}
