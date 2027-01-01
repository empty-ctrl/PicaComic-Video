import 'package:pica_comic/foundation/comic_source/comic_source.dart';
import 'package:pica_comic/network/res.dart';
import 'package:pica_comic/network/thishentai_network/thishentai_network.dart';

/// 漫画板块「探索页面」中 thisHentai 的标签标题
const String kThisHentaiExploreTitle = 'thisHentai';

/// thisHentai 分类页配置（分类页 Tab + 排序/篇幅筛选 + 排行榜）
const CategoryData thisHentaiCategory = CategoryData(
  title: kThisHentaiSourceName,
  key: kThisHentaiSourceKey,
  enableRankingPage: true,
  categories: [
    FixedCategoryPart(
      '漫画',
      [
        '最近更新',
        '最近上架',
        '热门',
        '评分最高',
        '页数最多',
        '短篇',
        '中篇',
        '长篇',
        '合集',
      ],
      'category',
      [
        'sort=added_desc',
        'sort=date_desc',
        'sort=hot_desc',
        'sort=rating_desc',
        'sort=pages_desc',
        'sort=added_desc&len=s',
        'sort=added_desc&len=m',
        'sort=added_desc&len=l',
        'sort=added_desc&len=xl',
      ],
    ),
  ],
);

Map<String, String> _imageHeaders() => {
      'User-Agent': ThisHentaiNetwork.mobileUA,
      'Referer': '$kThisHentaiBaseUrl/',
      'Accept': 'image/avif,image/webp,image/apng,image/*,*/*;q=0.8',
    };

/// thisHentai 漫画源（内嵌原生解析，接入漫画板块：探索页/分类页/搜索目标/详情页/阅读器）
final thisHentaiSource = ComicSource.named(
  name: kThisHentaiSourceName,
  key: kThisHentaiSourceKey,
  filePath: 'embedded',
  url: kThisHentaiBaseUrl,
  enableTagsTranslate: false,
  explorePages: [
    ExplorePageData.named(
      title: kThisHentaiExploreTitle,
      type: ExplorePageType.singlePageWithMultiPart,
      loadMultiPart: () async {
        const sections = <(String, String)>[
          ('最近更新', 'sort=added_desc'),
          ('热门', 'sort=hot_desc'),
          ('评分最高', 'sort=rating_desc'),
        ];
        final results = await Future.wait(sections
            .map((s) => ThisHentaiNetwork.fetchListing(query: s.$2, page: 1)));
        final parts = <ExplorePagePart>[];
        for (var i = 0; i < sections.length; i++) {
          final res = results[i];
          if (res.error || res.data.isEmpty) {
            continue;
          }
          parts.add(ExplorePagePart(
            sections[i].$1,
            res.data,
            'category:${sections[i].$1}@${sections[i].$2}',
          ));
        }
        if (parts.isEmpty) {
          return const Res<List<ExplorePagePart>>.error('加载失败，请检查网络后重试');
        }
        return Res<List<ExplorePagePart>>(parts);
      },
    ),
  ],
  categoryData: thisHentaiCategory,
  categoryComicsData: CategoryComicsData.named(
    load: (category, param, options, page) {
      return ThisHentaiNetwork.fetchListing(
        query: param ?? 'sort=added_desc',
        page: page,
      );
    },
    rankingData: RankingData.named(
      options: const {
        'sort=hot_desc': '热门',
        'sort=rating_desc': '评分最高',
        'sort=added_desc': '最近上架',
        'sort=pages_desc': '页数最多',
      },
      load: (option, page) {
        return ThisHentaiNetwork.fetchListing(query: option, page: page);
      },
    ),
  ),
  searchPageData: SearchPageData.named(
    loadPage: (keyword, page, options) {
      return ThisHentaiNetwork.search(keyword, page);
    },
  ),
  loadComicInfo: (id) => ThisHentaiNetwork.fetchComicInfo(id),
  loadComicPages: (id, ep) => ThisHentaiNetwork.fetchPages(id, ep),
  getThumbnailLoadingConfig: (url) async => <String, dynamic>{
    'headers': _imageHeaders(),
  },
  getImageLoadingConfig: (url, comicId, epId) async => <String, dynamic>{
    'headers': _imageHeaders(),
  },
);
