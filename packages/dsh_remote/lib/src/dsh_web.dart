import 'dart:async';

import 'carrier/tunnel_carrier.dart' show RemoteHostSession;

class RemoteDshWebException implements Exception {
  const RemoteDshWebException(this.code);
  final String code;

  @override
  String toString() => 'RemoteDshWebException($code)';
}

const defaultDshWebTunnelDomains = {'tun.4ba.io', 'hostc.4ba.io'};

const dshWebClockSkew = Duration(seconds: 60);

final _rootUrl = RegExp(r'^https://(?:[a-z0-9.-]+|\[[a-f0-9:.]+\])(?::[0-9]+)?/?$', caseSensitive: false);
final _hostLabel = RegExp(r'^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?$');

bool isTrustedDshWebRoot(Uri uri, {Set<String>? trustedTunnelDomains}) {
  if (uri.scheme != 'https' ||
      uri.host.isEmpty ||
      uri.port < 1 ||
      uri.port > 65535 ||
      uri.userInfo.isNotEmpty ||
      (uri.path.isNotEmpty && uri.path != '/') ||
      uri.hasQuery ||
      uri.hasFragment) {
    return false;
  }
  if (!uri.host.contains(':') && !uri.host.split('.').every(_hostLabel.hasMatch)) return false;
  if (trustedTunnelDomains == null) return true;
  final dot = uri.host.indexOf('.');
  return dot > 0 && trustedTunnelDomains.contains(uri.host.substring(dot + 1));
}

class RemoteDshWebGrant {
  RemoteDshWebGrant._(this.url, this.expiresAt, this._grant, this._now);

  final Uri url;
  final int expiresAt;
  String? _grant;
  final DateTime Function() _now;

  Uri get exchangeUrl => url.resolve('/__remote/session');

  Uri get exchangeBase => url.resolve('/__remote/session-bootstrap');

  String takeExchangePage() {
    final grant = _grant;
    _grant = null;
    if (grant == null) throw const RemoteDshWebException('GRANT_CONSUMED');
    if (expiresAt + dshWebClockSkew.inMilliseconds <= _now().millisecondsSinceEpoch) {
      throw const RemoteDshWebException('GRANT_EXPIRED');
    }
    return '<!doctype html><meta name="referrer" content="same-origin">'
        '<meta http-equiv="Content-Security-Policy" '
        "content=\"default-src 'none'; script-src 'unsafe-inline'; form-action 'self'\">"
        '<form method="post" action="/__remote/session">'
        '<input type="hidden" name="browserGrant" value="$grant"></form>'
        '<script>document.forms[0].submit()</script>';
  }

  void discard() => _grant = null;

  @override
  String toString() => 'RemoteDshWebGrant(redacted)';
}

class _SessionOperations {
  Future<void> tail = Future.value();

  Future<T> run<T>(Future<T> Function() operation) {
    final result = tail.then((_) => operation());
    tail = result.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return result;
  }
}

final _operations = Expando<_SessionOperations>();

class RemoteDshWeb {
  RemoteDshWeb(this.session, {Set<String>? trustedTunnelDomains, DateTime Function()? now})
    : trustedTunnelDomains = trustedTunnelDomains == null ? null : Set.unmodifiable(trustedTunnelDomains),
      _now = now ?? DateTime.now,
      _queue = _operations[session] ??= _SessionOperations();

  final RemoteHostSession session;
  final Set<String>? trustedTunnelDomains;
  final DateTime Function() _now;
  final _SessionOperations _queue;

  bool get supported => !session.isClosed && session.capabilities.contains('dsh.web.v1');

  Future<RemoteDshWebGrant> open() => _queue.run(() async {
    if (!supported) throw RemoteDshWebException(session.isClosed ? 'CONNECTION_NOT_FOUND' : 'FEATURE_NOT_SUPPORTED');
    final result = await session.rpc.call(
      'dsh.web.open',
      const <String, Object?>{},
      timeout: const Duration(seconds: 25),
    );
    if (result is! Map) throw const RemoteDshWebException('INVALID_WEB_RESPONSE');
    final rawUrl = result['url'];
    final grant = result['browserGrant'];
    final expiresAt = result['expiresAt'];
    final url = rawUrl is String && _rootUrl.hasMatch(rawUrl) ? Uri.tryParse(rawUrl) : null;
    if (url == null || !isTrustedDshWebRoot(url, trustedTunnelDomains: trustedTunnelDomains)) {
      throw const RemoteDshWebException('UNTRUSTED_WEB_URL');
    }
    if (grant is! String || !RegExp(r'^[A-Za-z0-9_-]{43}$').hasMatch(grant) || expiresAt is! int) {
      throw const RemoteDshWebException('INVALID_WEB_RESPONSE');
    }
    if (expiresAt + dshWebClockSkew.inMilliseconds <= _now().millisecondsSinceEpoch) {
      throw const RemoteDshWebException('GRANT_EXPIRED');
    }
    return RemoteDshWebGrant._(url.resolve('/'), expiresAt, grant, _now);
  });

  Future<bool> close() => _queue.run(() async {
    if (session.isClosed) return false;
    final result = await session.rpc.call(
      'dsh.web.close',
      const <String, Object?>{},
      timeout: const Duration(seconds: 10),
    );
    if (result is! Map || result['closed'] != true) throw const RemoteDshWebException('INVALID_WEB_RESPONSE');
    return true;
  });
}
