import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'open_ssh_config.dart';
import 'remote_shell.dart';
import 'ssh_transport.dart';

/// Uses the user's OpenSSH configuration, agent and known_hosts without copying keys.
/// A private control socket keeps forwards on the same authenticated connection.
class OpenSshTransport implements SshTransport, SshExecTransport {
  OpenSshTransport._(this.alias, this._dir, this._master) {
    done = _master.exitCode.then((_) async {
      _closed = true;
      await _dir.delete(recursive: true);
    });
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
  final Directory _dir;
  final Process _master;
  bool _closed = false;
  @override
  late final Future<void> done;
  @override
  bool get isClosed => _closed;

  static Future<OpenSshTransport> connect(String alias) async {
    if (!validAlias.hasMatch(alias)) throw const FormatException('Invalid SSH alias');
    final dir = await Directory.systemTemp.createTemp('pua-');
    final socket = '${dir.path}/s';
    final Process master;
    try {
      master = await Process.start('ssh', [
        ..._options,
        '-M',
        '-S',
        socket,
        '-oServerAliveInterval=15',
        '-oServerAliveCountMax=3',
        '-N',
        '--',
        alias,
      ]);
    } catch (_) {
      await dir.delete();
      rethrow;
    }
    final link = OpenSshTransport._(alias, dir, master);
    final errors = StringBuffer();
    master.stderr.transform(utf8.decoder).listen(errors.write);
    unawaited(master.stdout.drain<void>());
    try {
      final until = DateTime.now().add(const Duration(seconds: 20));
      while (await FileSystemEntity.type(socket) == FileSystemEntityType.notFound) {
        if (link.isClosed || DateTime.now().isAfter(until)) {
          throw SocketException(
            errors.toString().trim().isEmpty ? 'OpenSSH could not connect to $alias' : errors.toString().trim(),
          );
        }
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      await link.ping();
      return link;
    } catch (_) {
      link.close();
      rethrow;
    }
  }

  Future<Process> _open(List<String> args, [String? command]) {
    if (_closed) throw const SshExecClosed();
    return Process.start('ssh', [
      ..._options,
      '-S',
      '${_dir.path}/s',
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
    _master.kill();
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
