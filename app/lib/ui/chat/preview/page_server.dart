// Paths are the Host's own: http://127.0.0.1:port/<token>/home/me/site/a.css

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:dsh_client/dsh_client.dart';

import '../../../state/artifact_files.dart' show ArtifactError;
import '../../../state/artifacts.dart';

const _types = {
  'html': 'text/html; charset=utf-8',
  'htm': 'text/html; charset=utf-8',
  'js': 'text/javascript; charset=utf-8',
  'mjs': 'text/javascript; charset=utf-8',
  'css': 'text/css; charset=utf-8',
  'json': 'application/json; charset=utf-8',
  'map': 'application/json; charset=utf-8',
  'txt': 'text/plain; charset=utf-8',
  'md': 'text/plain; charset=utf-8',
  'csv': 'text/csv; charset=utf-8',
  'xml': 'application/xml; charset=utf-8',
  'svg': 'image/svg+xml',
  'wasm': 'application/wasm',
  'woff': 'font/woff',
  'woff2': 'font/woff2',
  'ttf': 'font/ttf',
  'otf': 'font/otf',
};

String pageContentType(String path) {
  final name = baseName(path).toLowerCase();
  final dot = name.lastIndexOf('.');
  final ext = dot <= 0 ? '' : name.substring(dot + 1);
  return _types[ext] ?? mimeTypeOf(path);
}

typedef PageFetch = Future<File> Function(String hostPath);

class PageServer {
  PageServer._(this._server, this._token, this._fetch, this._siteRoot);

  static Future<PageServer> start(PageFetch fetch, {String? siteRoot}) async {
    final random = Random.secure();
    final token = base64Url.encode(List.generate(24, (_) => random.nextInt(256))).replaceAll('=', '');
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    return PageServer._(server, token, fetch, siteRoot).._listen();
  }

  final HttpServer _server;
  final String _token;
  final PageFetch _fetch;
  final String? _siteRoot;
  final _requests = <Future<void>>{};
  Future<void>? _closing;

  Uri urlOf(String hostPath) => Uri(
    scheme: 'http',
    host: '127.0.0.1',
    port: _server.port,
    pathSegments: [_token, ...hostPath.split('/').where((s) => s.isNotEmpty)],
  );

