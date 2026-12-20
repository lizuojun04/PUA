import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dsh_client/dsh_client.dart' show AgentHostPlace;

/// An open response owns one reference to a daemon connection. Closing a
/// window releases that reference even if the process exits abruptly.
class HostLease {
  HostLease._(this._client, this.address, StreamIterator<String> lines) {
    done = lines.moveNext().then<void>((_) {}, onError: (Object _) {}).whenComplete(close);
  }

  final HttpClient _client;
  final Map<String, dynamic> address;
  late final Future<void> done;

  static Future<HostLease> open(AgentHostPlace place, String kind, String alias) async {
    final client = HttpClient()..findProxy = (_) => 'DIRECT';
    try {
      final request = await client.postUrl(Uri.http('127.0.0.1:${place.port}', '/pua/connections'));
      request.followRedirects = false;
      request.headers.set(HttpHeaders.authorizationHeader, 'Bearer ${place.token}');
      request.write(jsonEncode({'kind': kind, 'alias': alias}));
      final response = await request.close();
      if (response.statusCode != HttpStatus.ok) throw SocketException('PUA Host could not connect to $alias');
      final lines = StreamIterator(response.transform(utf8.decoder).transform(const LineSplitter()));
      if (!await lines.moveNext()) throw const SocketException('PUA Host disconnected');
      return HostLease._(client, jsonDecode(lines.current) as Map<String, dynamic>, lines);
    } catch (_) {
      client.close(force: true);
      rethrow;
    }
  }

  void close() => _client.close(force: true);
}
