library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'background_session_read.dart';
import 'errors.dart';
import 'host_http.dart';
import 'json.dart';
import 'mcp_trace.dart';
import 'models.dart' show SessionSummary;

final class DshEncodedJson {
  const DshEncodedJson(this.bytes);
  final Uint8List bytes;
}

class DshCookie {
  const DshCookie({required this.name, required this.value, required this.authority, this.expiresAt});

  factory DshCookie.fromJson(Map<String, Object?> json) => DshCookie(
    name: asString(json['name']) ?? '',
    value: asString(json['value']) ?? '',
    authority: asString(json['authority']) ?? '',
    expiresAt: asEpochMs(json['expiresAt']),
  );

  final String name;

  final String value;

  final String authority;
  final DateTime? expiresAt;

  String get header => '$name=$value';

  bool isExpiredAt(DateTime now) => expiresAt != null && !now.isBefore(expiresAt!);

  Map<String, Object?> toJson() => {
    'name': name,
    'value': value,
    'authority': authority,
    if (expiresAt != null) 'expiresAt': expiresAt!.millisecondsSinceEpoch,
  };

  @override
  String toString() => 'DshCookie($name for $authority, expires $expiresAt)';
}

/// `dsh web: http://127.0.0.1:3080/?token=...`.
class DshLaunchUrl {
  const DshLaunchUrl(this.baseUri, this.token);

  final Uri baseUri;
  final String token;

  static DshLaunchUrl? tryParse(String text) {
    final match = RegExp(r'https?://\S+').firstMatch(text);
    if (match == null) return null;
    final uri = Uri.tryParse(match.group(0)!);
    final token = uri?.queryParameters['token'];
    if (uri == null || token == null || token.isEmpty) return null;
    final base = uri.replace(query: '', fragment: '');
    return DshLaunchUrl(
      Uri(scheme: base.scheme, host: base.host, port: base.port, path: base.path == '/' ? '' : base.path),
      token,
    );
  }
}

class DshTraceEntry {
  DshTraceEntry(this.direction, this.channel, Object? data)
    : time = DateTime.now(),
      data = redactMcpTrace(channel, data);

  final DateTime time;

  final String direction;

  final String channel;
  final Object? data;

  Map<String, Object?> toJson() => {
    't': time.millisecondsSinceEpoch,
    'dir': direction,
    'channel': channel,
    'data': data,
  };
}

typedef DshTracer = void Function(DshTraceEntry entry);

final class DshHttpAbort {
  bool _aborted = false;
  final _listeners = <void Function()>{};
  bool get isAborted => _aborted;

  void abort() {
    if (_aborted) return;
    _aborted = true;
    final listeners = _listeners.toList();
    _listeners.clear();
    for (final listener in listeners) {
      try {
        listener();
      } catch (_) {
      }
    }
  }

  void Function() _listen(void Function() listener) {
    if (_aborted) {
      listener();
      return () {};
    }
    _listeners.add(listener);
    return () {
      _listeners.remove(listener);
    };
  }
}

class DshHttpResponse {
  const DshHttpResponse(
    this.statusCode,
    this.contentType,
    this.body, {
    this.setCookies = const [],
    this.contentTypeParameters = const {},
  });

  final int statusCode;

  final List<String> setCookies;

  final String contentType;

  final Map<String, String?> contentTypeParameters;
  final Uint8List body;

  String get text => utf8.decode(body, allowMalformed: true);
}

class DshHttpStreamResponse {
  DshHttpStreamResponse(this.statusCode, this.contentType, this.body, this._cancel);

  final int statusCode;
  final String contentType;
  final Stream<Uint8List> body;
  final Future<void> Function() _cancel;

  Future<void> cancel() => _cancel();
}

enum DshHealth {
  ok,

  unauthorized,

  unreachable,
}

class DshConnection {
  DshConnection(
    Uri baseUri, {
    this.hostHeader,
    this.cookie,
    HttpClient? httpClient,
    this.connectTimeout = const Duration(seconds: 10),
    this.requestTimeout = const Duration(seconds: 120),
    DshTracer? tracer,
  }) : baseUri = _normalizeBase(baseUri),
       _http = httpClient ?? hostHttpClient(baseUri),
       _ownsClient = httpClient == null,
       _usesDefaultHttp = httpClient == null && HttpOverrides.current == null,
       _tracer = tracer {
    if (_ownsClient) {
      _http
        ..connectionTimeout = connectTimeout
        ..idleTimeout = const Duration(seconds: 15)
        ..autoUncompress = true;
    }
  }

