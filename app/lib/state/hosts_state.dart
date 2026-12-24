import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import '../desktop/platform.dart';
import '../desktop/ssh_directory.dart';
import '../l10n/l10n.dart';
import '../remote/link_status.dart';
import '../remote/relay/dsh_remote_backend.dart';
import 'android_features.dart';
import 'app_info.dart';
import '../remote/relay/relay_backend.dart';
import '../remote/relay/webrtc_peer.dart';
import '../remote/secret_store.dart';
import '../remote/ssh/ssh_host_config.dart';
import '../remote/ssh/ssh_transport.dart';
import 'sessions_state.dart';
import 'read_list_epoch.dart';

export '../remote/link_status.dart' show HostLinkStatus, HostLinkPhase, HostLinkStep, HostLinkError, HostLinkErrorKind;
export '../remote/ssh/ssh_transport.dart' show PresentedHostKey;
export '../remote/relay/relay_backend.dart' show RelayHost, RelayTrust, RelayUser;
export '../remote/ssh/ssh_host_config.dart';

enum HostKind { local, ssh, relay, computer }

class HostRef {
  const HostRef._(this.kind, this.id, [this.name]);

  static const local = HostRef._(HostKind.local, 'local');

  const HostRef.ssh(String id) : this._(HostKind.ssh, id);

  const HostRef.relay(String id, {String? name}) : this._(HostKind.relay, id, name);

  const HostRef.computer(String id) : this._(HostKind.computer, id);

  static const thisComputer = HostRef.computer('this');

  final HostKind kind;
  final String id;
  final String? name;

  bool get isLocal => kind == HostKind.local;
  bool get isThisComputer => this == thisComputer;

  String encode() => jsonEncode({'kind': kind.name, 'id': id, if (name != null) 'name': name});

  static HostRef decode(String? raw, [HostRef fallback = local]) {
    if (raw == null || raw.isEmpty) return fallback;
    try {
      final map = jsonDecode(raw);
      if (map is! Map) return fallback;
      final id = map['id'];
      final name = map['name'];
      if (id is! String || id.isEmpty) return fallback;
      return switch (map['kind']) {
        'local' => local,
        'ssh' => HostRef.ssh(id),
        'relay' => HostRef.relay(id, name: name is String ? name : null),
        'computer' => HostRef.computer(id),
        _ => fallback,
      };
    } catch (_) {
      return fallback;
    }
  }

  @override
  bool operator ==(Object other) => other is HostRef && other.kind == kind && other.id == id;

  @override
  int get hashCode => Object.hash(kind, id);

  @override
  String toString() => 'HostRef(${kind.name}:$id)';
}

String hostLabel(HostKind kind, String? name) => switch (kind) {
  HostKind.local => isDesktop ? appL10n.desktopThisComputer : appL10n.commonThisPhone,
  HostKind.ssh => '${_short(name ?? appL10n.stateSshHost)} · SSH',
  HostKind.relay => appL10n.stateHostRemoteLabel(_short(name ?? appL10n.commonRemoteHost)),
  HostKind.computer => _short(name ?? appL10n.commonRemoteHost),
};

String _short(String name) {
  final t = name.trim();
  return t.length <= 14 ? t : '${t.substring(0, 13)}…';
}

final secretStoreProvider = Provider<SecretStore>((ref) => SecureSecretStore());

class HostsState {
  const HostsState({this.ssh = const [], this.loaded = false, this.readError});

  final List<SshHostConfig> ssh;
  final bool loaded;
  final AsyncError<Never>? readError;

  SshHostConfig? sshById(String id) {
    for (final h in ssh) {
      if (h.id == id) return h;
    }
    return null;
  }
}

class HostsController extends Notifier<HostsState> {
  static const prefsKey = 'remote_ssh_hosts';

  SecretStore get _secrets => ref.read(secretStoreProvider);
  Future<void>? _loadAttempt;

