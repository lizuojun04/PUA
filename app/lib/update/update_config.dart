/// - `--dart-define=DSH_BETA_CHANNEL_ORIGIN=https://example.com` moves the beta
/// - `--dart-define=DSH_UPDATE_MIRROR=https://example.com` moves the copy of
/// - `--dart-define=DSH_UPDATE_FEED=https://example.com/dsh/update.json`
/// - `--dart-define=DSH_UPDATE_MIRRORS=https://a.example/,https://b.example/`
library;

const updateRepo = 'lizuojun04/PUA';

final githubLatestApi = Uri.parse('https://api.github.com/repos/$updateRepo/releases/latest');

final githubReleasesPage = Uri.parse('https://github.com/$updateRepo/releases/latest');

Uri githubLatestAsset(String name) => Uri.parse('https://github.com/$updateRepo/releases/latest/download/$name');

Uri githubReleaseAsset(String tag, String name) =>
    Uri.parse('https://github.com/$updateRepo/releases/download/$tag/$name');

const updateMirrorOrigin = 'https://go.chimneys.ai';

const updateDownloadOrigin = 'https://dl.chimneys.ai';

const runUpdateChannel = 'run';
const runUpdateFeedPath = '/run/$updateManifestName';

class UpdateChannel {
  UpdateChannel._(this.origin, this.token);

  static UpdateChannel? tryCreate({required String token, String origin = updateMirrorOrigin}) {
    final t = token.trim();
    final uri = Uri.tryParse(origin.trim().replaceFirst(RegExp(r'/+$'), ''));
    if (t.isEmpty || uri == null || uri.host.isEmpty || (uri.path.isNotEmpty && uri.path != '/')) return null;
    final loopback = uri.host == 'localhost' || uri.host == '127.0.0.1';
    if (uri.scheme != 'https' && !(uri.scheme == 'http' && loopback)) return null;
    return UpdateChannel._(uri.replace(path: ''), t);
  }

  final Uri origin;
  final String token;

  static const endpointId = 'beta';

  Uri get manifest => origin.replace(path: '/beta/$updateManifestName');

  bool covers(Uri url) =>
      url.scheme == origin.scheme &&
      url.host == origin.host &&
      url.port == origin.port &&
      url.path.startsWith('/beta/') &&
      !url.path.contains('/../');

  Map<String, String> get headers => {'authorization': 'Bearer $token'};

  @override
  String toString() => 'UpdateChannel <$origin>';
}

/// otherwise a "prefix + full URL" accelerator (`https://ghfast.top/https://github.com/…`).
class UpdateMirror {
  const UpdateMirror({required this.id, required this.label, this.prefix, this.releases});

  final String id;

  final String label;
  final String? prefix;

  final String? releases;

  static const github = UpdateMirror(id: 'github', label: 'GitHub');

  static UpdateMirror selfHosted([String origin = updateDownloadOrigin]) {
    final base = origin.endsWith('/') ? origin.substring(0, origin.length - 1) : origin;
    return UpdateMirror(id: 'dshgo', label: Uri.tryParse(base)?.host ?? base, releases: '$base/download/');
  }

  Uri? rewrite(Uri url) {
    if (url.host != 'github.com') return null;
    if (releases case final base?) {
      final segments = url.pathSegments;
      final repo = updateRepo.split('/');
      final tagged =
          segments.length == 6 &&
          segments[0] == repo[0] &&
          segments[1] == repo[1] &&
          segments[2] == 'releases' &&
          segments[3] == 'download' &&
          segments[4].startsWith('v') &&
          segments[4].length > 1;
      if (!tagged) return null;
      return Uri.parse('$base${Uri.encodeComponent(segments[4].substring(1))}/${Uri.encodeComponent(segments[5])}');
    }
    if (prefix == null) return url;
    return Uri.parse('$prefix$url');
  }
}

const publicMirrors = [
  UpdateMirror(id: 'ghfast', label: 'ghfast.top', prefix: 'https://ghfast.top/'),
  UpdateMirror(id: 'gh-proxy', label: 'gh-proxy.com', prefix: 'https://gh-proxy.com/'),
];

const _unset = '\u0000';
const _mirrorDefine = String.fromEnvironment('DSH_UPDATE_MIRROR');
const _feedDefine = String.fromEnvironment('DSH_UPDATE_FEED', defaultValue: _unset);
const _mirrorsDefine = String.fromEnvironment('DSH_UPDATE_MIRRORS', defaultValue: _unset);
const _channelDefine = String.fromEnvironment('DSH_UPDATE_CHANNEL');
const _betaTokenDefine = String.fromEnvironment('DSH_BETA_CHANNEL_TOKEN');
const _betaOriginDefine = String.fromEnvironment('DSH_BETA_CHANNEL_ORIGIN', defaultValue: updateMirrorOrigin);

bool get isRunUpdateChannel => _channelDefine.trim().toLowerCase() == runUpdateChannel;

UpdateSources defaultUpdateSources() => buildUpdateSources(
  mirror: _mirrorDefine,
  feed: _feedDefine == _unset ? null : _feedDefine,
  accelerators: _mirrorsDefine == _unset ? null : _mirrorsDefine,
  updateChannel: _channelDefine,
  channelToken: _betaTokenDefine,
  channelOrigin: _betaOriginDefine,
);

