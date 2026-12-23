import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:dartssh2/dartssh2.dart';

import '../../diagnostics/redact.dart';
import '../../l10n/l10n.dart';
import '../link_status.dart';
import 'remote_shell.dart';
import 'ssh_host_config.dart';
import 'windows_shell.dart';

abstract class TunnelChannel {
  Stream<Uint8List> get stream;
  Future<void> write(List<int> bytes);
  Future<void> end();
  void destroy();
}

class TunnelRefused implements Exception {
  const TunnelRefused([this.cause]);
  final Object? cause;

  @override
  String toString() => 'TunnelRefused: $cause';
}

class PresentedHostKey {
  const PresentedHostKey(this.type, this.fingerprint);

  final String type;
  final String fingerprint;

  String get shortType {
    final t = type.toLowerCase();
    if (t.contains('ed25519')) return 'ED25519';
    if (t.contains('rsa')) return 'RSA';
    if (t.contains('ecdsa')) return 'ECDSA';
    return type;
  }
}

typedef HostKeyCheck = FutureOr<bool> Function(PresentedHostKey key);

class SshConnectParams {
  const SshConnectParams({
    required this.host,
    required this.port,
    required this.username,
    required this.auth,
    required this.secrets,
    this.compression = true,
    this.connectTimeout = const Duration(seconds: 12),
    this.cancelled,
  });

  factory SshConnectParams.of(SshHostConfig config, SshSecrets secrets, {Future<void>? cancelled}) => SshConnectParams(
    host: config.host.trim(),
    port: config.port,
    username: config.user.trim(),
    auth: config.auth,
    secrets: secrets,
    compression: config.compression,
    cancelled: cancelled,
  );

  final String host;
  final int port;
  final String username;
  final SshAuthMethod auth;
  final SshSecrets secrets;
  final bool compression;
  final Duration connectTimeout;
  final Future<void>? cancelled;
}

abstract class SshTransport implements RemoteShell {
  Future<TunnelChannel> openTunnel(String host, int port);

  Future<void> ping({Duration timeout = const Duration(seconds: 10)});

  Future<void> get done;

  bool get isClosed;

  void close();
}

typedef SshTransportFactory = Future<SshTransport> Function(SshConnectParams params, HostKeyCheck verifyHostKey);

abstract interface class SshExecTransport {
  Future<SshExecChannel> execute(String command, {Duration timeout = const Duration(seconds: 30)});
}

abstract interface class SshExecChannel {
  Stream<Uint8List> get stdout;
  Stream<Uint8List> get stderr;
  Future<void> get done;
  int? get exitCode;
  String? get exitSignal;

  Future<void> write(Uint8List data);
  Future<void> endStdin();
  Future<void> close();
}

class DartSshTransport implements SshTransport, RemoteBootstrapShell, RemotePlatformShell, SshExecTransport {
  DartSshTransport.fromClient(this._client);

  final SSHClient _client;

  @override
  bool get windowsHost => isWindowsSshServer(_client.remoteVersion);