  /// `http://127.0.0.1:3080` (plus an optional mount path, no trailing `/`).
  final Uri baseUri;

  HttpClient newHttpClient() => hostHttpClient(baseUri)..connectionTimeout = connectTimeout;

  final String? hostHeader;
  final Duration connectTimeout;
  final Duration requestTimeout;
  DshTracer? _tracer;
  DshTracer? get tracer => _tracer;
  set tracer(DshTracer? value) {
    if (!identical(value, _tracer)) {
      _backgroundReads?.close();
      _backgroundReads = null;
    }
    _tracer = value;
  }

  BackgroundListReads? _backgroundReads;
  bool _closed = false;

  bool get canReadSessionsInBackground =>
      runtimeType == DshConnection && _usesDefaultHttp && !_closed && tracer == null && HttpOverrides.current == null;

  Future<List<SessionSummary>> readSessionsInBackground() async =>
      (await readListInBackground(BackgroundListKind.sessions)) as List<SessionSummary>;

  Future<Object?> readListInBackground(BackgroundListKind kind, {List<String> credentialRefs = const []}) {
    if (!canReadSessionsInBackground) throw StateError('background session reads are unavailable');
    return (_backgroundReads ??= BackgroundListReads()).read(
      BackgroundListRequest(
        uri: resolve('/api/${kind.endpoint}'),
        kind: kind,
        rpcId: uuidV4(),
        connectTimeout: connectTimeout,
        requestTimeout: requestTimeout,
        hostHeader: hostHeader,
        cookieHeader: cookie?.header,
        credentialRefs: List.unmodifiable(credentialRefs),
      ),
    );
  }

  DshCookie? cookie;

  final HttpClient _http;
  final bool _ownsClient;
  final bool _usesDefaultHttp;
  final _streams = <_DshHttpStream>{};

  String get authority => hostHeader ?? _authorityOf(baseUri);

  bool get hasCookie => cookie != null;

  Uri resolve(String path, [Map<String, String>? query]) {
    final normalized = path.startsWith('/') ? path : '/$path';
    return baseUri.replace(
      path: '${baseUri.path}$normalized',
      queryParameters: (query == null || query.isEmpty) ? null : query,
    );
  }

  Uri? ownUri(String url) {
    var uri = Uri.tryParse(url);
    if (uri == null || uri.userInfo.isNotEmpty) return null;
    if (!uri.hasScheme && !uri.hasAuthority) {
      uri = uri.normalizePath();
      if (!uri.path.startsWith('${baseUri.path}/api/')) return null;
    } else {
      if (uri.scheme != baseUri.scheme) return null;
      final named = _authorityOf(uri);
      if (named != authority && named != _authorityOf(baseUri)) return null;
    }
    if (!uri.path.startsWith('${baseUri.path}/')) return null;
    return baseUri.replace(path: uri.path, query: uri.hasQuery ? uri.query : null);
  }

  Uri webSocketUri(String path) {
    final http = resolve(path);
    return http.replace(scheme: http.scheme == 'https' ? 'wss' : 'ws');
  }

  Future<DshCookie> login(String token) async {
    final uri = resolve('/', {'token': token});
    _trace('out', 'http', {'method': 'GET', 'path': '/?token=<redacted>'});
    final response = await _exchange('GET', uri, followRedirects: false);
    _trace('in', 'http', {'status': response.statusCode, 'path': '/'});
    if (response.statusCode == 401) {
      throw const DshHttpException(401, 'launch token rejected (stale token, other dsh process, or wrong host:port)');
    }
    if (response.statusCode != 303 && response.statusCode != 302) {
      throw DshHttpException(response.statusCode, 'unexpected login response', body: response.text);
    }
    final minted = response.setCookies
        .map((raw) => _parseSetCookie(raw, authority))
        .whereType<DshCookie>()
        .where((c) => c.name.startsWith('dsh-auth-'))
        .firstOrNull;
    if (minted == null) {
      throw const DshProtocolException('login redirect carried no dsh-auth cookie');
    }
    cookie = minted;
    return minted;
  }

