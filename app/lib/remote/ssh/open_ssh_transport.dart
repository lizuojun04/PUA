import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dsh_client/dsh_client.dart' show AgentChannel, AgentChannelDown, AgentHostPlace, DshTransportException;

import '../../desktop/linux_process.dart';
import '../host_lease.dart';
import 'open_ssh_config.dart';
import 'remote_shell.dart';
import 'ssh_transport.dart';

class OpenSshTransport implements SshTransport, SshExecTransport {
  OpenSshTransport._(this.alias, this._lease, this._place) {
    done = _lease.done.whenComplete(close);
  }

  static final validAlias = sshAliasPattern;
  static Future<List<String>> aliases(String home) => openSshAliases(home);

  static const _options = [
    '-oBatchMode=yes',
    '-oStrictHostKeyChecking=yes',
    '-oControlPersist=no',
    '-oConnectTimeout=12',
  ];
  final String alias;
  final HostLease _lease;
  final AgentHostPlace _place;
  AgentChannel? _monitor;

  // OpenSSH keepalive and the Host relay own liveness. A slow file tunnel
  // should not tear down a healthy chat or its session catalog.
  Future<bool> startRelay() async {
    final monitor = _monitor = AgentChannel(agentRelay);
    monitor.pushes.listen((event) {
      if (event is AgentChannelDown) close();
    });
    final info = await monitor.request('info', const {});
    return (info as Map)['applicationTools'] == true;
  }

  Future<WebSocket> agentRelay() async {
    if (_closed) throw const DshTransportException('SSH connection closed');
    final uri = Uri(
      scheme: 'ws',
      host: '127.0.0.1',
      port: _place.port,
      path: '/pua/client',
      queryParameters: {'ssh': alias},
    );
    try {
      return await WebSocket.connect(
        uri.toString(),
        headers: {HttpHeaders.authorizationHeader: 'Bearer ${_place.token}'},
      );
    } on IOException catch (error) {
      throw DshTransportException('PUA Host relay unavailable', error);
    }
  }

  bool _closed = false;
  @override
  late final Future<void> done;
  @override
  bool get isClosed => _closed;

  static Future<OpenSshTransport> connect(String alias, AgentHostPlace place) async {
    if (!validAlias.hasMatch(alias)) throw const FormatException('Invalid SSH alias');
    final lease = await HostLease.open(place, 'ssh', alias);
    try {
      final link = OpenSshTransport._(alias, lease, place);
      await link.ping();
      return link;
    } catch (_) {
      lease.close();
      rethrow;
    }
  }

  Future<Process> _open(List<String> args, [String? command]) {
    if (_closed) throw const SshExecClosed();
    return LinuxProcess.start('ssh', [
      ..._options,
      '-S',
      _lease.address['controlPath'] as String,
      '-oProxyCommand=false',
      ...args,
      '--',
      alias,
      ?command,
    ]);
  }

  @override
  Future<void> ping({Duration timeout = const Duration(seconds: 10)}) async {
    final result = await _open(['-O', 'check']);
    unawaited(result.stdout.drain<void>());
    unawaited(result.stderr.drain<void>());
    if (await result.exitCode.timeout(
          timeout,
          onTimeout: () {
            result.kill();
            return -1;
          },
        ) !=
        0) {
      throw const SshExecClosed();
    }
  }

  @override
  Future<RemoteExecResult> run(String script, {Duration timeout = const Duration(seconds: 30)}) async {
    final p = await _open(['-T'], loginShell(script, login: false));
    final out = p.stdout.transform(utf8.decoder).join();
    final err = p.stderr.transform(utf8.decoder).join();
    try {
      final status = await p.exitCode.timeout(timeout);
      return RemoteExecResult(status, await out, await err);
    } on TimeoutException {
      p.kill();
      rethrow;
    }
  }

  @override
  Future<SshExecChannel> execute(String command, {Duration timeout = const Duration(seconds: 30)}) async =>
      _Pipe(await _open(['-T'], command));

  @override
  Future<TunnelChannel> openTunnel(String host, int port) async {
    final pipe = _Pipe(await _open(['-W', '$host:$port']));
    unawaited(pipe.stderr.drain<void>());
    return pipe;
  }

  @override
  void close() {
    if (_closed) return;
    _closed = true;
    unawaited(_monitor?.dispose());
    _lease.close();
  }
}

class _Pipe implements TunnelChannel, SshExecChannel {
  _Pipe(this.p) {
    done = p.exitCode.then((status) {
      exitCode = status;
    });
    unawaited(p.stdin.done.catchError((_) {}));
  }
  final Process p;
  @override
  late final Future<void> done;
  @override
  int? exitCode;
  @override
  String? get exitSignal => null;
  @override
  Stream<Uint8List> get stdout => p.stdout.map(Uint8List.fromList);
  @override
  Stream<Uint8List> get stderr => p.stderr.map(Uint8List.fromList);
  @override
  Stream<Uint8List> get stream => stdout;
  @override
  Future<void> write(List<int> bytes) {
    p.stdin.add(bytes);
    return p.stdin.flush();
  }

  @override
  Future<void> end() async {
    await p.stdin.close();
  }

  @override
  Future<void> endStdin() => end();
  @override
  Future<void> close() async {
    destroy();
  }

  @override
  void destroy() {
    if (exitCode == null) p.kill();
  }
}
