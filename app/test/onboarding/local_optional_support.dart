import 'package:dsh_app/runtime/local_footprint.dart';
import 'package:dsh_app/runtime/runtime_bridge.dart';
import 'package:dsh_app/runtime/runtime_state.dart';
import 'package:flutter_riverpod/misc.dart' show Override;

import '../shell/golden_harness.dart';

const bundled = 'r5-dsh0.2.1-rc.2-node24.22.1-ubuntu24.04.5-b3f6c96ee2f2';

const missingStatus = RuntimeStatus(phase: RuntimePhase.notInstalled, bundledVersion: bundled, abi: 'arm64-v8a');

const stoppedStatus = RuntimeStatus(
  phase: RuntimePhase.installed,
  bundledVersion: bundled,
  installedVersion: bundled,
  abi: 'arm64-v8a',
  dshVersion: '0.2.1-rc.2',
  nodeVersion: '24.22.1',
);

class RecordingLocalRuntime extends FakeRuntime {
  RecordingLocalRuntime(super.initial);

  final calls = <String>[];

  @override
  Future<void> install() async => calls.add('install');

  @override
  Future<void> start() async => calls.add('start');

  @override
  Future<void> resetKeeping(ResetKeep keep) async {
    calls.add('reset:${keep.wire.join(',')}');
    state = const LocalRuntimeState(loaded: true, status: missingStatus);
  }

  void emit(RuntimeStatus status) => state = state.copyWith(status: status);
}

const roomyPhone = LocalFootprint(totalMemoryMb: 7600, freeStorageMb: 40000, unpackedMb: 749);

const smallPhone = LocalFootprint(totalMemoryMb: 3700, freeStorageMb: 40000, unpackedMb: 749);

const fullPhone = LocalFootprint(totalMemoryMb: 7600, freeStorageMb: 600, unpackedMb: 749);

Override footprint(LocalFootprint value) => localFootprintProvider.overrideWith((ref) async => value);