  Future<DshHealth> checkHealth({Duration? timeout}) async {
    try {
      final response = await _exchange('GET', resolve('/'), followRedirects: false, timeout: timeout ?? connectTimeout);
      if (response.statusCode == 200) return DshHealth.ok;
      if (response.statusCode == 401 || response.statusCode == 403) {
        return DshHealth.unauthorized;
      }
      return DshHealth.unreachable;
    } on DshTransportException {
      return DshHealth.unreachable;
    }
  }

  Future<DshHttpResponse> postJson(String path, Object? body, {Duration? timeout}) {
    return _exchange(
      'POST',
      resolve(path),
      body: utf8.encode(jsonEncode(body)),
      contentType: 'application/json',
      timeout: timeout,
    );
  }

  Future<DshHttpStreamResponse> postJsonStream(
    String path,
    Object? body, {
    required DshHttpAbort abort,
    Duration? headerTimeout,
    Duration? idleTimeout = const Duration(seconds: 20),
  }) {
    return _DshHttpStream(
      this,
      resolve(path),
      body is DshEncodedJson ? body.bytes : utf8.encode(jsonEncode(body)),
      abort,
      headerTimeout ?? requestTimeout,
      idleTimeout,
    ).start();
  }

  Future<DshHttpStreamResponse> postStream(
    String path,
    Stream<List<int>> bytes, {
    required int length,
    required DshHttpAbort abort,
    Map<String, String>? query,
    String contentType = 'application/octet-stream',
    Duration? headerTimeout,
    Duration? uploadIdleTimeout,
    Duration? idleTimeout = const Duration(seconds: 20),
  }) {
    if (length < 0) throw ArgumentError.value(length, 'length', 'must be non-negative');
    return _DshHttpStream.upload(
      this,
      resolve(path, query),
      bytes,
      length,
      contentType,
      abort,
      headerTimeout ?? requestTimeout,
      uploadIdleTimeout ?? requestTimeout,
      idleTimeout,
    ).start();
  }

  Future<DshHttpResponse> postBytes(
    String path,
    List<int> bytes, {
    Map<String, String>? query,
    String contentType = 'application/octet-stream',
    Duration? timeout,
    bool followRedirects = true,
    int? maxResponseBytes,
    DshHttpAbort? abort,
  }) {
    return _exchange(
      'POST',
      resolve(path, query),
      body: bytes,
      contentType: contentType,
      timeout: timeout,
      followRedirects: followRedirects,
      maxResponseBytes: maxResponseBytes,
      abort: abort,
    );
  }

  Future<DshHttpResponse> get(
    String path, {
    Map<String, String>? query,
    Map<String, String>? headers,
    Duration? timeout,
    bool followRedirects = true,
    int? maxResponseBytes,
  }) {
    return _exchange(
      'GET',
      resolve(path, query),
      headers: headers,
      timeout: timeout,
      followRedirects: followRedirects,
      maxResponseBytes: maxResponseBytes,
    );
  }

  Future<DshHttpResponse> getBounded(
    String path, {
    Map<String, String>? query,
    required int maxBytes,
    bool autoUncompress = false,
    Duration timeout = const Duration(seconds: 30),
  }) => _getBounded(resolve(path, query), maxBytes: maxBytes, autoUncompress: autoUncompress, timeout: timeout);

  Future<DshHttpResponse> getBoundedCancellable(
    String path, {
    required DshHttpAbort abort,
    required int maxBytes,
    required Duration timeout,
  }) => _getBounded(resolve(path), maxBytes: maxBytes, autoUncompress: false, timeout: timeout, abort: abort);

  Future<DshHttpResponse> getBoundedOwn(
    String url, {
    required int maxBytes,
    bool autoUncompress = false,
    Duration timeout = const Duration(seconds: 30),
  }) async {
    final uri = ownUri(url);
    if (uri == null) throw ArgumentError.value(url, 'url', 'not this engine');
    return _getBounded(uri, maxBytes: maxBytes, autoUncompress: autoUncompress, timeout: timeout);
  }

