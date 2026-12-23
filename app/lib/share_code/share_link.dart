import '../links/link_router.dart' show appLinkScheme;
import '../share_hosted/hosted_config.dart' show shareHostOrigin;
import 'share_models.dart';

const shareLandingUrl = '$shareHostOrigin/share/';

final shareLandingRoute = '${Uri.parse(shareHostOrigin).host}/share';

const shareLinkHost = 'share';

const maxInlineLinkChars = 1800;

final _gistId = RegExp(r'^[0-9a-f]{20,40}$');
final _sum = RegExp(r'^[A-Za-z0-9_-]{8}$');

class ShareLink {
  const ShareLink.inline(ShareKind this.kind, String this.code) : gistId = null, gistSum = null;

  const ShareLink.gist(String this.gistId, String this.gistSum) : kind = ShareKind.profile, code = null;

  const ShareLink._landing(String this.code) : kind = null, gistId = null, gistSum = null;

  final ShareKind? kind;
  final String? code;
  final String? gistId;

  final String? gistSum;

  bool get isGist => gistId != null;

  Uri get appLink => isGist
      ? Uri(
          scheme: appLinkScheme,
          host: shareLinkHost,
          path: '/profile',
          queryParameters: {'gist': gistId, 'c': gistSum},
        )
      : Uri(
          scheme: appLinkScheme,
          host: shareLinkHost,
          path: '/${(kind ?? ShareKind.plugin).name}',
          queryParameters: {'p': code},
        );

  String get webLink => isGist ? '$shareLandingUrl#gist=$gistId&c=$gistSum' : '$shareLandingUrl#p=$code';

  static ShareLink? parse(Uri uri) {
    try {
      if (uri.scheme == appLinkScheme) {
        if (uri.host != shareLinkHost) return null;
        return _fromParams(uri.queryParameters, ShareKind.parse(uri.pathSegments.firstOrNull));
      }
      if ((uri.scheme == 'https' || uri.scheme == 'http') && isLandingUri(uri)) {
        return _fromParams(Uri.splitQueryString(uri.fragment), null);
      }
    } on FormatException {
      return null;
    }
    return null;
  }

  static ShareLink? _fromParams(Map<String, String> params, ShareKind? kind) {
    final code = params['p'];
    if (code != null && code.contains('.') && code.length <= 1024 * 1024) {
      return kind == null ? ShareLink._landing(code) : ShareLink.inline(kind, code);
    }
    final gist = params['gist'];
    final sum = params['c'];
    if (gist != null && sum != null && _gistId.hasMatch(gist) && _sum.hasMatch(sum)) return ShareLink.gist(gist, sum);
    return null;
  }

  static ShareLink? find(String text) {
    final landing = RegExp.escape(shareLandingRoute);
    final pattern = RegExp(
      '(?:$appLinkScheme://$shareLinkHost/[^\\s"\'<>]+|https?://$landing(?:/(?:index\\.html)?)?#[^\\s"\'<>]+)',
    );
    for (final match in pattern.allMatches(text)) {
      final uri = Uri.tryParse(match.group(0)!);
      final link = uri == null ? null : parse(uri);
      if (link != null) return link;
    }
    return null;
  }
}

bool isLandingUri(Uri uri) {
  final path = uri.path.replaceFirst(RegExp(r'/(index\.html)?$'), '');
  return '${uri.host}$path' == shareLandingRoute;
}