  @override
  HostsState build() {
    final directory = ref.watch(sshDirectoryProvider);
    if (directory != null) {
      StreamSubscription<List<SshHostConfig>>? subscription;
      Timer? retry;
      final ready = Completer<void>();
      _loadAttempt = ready.future;
      void watch() {
        if (!ref.mounted) return;
        void reconnect() {
          if (ref.mounted) retry = Timer(const Duration(seconds: 2), watch);
        }

        void failed(Object error, StackTrace stack) {
          if (!ref.mounted) return;
          state = HostsState(ssh: state.ssh, readError: AsyncError(error, stack));
          if (!ready.isCompleted) ready.complete();
          reconnect();
        }

        subscription = directory.watch().listen(
          (rows) {
            if (!ref.mounted) return;
            state = HostsState(ssh: rows, loaded: true);
            if (!ready.isCompleted) ready.complete();
          },
          onDone: reconnect,
          onError: failed,
          cancelOnError: true,
        );
      }

      ref.onDispose(() {
        retry?.cancel();
        unawaited(subscription?.cancel());
        if (!ready.isCompleted) ready.complete();
      });
      watch();
    } else {
      _loadAttempt = _load();
    }
    return const HostsState();
  }

  Future<void> get ready => _loadAttempt ??= _load();

  Future<void> _load() async {
    final owner = ref;
    final String? raw;
    try {
      raw = (await SharedPreferences.getInstance()).getString(prefsKey);
    } catch (error, stack) {
      if (owner.mounted) {
        _loadAttempt = null;
        state = HostsState(readError: AsyncError(error, stack));
      }
      return;
    }

    var hosts = const <SshHostConfig>[];
    try {
      if (raw != null) {
        final list = jsonDecode(raw);
        if (list is List) hosts = list.map(SshHostConfig.fromJson).whereType<SshHostConfig>().toList();
      }
    } catch (_) {}
    if (owner.mounted) state = HostsState(ssh: hosts, loaded: true);
  }

  Future<bool> _waitForSnapshot() async {
    final owner = ref;
    await ready;
    return owner.mounted && state.loaded;
  }

  Future<bool> _persist(List<SshHostConfig> hosts) async {
    state = HostsState(ssh: List.unmodifiable(hosts), loaded: true);
    try {
      final prefs = await SharedPreferences.getInstance();
      return await prefs.setString(prefsKey, jsonEncode([for (final h in hosts) h.toJson()]));
    } catch (_) {
      return false;
    }
  }

  Future<bool> saveSsh(SshHostConfig config, {SshSecrets? secrets}) async {
    if (!await _waitForSnapshot()) return false;
    return _saveLoaded(config, secrets: secrets);
  }

  Future<bool> _saveLoaded(SshHostConfig config, {SshSecrets? secrets}) async {
    ref.read(readListCredentialEpochProvider.notifier).advance();
    if (secrets != null) await _writeSecrets(config, secrets);
    final directory = ref.read(sshDirectoryProvider);
    if (directory != null) {
      final before = state;
      try {
        final rows = await directory.change('save', {'record': config.toJson()});
        if (ref.mounted && identical(before, state)) state = HostsState(ssh: rows, loaded: true);
      } on Exception {
        return false;
      }
      return true;
    }
    final hosts = [...state.ssh];
    final index = hosts.indexWhere((h) => h.id == config.id);
    if (index >= 0) {
      hosts[index] = config;
    } else {
      hosts.add(config);
    }
    return _persist(hosts);
  }

  Future<void> _writeSecrets(SshHostConfig config, SshSecrets secrets) async {
    final id = config.id;
    Future<void> put(String key, String? value) async {
      if (value == null || value.isEmpty) {
        await _secrets.delete(key);
      } else {
        await _secrets.write(key, value);
      }
    }

    if (config.auth == SshAuthMethod.password) {
      await put(SshSecrets.passwordKey(id), secrets.password);
      await _secrets.delete(SshSecrets.privateKeyKey(id));
      await _secrets.delete(SshSecrets.passphraseKey(id));
    } else {
      final key = config.auth == SshAuthMethod.privateKey;
      await put(SshSecrets.privateKeyKey(id), key ? secrets.privateKey?.trim() : null);
      await put(SshSecrets.passphraseKey(id), key ? secrets.passphrase : null);
      await _secrets.delete(SshSecrets.passwordKey(id));
    }
    await _secrets.delete('ssh.$id.attachToken');
  }

