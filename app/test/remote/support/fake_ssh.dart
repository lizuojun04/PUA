import 'dart:async';
import 'dart:typed_data';

import 'package:dsh_app/remote/link_status.dart';
import 'package:dsh_app/remote/computer/computer_road.dart';
import 'package:dsh_app/remote/ssh/remote_shell.dart';
import 'package:dsh_app/remote/ssh/ssh_host_config.dart';
import 'package:dsh_app/remote/ssh/ssh_transport.dart';
import 'package:dsh_client/dsh_client.dart';

/// An already-running PUA Host. A reconnect must only read its address.
class FakeRemote {
  int launches = 0;
  int pid = 500;
  int port = 40100;
  String token = 'tok-0';
  final List<Object> tunnelErrors = [];

  void restartServer() {
    pid++;
    port++;
    token = 'tok-$pid';
  }

  RemoteExecResult run(String script) {
    if (script.contains('start --json')) launches++;
    if (script.contains('DSHAPP machine')) {
      return const RemoteExecResult(
        0,
        'DSHAPP ready\nDSHAPP home /home/me\nDSHAPP state {"current":{"id":"999.0.0","hash":"installed"}}\n',
        '',
      );
    }
    if (script.contains('NODE=""; OLD=""')) return const RemoteExecResult(0, 'DSHAPP ready\n', '');
    if (script.contains('agents/host.json') || script.contains('start --json')) {
      return RemoteExecResult(
        0,
        'DSHAPP ready\nDSHAPP home /home/me\nDSHAPP host {"url":"http://127.0.0.1:$port","token":"$token","pid":$pid}\n',
        '',
      );
    }
    throw StateError('Unexpected command on a live PUA host');
  }
}

/// In-memory channel; echoes when [echo] is set.
class FakeChannel implements TunnelChannel {
  FakeChannel({this.echo = false}) {
    _in.stream.listen((data) {
      if (echo) _out.add(Uint8List.fromList(data));
    }, onDone: () => _out.close());
  }

  final bool echo;
  final _in = StreamController<List<int>>();
  final _out = StreamController<Uint8List>();
  bool destroyed = false;

  @override
  Stream<Uint8List> get stream => _out.stream;

  @override
  Future<void> write(List<int> bytes) async => _in.sink.add(bytes);
  @override
  Future<void> end() => _in.sink.close();

  @override
  void destroy() {
    destroyed = true;
    if (!_out.isClosed) unawaited(_out.close());
  }
}

class FakeTransport implements SshTransport {
  FakeTransport(this.remote, {this.pingOk = true});

  final FakeRemote remote;
  bool pingOk;
  final _done = Completer<void>();
  final List<String> scripts = [];
  final List<(String, int)> tunnels = [];

  /// Simulates the network dropping the connection.
  void drop() {
    if (!_done.isCompleted) _done.complete();
  }

  @override
  Future<RemoteExecResult> run(String script, {Duration timeout = const Duration(seconds: 30)}) async {
    if (_done.isCompleted) throw const HostLinkError(HostLinkErrorKind.unreachable, 'closed', retryable: true);
    scripts.add(script);
    return remote.run(script);
  }

  @override
  Future<TunnelChannel> openTunnel(String host, int port) async {
    tunnels.add((host, port));
    if (remote.tunnelErrors.isNotEmpty) throw remote.tunnelErrors.removeAt(0);
    if (port != remote.port) throw const TunnelRefused();
    return FakeChannel(echo: true);
  }

  @override
  Future<void> ping({Duration timeout = const Duration(seconds: 10)}) async {
    if (!pingOk || _done.isCompleted) throw TimeoutException('ping');
  }

  @override
  Future<void> get done => _done.future;

  @override
  bool get isClosed => _done.isCompleted;

  @override
  void close() => drop();
}

/// Builds transports against a [FakeRemote], presenting [hostKey]; can be
/// told to fail the next connects.
class FakeSshServer {
  FakeSshServer({PresentedHostKey? hostKey})
    : hostKey = hostKey ?? const PresentedHostKey('ssh-ed25519', 'SHA256:goodkeygoodkeygoodkeygoodkeygoodkey00000');

  final remote = FakeRemote();
  PresentedHostKey hostKey;
  final List<FakeTransport> transports = [];
  final List<SshConnectParams> connects = [];

  /// Errors thrown by the next connect attempts, in order.
  final List<HostLinkError> failNext = [];

  FakeTransport get last => transports.last;

  Future<SshTransport> connect(SshConnectParams params, HostKeyCheck verify) async {
    connects.add(params);
    if (failNext.isNotEmpty) throw failNext.removeAt(0);
    final ok = await verify(hostKey);
    if (!ok) throw const HostLinkError(HostLinkErrorKind.hostKeyRejected, 'rejected');
    final t = FakeTransport(remote);
    transports.add(t);
    return t;
  }
}

/// Records connector calls and hands out unconnected clients.
class FakeConnector {
  final List<AgentsAddress> calls = [];
  final List<DshClient> clients = [];
  final List<Object> failNext = [];

  Future<DshClient> call(AgentsAddress address) async {
    calls.add(address);
    if (failNext.isNotEmpty) throw failNext.removeAt(0);
    // Never connected: points at a closed port. Only identity matters here.
    final client = DshClient(DshConnection(Uri.parse('http://127.0.0.1:9')));
    clients.add(client);
    return client;
  }
}

const sampleSsh = SshHostConfig(
  id: 'ssh-test',
  name: '电脑',
  host: '192.168.1.20',
  user: 'me',
  hostKeyType: 'ssh-ed25519',
  hostKeyFingerprint: 'SHA256:goodkeygoodkeygoodkeygoodkeygoodkey00000',
);