  static Future<SshTransport> connect(SshConnectParams params, HostKeyCheck verifyHostKey) async {
    var cancelled = false;
    SSHSocket? pendingSocket;
    SSHClient? pendingClient;
    unawaited(params.cancelled?.then<void>((_) {
      cancelled = true;
      pendingClient?.close();
      pendingSocket?.destroy();
    }).catchError((_) {}));
    Future<T> active<T>(Future<T> pending) => params.cancelled == null
        ? pending
        : Future.any<T>([pending, params.cancelled!.then<T>((_) => throw const SshExecClosed())]);

    List<SSHKeyPair>? identities;
    if (params.auth == SshAuthMethod.privateKey) {
      identities = await active(decodePrivateKey(params.secrets.privateKey ?? '', params.secrets.passphrase));
    } else if ((params.secrets.password ?? '').isEmpty) {
      throw HostLinkError(HostLinkErrorKind.authFailed, appL10n.remoteErrPasswordMissing);
    }

    final SSHSocket socket;
    try {
      if (cancelled) throw const SshExecClosed();
      socket = await active(SSHSocket.connect(params.host, params.port, timeout: params.connectTimeout).then((value) {
        pendingSocket = value;
        if (cancelled) {
          value.destroy();
          throw const SshExecClosed();
        }
        return value;
      }));
    } on SocketException catch (e) {
      throw describeSocketError(e, params);
    } on TimeoutException {
      throw HostLinkError(
        HostLinkErrorKind.unreachable,
        appL10n.remoteErrAddressUnresponsive(params.host, params.port),
        retryable: true,
      );
    }

    if (cancelled) {
      socket.destroy();
      throw const SshExecClosed();
    }
    HostLinkError? keyVerdict;
    final client = SSHClient(
      socket,
      username: params.username,
      compression: params.compression,
      identities: identities,
      onPasswordRequest: params.auth == SshAuthMethod.password ? () => params.secrets.password : null,
      onUserInfoRequest: params.auth == SshAuthMethod.password
          ? (request) => [for (final _ in request.prompts) params.secrets.password ?? '']
          : null,
      onVerifyHostKey: (type, fingerprint) async {
        final key = PresentedHostKey(type, utf8.decode(fingerprint, allowMalformed: true));
        try {
          return await verifyHostKey(key);
        } on HostLinkError catch (e) {
          keyVerdict = e;
          return false;
        }
      },
      keepAliveInterval: null,
      handshakeTimeout: const Duration(seconds: 20),
      authTimeout: const Duration(seconds: 30),
    );
    pendingClient = client;
    try {
      await active(client.authenticated);
    } catch (e) {
      client.close();
      if (cancelled) {
        await client.done.catchError((_) {});
        throw const SshExecClosed();
      }
      if (keyVerdict != null) throw keyVerdict!;
      throw describeSshError(e, params);
    }
    if (cancelled) {
      client.close();
      await client.done.catchError((_) {});
      throw const SshExecClosed();
    }
    return DartSshTransport.fromClient(client);
  }

  static Future<List<SSHKeyPair>> decodePrivateKey(String pem, String? passphrase) async {
    final text = pem.trim();
    if (text.isEmpty) {
      throw HostLinkError(HostLinkErrorKind.badPrivateKey, appL10n.remoteErrPrivateKeyMissing);
    }
    try {
      final pass = (passphrase == null || passphrase.isEmpty) ? null : passphrase;
      final pairs = await Isolate.run(() {
        if (pass == null && SSHKeyPair.isEncryptedPem(text)) return null;
        return SSHKeyPair.fromPem(text, pass);
      }, debugName: 'ssh-private-key');
      if (pairs == null) {
        throw HostLinkError(HostLinkErrorKind.badPrivateKey, appL10n.remoteErrKeyNeedsPassword);
      }
      if (pairs.isEmpty) throw const FormatException('no keys');
      return pairs;
    } on HostLinkError {
      rethrow;
    } on SSHKeyDecryptError catch (e) {
      throw HostLinkError(HostLinkErrorKind.badPrivateKey, appL10n.remoteErrKeyPassword, detail: e.message);
    } catch (e) {
      throw HostLinkError(
        HostLinkErrorKind.badPrivateKey,
        appL10n.remoteErrKeyUnreadable,
        detail: appL10n.remotePrivateKeyFormats(e.toString()),
      );
    }
  }

  static HostLinkError describeSocketError(SocketException e, SshConnectParams params) {
    final os = e.osError?.message ?? e.message;
    final text = '$os ${e.message}'.toLowerCase();
    final where = '${params.host}:${params.port}';
    if (text.contains('refused')) {
      return HostLinkError(
        HostLinkErrorKind.unreachable,
        appL10n.remoteErrAddressRejected(where),
        detail: os,
        retryable: true,
      );
    }
    if (text.contains('host lookup') || text.contains('name') && text.contains('resol') || text.contains('nodename')) {
      return HostLinkError(
        HostLinkErrorKind.unreachable,
        appL10n.remoteErrSshHostNotFound(params.host),
        detail: os,
        retryable: true,
      );
    }
    return HostLinkError(
      HostLinkErrorKind.unreachable,
      appL10n.remoteErrSshAddressUnresponsive(where),
      detail: os,
      retryable: true,
    );
  }