  Future<SshSecrets> loadSecrets(String id, {bool throwOnReadError = false}) async {
    Future<String?> get(String key) async {
      try {
        return await _secrets.read(key);
      } catch (_) {
        if (throwOnReadError) rethrow;
        return null;
      }
    }

    return SshSecrets(
      password: await get(SshSecrets.passwordKey(id)),
      privateKey: await get(SshSecrets.privateKeyKey(id)),
      passphrase: await get(SshSecrets.passphraseKey(id)),
    );
  }

  Future<bool> removeSsh(String id) async {
    if (!await _waitForSnapshot()) return false;
    final directory = ref.read(sshDirectoryProvider);
    var saved = true;
    if (directory != null) {
      final before = state;
      try {
        final rows = await directory.change('remove', {'id': id});
        if (!ref.mounted) return true;
        if (identical(before, state)) state = HostsState(ssh: rows, loaded: true);
      } on Exception {
        return false;
      }
    } else {
      saved = await _persist([...state.ssh.where((h) => h.id != id)]);
    }
    for (final key in [
      SshSecrets.passwordKey(id),
      SshSecrets.privateKeyKey(id),
      SshSecrets.passphraseKey(id),
      'ssh.$id.attachToken',
    ]) {
      try {
        await _secrets.delete(key);
      } catch (_) {}
    }
    unawaited(ref.read(activeHostProvider.notifier).forget((h) => h == HostRef.ssh(id)));
    return saved;
  }

  Future<void> pinHostKey(String id, PresentedHostKey key) async {
    if (!await _waitForSnapshot()) return;
    final host = state.sshById(id);
    if (host == null) return;
    await _saveLoaded(host.copyWith(hostKeyType: () => key.type, hostKeyFingerprint: () => key.fingerprint));
  }

  Future<void> resetHostKey(String id) async {
    if (!await _waitForSnapshot()) return;
    final host = state.sshById(id);
    if (host == null) return;
    await _saveLoaded(host.copyWith(hostKeyType: () => null, hostKeyFingerprint: () => null));
  }
}

final hostsProvider = NotifierProvider<HostsController, HostsState>(HostsController.new);

class RemoteAutoConnectController extends Notifier<bool> {
  static const prefsKey = 'remote_auto_connect_on_startup';
  late Future<void> _loaded;

  @override
  bool build() {
    _loaded = _load();
    return true;
  }

  Future<void> _load() async {
    try {
      final stored = (await SharedPreferences.getInstance()).getBool(prefsKey);
      if (stored != null && ref.mounted) state = stored;
    } catch (_) {}
  }

  Future<void> set(bool value) async {
    await _loaded;
    if (!ref.mounted) return;
    state = value;
    try {
      await (await SharedPreferences.getInstance()).setBool(prefsKey, value);
    } catch (_) {}
  }
}

final remoteAutoConnectProvider = NotifierProvider<RemoteAutoConnectController, bool>(RemoteAutoConnectController.new);

class RemoteCompactHistoryController extends Notifier<bool> {
  static const prefsKey = 'remote_compact_history';
  late Future<void> _loaded;

  @override
  bool build() {
    _loaded = _load();
    return false;
  }

  Future<void> get ready => _loaded;

  Future<void> _load() async {
    try {
      final stored = (await SharedPreferences.getInstance()).getBool(prefsKey);
      if (stored != null && ref.mounted) state = stored;
    } catch (_) {}
  }

  Future<void> set(bool value) async {
    await _loaded;
    if (!ref.mounted) return;
    state = value;
    try {
      await (await SharedPreferences.getInstance()).setBool(prefsKey, value);
    } catch (_) {}
  }
}

final remoteCompactHistoryProvider = NotifierProvider<RemoteCompactHistoryController, bool>(
  RemoteCompactHistoryController.new,
);

final defaultHostProvider = Provider<HostRef>((ref) => HostRef.local);

class ActiveHostController extends Notifier<HostRef> {
  static const prefsKey = 'active_host';
  final _nativeSessions = <HostRef, String>{};
  bool _touched = false;
  late Future<void> _loaded;

  @override
  HostRef build() {
    ref.read(remoteAutoConnectProvider);
    _loaded = _restore();
    return ref.read(defaultHostProvider);
  }

  Future<void> get ready => _loaded;