  Future<DshHttpResponse> _getBounded(
    Uri uri, {
    required int maxBytes,
    required bool autoUncompress,
    required Duration timeout,
    DshHttpAbort? abort,
  }) async {
    if (maxBytes < 1) throw ArgumentError.value(maxBytes, 'maxBytes');
    if (abort?.isAborted == true) throw const DshClosedException('HTTP request cancelled');
    final http = newHttpClient()..autoUncompress = autoUncompress;
    final unsubscribe = abort?._listen(() => http.close(force: true));
    var timedOut = false;
    final deadline = Timer(timeout, () {
      timedOut = true;
      http.close(force: true);
    });
    try {
      final req = await http.getUrl(uri);
      req.followRedirects = false;
      req.persistentConnection = false;
      _applyHost(req.headers);
      if (cookie != null) req.headers.set(HttpHeaders.cookieHeader, cookie!.header);
      final response = await req.close();
      if (response.statusCode >= 300 && response.statusCode < 400) {
        throw DshHttpException(response.statusCode, 'GET ${uri.path}: redirects are not followed');
      }
      if (response.contentLength > maxBytes) {
        throw DshProtocolException('GET ${uri.path}: body exceeds $maxBytes bytes');
      }
      final builder = BytesBuilder(copy: false);
      await for (final chunk in response) {
        if (builder.length + chunk.length > maxBytes) {
          throw DshProtocolException('GET ${uri.path}: body exceeds $maxBytes bytes');
        }
        builder.add(chunk);
      }
      if (timedOut) throw TimeoutException('read timed out', timeout);
      final type = response.headers.contentType;
      return DshHttpResponse(
        response.statusCode,
        type == null ? '' : '${type.primaryType}/${type.subType}'.toLowerCase(),
        builder.takeBytes(),
        contentTypeParameters: type?.parameters ?? const {},
      );
    } on DshException {
      rethrow;
    } catch (error) {
      if (abort?.isAborted == true) throw const DshClosedException('HTTP request cancelled');
      if (timedOut || error is TimeoutException) throw DshTransportException('GET ${uri.path} timed out', error);
      if (error is SocketException) throw DshTransportException('GET ${uri.path} failed: ${error.message}', error);
      if (error is HttpException) throw DshTransportException('GET ${uri.path} failed: ${error.message}', error);
      if (error is HandshakeException) throw DshTransportException('TLS handshake failed: ${error.message}', error);
      rethrow;
    } finally {
      unsubscribe?.call();
      deadline.cancel();
      http.close(force: true);
    }
  }

  Future<WebSocket> connectWebSocket(String path, {Duration? timeout}) async {
    final headers = <String, Object>{if (cookie != null) 'Cookie': cookie!.header, 'Host': ?hostHeader};
    final uri = webSocketUri(path);
    var abandoned = false;
    try {
      return await WebSocket.connect(uri.toString(), headers: headers, customClient: _http)
          .then((socket) {
            if (abandoned || _closed) {
              unawaited(socket.close().catchError((_) {}));
              throw const DshClosedException('WebSocket connection abandoned');
            }
            return socket;
          })
          .timeout(
            timeout ?? connectTimeout,
            onTimeout: () {
              abandoned = true;
              throw TimeoutException('WebSocket connect timed out');
            },
          );
    } on WebSocketException catch (error) {
      final status = error.httpStatusCode;
      if (status != null) {
        throw DshHttpException(status, 'WebSocket upgrade refused: ${error.message}');
      }
      throw DshTransportException('WebSocket failed: ${error.message}', error);
    } on TimeoutException catch (error) {
      throw DshTransportException('WebSocket connect timed out', error);
    } on SocketException catch (error) {
      throw DshTransportException('WebSocket connect failed: ${error.message}', error);
    } on HttpException catch (error) {
      throw DshTransportException('WebSocket connect failed: ${error.message}', error);
    } on HandshakeException catch (error) {
      throw DshTransportException('TLS handshake failed: ${error.message}', error);
    }
  }

  void close({bool force = false}) {
    _closed = true;
    _backgroundReads?.close();
    for (final stream in _streams.toList()) {
      unawaited(stream._cancel(const DshClosedException('connection closed')).catchError((Object _) {}));
    }
    if (_ownsClient) _http.close(force: force);
  }


