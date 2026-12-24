import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;

import '../remote/ssh/agent_host_package.dart';
import '../state/agent_host_state.dart' show agentHostPackageProvider;
import '../state/app_info.dart';
import '../state/connection_state.dart' show daemonComputersProvider, thisHostPlaceProvider;
import '../state/hosts_state.dart' show HostRef, defaultHostProvider;
import 'ssh_directory.dart';
import 'this_computer.dart';
import 'windows_firewall.dart';

enum LocalHostFailure { noNode, oldNode, failed }

class LocalHostException implements Exception {
  const LocalHostException(this.kind, [this.detail]);

  final LocalHostFailure kind;

  final String? detail;

  @override
  String toString() => 'LocalHostException(${kind.name}): $detail';
}

class LocalHostPlace {
  const LocalHostPlace({required this.home, this.bundledNode, this.dataRoot, this.environment = const {}});

  final Directory home;

  final String? bundledNode;

  final Directory? dataRoot;

  final Map<String, String> environment;

  Directory get root => Directory('${home.path}/.pua');
  Directory get data => dataRoot ?? Directory('${root.path}/agents');

  static LocalHostPlace ofThisComputer() {
    final env = Platform.environment;
    final home = Directory((Platform.isLinux ? null : env['USERPROFILE']) ?? env['HOME'] ?? '.');
    if (Platform.isLinux) return LocalHostPlace(home: home, bundledNode: env['PUA_NODE_BIN']);
    final exe = File(Platform.resolvedExecutable).parent.path;
    final node = File('$exe/data/node/${Platform.isWindows ? 'node.exe' : 'node'}');
    return LocalHostPlace(home: home, bundledNode: node.existsSync() ? node.path : null);
  }
}

class LocalHost {
  LocalHost({required this.place, required this.loadPackage, this.packageId, this.probeAttempts = 3});

  final LocalHostPlace place;
  final Future<AgentHostPackage> Function() loadPackage;

  final String? packageId;
  final int probeAttempts;
  ({AgentHostPlace host, String program})? _started;
  String? _discoveredProgram;

  String? get program => _started?.program ?? _discoveredProgram ?? place.bundledNode;

  String _entry(AgentHostInstalled installed) => '${place.root.path}/host/versions/${installed.hash}/bin/pua.js';

  Future<AgentHostPlace> ensure() async {
    final (initialInstalled, running) = await (_installed(), _running()).wait;
    var installed = initialInstalled;
    if (running == null || running.host.port != _started?.host.port || running.host.token != _started?.host.token) {
      _started = null;
    }
    _discoveredProgram = running?.program;
    final repair =
        running == null &&
        installed != null &&
        (!await File(_entry(installed)).exists() || !await File('${place.root.path}/host/run.mjs').exists());
    final needsPackage =
        repair || installed == null || packageId == null || AgentHostPackage.isVersionNewer(packageId!, installed.id);
    String? node;
    if (needsPackage) {
      final package = await loadPackage();
      final newer =
          installed == null ||
          installed.hash != package.hash && installed.failed != package.hash && package.isNewerThan(installed.id);
      if (repair || newer) {
        node = await _findNode();
        await _install(node, package);
        installed =
            await _installed() ?? (throw const LocalHostException(LocalHostFailure.failed, 'nothing installed'));
      }
    }
    if (running != null) return running.host;
    node ??= await _findNode();
    final printed = await _node(node, [_entry(installed), 'start', '--json', ..._data], const Duration(seconds: 75));
    final lines = const LineSplitter().convert(printed.trim());
    final started = AgentHostPlace.parse(lines.isEmpty ? null : lines.last);
    if (started == null || await _answers(started) == null) {
      throw const LocalHostException(LocalHostFailure.failed, 'Host did not answer');
    }
    _started = (host: started, program: node);
    return started;
  }

  List<String> get _data => place.dataRoot == null ? const [] : ['--data', place.dataRoot!.path];

  Future<AgentHostInstalled?> _installed() async =>
      AgentHostInstalled.parse(await _read(File('${place.root.path}/host/state.json')));

  Future<({AgentHostPlace host, String? program})?> _running() async {
    final raw = await _read(File('${place.data.path}/host.json'));
    final found = AgentHostPlace.parse(raw);
    if (found == null || await _answers(found) == null) return null;
    return (host: found, program: _parseProgram(raw));
  }

  static String? _parseProgram(String? text) {
    if (text == null || text.isEmpty) return null;
    try {
      final json = jsonDecode(text);
      if (json is Map && json['program'] is String && (json['program'] as String).isNotEmpty) {
        return json['program'] as String;
      }
    } on FormatException catch (_) {}
    return null;
  }

