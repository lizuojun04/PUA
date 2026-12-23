import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../diagnostics/diagnostics_channel.dart';
import 'runtime_bridge.dart';

extension RuntimeMissing on RuntimeStatus {
  bool get runtimeMissing => phase == RuntimePhase.notInstalled && bundledVersion != null;
}

class LocalFootprint {
  const LocalFootprint({this.totalMemoryMb, this.freeStorageMb, this.unpackedMb});

  final int? totalMemoryMb;

  final int? freeStorageMb;

  final int? unpackedMb;

  static const lowMemoryMb = 5 * 1024;

  static const engineMemoryMb = 300;

  int? get requiredStorageMb => unpackedMb == null ? null : (unpackedMb! * 115 + 99) ~/ 100;

  int? get requiredRoundedMb => requiredStorageMb == null ? null : (requiredStorageMb! + 49) ~/ 50 * 50;

  bool get lowMemory => totalMemoryMb != null && totalMemoryMb! < lowMemoryMb;

  bool get lowStorage => freeStorageMb != null && requiredStorageMb != null && freeStorageMb! < requiredStorageMb!;

  bool get suggestRemote => lowMemory || lowStorage;

  static int round(int mb) => ((mb + 25) ~/ 50) * 50;
}

final localFootprintProvider = FutureProvider<LocalFootprint>((ref) async {
  final info = await ref.watch(diagnosticsChannelProvider).info();
  int? whole(Object? v) => v is num && v >= 0 ? v.round() : null;
  final unpacked = info.manifest['uncompressedBytes'];
  final memory = whole(info.device['memoryMb']);
  return LocalFootprint(
    totalMemoryMb: memory == 0 ? null : memory,
    freeStorageMb: whole(info.device['freeStorageMb']),
    unpackedMb: unpacked is num && unpacked > 0 ? (unpacked / (1024 * 1024)).round() : null,
  );
});
