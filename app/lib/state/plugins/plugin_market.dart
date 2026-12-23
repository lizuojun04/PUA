part of '../plugins_state.dart';


enum CommunityMarketSourceId { dshMarketPro, dshfind }

class CommunityMarketSource {
  const CommunityMarketSource({
    required this.id,
    required this.storageKey,
    required this.urls,
  });

  final CommunityMarketSourceId id;

  final String storageKey;

  final List<Uri> urls;

  Uri get canonicalUrl => urls.first;

  CommunityMarketSource get alternate => id == CommunityMarketSourceId.dshMarketPro ? dshfind : dshMarketPro;

  static final dshMarketPro = CommunityMarketSource(
    id: CommunityMarketSourceId.dshMarketPro,
    storageKey: 'dsh-market-pro',
    urls: [
      Uri.parse(dshMarketProIndexUrl),
      Uri.parse('https://fastly.jsdelivr.net/gh/bruc3van/awesome-dsh-plugin-pro@main/data/dsh-market-index.json'),
      Uri.parse('https://cdn.jsdelivr.net/gh/bruc3van/awesome-dsh-plugin-pro@main/data/dsh-market-index.json'),
      Uri.parse('https://bruc3van.com/dsh-plugins/index.json'),
    ],
  );

  static final dshfind = CommunityMarketSource(
    id: CommunityMarketSourceId.dshfind,
    storageKey: 'dshfind',
    urls: [Uri.parse(dshfindIndexUrl)],
  );

  static final List<CommunityMarketSource> presets = [dshMarketPro, dshfind];

  static CommunityMarketSource byId(CommunityMarketSourceId id) => switch (id) {
    CommunityMarketSourceId.dshMarketPro => dshMarketPro,
    CommunityMarketSourceId.dshfind => dshfind,
  };

  static CommunityMarketSource? fromStorageKey(String? key) => switch (key) {
    'dsh-market-pro' => dshMarketPro,
    'dshfind' => dshfind,
    _ => null,
  };
}

const communityMarketSourceKey = 'market.community.source';

class CommunityMarketSourceController extends Notifier<CommunityMarketSource> {
  bool _selectedByUser = false;

  @override
  CommunityMarketSource build() {
    _selectedByUser = false;
    unawaited(_load());
    return CommunityMarketSource.dshMarketPro;
  }

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = CommunityMarketSource.fromStorageKey(prefs.getString(communityMarketSourceKey));
      if (saved != null && ref.mounted && !_selectedByUser && state.id != saved.id) {
        state = saved;
      }
    } catch (_) {
    }
  }

  Future<void> select(CommunityMarketSource source) async {
    _selectedByUser = true;
    if (state.id != source.id) state = source;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(communityMarketSourceKey, source.storageKey);
    } catch (_) {
    }
  }
}

final communityMarketSourceProvider = NotifierProvider<CommunityMarketSourceController, CommunityMarketSource>(
  CommunityMarketSourceController.new,
);


typedef MarketIndexFetcher = Future<MarketIndex> Function(Uri url);

class MarketFetchException implements Exception {
  const MarketFetchException(this.message, {this.statusCode});
  final String message;

  final int? statusCode;

  @override
  String toString() => message;
}

Future<MarketIndex> fetchMarketIndex(Uri url) async {
  final body = (await fetchMarketFile(url)).text!;
  return Isolate.run(() => parseMarketIndexText(body, url));
}

typedef MarketFile = ({String? text, String? etag});

typedef MarketFileFetcher = Future<MarketFile> Function(Uri url, {String? etag});

