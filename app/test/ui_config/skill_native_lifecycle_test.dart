import 'dart:async';
import 'dart:io';

import 'package:dsh_app/runtime/runtime_bridge.dart';
import 'package:dsh_app/ui_config/ui_config.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support.dart' show tempRootfs;

UiSkillBundle bundle([String name = uiSkillName]) =>
    UiSkillBundle({'SKILL.md': '---\n# pua:managed\nname: $name\n---\nfixture\n'}, name: name);

class Request {
  Request(this.id, this.token, this.name, this.root, this.generation);
  final String id;
  final String token;
  final String name;
  final String root;
  final int? generation;
  final completion = Completer<ManagedSkillInstallResponse>();
  void complete({String result = 'installed', bool current = true}) {
    completion.complete(ManagedSkillInstallResponse(result: result, current: current));
  }
}

class Bridge extends RuntimeBridge {
  final requests = <Request>[];
  final cancelled = <String>[];
  void Function(Request)? onRequest;

  @override
  Future<ManagedSkillInstallResponse> installManagedSkill({
    required String requestId,
    required String expectedRoot,
    required String expectedToken,
    required int? expectedGeneration,
    required String name,
    required Map<String, String> files,
  }) {
    final request = Request(requestId, expectedToken, name, expectedRoot, expectedGeneration);
    requests.add(request);
    onRequest?.call(request);
    return request.completion.future;
  }

  @override
  Future<void> cancelManagedSkill(String requestId) async => cancelled.add(requestId);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;
  late Bridge bridge;
  const ready = RuntimeStatus(
    phase: RuntimePhase.running,
    baseUrl: 'http://127.0.0.1:1',
    token: 'fixture',
    managedSkillGeneration: 7,
  );
  setUp(() {
    root = tempRootfs();
    bridge = Bridge();
  });
  tearDown(() => root.deleteSync(recursive: true));
  Future<UiSkillInstallResult?> install({RuntimeStatus status = ready, UiRootfsResolver? resolve}) =>
      installLocalUiSkill(status: status, bridge: bridge, resolve: resolve ?? () async => root, bundle: bundle());

  test('an explicit request installs just the selected skill for the confirmed engine generation', () async {
    bridge.onRequest = (request) => request.complete();
    expect(await install(), UiSkillInstallResult.installed);
    final request = bridge.requests.single;
    expect(request.name, uiSkillName);
    expect(request.root, root.path);
    expect(request.generation, 7);
    expect(request.token, ready.token);
  });
  test('an unverified or stopped engine cannot receive files', () async {
    for (final status in [
      const RuntimeStatus(phase: RuntimePhase.running, baseUrl: 'http://127.0.0.1:1'),
      const RuntimeStatus(phase: RuntimePhase.running, baseUrl: 'http://127.0.0.1:1', token: ''),
      const RuntimeStatus(phase: RuntimePhase.starting),
    ]) {
      expect(await install(status: status), isNull);
    }
    expect(await install(resolve: () async => null), UiSkillInstallResult.noHome);
    expect(bridge.requests, isEmpty);
  });
  test('an old response cannot report success or retry on a replacement engine', () async {
    bridge.onRequest = (request) => request.complete(current: false);
    expect(await install(), isNull);
    expect(bridge.requests, hasLength(1));
  });
  test('native bridge errors do not fall back to direct filesystem writes', () async {
    bridge.onRequest = (request) => request.completion.completeError(MissingPluginException());
    await expectLater(install(), throwsA(isA<MissingPluginException>()));
    expect(File('${root.path}/root/.dsh/skills/$uiSkillName/SKILL.md').existsSync(), isFalse);
  });

  test('private MethodChannel preserves request identity and decodes current', () async {
    const channel = MethodChannel('phase2-runtime-wire');
    final calls = <MethodCall>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return call.method == 'installManagedSkill' ? {'result': 'installed', 'current': false, 'reason': 'stale'} : null;
    });
    try {
      final bridge = RuntimeBridge(methods: channel);
      final response = await bridge.installManagedSkill(
        requestId: 'unique',
        expectedRoot: '/fixture/root',
        expectedToken: 'fixture-only',
        expectedGeneration: 7,
        name: uiSkillName,
        files: bundle().files,
      );
      expect(response.result, 'installed');
      expect(response.current, isFalse);
      expect(response.reason, 'stale');
      await bridge.cancelManagedSkill('unique');
      expect(calls.map((c) => c.method), ['installManagedSkill', 'cancelManagedSkill']);
      expect((calls.first.arguments as Map)['requestId'], 'unique');
      expect((calls.first.arguments as Map)['expectedGeneration'], 7);
      expect((calls.last.arguments as Map), {'requestId': 'unique'});
    } finally {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
    }
  });

  test('private generation status is a positive integer or unknown', () {
    for (final value in [null, 0, -1, 1.0, '1', true]) {
      expect(
        RuntimeStatus.fromMap({'phase': 'running', 'managedSkillGeneration': value}).managedSkillGeneration,
        isNull,
      );
    }
    expect(RuntimeStatus.fromMap({'phase': 'running', 'managedSkillGeneration': 9}).managedSkillGeneration, 9);
    expect(
      const RuntimeStatus(phase: RuntimePhase.running, baseUrl: 'http://fixture', token: 'fixture').isRunning,
      isTrue,
    );
  });
}
