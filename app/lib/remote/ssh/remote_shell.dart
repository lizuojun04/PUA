import 'dart:async';
import 'dart:convert';
import 'dart:io';

class RemoteExecResult {
  const RemoteExecResult(this.exitCode, this.stdout, this.stderr);

  final int? exitCode;
  final String stdout;
  final String stderr;

  bool get ok => exitCode == 0;
}

abstract class RemoteShell {
  Future<RemoteExecResult> run(String script, {Duration timeout = const Duration(seconds: 30)});
}

abstract interface class RemoteBootstrapShell implements RemoteShell {
  Future<RemoteExecResult> runBootstrap(String script, {required Duration timeout});
}

abstract interface class RemotePlatformShell implements RemoteShell {
  bool get windowsHost;
}

String redactRemoteTokens(String text) => text
    .replaceAll(RegExp(r'"token"\s*:\s*"[^"\r\n]*'), '"token":"•••')
    .replaceAll(RegExp(r'token=[^\s&#]+', caseSensitive: false), 'token=•••');

String shQuote(String value) => "'${value.replaceAll("'", r"'\''")}'";

String loginShell(String script, {bool login = true}) {
  final escaped = script.replaceAllMapped(RegExp(r"['\\]"), (match) => "'\\${match[0]}'");
  return "sh ${login ? '-lc' : '-c'} '$escaped'";
}

class LocalProcessShell implements RemoteShell {
  LocalProcessShell({this.environment, this.workingDirectory});

  final Map<String, String>? environment;
  final String? workingDirectory;

  @override
  Future<RemoteExecResult> run(String script, {Duration timeout = const Duration(seconds: 30)}) async {
    final process = await Process.start(
      '/bin/sh',
      ['-c', script],
      environment: environment,
      workingDirectory: workingDirectory,
    );
    final out = process.stdout.transform(utf8.decoder).join();
    final err = process.stderr.transform(utf8.decoder).join();
    final code = await process.exitCode.timeout(
      timeout,
      onTimeout: () {
        process.kill();
        return -1;
      },
    );
    return RemoteExecResult(code, await out, await err);
  }
}