  String? hostPathOf(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null || uri.scheme != 'http' || uri.host != '127.0.0.1' || uri.port != _server.port) return null;
    return _pathOf(uri.pathSegments);
  }

  bool owns(String url) => hostPathOf(url) != null;

  String? _pathOf(List<String> segments) {
    if (segments.isEmpty || segments.first != _token || segments.length < 2) return null;
    final rest = _indexed(segments.sublist(1));
    if (rest == null) return null;
    return '/${rest.join('/')}';
  }

  static List<String>? _indexed(List<String> segments) {
    final named = segments.isEmpty || segments.last.isEmpty
        ? [...segments.take(max(0, segments.length - 1)), 'index.html']
        : segments;
    return _plain(named) ? named : null;
  }

  static bool _plain(List<String> segments) =>
      !segments.any((s) => s.isEmpty || s == '.' || s == '..' || s.contains('\\') || s.contains('\u0000'));

  Uri? rebase(String url) {
    final uri = Uri.tryParse(url);
    final root = _siteRoot;
    if (root == null || uri == null || uri.scheme != 'http' || uri.host != '127.0.0.1' || uri.port != _server.port) {
      return null;
    }
    final path = _rootPath(uri.pathSegments, root);
    if (path == null) return null;
    return urlOf(path).replace(query: uri.hasQuery ? uri.query : null, fragment: uri.hasFragment ? uri.fragment : null);
  }

  String? _rootPath(List<String> segments, String root) {
    if (segments.isNotEmpty && segments.first == _token) return null;
    final named = _indexed(segments);
    if (named == null) return null;
    final base = root.endsWith('/') ? root.substring(0, root.length - 1) : root;
    return '$base/${named.join('/')}';
  }

  ({String path, bool root})? _requested(HttpRequest request) {
    final segments = request.uri.pathSegments;
    if (_pathOf(segments) case final path?) return (path: path, root: false);
    final root = _siteRoot;
    final referer = request.headers.value(HttpHeaders.refererHeader);
    if (root == null || referer == null || !owns(referer)) return null;
    if (_rootPath(segments, root) case final path?) return (path: path, root: true);
    return null;
  }

  Future<void> close() => _closing ??= () async {
    await _server.close(force: true);
    await Future.wait(List.of(_requests));
  }();

  void _listen() {
    _server.listen((request) {
      final handling = _handle(request).catchError((Object _) {});
      _requests.add(handling);
      unawaited(handling.whenComplete(() => _requests.remove(handling)));
    });
  }

  Future<void> _handle(HttpRequest request) async {
    final response = request.response;
    response.headers
      ..set(HttpHeaders.cacheControlHeader, 'no-store')
      ..set('X-Content-Type-Options', 'nosniff');
    if (request.method != 'GET' && request.method != 'HEAD') {
      response.statusCode = HttpStatus.methodNotAllowed;
      return response.close();
    }
    final requested = _requested(request);
    if (requested == null) {
      response.statusCode = HttpStatus.notFound;
      return response.close();
    }
    final path = requested.path;
    if (requested.root) {
      final uri = request.uri;
      final to = urlOf(path).replace(query: uri.hasQuery ? uri.query : null);
      response
        ..statusCode = HttpStatus.found
        ..headers.set(HttpHeaders.locationHeader, to.toString());
      return response.close();
    }
    final File file;
    final int length;
    try {
      file = await _fetch(path);
      length = await file.length();
    } catch (error) {
      final code = switch (error) {
        DshRemoteException(:final code) || ArtifactError(:final code) => code,
        _ => '',
      };
      response.statusCode = switch (code) {
        'workspace-file/not-found' || 'missing' || 'workspace-file/not-regular-file' => HttpStatus.notFound,
        'workspace-file/too-large' => HttpStatus.requestEntityTooLarge,
        _ => HttpStatus.badGateway,
      };
      return response.close();
    }
    response.headers
      ..contentType = ContentType.parse(pageContentType(path))
      ..set(HttpHeaders.acceptRangesHeader, 'bytes');
    final range = parseByteRange(request.headers.value(HttpHeaders.rangeHeader), length);
    var start = 0;
    var end = length;
    if (range != null) {
      if (range.start >= length) {
        response.statusCode = HttpStatus.requestedRangeNotSatisfiable;
        response.headers.set(HttpHeaders.contentRangeHeader, 'bytes */$length');
        return response.close();
      }
      (start, end) = (range.start, range.end);
      response.statusCode = HttpStatus.partialContent;
      response.headers.set(HttpHeaders.contentRangeHeader, 'bytes $start-${end - 1}/$length');
    }
    response.contentLength = end - start;
    if (request.method == 'HEAD') return response.close();
    try {
      await response.addStream(file.openRead(start, end));
    } finally {
      await response.close();
    }
  }
}

({int start, int end})? parseByteRange(String? header, int length) {
  if (header == null) return null;
  final match = RegExp(r'^bytes=(\d*)-(\d*)$').firstMatch(header.trim());
  if (match == null) return null;
  final first = match.group(1)!;
  final last = match.group(2)!;
  if (first.isEmpty && last.isEmpty) return null;
  if (first.isEmpty) {
    final n = int.tryParse(last);
    if (n == null || n == 0) return null;
    return (start: max(0, length - n), end: length);
  }
  final start = int.tryParse(first);
  if (start == null) return null;
  final stop = last.isEmpty ? null : int.tryParse(last);
  if (last.isNotEmpty && (stop == null || stop < start)) return null;
  return (start: start, end: stop == null || stop >= length ? length : stop + 1);
}