  Future<void> _restore() async {
    final owner = ref;
    try {
      final prefs = await SharedPreferences.getInstance();
      final restored = HostRef.decode(prefs.getString(prefsKey), ref.read(defaultHostProvider));
      final autoConnect = prefs.getBool(RemoteAutoConnectController.prefsKey) ?? true;
      if (!_touched && owner.mounted && autoConnect) state = restored;
    } catch (_) {}
  }

  void select(HostRef host) {
    _touched = true;
    if (host == state && host.name == state.name) return;
    final changed = host != state;
    if (changed) {
      final id = ref.read(currentSessionProvider.notifier).foregroundSession;
      if (id != null) _nativeSessions[state] = id;
    }
    state = host;
    if (changed) ref.read(currentSessionProvider.notifier).select(_nativeSessions.remove(host));
    unawaited(
      SharedPreferences.getInstance()
          .then((prefs) => prefs.setString(prefsKey, host.encode()))
          .catchError((_) => false),
    );
  }

  Future<void> forget(bool Function(HostRef host) gone) async {
    final fallback = ref.read(defaultHostProvider);
    final active = gone(state);
    if (active) select(fallback);
    _nativeSessions.removeWhere((host, _) => gone(host));
    if (active) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (gone(HostRef.decode(prefs.getString(prefsKey), fallback))) await prefs.setString(prefsKey, fallback.encode());
    } catch (_) {}
  }
}

final activeHostProvider = NotifierProvider<ActiveHostController, HostRef>(ActiveHostController.new);

class RelayServerController extends Notifier<String?> {
  static const prefsKey = 'remote_relay_server';
  bool _touched = false;

  @override
  String? build() {
    unawaited(_restore());
    return null;
  }

  Future<void> _restore() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getString(prefsKey);
      if (!_touched && saved != null && saved.isNotEmpty) state = saved;
    } catch (_) {}
  }

  Future<void> _set(String? origin) async {
    _touched = true;
    if (origin == state) return;
    unawaited(ref.read(activeHostProvider.notifier).forget((h) => h.kind == HostKind.relay));
    state = origin;
    try {
      final prefs = await SharedPreferences.getInstance();
      origin == null ? await prefs.remove(prefsKey) : await prefs.setString(prefsKey, origin);
    } catch (_) {}
  }

  Future<void> useDefault() => ref.read(_relayServerActionsProvider).useDefault();

  Future<void> useServer(String server) => ref.read(_relayServerActionsProvider).useServer(server);

  Future<void> loginWithPassword({required String server, required String email, required String password}) =>
      ref.read(_relayServerActionsProvider).loginWithPassword(server: server, email: email, password: password);
}

final _relayServerActionsProvider = Provider<_RelayServerActions>(_RelayServerActions.new);

class _RelayServerActions {
  _RelayServerActions(this.ref);

  final Ref ref;
  int _operation = 0;

  bool _owns(int operation, String? selection) =>
      ref.mounted && operation == _operation && ref.read(relayServerProvider) == selection;

  Future<void> useDefault() async {
    final operation = ++_operation;
    await ref.read(relayServerProvider.notifier)._set(null);
    if (_owns(operation, null)) ref.invalidate(relayAccountProvider);
  }

  Future<void> useServer(String server) async {
    final origin = DshRemoteRelayBackend.normalizeServer(server);
    final selection = origin == defaultRelayServer ? null : origin;
    final operation = ++_operation;
    await ref.read(relayServerProvider.notifier)._set(selection);
    if (_owns(operation, selection)) ref.invalidate(relayAccountProvider);
  }

  Future<void> loginWithPassword({required String server, required String email, required String password}) async {
    ref.read(readListCredentialEpochProvider.notifier).advance();
    final origin = DshRemoteRelayBackend.normalizeServer(server);
    final selection = origin == defaultRelayServer ? null : origin;
    final operation = ++_operation;
    await ref.read(relayServerProvider.notifier)._set(selection);
    if (!_owns(operation, selection)) {
      throw HostLinkError(HostLinkErrorKind.other, appL10n.remoteSignInCancelled);
    }
    final backend = ref.read(relayBackendProvider);
    await backend.loginWithPassword(email.trim(), password);
    if (_owns(operation, selection) && identical(backend, ref.read(relayBackendProvider))) {
      ref.invalidate(relayAccountProvider);
    }
  }
}