Future<MarketFile> fetchMarketFile(Uri url, {String? etag}) async {
  final http = HttpClient()
    ..connectionTimeout = const Duration(seconds: 15)
    ..userAgent = 'dsh-app';
  try {
    final request = await http.getUrl(url);
    request.headers.set(HttpHeaders.acceptHeader, 'application/json');
    if (etag != null) request.headers.set(HttpHeaders.ifNoneMatchHeader, etag);
    final response = await request.close().timeout(const Duration(seconds: 30));
    if (etag != null && response.statusCode == HttpStatus.notModified) {
      await response.drain<void>();
      return (text: null, etag: etag);
    }
    if (response.statusCode != HttpStatus.ok) {
      throw MarketFetchException(appL10n.stateMarketHttpError(response.statusCode), statusCode: response.statusCode);
    }
    final text = await response
        .transform(utf8.decoder)
        .fold(StringBuffer(), (buffer, chunk) {
          if (buffer.length + chunk.length > 32 * 1024 * 1024) {
            throw MarketFetchException(appL10n.stateMarketTooLarge);
          }
          return buffer..write(chunk);
        })
        .timeout(const Duration(seconds: 60));
    return (text: text.toString(), etag: response.headers.value(HttpHeaders.etagHeader));
  } on SocketException {
    throw MarketFetchException(appL10n.stateMarketUnreachable);
  } on TimeoutException {
    throw MarketFetchException(appL10n.stateMarketTimeout);
  } on HttpException {
    throw MarketFetchException(appL10n.stateMarketInterrupted);
  } on TlsException {
    throw MarketFetchException(appL10n.stateMarketInsecure);
  } on IOException {
    throw MarketFetchException(appL10n.stateMarketUnreachable);
  } on OSError {
    throw MarketFetchException(appL10n.stateMarketUnreachable);
  } finally {
    http.close(force: true);
  }
}

final marketIndexFetcherProvider = Provider<MarketIndexFetcher>((ref) => fetchMarketIndex);


const communityMarketFresh = Duration(hours: 6);

typedef CommunityMarketCopy = ({String text, String? etag, String? mirrorUrl, DateTime at});

abstract interface class CommunityMarketCache {
  Future<CommunityMarketCopy?> read(CommunityMarketSourceId id);
  Future<void> write(CommunityMarketSourceId id, CommunityMarketCopy copy);
}

class FileCommunityMarketCache implements CommunityMarketCache {
  FileCommunityMarketCache({this.rootDir});

  final Future<Directory> Function()? rootDir;
  final Map<CommunityMarketSourceId, Future<void>> _writeQueues = {};
  int _writeSeq = 0;

  Future<Directory> _dir() async {
    final override = rootDir;
    if (override != null) return override();
    final support = await getApplicationSupportDirectory();
    return Directory('${support.path}/market');
  }

  File _bodyFile(Directory dir, CommunityMarketSourceId id) =>
      File('${dir.path}/${CommunityMarketSource.byId(id).storageKey}.index.json');

  File _metaFile(Directory dir, CommunityMarketSourceId id) =>
      File('${dir.path}/${CommunityMarketSource.byId(id).storageKey}.meta.json');

