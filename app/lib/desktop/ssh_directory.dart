import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../remote/ssh/ssh_host_config.dart';

final sshDirectoryProvider = Provider<SshDirectory?>((ref) => null);

class SshDirectory {
  SshDirectory(this.place);
  final Future<AgentHostPlace> Function() place;
  final _http = HttpClient()..findProxy = (_) => 'DIRECT';
  void close() => _http.close(force: true);

  Future<HttpClientResponse> _post(String action, Map<String, Object?> body) async {
    final host = await place();
    final request = await _http.post('127.0.0.1', host.port, '/pua/cli');
    request.headers.set(HttpHeaders.authorizationHeader, 'Bearer ${host.token}');
    request.headers.contentType = ContentType.json;
    request.write(jsonEncode({'op': 'hosts', 'action': action, ...body}));
    final response = await request.close();
    if (response.statusCode != 200) {
      await response.drain<void>();
      throw const HttpException('SSH directory unavailable');
    }
    return response;
  }

  List<SshHostConfig> _parse(String body) =>
      (jsonDecode(body)['records'] as List).map(SshHostConfig.fromJson).whereType<SshHostConfig>().toList();

  Future<List<SshHostConfig>> change(String action, Map<String, Object?> body) async {
    final response = await _post(action, body);
    return _parse(await response.transform(utf8.decoder).join());
  }

  Stream<List<SshHostConfig>> watch() async* {
    final response = await _post('watch', {});
    yield* response.transform(utf8.decoder).transform(const LineSplitter()).map(_parse);
  }
}