const defaultRelayServer = 'https://dsh.r2049.cn';

final relayServerProvider = NotifierProvider<RelayServerController, String?>(RelayServerController.new);

final relayBackendProvider = Provider<RelayBackend>((ref) {
  final history = ref.read(remoteCompactHistoryProvider.notifier);
  final backend = DshRemoteRelayBackend(
    secrets: ref.watch(secretStoreProvider),
    serverUrl: ref.watch(relayServerProvider),
    clientVersion: AppInfo.version.split('+').first,
    peerConnector: ref.watch(webRtcAvailableProvider) ? flutterPeerConnector : null,
    loadCompactHistory: () async {
      await history.ready;
      return ref.read(remoteCompactHistoryProvider);
    },
  );
  ref.listen<bool>(
    remoteCompactHistoryProvider,
    (_, enabled) => backend.compactHistory = enabled,
    fireImmediately: true,
  );
  unawaited(
    SharedPreferences.getInstance().then((prefs) => prefs.remove('remote_direct_p2p')).catchError((_) => false),
  );
  ref.onDispose(() => unawaited(backend.close()));
  return backend;
});

typedef UrlOpener = Future<bool> Function(Uri url);

final urlOpenerProvider = Provider<UrlOpener>(
  (ref) => (url) async {
    if (Platform.operatingSystem == 'ohos') return launchUrl(url, mode: LaunchMode.externalApplication);
    try {
      return await launchUrl(url, mode: LaunchMode.inAppBrowserView);
    } catch (_) {
      return launchUrl(url, mode: LaunchMode.externalApplication);
    }
  },
);

class RelayAccountState {
  const RelayAccountState({
    this.available = false,
    this.server = '',
    this.user,
    this.hosts = const [],
    this.providers = const [],
    this.loggingIn = false,
    this.loginUrl,
    this.refreshing = false,
    this.hostsFailed = false,
    this.error,
  });

  final bool available;
  final String server;
  final RelayUser? user;
  final List<RelayHost> hosts;

  final List<RelayAuthProvider> providers;

  final bool loggingIn;
  final Uri? loginUrl;
  final bool refreshing;

  final bool hostsFailed;
  final String? error;

  bool get signedIn => user != null;

  RelayHost? hostById(String id) {
    for (final h in hosts) {
      if (h.id == id) return h;
    }
    return null;
  }

  RelayAccountState copyWith({
    RelayUser? Function()? user,
    List<RelayHost>? hosts,
    List<RelayAuthProvider>? providers,
    bool? loggingIn,
    Uri? Function()? loginUrl,
    bool? refreshing,
    bool? hostsFailed,
    String? Function()? error,
  }) => RelayAccountState(
    available: available,
    server: server,
    user: user != null ? user() : this.user,
    hosts: hosts ?? this.hosts,
    providers: providers ?? this.providers,
    loggingIn: loggingIn ?? this.loggingIn,
    loginUrl: loginUrl != null ? loginUrl() : this.loginUrl,
    refreshing: refreshing ?? this.refreshing,
    hostsFailed: hostsFailed ?? this.hostsFailed,
    error: error != null ? error() : this.error,
  );
}

class RelayAccountController extends AsyncNotifier<RelayAccountState> {
  RelayLoginSession? _login;
  int _epoch = 0;

  RelayBackend get _backend => ref.read(relayBackendProvider);

  @override
  Future<RelayAccountState> build() async {
    final backend = ref.watch(relayBackendProvider);
    _cancelPendingLogin();
    ref.onDispose(_cancelPendingLogin);
    final base = RelayAccountState(available: backend.available, server: backend.serverLabel);
    if (!backend.available) return base;
    final RelayUser? user;
    try {
      user = await backend.currentUser();
    } catch (_) {
      return base;
    }
    if (user == null) return base.copyWith(providers: await _loginProviders(backend));
    try {
      return base.copyWith(user: () => user, hosts: await backend.listHosts());
    } catch (_) {
      return base.copyWith(user: () => user, hostsFailed: true);
    }
  }

  RelayAccountState get _now => state.value ?? const RelayAccountState();