  Future<AgentHostPlace?> _answers(AgentHostPlace found) async {
    final connection = found.connection(Uri(scheme: 'http', host: '127.0.0.1', port: found.port));
    try {
      for (var attempt = 0; ; attempt++) {
        try {
          await connection.agentHostPing();
          return found;
        } on DshException catch (error) {
          final between = error is DshTransportException || error is DshHttpException && error.statusCode == 503;
          if (!between || attempt + 1 >= probeAttempts) return null;
          await Future<void>.delayed(const Duration(seconds: 1));
        }
      }
    } finally {
      connection.close();
    }
  }

  static Future<String?> _read(File file) async {
    try {
      return await file.readAsString();
    } on FileSystemException {
      return null;
    }
  }

  Future<void> _install(String node, AgentHostPackage package) async {
    final name = 'incoming-${Random.secure().nextInt(1 << 32).toRadixString(16).padLeft(8, '0')}';
    final target = Directory('${place.root.path}/$name');
    for (final MapEntry(:key, :value) in package.files.entries) {
      final file = File('${target.path}/$key');
      await file.parent.create(recursive: true);
      await file.writeAsBytes(value);
    }
    await _node(node, [
      '${target.path}/bin/pua.js',
      'update',
      '--id',
      package.id,
      ..._data,
    ], const Duration(minutes: 2));
  }

  Future<String> _node(String node, List<String> args, Duration timeout) async {
    final result = await Process.run(
      node,
      args,
      workingDirectory: place.root.path,
      environment: {...place.environment, 'HOME': place.home.path, 'USERPROFILE': place.home.path},
      stdoutEncoding: utf8,
      stderrEncoding: utf8,
    ).timeout(timeout);
    if (result.exitCode != 0) {
      throw LocalHostException(LocalHostFailure.failed, '${result.stdout}${result.stderr}'.trim());
    }
    return result.stdout as String;
  }

  Future<String> _findNode() async {
    await place.root.create(recursive: true);
    final candidates = [?place.bundledNode, 'node'];
    String? old;
    for (final candidate in candidates) {
      try {
        final result = await Process.run(candidate, [
          '-p',
          'JSON.stringify([process.versions.node, process.execPath])',
        ], stdoutEncoding: utf8);
        if (result.exitCode != 0) continue;
        final [String version, String program] = jsonDecode(result.stdout as String) as List;
        if ((int.tryParse(version.split('.').first) ?? 0) >= 22) return program;
        old = version;
      } on ProcessException {
        continue;
      }
    }
    throw old == null
        ? const LocalHostException(LocalHostFailure.noNode)
        : LocalHostException(LocalHostFailure.oldNode, old);
  }
}

Future<void> watchGateway(
  DshConnection connection,
  void Function(GatewayState state) onState, {
  void Function(void Function() cancel)? onCancel,
}) async {
  final client = connection.newHttpClient()..autoUncompress = false;
  onCancel?.call(() => client.close(force: true));
  try {
    final request = await client.getUrl(connection.resolve('/pua/v1/gateway', const {'watch': '1'}));
    request.headers.set('Cookie', connection.cookie!.header);
    request.headers.set('Accept', 'text/event-stream');
    request.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');
    final response = await request.close();
    if (response.statusCode != 200) throw HttpException('watch answered ${response.statusCode}');
    final data = StringBuffer();
    await for (final line in response.transform(utf8.decoder).transform(const LineSplitter())) {
      if (line.startsWith('data:')) {
        data.write(line.substring(5).trimLeft());
      } else if (line.isEmpty && data.isNotEmpty) {
        final json = jsonDecode(data.toString());
        data.clear();
        if (json is Map<String, Object?>) onState(GatewayState.fromJson(json));
      }
    }
  } finally {
    client.close(force: true);
  }
}

final localHostPlaceProvider = Provider<LocalHostPlace>((ref) => LocalHostPlace.ofThisComputer());

final localHostProvider = Provider<LocalHost>(
  (ref) => LocalHost(
    place: ref.watch(localHostPlaceProvider),
    loadPackage: () => ref.read(agentHostPackageProvider.future),
    packageId: AppInfo.version,
  ),
);

final localComputerRetryProvider = Provider<Duration>((ref) => const Duration(seconds: 2));