UpdateSources buildUpdateSources({
  String mirror = updateDownloadOrigin,
  String? feed,
  String? accelerators,
  String updateChannel = '',
  String channelToken = '',
  String channelOrigin = updateMirrorOrigin,
}) {
  final origin = mirror.trim().replaceFirst(RegExp(r'/+$'), '');
  if (updateChannel.trim().toLowerCase() == runUpdateChannel) {
    final runFeedUrl = feed ?? (origin.isEmpty ? '' : '$origin$runUpdateFeedPath');
    return UpdateSources(
      channel: null,
      feed: runFeedUrl.isEmpty ? null : Uri.tryParse(runFeedUrl),
      useGithubApi: false,
      mirrors: const [],
    );
  }
  final own = origin.isEmpty ? null : UpdateMirror.selfHosted(origin);
  final public = accelerators == null
      ? publicMirrors
      : [
          for (final (i, prefix) in accelerators.split(',').map((s) => s.trim()).where((s) => s.isNotEmpty).indexed)
            UpdateMirror(id: 'custom$i', label: Uri.tryParse(prefix)?.host ?? prefix, prefix: prefix),
        ];
  final feedUrl = feed ?? (origin.isEmpty ? '' : '$origin/$updateManifestName');
  return UpdateSources(
    channel: UpdateChannel.tryCreate(token: channelToken, origin: channelOrigin),
    feed: feedUrl.isEmpty ? null : Uri.tryParse(feedUrl),
    mirrors: [?own, UpdateMirror.github, ...public],
  );
}

enum EndpointKind {
  githubApi,

  manifest,
}

class UpdateEndpoint {
  const UpdateEndpoint({
    required this.id,
    required this.kind,
    required this.url,
    required this.mirrorId,
    this.headers = const {},
  });

  final String id;
  final EndpointKind kind;
  final Uri url;

  final String? mirrorId;

  final Map<String, String> headers;

  bool get isAccelerator => mirrorId != null && mirrorId != UpdateMirror.github.id;

  @override
  String toString() => '$id <$url>';
}

class UpdateSources {
  const UpdateSources({this.channel, this.feed, this.useGithubApi = true, this.mirrors = const [UpdateMirror.github]});

  final UpdateChannel? channel;
  final Uri? feed;
  final bool useGithubApi;
  final List<UpdateMirror> mirrors;

  List<UpdateEndpoint> metadataEndpoints({String? preferred}) {
    final manifests = [
      if (feed case final feed?) UpdateEndpoint(id: 'feed', kind: EndpointKind.manifest, url: feed, mirrorId: null),
      for (final mirror in mirrors)
        if (mirror.rewrite(githubLatestAsset(updateManifestName)) case final url?)
          UpdateEndpoint(id: 'manifest:${mirror.id}', kind: EndpointKind.manifest, url: url, mirrorId: mirror.id),
    ];
    return [
      if (channel case final channel?)
        UpdateEndpoint(
          id: UpdateChannel.endpointId,
          kind: EndpointKind.manifest,
          url: channel.manifest,
          mirrorId: null,
          headers: channel.headers,
        ),
      ...manifests.where((e) => !e.isAccelerator),
      if (useGithubApi)
        UpdateEndpoint(id: 'api', kind: EndpointKind.githubApi, url: githubLatestApi, mirrorId: UpdateMirror.github.id),
      ..._preferFirst(manifests.where((e) => e.isAccelerator).toList(), (e) => e.id == preferred),
    ];
  }

  List<DownloadUrl> downloadUrls(List<Uri> urls, {String? preferredMirror}) {
    final ordered = _preferFirst(mirrors, (m) => m.id == preferredMirror);
    final seen = <Uri>{};
    final out = <DownloadUrl>[];
    for (final url in urls) {
      if (url.host != 'github.com') {
        if (seen.add(url)) {
          final channel = this.channel;
          final headers = channel != null && channel.covers(url) ? channel.headers : const <String, String>{};
          out.add(DownloadUrl(url, mirrorId: null, label: url.host, headers: headers));
        }
        continue;
      }
      for (final mirror in ordered) {
        final rewritten = mirror.rewrite(url);
        if (rewritten != null && seen.add(rewritten)) {
          out.add(DownloadUrl(rewritten, mirrorId: mirror.id, label: mirror.label));
        }
      }
    }
    return out;
  }

  static List<T> _preferFirst<T>(List<T> list, bool Function(T) test) {
    final i = list.indexWhere(test);
    if (i <= 0) return List.of(list);
    return [list[i], ...list.sublist(0, i), ...list.sublist(i + 1)];
  }
}

class DownloadUrl {
  const DownloadUrl(this.url, {required this.mirrorId, required this.label, this.headers = const {}});

  final Uri url;
  final String? mirrorId;
  final String label;

  final Map<String, String> headers;

  @override
  String toString() => url.toString();
}

const updateManifestName = 'update.json';
const checksumsName = 'SHA256SUMS';