  bool _isCurrent(int epoch, RelayBackend backend) => ref.mounted && epoch == _epoch && identical(backend, _backend);

  void _cancelPendingLogin() {
    _epoch++;
    final session = _login;
    _login = null;
    session?.cancel();
  }

  Future<void> _signedOut(int epoch, RelayBackend backend) async {
    state = AsyncData(
      _now.copyWith(user: () => null, hosts: const [], loggingIn: false, loginUrl: () => null, refreshing: false),
    );
    final providers = await _loginProviders(backend);
    if (_isCurrent(epoch, backend)) state = AsyncData(_now.copyWith(providers: providers));
  }

  static Future<List<RelayAuthProvider>> _loginProviders(RelayBackend backend) async {
    try {
      return await backend.loginProviders();
    } catch (_) {
      return const [];
    }
  }

  Future<void> login({String? providerId}) async {
    if (_now.loggingIn) return;
    final backend = _backend;
    final epoch = ++_epoch;
    ref.read(readListCredentialEpochProvider.notifier).advance();
    state = AsyncData(_now.copyWith(loggingIn: true, error: () => null));
    try {
      final session = await backend.login(providerId: providerId);
      session.completed.ignore();
      if (!_isCurrent(epoch, backend)) {
        session.cancel();
        return;
      }
      _login = session;
      state = AsyncData(_now.copyWith(loginUrl: () => session.loginUrl));
      final opened = await ref.read(urlOpenerProvider)(session.loginUrl);
      if (!_isCurrent(epoch, backend)) return;
      if (!opened) {
        state = AsyncData(_now.copyWith(error: () => appL10n.stateHostBrowserFailed));
      }
      final user = await session.completed;
      if (!_isCurrent(epoch, backend)) return;
      var failed = false;
      final hosts = await backend.listHosts(refresh: true).catchError((Object _) {
        failed = true;
        return const <RelayHost>[];
      });
      if (!_isCurrent(epoch, backend)) return;
      state = AsyncData(
        _now.copyWith(user: () => user, hosts: hosts, hostsFailed: failed, loggingIn: false, loginUrl: () => null),
      );
    } catch (e) {
      if (!_isCurrent(epoch, backend)) return;
      state = AsyncData(
        _now.copyWith(
          loggingIn: false,
          loginUrl: () => null,
          error: () => e is HostLinkError ? e.message : appL10n.stateSignInFailed,
        ),
      );
    } finally {
      if (_isCurrent(epoch, backend)) _login = null;
    }
  }

  void cancelLogin() {
    _cancelPendingLogin();
    state = AsyncData(_now.copyWith(loggingIn: false, loginUrl: () => null));
  }

  Future<void> logout() async {
    final backend = _backend;
    _cancelPendingLogin();
    final epoch = _epoch;
    ref.read(readListCredentialEpochProvider.notifier).advance();
    await backend.logout();
    if (!_isCurrent(epoch, backend)) return;
    unawaited(ref.read(activeHostProvider.notifier).forget((h) => h.kind == HostKind.relay));
    await _signedOut(epoch, backend);
  }

  Future<void> recheck() async {
    if (_now.loggingIn) return;
    final backend = _backend;
    final epoch = _epoch;
    final RelayUser? user;
    try {
      user = await backend.currentUser();
    } catch (_) {
      return;
    }
    if (_isCurrent(epoch, backend) && user == null) await _signedOut(epoch, backend);
  }

  Future<void> refresh() async {
    if (!_now.signedIn) return;
    final backend = _backend;
    final epoch = _epoch;
    state = AsyncData(_now.copyWith(refreshing: true));
    try {
      final hosts = await backend.listHosts(refresh: true);
      if (!_isCurrent(epoch, backend)) return;
      state = AsyncData(_now.copyWith(hosts: hosts, hostsFailed: false, refreshing: false, error: () => null));
    } catch (_) {
      if (!_isCurrent(epoch, backend)) return;
      await recheck();
      if (_isCurrent(epoch, backend)) state = AsyncData(_now.copyWith(refreshing: false, hostsFailed: true));
    }
  }
}

final relayAccountProvider = AsyncNotifierProvider<RelayAccountController, RelayAccountState>(
  RelayAccountController.new,
);