  static HostLinkError describeSshError(Object e, SshConnectParams params) {
    if (e is HostLinkError) return e;
    if (e is SSHAuthAbortError) {
      final reason = e.reason;
      if (reason is SSHHostkeyError) return describeSshError(reason, params);
      if (reason == null ||
          reason is SSHSocketError ||
          (reason is SSHDisconnectError && reason.reasonCode == _disconnectConnectionLost)) {
        return HostLinkError(
          HostLinkErrorKind.unreachable,
          appL10n.remoteErrSshInterrupted,
          detail: ['$e', if (reason != null) '$reason'].join('\n'),
          retryable: true,
        );
      }
    }
    if (e is SSHAuthError) {
      return HostLinkError(
        HostLinkErrorKind.authFailed,
        params.auth == SshAuthMethod.password ? appL10n.remoteErrUsernamePassword : appL10n.remoteErrPrivateKeyRejected,
        detail: params.auth == SshAuthMethod.privateKey
            ? appL10n.remoteAuthorizedKeysHelp(params.username, e.toString())
            : '$e',
      );
    }
    if (e is SSHHostkeyError) {
      return HostLinkError(HostLinkErrorKind.hostKeyRejected, appL10n.remoteErrFingerprintUntrusted, detail: '$e');
    }
    if (e is SocketException) return describeSocketError(e, params);
    if (e is TimeoutException) {
      return HostLinkError(
        HostLinkErrorKind.unreachable,
        appL10n.remoteErrSshHandshakeTimeout,
        detail: '$e',
        retryable: true,
      );
    }
    final text = '$e';
    if (e is SSHHandshakeError || e is SSHSocketError || e is SSHStateError || e is SSHDisconnectError) {
      return HostLinkError(
        HostLinkErrorKind.unreachable,
        appL10n.remoteErrSshInterrupted,
        detail: text,
        retryable: true,
      );
    }
    return HostLinkError(HostLinkErrorKind.other, appL10n.remoteErrSshConnection, detail: text, retryable: true);
  }

