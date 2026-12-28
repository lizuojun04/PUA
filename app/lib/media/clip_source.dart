import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:dsh_client/dsh_client.dart';

import '../state/agent_workspace.dart';
import '../state/artifact_files.dart';
import '../state/viewer_network.dart';

typedef ClipPoster = ({Uint8List bytes, int? durationMs});

Future<ClipPoster> workspacePoster(ArtifactFiles files, String session, String path) async {
  final key = files.agentKey?.call(session);
  final client = files.connection?.client;
  if (client == null || key == null) throw const ArtifactError('offline');
  final channel = client.openAgentChannel();
  try {
    final result = await channel.request('workspace', {'key': key, 'path': path, 'action': 'poster'}) as Map;
    return (bytes: base64Decode(result['data'] as String), durationMs: result['durationMs'] as int?);
  } finally {
    await channel.dispose();
  }
}

// Native players need a seekable URL. This temporary endpoint can read just
// one movie, through the same viewer proxy or authenticated workspace as chat.
class ClipSource {
  ClipSource._(this._server, this._release) {
    final rng = Random.secure();
    final token = base64Url.encode(List.generate(24, (_) => rng.nextInt(256)));
    url = 'http://127.0.0.1:${_server.port}/pua-media/$token';
  }
  final HttpServer _server;
  final void Function() _release;
  late final String url;
  bool _closed = false;

  void close() {
    if (_closed) return;
    _closed = true;
    unawaited(_server.close(force: true));
    _release();
  }

  void _listen(Future<void> Function(HttpRequest request) serve) {
    final path = Uri.parse(url).path;
    _server.listen((request) async {
      final response = request.response;
      try {
        if (request.uri.path != path || !['HEAD', 'GET'].contains(request.method)) {
          response.statusCode = HttpStatus.notFound;
        } else {
          await serve(request);
        }
        await response.close();
      } catch (_) {
        // Players cancel a range by closing the socket before seeking.
        try {
          if (!response.headers.chunkedTransferEncoding) response.statusCode = HttpStatus.badGateway;
          await response.close();
        } catch (_) {}
      }
    });
  }

  static Future<ClipSource> web(ViewerNetwork route, Uri uri) async {
    if (!['http', 'https'].contains(uri.scheme) || uri.userInfo.isNotEmpty) {
      throw const HttpException('Invalid video address');
    }
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final client = route.client()..connectionTimeout = const Duration(seconds: 15);
    final source = ClipSource._(server, () => client.close(force: true));
    source._listen((request) async {
      final outgoing = await client.openUrl(request.method, uri);
      final range = request.headers.value('range');
      if (range != null) outgoing.headers.set('range', range);
      final incoming = await outgoing.close();
      final response = request.response;
      response.statusCode = incoming.statusCode;
      for (final name in ['content-type', 'content-range', 'content-length', 'accept-ranges']) {
        final value = incoming.headers.value(name);
        if (value != null) response.headers.set(name, value);
      }
      await response.addStream(incoming);
    });
    return source;
  }

  static Future<ClipSource> workspace(ArtifactFiles files, String session, String path) async {
    final key = files.agentKey?.call(session);
    final client = files.connection?.client;
    if (key == null || client == null) throw const ArtifactError('offline');
    final channel = client.openAgentChannel();
    try {
      final reader = AgentWorkspaceSource(channel, key, const Stream.empty());
      final meta = await reader.stat(path);
      final size = meta.bytes!;
      final source = ClipSource._(
        await HttpServer.bind(InternetAddress.loopbackIPv4, 0),
        () => unawaited(channel.dispose()),
      );
      source._listen((request) async {
        final response = request.response;
        final match = RegExp(r'^bytes=(\d+)-(\d*)$').firstMatch(request.headers.value('range') ?? '');
        var offset = int.parse(match?[1] ?? '0');
        final end = min(size, (int.tryParse(match?[2] ?? '') ?? (size - 1)) + 1);
        if (offset >= end) {
          response.statusCode = 416;
          return;
        }
        response.headers.set('accept-ranges', 'bytes');
        if (match != null) {
          response.statusCode = 206;
          response.headers.set('content-range', 'bytes $offset-${end - 1}/$size');
        }
        response.contentLength = end - offset;
        if (request.method == 'HEAD') return;
        var stopped = false;
        unawaited(
          response.done.then<void>(
            (_) => stopped = true,
            onError: (Object _) {
              stopped = true;
            },
          ),
        );
        while (offset < end && !stopped && !source._closed) {
          final page = await reader.readWindow(path, offset: offset, length: min(512 * 1024, end - offset));
          if (page.version != meta.version || page.data.isEmpty) throw const ArtifactError('changed');
          response.add(page.data);
          await response.flush();
          offset += page.data.length;
        }
      });
      return source;
    } catch (_) {
      await channel.dispose();
      rethrow;
    }
  }
}