  void _trace(String direction, String channel, Object? data) {
    tracer?.call(DshTraceEntry(direction, channel, data));
  }

  Future<DshHttpResponse> _exchange(
    String method,
    Uri uri, {
    List<int>? body,
    String? contentType,
    Map<String, String>? headers,
    bool followRedirects = true,
    int? maxResponseBytes,
    Duration? timeout,
    DshHttpAbort? abort,
  }) async {
    if (abort?.isAborted == true) throw const DshClosedException('HTTP request cancelled');
    HttpClientRequest? request;
    StreamIterator<List<int>>? responseBody;
    TimeoutException? expired;
    final cancelled = Completer<DshHttpResponse>();
    var settled = false;
    final unsubscribe = abort?._listen(() {
      if (settled) return;
      cancelled.completeError(const DshClosedException('HTTP request cancelled'));
      unawaited(responseBody?.cancel().catchError((Object _) {}));
      try {
        request?.abort(const DshClosedException('HTTP request cancelled'));
      } catch (_) {
      }
    });
    Future<DshHttpResponse> run() async {
      request = await _http.openUrl(method, uri);
      final req = request!;
      final deadlineError = expired;
      if (deadlineError != null) {
        unawaited(req.done.then<void>((_) {}, onError: (Object _, StackTrace _) {}));
        req.abort(deadlineError);
        throw deadlineError;
      }
      if (abort != null && (abort.isAborted || settled)) {
        unawaited(req.done.then<void>((_) {}, onError: (Object _, StackTrace _) {}));
        req.abort(const DshClosedException('HTTP request cancelled'));
        throw const DshClosedException('HTTP request cancelled');
      }
      req.followRedirects = followRedirects;
      _applyHost(req.headers);
      if (cookie != null) req.headers.set(HttpHeaders.cookieHeader, cookie!.header);
      if (contentType != null) req.headers.set(HttpHeaders.contentTypeHeader, contentType);
      headers?.forEach(req.headers.set);
      if (body != null) {
        req.contentLength = body.length;
        req.add(body);
      }
      final response = await req.close();
      if (expired != null || abort?.isAborted == true) {
        await response.listen(null, onError: (Object _, StackTrace _) {}).cancel();
        throw expired ?? const DshClosedException('HTTP request cancelled');
      }
      final setCookies = response.headers[HttpHeaders.setCookieHeader] ?? const <String>[];
      final builder = BytesBuilder(copy: false);
      final chunks = responseBody = StreamIterator(response);
      while (await chunks.moveNext()) {
        final chunk = chunks.current;
        if (maxResponseBytes != null && builder.length + chunk.length > maxResponseBytes) {
          request?.abort();
          await chunks.cancel();
          throw DshProtocolException('$method ${uri.path}: response exceeds $maxResponseBytes bytes');
        }
        builder.add(chunk);
      }
      final type = response.headers.contentType;
      return DshHttpResponse(
        response.statusCode,
        type == null ? '' : '${type.primaryType}/${type.subType}'.toLowerCase(),
        builder.takeBytes(),
        setCookies: setCookies,
        contentTypeParameters: type?.parameters ?? const {},
      );
    }

    try {
      final exchange = run();
      return await (abort == null ? exchange : Future.any([exchange, cancelled.future])).timeout(
        timeout ?? requestTimeout,
      );
    } on TimeoutException catch (error) {
      expired = error;
      unawaited(responseBody?.cancel().catchError((Object _) {}));
      request?.abort(error);
      throw DshTransportException('$method ${uri.path} timed out', error);
    } on SocketException catch (error) {
      throw DshTransportException('$method ${uri.path} failed: ${error.message}', error);
    } on HttpException catch (error) {
      throw DshTransportException('$method ${uri.path} failed: ${error.message}', error);
    } on HandshakeException catch (error) {
      throw DshTransportException('TLS handshake failed: ${error.message}', error);
    } finally {
      settled = true;
      unsubscribe?.call();
    }
  }

  void _applyHost(HttpHeaders headers) {
    final override = hostHeader;
    if (override == null) return;
    final parsed = Uri.tryParse('http://$override');
    if (parsed == null || parsed.host.isEmpty) {
      throw ArgumentError.value(override, 'hostHeader', 'expected host or host:port');
    }
    headers.host = parsed.host;
    headers.port = parsed.hasPort ? parsed.port : 80;
  }