  @override
  Future<RemoteExecResult> runBootstrap(String script, {required Duration timeout,bool login=true}) {
    final random = Random.secure();
    final nonce = List.generate(16, (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
    final marker = 'DSHAPP_DONE_$nonce';
    final out = _BootstrapOutput(marker, 'stdout');
    final err = _BootstrapOutput(marker, 'stderr');
    final trap =
        r'_dsh_status=$?; trap - 0; '
        'printf ${shQuote('\n$marker stdout %s\n')} "\$_dsh_status"; '
        'printf ${shQuote('\n$marker stderr %s\n')} "\$_dsh_status" >&2; '
        r'exit "$_dsh_status"';
    final wrapped = '(\ntrap ${shQuote(trap)} 0\n$script\n)';
    final windows = windowsHost;
    final command = windows ? windowsGitBashCommand : loginShell(wrapped,login:login);
    final completed = Completer<RemoteExecResult>();
    SSHSession? session;
    StreamSubscription<Uint8List>? stdoutSubscription;
    StreamSubscription<Uint8List>? stderrSubscription;
    var stdoutDone = false;
    var stderrDone = false;
    var channelDone = false;
    var settled = false;
    late final Timer timer;

    void cleanUp() {
      timer.cancel();
      unawaited(stdoutSubscription?.cancel());
      unawaited(stderrSubscription?.cancel());
      session?.channel.destroy();
    }

    void fail(Object error, StackTrace stack) {
      if (settled) return;
      settled = true;
      out.finish();
      err.finish();
      cleanUp();
      if (error is! TimeoutException && error is! SSHError) {
        completed.completeError(error, stack);
        return;
      }
      final timeoutError = error is TimeoutException;
      final stdout = _bootstrapDiagnostic(out.text());
      final stderr = _bootstrapDiagnostic(err.text());
      completed.completeError(
        HostLinkError(
          HostLinkErrorKind.unreachable,
          timeoutError ? appL10n.remoteErrCommandTimeout : appL10n.remoteErrSshInterrupted,
          retryable: true,
          detail: [
            redactRemoteTokens(timeoutError ? 'after $timeout' : '$error'),
            if (stdout.isNotEmpty) 'stdout:\n$stdout',
            if (stderr.isNotEmpty) 'stderr:\n$stderr',
          ].join('\n'),
        ),
        stack,
      );
    }

    void finishIfReady() {
      if (settled) return;
      final framed = out.status != null && out.status == err.status;
      if (!framed && !(stdoutDone && stderrDone && channelDone)) return;
      settled = true;
      out.finish();
      err.finish();
      final result = RemoteExecResult(
        framed ? out.status : session!.exitCode,
        out.text(beforeFrame: framed),
        err.text(beforeFrame: framed),
      );
      cleanUp();
      completed.complete(result);
    }

    timer = Timer(timeout, () => fail(TimeoutException('bootstrap', timeout), StackTrace.current));
    unawaited(
      _client.execute(command).then<void>((opened) {
        if (settled) {
          opened.channel.destroy();
          return;
        }
        session = opened;
        stdoutSubscription = opened.stdout.listen(
          (data) {
            out.bytes(data);
            finishIfReady();
          },
          onDone: () {
            out.finish();
            stdoutDone = true;
            finishIfReady();
          },
          onError: fail,
        );
        stderrSubscription = opened.stderr.listen(
          (data) {
            err.bytes(data);
            finishIfReady();
          },
          onDone: () {
            err.finish();
            stderrDone = true;
            finishIfReady();
          },
          onError: fail,
        );
        unawaited(
          opened.done.then<void>((_) {
            channelDone = true;
            finishIfReady();
          }, onError: fail),
        );
        if (windows) _sendScript(opened, wrapped);
      }, onError: fail),
    );
    return completed.future;
  }

  @override
  Future<RemoteExecResult> run(String script, {Duration timeout = const Duration(seconds: 30)}) async {
    try {
      if (windowsHost) return await _runInGitBash(script).timeout(timeout);
      final result = await _client.runWithResult(loginShell(script)).timeout(timeout);
      return RemoteExecResult(
        result.exitCode,
        utf8.decode(result.stdout, allowMalformed: true),
        utf8.decode(result.stderr, allowMalformed: true),
      );
    } on TimeoutException {
      throw HostLinkError(
        HostLinkErrorKind.unreachable,
        appL10n.remoteErrCommandTimeout,
        retryable: true,
        detail: 'after $timeout',
      );
    } on SSHError catch (e) {
      throw HostLinkError(
        HostLinkErrorKind.unreachable,
        appL10n.remoteErrSshInterrupted,
        detail: '$e',
        retryable: true,
      );
    }
  }

  Future<RemoteExecResult> _runInGitBash(String script) async {
    final session = await _client.execute(windowsGitBashCommand);
    _sendScript(session, script);
    const decoder = Utf8Decoder(allowMalformed: true);
    final output = await Future.wait([
      decoder.bind(session.stdout).join(),
      decoder.bind(session.stderr).join(),
    ], eagerError: true);
    await session.done;
    return RemoteExecResult(session.exitCode, output[0], output[1]);
  }

  static void _sendScript(SSHSession session, String script) {
    session.stdin.add(windowsGitBashInput(script));
    unawaited(session.stdin.close());
  }

  @override
  Future<SshExecChannel> execute(String command, {Duration timeout = const Duration(seconds: 30)}) async {
    var abandoned = false;
    final opening = _client.execute(command).then((session) {
      if (abandoned) {
        session.channel.destroy();
        throw const SshExecClosed();
      }
      return _DartExecChannel(session);
    });
    try {
      return await opening.timeout(timeout);
    } on TimeoutException {
      abandoned = true;
      close();
      await done;
      rethrow;
    }
  }

  @override
  Future<TunnelChannel> openTunnel(String host, int port) async {
    try {
      final channel = await _client.forwardLocal(host, port, localHost: '127.0.0.1');
      return _ForwardChannel(channel);
    } on SSHChannelOpenError catch (e) {
      if (e.code == 2) throw TunnelRefused(e);
      rethrow;
    }
  }

  @override
  Future<void> ping({Duration timeout = const Duration(seconds: 10)}) => _client.ping().timeout(timeout);

  @override
  Future<void> get done => _client.done.catchError((_) {});

  @override
  bool get isClosed => _client.isClosed;

  @override
  void close() => unawaited(Future.sync(_client.close).catchError((_) {}));
}

class SshExecClosed implements Exception {
  const SshExecClosed();
}

class _DartExecChannel implements SshExecChannel {
  _DartExecChannel(this._session) {
    unawaited(_session.done.then<void>((_) {
      _ended = true;
    }));
  }

  final SSHSession _session;
  bool _ended = false;
  bool _closed = false;
  bool _inputEnded = false;

  @override
  Stream<Uint8List> get stdout => _session.stdout;
  @override
  Stream<Uint8List> get stderr => _session.stderr;
  @override
  Future<void> get done => _session.done;
  @override
  int? get exitCode => _session.exitCode;
  @override
  String? get exitSignal => _session.exitSignal?.signalName;

  @override
  Future<void> write(Uint8List data) async {
    if (_closed || _ended || _inputEnded) throw const SshExecClosed();
    await _session.stdin.addStream(Stream<Uint8List>.value(data));
    if (_closed || _ended) throw const SshExecClosed();
    await _session.flush();
  }

  @override
  Future<void> endStdin() async {
    if (_inputEnded || _ended) return;
    if (_closed) throw const SshExecClosed();
    _inputEnded = true;
    await _session.stdin.close();
  }

  @override
  Future<void> close() async {
    if (_closed) return done;
    _closed = true;
    if (!_ended) {
      try {
        _session.kill(SSHSignal.TERM);
      } catch (_) {
      }
      _session.channel.destroy();
    }
    await done;
  }
}

class _ForwardChannel implements TunnelChannel {
  _ForwardChannel(this._channel);

  final SSHForwardChannel _channel;

  @override
  Stream<Uint8List> get stream => _channel.stream;

  @override
  Future<void> write(List<int> bytes) async => _channel.sink.add(bytes);

  @override
  Future<void> end() => _channel.sink.close();

  @override
  void destroy() => _channel.destroy();
}

class _BootstrapOutput implements Sink<String> {
  _BootstrapOutput(String marker, String stream)
    : _frame = RegExp('\n${RegExp.escape(marker)} $stream ([0-9]{1,3})\r?\n'),
      _frames = RegExp('\n${RegExp.escape(marker)} (?:stdout|stderr) [0-9]{1,3}\r?\n'),
      _suffixLength = marker.length + stream.length + 8;

  final RegExp _frame;
  final RegExp _frames;
  final int _suffixLength;
  final _output = StringBuffer();
  late final _decoder = const Utf8Decoder(allowMalformed: true).startChunkedConversion(this);
  var _suffix = '';
  var _frameStart = 0;
  var _finished = false;
  int? status;

  void bytes(Uint8List bytes) => _decoder.add(bytes);

  @override
  void add(String chunk) {
    final previousLength = _output.length;
    _output.write(chunk);
    if (status != null) return;
    final scan = _suffix + chunk;
    final match = _frame.firstMatch(scan);
    if (match != null && int.parse(match[1]!) <= 255) {
      status = int.parse(match[1]!);
      _frameStart = previousLength - _suffix.length + match.start;
      _suffix = '';
      return;
    }
    _suffix = scan.length <= _suffixLength ? scan : scan.substring(scan.length - _suffixLength);
  }

  void finish() {
    if (_finished) return;
    _finished = true;
    _decoder.close();
  }

  @override
  void close() {}

  String text({bool beforeFrame = false}) {
    final value = _output.toString();
    return (beforeFrame ? value.substring(0, _frameStart) : value).replaceAll(_frames, '');
  }
}

const _disconnectConnectionLost = 10;

String _bootstrapDiagnostic(String text) {
  final redacted = redactDiagnostics(redactRemoteTokens(text)).trim();
  const limit = 4096;
  return redacted.length <= limit ? redacted : '…\n${redacted.substring(redacted.length - limit)}';
}
