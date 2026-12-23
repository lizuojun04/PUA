import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dsh_app/phone/phone_channel.dart';
import 'package:dsh_app/runtime/runtime_bridge.dart';
import 'package:dsh_app/runtime/runtime_state.dart';
import 'package:dsh_app/state/phone_state.dart' show phoneChannelProvider;
import 'package:dsh_app/usage/usage_ledger.dart';
import 'package:dsh_app/usage/usage_net.dart';
import 'package:dsh_app/usage/usage_stats.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/misc.dart' show Override;

import '../shell/golden_harness.dart' show FakeRuntime;

class FakeUsageHttp implements UsageHttp {
  final requests = <Map<String, Object?>>[];
  final urls = <Uri>[];
  int reply = 204;
  bool offline = false;

  final replies = <int>[];

  List<String> get days => [for (final r in requests) r['day']! as String];

  @override
  Future<int> post(Uri url, String json, {Duration timeout = const Duration(seconds: 10)}) async {
    urls.add(url);
    requests.add(jsonDecode(json) as Map<String, Object?>);
    if (offline) throw const SocketException('offline');
    return replies.isEmpty ? reply : replies.removeAt(0);
  }
}

class FakePhone extends PhoneChannel {
  final pushes = StreamController<PhoneStatus>.broadcast();

  @override
  Future<PhoneStatus> status() async => const PhoneStatus();

  @override
  Stream<PhoneStatus> get statusChanges => pushes.stream;
}

class NoPhone extends PhoneChannel {
  @override
  Future<PhoneStatus> status() async => const PhoneStatus.notReady();
}

const testDevice = UsageDevice(app: '0.9.9', build: 10301000, sdk: 34, abi: 'arm64-v8a', maker: 'vivo');

List<Override> usageOverrides({
  required DateTime Function() clock,
  required UsageHttp http,
  required void Function(VoidCallback? onResume) onResumes,
  String? engine,
  PhoneChannel? phone,
  UsageDevice device = testDevice,
  String lang = 'zh',
  LocalRuntimeState? runtime,
}) => [
  usageClockProvider.overrideWithValue(clock),
  usageHttpProvider.overrideWithValue(http),
  usageDeviceProvider.overrideWithValue(() async => device),
  usageLanguageProvider.overrideWithValue(() => lang),
  usageResumesProvider.overrideWithValue((onResume) {
    onResumes(onResume);
    return () => onResumes(null);
  }),
  localRuntimeProvider.overrideWith(
    () => FakeRuntime(
      runtime ??
          LocalRuntimeState(
            loaded: true,
            status: RuntimeStatus(
              phase: engine == null ? RuntimePhase.installed : RuntimePhase.running,
              currentExecutionMode: engine,
            ),
          ),
    ),
  ),
  phoneChannelProvider.overrideWithValue(phone ?? NoPhone()),
];