  @override
  Future<CommunityMarketCopy?> read(CommunityMarketSourceId id) async {
    try {
      final dir = await _dir();
      final metaFile = _metaFile(dir, id);
      final bodyFile = _bodyFile(dir, id);
      if (!await metaFile.exists() || !await bodyFile.exists()) return null;
      final meta = jsonDecode(await metaFile.readAsString()) as Map<String, Object?>;
      final at = DateTime.parse(meta['at']! as String);
      final text = await bodyFile.readAsString();
      return (text: text, etag: meta['etag'] as String?, mirrorUrl: meta['mirrorUrl'] as String?, at: at);
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> write(CommunityMarketSourceId id, CommunityMarketCopy copy) {
    final previous = _writeQueues[id] ?? Future<void>.value();
    final current = previous.then((_) => _writeSerialized(id, copy));
    _writeQueues[id] = current;
    current.whenComplete(() {
      if (identical(_writeQueues[id], current)) _writeQueues.remove(id);
    });
    return current;
  }

  Future<void> _writeSerialized(CommunityMarketSourceId id, CommunityMarketCopy copy) async {
    File? bodyTmp;
    File? metaTmp;
    try {
      final dir = await _dir();
      await dir.create(recursive: true);
      final seq = ++_writeSeq;
      final bodyTarget = _bodyFile(dir, id);
      bodyTmp = File('${bodyTarget.path}.tmp.$seq');
      await bodyTmp.writeAsString(copy.text);
      await bodyTmp.rename(bodyTarget.path);
      bodyTmp = null;

      final metaTarget = _metaFile(dir, id);
      metaTmp = File('${metaTarget.path}.tmp.$seq');
      await metaTmp.writeAsString(
        jsonEncode({'etag': copy.etag, 'mirrorUrl': copy.mirrorUrl, 'at': copy.at.toUtc().toIso8601String()}),
      );
      await metaTmp.rename(metaTarget.path);
      metaTmp = null;
    } catch (_) {
      for (final tmp in [?bodyTmp, ?metaTmp]) {
        try {
          if (await tmp.exists()) await tmp.delete();
        } catch (_) {}
      }
    }
  }
}

final communityMarketCacheProvider = Provider<CommunityMarketCache>((ref) => FileCommunityMarketCache());

Future<MarketCatalog> fetchCommunityMarket(
  CommunityMarketSource source, {
  MarketFileFetcher get = fetchMarketFile,
  CommunityMarketCache? cache,
  bool refresh = false,
  DateTime Function()? now,
}) async {
  final clock = now ?? DateTime.now;
  var cached = await cache?.read(source.id);

  Future<MarketCatalog> parse(String text, Uri url) async =>
      MarketCatalog(await Isolate.run(() => parseMarketIndexText(text, url)));

  Uri originFor(CommunityMarketCopy c) =>
      c.mirrorUrl == null ? source.canonicalUrl : (Uri.tryParse(c.mirrorUrl!) ?? source.canonicalUrl);

  if (cached != null && !refresh && clock().difference(cached.at) < communityMarketFresh) {
    try {
      return await parse(cached.text, originFor(cached));
    } on MarketIndexException {
      cached = null;
    }
  }

  Object? failure;
  for (final url in source.urls) {
    try {
      final tag = cached != null && (cached.mirrorUrl == null || cached.mirrorUrl == url.toString())
          ? cached.etag
          : null;
      var file = await get(url, etag: tag);
      String text;
      MarketCatalog catalog;
      if (file.text == null) {
        try {
          text = cached!.text;
          catalog = await parse(text, url);
        } on MarketIndexException {
          cached = null;
          file = await get(url);
          final freshText = file.text;
          if (freshText == null) {
            throw MarketFetchException(appL10n.stateMarketUnreachable);
          }
          text = freshText;
          catalog = await parse(text, url);
        }
      } else {
        text = file.text!;
        catalog = await parse(text, url);
      }
      await cache?.write(source.id, (text: text, etag: file.etag, mirrorUrl: url.toString(), at: clock()));
      return catalog;
    } on Object catch (error) {
      failure = error;
    }
  }
  if (cached != null) {
    try {
      return await parse(cached.text, originFor(cached));
    } on MarketIndexException catch (_) {}
  }
  throw failure!;
}

typedef CommunityMarketFetcher = Future<MarketCatalog> Function(CommunityMarketSource source, {bool refresh});

final communityMarketFetcherProvider = Provider<CommunityMarketFetcher>((ref) {
  final indexFetcher = ref.watch(marketIndexFetcherProvider);
  final fileFetcher = ref.watch(marketFileFetcherProvider);
  final cache = ref.watch(communityMarketCacheProvider);
  CommunityMarketSourceId? lastSource;
  return (source, {bool refresh = false}) async {
    final force = refresh || lastSource == source.id;
    lastSource = source.id;
    if (!identical(indexFetcher, fetchMarketIndex)) {
      Object? failure;
      for (final url in source.urls) {
        try {
          return MarketCatalog(await indexFetcher(url));
        } on Object catch (error) {
          failure = error;
        }
      }
      throw failure!;
    }
    return fetchCommunityMarket(source, get: fileFetcher, cache: cache, refresh: force);
  };
});


final _starsBucketLabel = RegExp(r'^stars-\d+$');
const _sourceBucketLabels = {'npm', 'git'};

bool isNoisyMarketLabel(String id) => _starsBucketLabel.hasMatch(id) || _sourceBucketLabels.contains(id);

class MarketEntry {
  MarketEntry(
    this.plugin, {
    required this.webOnly,
    required this.categoryTitle,
    this.category,
    this.labels = const [],
    this.listing,
  }) : haystack = _haystack(plugin, category, labels, listing),
       featured = plugin.labels.contains('featured');

  final MarketPlugin plugin;

  final bool webOnly;
  final bool featured;
  final String? categoryTitle;

  final MarketDeclaration? category;

  final List<MarketDeclaration> labels;

  List<MarketDeclaration> get visibleLabels => [
    for (final label in labels)
      if (!isNoisyMarketLabel(label.id)) label,
  ];

  bool get isGitSource => plugin.latest.source is MarketGitSource;

  String? categoryTitleIn(String locale) => category?.title.resolve(locale) ?? categoryTitle;

  final DshGoListing? listing;

  final String haystack;

  String get name => plugin.name;

  MarketSection? get section => switch (listing) {
    DshGoListing(tier: MarketTier.official) => MarketSection.official,
    final listing? when listing.isAdapted => MarketSection.adapted,
    _ => null,
  };

  String title([String locale = 'zh']) => listing?.title?.resolve(locale) ?? plugin.displayTitle(locale);

  String? summary([String locale = 'zh']) => listing?.summary?.resolve(locale) ?? plugin.displayDescription(locale);

  static String _haystack(
    MarketPlugin p,
    MarketDeclaration? category,
    List<MarketDeclaration> labels,
    DshGoListing? listing,
  ) => [
    p.name,
    ...?p.title?.all,
    ...?p.description?.all,
    ...?listing?.title?.all,
    ...?listing?.summary?.all,
    ...?category?.title.all,
    for (final label in labels) ...[label.id, ...label.title.all],
    ...?listing?.features,
    ...p.keywords,
    ?p.author,
  ].join('\n').toLowerCase();

  bool matches(List<String> terms) => terms.every(haystack.contains);
}

enum MarketSection { official, adapted }

class MarketCatalog {
  MarketCatalog(this.index, {Map<String, DshGoListing> listings = const {}})
    : entries = [
        for (final plugin in index.plugins)
          MarketEntry(
            plugin,
            webOnly: isWebOnlyPlugin(plugin, index),
            categoryTitle: index.categories[plugin.category]?.title.resolve('zh'),
            category: index.categories[plugin.category],
            labels: [
              for (final id in plugin.labels) ?index.labels[id],
            ],
            listing: listings[plugin.name]?.version == plugin.latest.version ? listings[plugin.name] : null,
          ),
      ];

  MarketCatalog._(this.index, this.entries);

  factory MarketCatalog.merged(MarketCatalog all, MarketCatalog official) {
    final listed = {for (final e in all.entries) e.name};
    final entries = [
      for (final e in all.entries) official.byName[e.name] ?? e,
      for (final e in official.entries)
        if (!listed.contains(e.name)) e,
    ];
    final categories = {
      ...all.index.categories,
      for (final e in official.index.categories.entries)
        if (!all.index.categories.containsKey(e.key)) e.key: e.value,
    };
    final labels = {
      ...all.index.labels,
      for (final e in official.index.labels.entries)
        if (!all.index.labels.containsKey(e.key)) e.key: e.value,
    };
    return MarketCatalog._(
      MarketIndex(
        url: all.index.url,
        title: all.index.title,
        description: all.index.description,
        categories: categories,
        labels: labels,
        sortKeys: all.index.sortKeys,
        plugins: [for (final e in entries) e.plugin],
        issues: all.index.issues,
      ),
      entries,
    );
  }

  final MarketIndex index;
  final List<MarketEntry> entries;

  late final Map<String, MarketEntry> byName = {for (final e in entries) e.name: e};

  late final List<MarketDeclaration> categories = [
    for (final declaration in index.categories.values)
      if (entries.any((e) => e.plugin.category == declaration.id)) declaration,
  ];

  late final List<MarketDeclaration> labels = [
    for (final declaration in index.labels.values)
      if (entries.any((e) => e.plugin.labels.contains(declaration.id))) declaration,
  ];
}

final marketCatalogProvider = FutureProvider<MarketCatalog>((ref) {
  final source = ref.watch(communityMarketSourceProvider);
  return ref.watch(communityMarketFetcherProvider)(source);
}, retry: (_, _) => null);


const officialIndexUrl = 'https://go.chimneys.ai/market/index.json';

const officialMarketBases = ['https://dl.chimneys.ai/market/', 'https://go.chimneys.ai/market/'];

const officialMarketFresh = Duration(hours: 6);

const _officialCopyKey = 'market.official';

typedef OfficialMarketFetcher = Future<MarketCatalog> Function();

bool _notPublished(Object? error) => error is MarketFetchException && error.statusCode == 404;

typedef _OfficialCopy = ({String index, String? indexTag, String sidecar, String? sidecarTag, DateTime at});

Future<_OfficialCopy?> _readOfficialCopy() async {
  try {
    final json =
        jsonDecode((await SharedPreferences.getInstance()).getString(_officialCopyKey)!) as Map<String, Object?>;
    return (
      index: json['index']! as String,
      indexTag: json['indexTag'] as String?,
      sidecar: json['sidecar']! as String,
      sidecarTag: json['sidecarTag'] as String?,
      at: DateTime.parse(json['at']! as String),
    );
  } catch (_) {
    return null;
  }
}

Future<void> _writeOfficialCopy(_OfficialCopy copy) async {
  try {
    await (await SharedPreferences.getInstance()).setString(
      _officialCopyKey,
      jsonEncode({
        'index': copy.index,
        'indexTag': copy.indexTag,
        'sidecar': copy.sidecar,
        'sidecarTag': copy.sidecarTag,
        'at': copy.at.toUtc().toIso8601String(),
      }),
    );
  } catch (_) {
  }
}

Future<MarketCatalog> _officialCatalog(String index, MarketSidecar sidecar) async {
  final url = Uri.parse(officialIndexUrl);
  return MarketCatalog(await Isolate.run(() => parseMarketIndexText(index, url)), listings: sidecar.plugins);
}

Future<MarketCatalog> _readOfficial(String base, MarketFileFetcher get, _OfficialCopy? copy) async {
  final sidecarFile = get(Uri.parse('${base}pua.json'), etag: copy?.sidecarTag);
  unawaited(sidecarFile.then((_) {}, onError: (Object _) {}));
  final indexFile = await get(Uri.parse('${base}index.json'), etag: copy?.indexTag);
  final index = indexFile.text ?? copy!.index;
  String? sidecarText;
  String? sidecarTag;
  var sidecar = MarketSidecar.empty;
  try {
    final file = await sidecarFile;
    sidecarText = file.text ?? copy!.sidecar;
    sidecarTag = file.etag;
    sidecar = parseMarketSidecarText(sidecarText);
  } on MarketIndexException {
    sidecarText = null;
  } on MarketFetchException catch (error) {
    if (!_notPublished(error)) rethrow;
  }
  final catalog = await _officialCatalog(index, sidecar);
  if (sidecarText != null && catalog.entries.every((e) => e.listing != null)) {
    await _writeOfficialCopy((
      index: index,
      indexTag: indexFile.etag,
      sidecar: sidecarText,
      sidecarTag: sidecarTag,
      at: DateTime.now(),
    ));
  }
  return catalog;
}

Future<MarketCatalog> fetchOfficialMarket({MarketFileFetcher get = fetchMarketFile, bool refresh = false}) async {
  final copy = await _readOfficialCopy();
  if (copy != null && !refresh && DateTime.now().difference(copy.at) < officialMarketFresh) {
    return _officialCatalog(copy.index, parseMarketSidecarText(copy.sidecar));
  }
  Object? failure;
  for (final base in officialMarketBases) {
    try {
      return await _readOfficial(base, get, copy);
    } on Object catch (error) {
      failure = error;
    }
  }
  if (copy != null) return _officialCatalog(copy.index, parseMarketSidecarText(copy.sidecar));
  if (_notPublished(failure)) {
    return MarketCatalog(MarketIndex(url: Uri.parse(officialIndexUrl), title: LocalizedText.plain('go.chimneys.ai')));
  }
  throw failure!;
}

final officialMarketFetcherProvider = Provider<OfficialMarketFetcher>((ref) {
  final get = ref.watch(marketFileFetcherProvider);
  var reads = 0;
  return () => fetchOfficialMarket(get: get, refresh: reads++ > 0);
});

final marketFileFetcherProvider = Provider<MarketFileFetcher>((ref) => fetchMarketFile);

final officialMarketProvider = FutureProvider<MarketCatalog>(
  (ref) => ref.watch(officialMarketFetcherProvider)(),
  retry: (_, _) => null,
);

final marketAllProvider = Provider<AsyncValue<MarketCatalog>>((ref) {
  final official = ref.watch(officialMarketProvider).value;
  return ref
      .watch(marketCatalogProvider)
      .whenData((all) => official == null ? all : MarketCatalog.merged(all, official));
});

List<MarketEntry> marketSection(
  MarketCatalog official,
  MarketSection section,
  MarketFilter filter, {
  MarketStatsSnapshot? stats,
  MarketEngagementState? engagement,
}) => filterOfficialMarket(
  official,
  filter.copyWith(
    scope: section == MarketSection.official ? OfficialMarketScope.official : OfficialMarketScope.adapted,
  ),
  stats: stats,
  engagement: engagement,
);

final appVersionProvider = Provider<AppVersion>((ref) => AppVersion.tryParse(AppInfo.version)!);

AppVersion? marketNeedsApp(MarketEntry entry, AppVersion app) {
  final min = entry.listing?.minApp;
  return min != null && min.isNewerThan(app) ? min : null;
}

bool marketBlockedInstall(MarketEntry entry, PluginBundle? installed) {
  final version = installed?.version;
  return version != null &&
      (installed!.installed || installed.availability == 'profile') &&
      (entry.listing?.blockedVersions.contains(version) ?? false);
}

typedef NpmIntegrityReader = Future<String?> Function(String name, String version);

final npmIntegrityProvider = Provider<NpmIntegrityReader>((ref) {
  final net = ref.watch(shareNetProvider);
  return (name, version) async =>
      (await net.npmFacts(name, version).timeout(const Duration(seconds: 10), onTimeout: () => null))?.integrity;
});

PluginInstallRequest marketInstallRequest(MarketEntry entry, {bool replace = false}) {
  final plugin = entry.plugin;
  final latest = plugin.latest;
  final target = latest.installTarget(plugin.name);
  final integrity = latest.source is MarketNpmSource ? entry.listing?.integrity : null;
  return PluginInstallRequest(
    name: plugin.name,
    spec: target.spec,
    registry: target.registry,
    title: entry.title(AppLocale.current.languageCode),
    published: latest.published,
    replaceInstalled: replace,
    integrity: integrity == null ? null : (version: latest.version, integrity: integrity),
  );
}

const _webOnlyCategoryIds = {'ui', 'skin', 'skins', 'theme', 'themes', 'client', 'clients', 'web', 'webui', 'web-ui'};
final _webOnlyCategoryTitle = RegExp(r'\b(?:ui|themes?|skins?|panels?|clients?|appearance)\b', caseSensitive: false);
final _webOnlyName = RegExp(r'(?:client-ui|web-ui|webui|(?:^|[-/])(?:themes?|skins?)(?:-|$))');

bool isWebOnlyPlugin(MarketPlugin plugin, MarketIndex index) {
  final category = plugin.category;
  if (category != null) {
    if (_webOnlyCategoryIds.contains(category.toLowerCase())) return true;
    final title = index.categories[category]?.title;
    if (title != null && _webOnlyCategoryTitle.hasMatch(title.values['en'] ?? title.resolve('en'))) {
      return true;
    }
  }
  return _webOnlyName.hasMatch(plugin.name);
}


enum MarketView { official, community }

enum OfficialMarketScope { all, official, adapted }

class MarketFilter {
  const MarketFilter({
    this.query = '',
    this.category,
    this.tags = const {},
    this.showWebOnly = false,
    this.scope = OfficialMarketScope.all,
    this.sort = MarketSort.defaultOrder,
  });

  final String query;

  final String? category;

  final Set<String> tags;

  final bool showWebOnly;

  final OfficialMarketScope scope;

  final MarketSort sort;

  bool get hasActiveFilters => category != null || tags.isNotEmpty || scope != OfficialMarketScope.all;

  List<String> get terms =>
      query.trim().toLowerCase().split(RegExp(r'\s+')).where((t) => t.isNotEmpty).toList(growable: false);

  MarketFilter copyWith({
    String? query,
    String? Function()? category,
    Set<String>? tags,
    bool? showWebOnly,
    OfficialMarketScope? scope,
    MarketSort? sort,
  }) => MarketFilter(
    query: query ?? this.query,
    category: category == null ? this.category : category(),
    tags: tags ?? this.tags,
    showWebOnly: showWebOnly ?? this.showWebOnly,
    scope: scope ?? this.scope,
    sort: sort ?? this.sort,
  );
}

class MarketBrowseState {
  const MarketBrowseState({
    this.view = MarketView.official,
    this.query = '',
    this.official = const MarketFilter(),
    this.community = const MarketFilter(),
  });

  final MarketView view;
  final String query;
  final MarketFilter official;
  final MarketFilter community;

  MarketFilter get active => filterFor(view);

  MarketFilter filterFor(MarketView which) =>
      (which == MarketView.official ? official : community).copyWith(query: query);

  MarketBrowseState copyWith({
    MarketView? view,
    String? query,
    MarketFilter? official,
    MarketFilter? community,
  }) => MarketBrowseState(
    view: view ?? this.view,
    query: query ?? this.query,
    official: official ?? this.official,
    community: community ?? this.community,
  );
}

class MarketBrowseController extends Notifier<MarketBrowseState> {
  @override
  MarketBrowseState build() {
    ref.listen(communityMarketSourceProvider, (previous, next) {
      if (previous != null && previous.id != next.id) {
        state = state.copyWith(
          community: state.community.copyWith(category: () => null, tags: const {}),
        );
      }
    });
    return const MarketBrowseState();
  }

  void setView(MarketView view) {
    if (state.view != view) state = state.copyWith(view: view);
  }

  void setQuery(String query) => state = state.copyWith(query: query);

  void _updateActive(MarketFilter Function(MarketFilter current) transform) {
    if (state.view == MarketView.official) {
      state = state.copyWith(official: transform(state.official));
    } else {
      state = state.copyWith(community: transform(state.community));
    }
  }

  void setScope(OfficialMarketScope scope) =>
      state = state.copyWith(official: state.official.copyWith(scope: scope));

  void setCategory(String? category) => _updateActive((f) => f.copyWith(category: () => category));

  void toggleTag(String tag) => _updateActive((f) {
    final next = {...f.tags};
    if (!next.remove(tag)) next.add(tag);
    return f.copyWith(tags: Set.unmodifiable(next));
  });

  void setShowWebOnly(bool show) =>
      state = state.copyWith(community: state.community.copyWith(showWebOnly: show));

  void setSort(MarketSort sort) => _updateActive((f) => f.copyWith(sort: sort));

  void resetFilters() => _updateActive(
    (f) => f.copyWith(category: () => null, tags: const {}, scope: OfficialMarketScope.all),
  );
}

final marketBrowseProvider = NotifierProvider<MarketBrowseController, MarketBrowseState>(MarketBrowseController.new);

final marketFilterProvider = Provider<MarketFilter>((ref) => ref.watch(marketBrowseProvider).active);

List<MarketEntry> _sortMarketEntries(
  List<MarketEntry> entries,
  MarketSort sort, {
  MarketStatsSnapshot? stats,
  MarketEngagementState? engagement,
}) => sortByEngagement<MarketEntry>(
  entries,
  sort,
  statsOf: (entry) {
    final base = stats?.pluginStats(entry.name);
    if (engagement == null) return base;
    return engagement.resolve(
      pluginStatsTarget(entry.name),
      base,
      snapshotGeneratedAt: stats?.generatedAt,
    );
  },
  dateOf: (entry) => entry.plugin.latest.published,
);

List<MarketEntry> filterOfficialMarket(
  MarketCatalog official,
  MarketFilter filter, {
  MarketStatsSnapshot? stats,
  MarketEngagementState? engagement,
}) {
  final terms = filter.terms;
  final category = filter.category;
  final tags = filter.tags;
  final matched = [
    for (final entry in official.entries)
      if (_matchesScope(entry, filter.scope) &&
          (category == null || entry.plugin.category == category) &&
          (tags.isEmpty || tags.every(entry.plugin.labels.contains)) &&
          (terms.isEmpty || entry.matches(terms)))
        entry,
  ];
  return _sortMarketEntries(matched, filter.sort, stats: stats, engagement: engagement);
}

bool _matchesScope(MarketEntry entry, OfficialMarketScope scope) => switch (scope) {
  OfficialMarketScope.all => true,
  OfficialMarketScope.official => entry.section == MarketSection.official,
  OfficialMarketScope.adapted => entry.section == MarketSection.adapted,
};

List<MarketEntry> filterMarket(
  MarketCatalog catalog,
  MarketFilter filter, {
  MarketStatsSnapshot? stats,
  MarketEngagementState? engagement,
}) {
  final terms = filter.terms;
  final category = filter.category;
  final tags = filter.tags;
  final matched = [
    for (final entry in catalog.entries)
      if ((filter.showWebOnly || !entry.webOnly || category != null && entry.plugin.category == category) &&
          (category == null || entry.plugin.category == category) &&
          (tags.isEmpty || tags.every(entry.plugin.labels.contains)) &&
          (terms.isEmpty || entry.matches(terms)))
        entry,
  ];
  return _sortMarketEntries(matched, filter.sort, stats: stats, engagement: engagement);
}

int hiddenWebOnlyCount(MarketCatalog catalog, MarketFilter filter) {
  if (filter.showWebOnly) return 0;
  return filterMarket(catalog, filter.copyWith(showWebOnly: true)).length - filterMarket(catalog, filter).length;
}

List<MarketDeclaration> marketCategoriesFor(
  MarketCatalog catalog,
  Iterable<MarketEntry> entries, {
  String? selected,
  bool includeWebOnly = true,
}) {
  final present = <String>{};
  for (final entry in entries) {
    final id = entry.plugin.category;
    if (id != null && (includeWebOnly || !entry.webOnly)) present.add(id);
  }
  return [
    for (final declaration in catalog.index.categories.values)
      if (present.contains(declaration.id) || declaration.id == selected) declaration,
  ];
}

List<MarketDeclaration> marketTagsFor(
  MarketCatalog catalog,
  Iterable<MarketEntry> entries, {
  Set<String> selected = const {},
  bool filterNoise = false,
  bool sortByFrequency = false,
  int? limit,
}) {
  final counts = <String, int>{};
  for (final entry in entries) {
    for (final id in entry.plugin.labels) {
      counts[id] = (counts[id] ?? 0) + 1;
    }
  }
  final declarations = catalog.index.labels.values.toList(growable: false);
  final order = <String, int>{for (var i = 0; i < declarations.length; i++) declarations[i].id: i};
  final kept = [
    for (final d in declarations)
      if (((counts[d.id] ?? 0) > 0 && !(filterNoise && isNoisyMarketLabel(d.id))) || selected.contains(d.id)) d,
  ];
  if (sortByFrequency) {
    kept.sort((a, b) {
      final byCount = (counts[b.id] ?? 0).compareTo(counts[a.id] ?? 0);
      return byCount != 0 ? byCount : (order[a.id] ?? 0).compareTo(order[b.id] ?? 0);
    });
  }
  if (limit == null || kept.length <= limit) return kept;
  final capped = kept.take(limit).toList();
  final cappedIds = {for (final d in capped) d.id};
  for (final d in kept.skip(limit)) {
    if (selected.contains(d.id) && !cappedIds.contains(d.id)) capped.add(d);
  }
  return capped;
}