  static Uri _normalizeBase(Uri uri) {
    if (uri.scheme != 'http' && uri.scheme != 'https') {
      throw ArgumentError.value(uri, 'baseUri', 'expected an http(s) URL');
    }
    var path = uri.path;
    while (path.endsWith('/')) {
      path = path.substring(0, path.length - 1);
    }
    return Uri(scheme: uri.scheme, host: uri.host, port: uri.port, path: path);
  }

  static String _authorityOf(Uri uri) {
    final host = uri.host.contains(':') ? '[${uri.host}]' : uri.host;
    final defaultPort = uri.scheme == 'https' ? 443 : 80;
    return uri.port == defaultPort ? host : '$host:${uri.port}';
  }

  static DshCookie? _parseSetCookie(String raw, String authority) {
    final parts = raw.split(';');
    final first = parts.first;
    final eq = first.indexOf('=');
    if (eq <= 0) return null;
    final name = first.substring(0, eq).trim();
    final value = first.substring(eq + 1).trim();
    DateTime? expiresAt;
    for (final attribute in parts.skip(1)) {
      final at = attribute.indexOf('=');
      final key = (at < 0 ? attribute : attribute.substring(0, at)).trim().toLowerCase();
      final attrValue = at < 0 ? '' : attribute.substring(at + 1).trim();
      if (key == 'max-age') {
        final seconds = int.tryParse(attrValue);
        if (seconds != null) {
          expiresAt = DateTime.now().add(Duration(seconds: seconds));
        }
      } else if (key == 'expires' && expiresAt == null) {
        try {
          expiresAt = HttpDate.parse(attrValue);
        } on Object catch (_) {}
      }
    }
    return DshCookie(name: name, value: value, authority: authority, expiresAt: expiresAt);
  }
}

final class _DshHttpStream {
  _DshHttpStream(this.connection, this.uri, List<int> payload, this.abort, this.headerTimeout, this.idleTimeout)
    : payload = payload,
      upload = null,
      contentLength = payload.length,
      contentType = 'application/json',
      uploadIdleTimeout = null;

  _DshHttpStream.upload(
    this.connection,
    this.uri,
    this.upload,
    this.contentLength,
    this.contentType,
    this.abort,
    this.headerTimeout,
    this.uploadIdleTimeout,
    this.idleTimeout,
  ) : payload = null;

  final DshConnection connection;
  final Uri uri;
  final List<int>? payload;
  final Stream<List<int>>? upload;
  final int contentLength;
  final String contentType;
  final DshHttpAbort abort;
  final Duration headerTimeout;
  final Duration? uploadIdleTimeout;
  final Duration? idleTimeout;
  final _cancelled = Completer<DshHttpStreamResponse>();
  HttpClientRequest? _request;
  StreamIterator<List<int>>? _uploadReader;
  StreamIterator<List<int>>? _reader;
  Future<bool>? _first;
  Timer? _deadline;
  void Function()? _unsubscribe;
  bool _closed = false;
  Object? _reason;
  Future<void>? _retirement;

  Future<DshHttpStreamResponse> start() async {
    if (connection._closed || abort.isAborted) throw const DshClosedException('HTTP request cancelled');
    final idle = idleTimeout;
    final uploadIdle = uploadIdleTimeout;
    if (headerTimeout <= Duration.zero ||
        (uploadIdle != null && uploadIdle <= Duration.zero) ||
        (idle != null && idle <= Duration.zero)) {
      throw ArgumentError('stream timeouts must be positive');
    }
    connection._streams.add(this);
    final opened = _open();
    final result = Future.any([opened, _cancelled.future]);
    _armDeadline(headerTimeout, 'headers timed out');
    _unsubscribe = abort._listen(() {
      unawaited(_cancel(const DshClosedException('HTTP request cancelled')).catchError((Object _) {}));
    });
    try {
      return await result;
    } catch (error) {
      await _cancel(error);
      throw _transportError(error);
    }
  }

  void _armDeadline(Duration limit, String message) {
    _deadline?.cancel();
    _deadline = Timer(limit, () {
      unawaited(_cancel(DshTransportException('POST ${uri.path} $message')).catchError((Object _) {}));
    });
  }

