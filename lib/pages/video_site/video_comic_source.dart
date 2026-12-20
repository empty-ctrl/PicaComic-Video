/// 把视频站接入主页搜索的「目标」选项：
/// - 51视频（key: video51）、海角网（key: videohj）
/// - 直接搜索（或聚合搜索里点开对应站点的搜索卡片）→ 原生 [VideoListPage] 网格结果页；
/// - 聚合搜索（分开展示 / 合并展示）→ 通过 loadPage 返回 CustomComic，点击进入视频详情页。
library;

import 'package:flutter/material.dart';
import 'package:pica_comic/components/components.dart';
import 'package:pica_comic/foundation/app.dart';
import 'package:pica_comic/foundation/comic_source/comic_source.dart';
import 'package:pica_comic/network/base_comic.dart';
import 'package:pica_comic/network/res.dart';
import 'package:pica_comic/pages/comic_page.dart';
import 'package:pica_comic/pages/video_site/video_detail_page.dart';
import 'package:pica_comic/pages/video_site/video_list_page.dart';
import 'package:pica_comic/pages/video_site/video_site_api.dart';
import 'package:pica_comic/pages/video_site/video_widgets.dart';
import 'package:pica_comic/utils/translations.dart';

const String kVideo51SourceKey = kVideoSite51;
const String kVideo51SourceName = '51视频';
const String kVideoHjSourceKey = kVideoSiteHj;
const String kVideoHjSourceName = '海角网';

String _siteLabel(String site) =>
    site == kVideoHjSourceKey ? kVideoHjSourceName : kVideo51SourceName;

/// 搜索结果页：复用通用视频列表页（原生网格 + 触底加载）
class VideoSearchPage extends StatelessWidget {
  const VideoSearchPage({
    super.key,
    required this.keyword,
    this.site = kVideoSite51,
  });

  final String keyword;

  final String site;

  @override
  Widget build(BuildContext context) {
    final sanitized = VideoSiteApi.normalizeSearchKeyword(keyword, site: site);
    if (sanitized.isEmpty) {
      return Scaffold(
        appBar: Appbar(
          title: Text(
              '${_siteLabel(site)} · 搜索：@k'.tlParams({'k': keyword})),
        ),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Text(
              '关键词仅支持中文、字母和数字'.tl,
              textAlign: TextAlign.center,
              style: TextStyle(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        ),
      );
    }
    return VideoListPage(
      title: '${_siteLabel(site)} · 搜索：@k'.tlParams({'k': sanitized}),
      loader: (page) => VideoSiteApi.fetchSearchListing(
          keyword: keyword, page: page, site: site),
    );
  }
}

/// 聚合搜索里使用的卡片（适配分开展示的 140x200 卡片与合并展示的网格）
class VideoSearchTile extends StatelessWidget {
  const VideoSearchTile({
    super.key,
    required this.comic,
    this.site = kVideoSite51,
  });

  final BaseComic comic;

  /// 所属站点（决定 sourceKey 与详情页站点）
  final String site;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final path = comic.id;
    final sourceKey = site == kVideoHjSourceKey
        ? kVideoHjSourceKey
        : kVideo51SourceKey;
    return InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: () {
        // 统一用主页导航器打开 ComicPage，再走 comicPageBuilder → VideoDetailPage
        final navContext = App.mainNavigatorKey?.currentContext;
        if (navContext != null) {
          navContext.to(() => ComicPage(
                sourceKey: sourceKey,
                id: path,
                cover: comic.cover,
              ));
        } else {
          context.to(() => ComicPage(
                sourceKey: sourceKey,
                id: path,
                cover: comic.cover,
              ));
        }
      },
      child: LayoutBuilder(
        builder: (context, constraints) {
          // 卡片高度较小时（放宽/缩放模式）不显示日期，避免文字溢出
          final showDate = comic.subTitle.isNotEmpty && constraints.maxHeight >= 110;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: SizedBox(
                    width: double.infinity,
                    height: double.infinity,
                    child: VideoCover(url: comic.cover, iconSize: 24, site: site),
                  ),
                ),
              ),
              const SizedBox(height: 5),
              Text(
                comic.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12.5,
                  height: 1.25,
                  fontWeight: FontWeight.w500,
                  color: scheme.onSurface,
                ),
              ),
              if (showDate)
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Text(
                    comic.subTitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 10.5, color: scheme.outline),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

Future<Res<List<BaseComic>>> _videoSearch(
  String keyword,
  int page,
  List<String> options,
  String site,
) async {
  final sanitized = VideoSiteApi.normalizeSearchKeyword(keyword, site: site);
  if (sanitized.isEmpty) {
    return const Res<List<BaseComic>>(<BaseComic>[], subData: 1);
  }
  final listing = await VideoSiteApi.fetchSearchListing(
      keyword: keyword, page: page, site: site);
  if (listing == null) {
    return Res<List<BaseComic>>.error('加载失败，请检查网络后重试'.tl);
  }
  final sourceKey =
      site == kVideoHjSourceKey ? kVideoHjSourceKey : kVideo51SourceKey;
  final comics = <BaseComic>[
    for (final item in listing.items)
      CustomComic(
        item.title,
        item.displayDate,
        item.cover,
        item.path,
        const [],
        '',
        sourceKey,
      ),
  ];
  return Res<List<BaseComic>>(comics, subData: listing.totalPages);
}

/// 构造一个内嵌视频站搜索源（不读取漫画源文件，随应用启动自动注册）
ComicSource _buildVideoSource(String site) {
  final key = site == kVideoHjSourceKey ? kVideoHjSourceKey : kVideo51SourceKey;
  return ComicSource.named(
    name: _siteLabel(site),
    key: key,
    filePath: 'embedded',
    explorePages: const [],
    enableTagsTranslate: false,
    veneraSettings: const {},
    searchPageData: SearchPageData.named(
      loadPage: (keyword, page, options) =>
          _videoSearch(keyword, page, options, site),
      overrideSearchResultBuilder: (keyword, options) =>
          VideoSearchPage(keyword: keyword, site: site),
    ),
    comicPageBuilder: (context, id, cover) => VideoDetailPage(
      item: VideoItem(
        path: id,
        title: '',
        cover: cover ?? '',
        site: site,
      ),
    ),
    comicTileBuilderOverride: (context, comic, options) =>
        VideoSearchTile(comic: comic, site: site),
  );
}

/// 内置的视频源：51视频
final ComicSource video51Source = _buildVideoSource(kVideoSite51);

/// 内置的视频源：海角网
final ComicSource videoHjSource = _buildVideoSource(kVideoSiteHj);