class LocalComputerController extends ThisComputerController {
  int _round = 0;
  int _ups = 0;
  DshConnection? _connection;
  void Function()? _cancelWatch;
  AgentHostPlace? _place;
  Completer<AgentHostPlace>? _placed;

  @override
  ThisComputer build() {
    ref.onDispose(() {
      _round++;
      _cancelWatch?.call();
      _cancelWatch = null;
      _connection?.close();
    });
    unawaited(_run(++_round));
    return const ThisComputer();
  }

  DshConnection? get connection => _connection != null && _place != null ? _connection : null;

  String? get hostKey => _place == null ? null : '$_round/$_ups';

  Future<AgentHostPlace> place() {
    if (_place != null) return Future.value(_place);
    if (state.phase == ThisComputerPhase.failed) unawaited(retry());
    return (_placed ??= Completer<AgentHostPlace>()).future;
  }

  bool _current(int round) => ref.mounted && round == _round;

  @override
  Future<void> retry() {
    _cancelWatch?.call();
    _cancelWatch = null;
    state = const ThisComputer();
    return _run(++_round);
  }

  Future<void> _run(int round) async {
    var announced = false;
    while (_current(round)) {
      try {
        final found = await ref.read(localHostProvider).ensure();
        if (!_current(round)) return;
        _cancelWatch?.call();
        _cancelWatch = null;
        _connection?.close();
        final connection = _connection = found.connection(Uri(scheme: 'http', host: '127.0.0.1', port: found.port));
        _place = found;
        _ups++;
        _placed?.complete(found);
        _placed = null;
        final epoch = _ups;
        await watchGateway(
          connection,
          (next) {
            if (!_current(round)) return;
            announced = true;
            state = ThisComputer(phase: ThisComputerPhase.ready, gateway: next, hostEpoch: epoch);
          },
          onCancel: (cancel) {
            if (_current(round)) {
              _cancelWatch = cancel;
            } else {
              cancel();
            }
          },
        );
        if (!announced) throw const HttpException('watch closed before initial state');
      } on Object catch (error) {
        if (!_current(round)) return;
        if (!announced) {
          _placed?.completeError(const DshTransportException('Local Host startup failed'));
          _placed = null;
          state = ThisComputer(phase: ThisComputerPhase.failed, error: error);
          return;
        }
      }
      if (!_current(round)) return;
      _place = null;
      _connection?.close();
      _connection = null;
      state = const ThisComputer();
      await Future<void>.delayed(ref.read(localComputerRetryProvider));
    }
  }

  Future<void> _do(String action, {String? link, String? name, String? id}) async {
    final connection = _connection ?? (throw StateError('the host is not up'));
    final gateway = await connection.gatewayDo(action, link: link, name: name, id: id);
    if (ref.mounted && _connection == connection) {
      state = ThisComputer(phase: ThisComputerPhase.ready, gateway: gateway, hostEpoch: _ups);
    }
  }

  @override
  Future<void> pair() => _do('pair');

  @override
  Future<void> cancelPairing() => _do('cancel');

  @override
  Future<void> join(String link) => _do('join', link: link);

  @override
  Future<void> rename(String name) => _do('rename', name: name);

  @override
  Future<void> remove(String deviceId) => _do('remove', id: deviceId);

  @override
  Future<WindowsFirewallResult> allowFirewall() async {
    final program = ref.read(localHostProvider).program;
    if (program == null) return const WindowsFirewallResult.unavailable();
    final result = await ref.read(windowsFirewallProvider).allowHost(program: program);
    if (result.isAllowed && ref.mounted && _connection != null) {
      await _do('firewall');
    }
    return result;
  }

  @override
  Future<void> refreshFirewall() async {
    if (_connection != null) await _do('firewall');
  }
}

final localComputerProvider = NotifierProvider<LocalComputerController, ThisComputer>(LocalComputerController.new);

List<Override> thisComputerOverrides() => [
  defaultHostProvider.overrideWithValue(HostRef.thisComputer),
  thisComputerProvider.overrideWith(LocalComputerController.new),
  daemonComputersProvider.overrideWith(
    (ref) =>
        ref.watch(thisComputerProvider.select((c) => c.gateway))?.devices.where((d) => d.computer && d.dial).toList() ??
        const [],
  ),
  sshDirectoryProvider.overrideWith((ref) {
    final directory = SshDirectory(ref.watch(thisHostPlaceProvider)!);
    ref.onDispose(directory.close);
    return directory;
  }),
  thisHostPlaceProvider.overrideWith(
    (ref) =>
        () => (ref.read(thisComputerProvider.notifier) as LocalComputerController).place(),
  ),
];