  Object _transportError(Object error) {
    if (error is DshException) return error;
    if (error is TimeoutException) return DshTransportException('POST ${uri.path} body stalled', error);
    if (error is SocketException) return DshTransportException('POST ${uri.path} failed: ${error.message}', error);
    if (error is HttpException) return DshTransportException('POST ${uri.path} failed: ${error.message}', error);
    if (error is HandshakeException) return DshTransportException('TLS handshake failed: ${error.message}', error);
    return error;
  }

  Future<DshHttpStreamResponse> _open() async {
    final request = _request = await connection._http.openUrl('POST', uri);
    if (_closed || abort.isAborted || connection._closed) {
      unawaited(request.done.then<void>((_) {}, onError: (Object _, StackTrace _) {}));
      request.abort(_reason ?? const DshClosedException('HTTP request cancelled'));
      throw _reason ?? const DshClosedException('HTTP request cancelled');
    }
    request.followRedirects = false;
    connection._applyHost(request.headers);
    final cookie = connection.cookie;
    if (cookie != null) request.headers.set(HttpHeaders.cookieHeader, cookie.header);
    request.headers.set(HttpHeaders.contentTypeHeader, contentType);
    request.contentLength = contentLength;
    final payload = this.payload;
    if (payload != null) {
      request.add(payload);
    } else {
      request.bufferOutput = false;
      _armDeadline(uploadIdleTimeout!, 'upload stalled');
      final reader = _uploadReader = StreamIterator(upload!);
      var sent = 0;
      try {
        while (sent < contentLength) {
          final more = await reader.moveNext();
          if (_closed) throw _reason ?? const DshClosedException('HTTP request cancelled');
          if (!more) {
            throw const DshProtocolException('upload ended before its declared length');
          }
          final chunk = reader.current;
          if (chunk.length > contentLength - sent) {
            throw const DshProtocolException('upload exceeds its declared length');
          }
          await request.addStream(Stream.value(chunk));
          sent += chunk.length;
          if (chunk.isNotEmpty && !_closed) _armDeadline(uploadIdleTimeout!, 'upload stalled');
        }
      } finally {
        await reader.cancel();
        _uploadReader = null;
      }
    }
    if (_closed) throw _reason ?? const DshClosedException('HTTP request cancelled');
    if (upload != null) _armDeadline(headerTimeout, 'headers timed out');
    final response = await request.close();
    final reader = _reader = StreamIterator<List<int>>(response);
    _first = reader.moveNext();
    unawaited(_first!.then<void>((_) {}, onError: (Object _, StackTrace _) {}));
    if (_closed || abort.isAborted || connection._closed) {
      await reader.cancel();
      throw _reason ?? const DshClosedException('HTTP request cancelled');
    }
    _deadline?.cancel();
    final type = response.headers.contentType;
    return DshHttpStreamResponse(
      response.statusCode,
      type == null ? '' : '${type.primaryType}/${type.subType}'.toLowerCase(),
      _body(),
      () => _cancel(const DshClosedException('HTTP response cancelled')),
    );
  }

  Stream<Uint8List> _body() async* {
    try {
      final reader = _reader!;
      while (!_closed) {
        final next = _first ?? reader.moveNext();
        _first = null;
        final limit = idleTimeout;
        final more = await (limit == null ? next : next.timeout(limit));
        if (_closed || !more) break;
        final chunk = reader.current;
        yield chunk is Uint8List ? chunk : Uint8List.fromList(chunk);
      }
    } catch (error) {
      if (!_closed) throw _transportError(error);
    } finally {
      await _cancel(const DshClosedException('HTTP response finished'));
    }
  }

  Future<void> _cancel(Object reason) {
    if (_closed) return _retirement ?? Future.value();
    _closed = true;
    connection._streams.remove(this);
    _reason = reason;
    _deadline?.cancel();
    _unsubscribe?.call();
    _unsubscribe = null;
    if (!_cancelled.isCompleted) _cancelled.completeError(reason);
    try {
      _request?.abort(reason);
    } catch (_) {
    }
    return _retirement = Future.wait([
      if (_uploadReader case final upload?) upload.cancel(),
      if (_reader case final reader?) reader.cancel(),
    ]).then((_) {});
  }
}
