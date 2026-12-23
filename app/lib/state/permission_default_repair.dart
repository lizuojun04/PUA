import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:yaml/yaml.dart';

import '../runtime/runtime_state.dart';
import '../share_code/guest_fs.dart';
import 'engine_control.dart';

const mainProfilePatch = '${GuestFs.dshHome}/profiles/web/cordis.patch.yml';

Future<void> clearAutoDefaultPreset(ProviderContainer container) async {
  try {
    final file = (await container.read(guestFsProvider.future))?.file(mainProfilePatch);
    if (file == null || !file.existsSync()) return;
    final fixed = withoutAutoDefaultPreset(file.readAsStringSync());
    if (fixed == null) return;
    final tmp = File('${file.path}.pua-tmp')..writeAsStringSync(fixed, flush: true);
    tmp.renameSync(file.path);
    debugPrint('Permissions: cleared the stored Auto default for new chats');
    if (!container.read(localRuntimeProvider).status.inSafeMode) await EngineControl.restart(container);
  } catch (error) {
    debugPrint('Permissions: could not clear the stored Auto default: $error');
  }
}

String? withoutAutoDefaultPreset(String patch) {
  final Object? rows;
  try {
    rows = loadYaml(patch);
  } on YamlException {
    return null;
  }
  if (rows is! YamlList) return null;
  final cuts = <(int, int)>[];
  for (final row in rows.nodes) {
    if (row is! YamlMap || row['id'] != 'permission' || row.containsKey('insert')) continue;
    final config = row.nodes['config'];
    if (config is! YamlMap || config['defaultPreset'] != 'auto') continue;
    final (owner, field) = config.length == 1 ? (row, 'config') : (config, 'defaultPreset');
    final key = owner.nodes.keys.cast<YamlNode>().firstWhere((k) => k.value == field).span.start.offset;
    final value = config.nodes['defaultPreset']!.span.end.offset;
    final start = patch.lastIndexOf('\n', key) + 1;
    final newline = patch.indexOf('\n', value);
    final end = newline < 0 ? patch.length : newline + 1;
    final rest = patch.substring(value, end).trim();
    if (patch.substring(start, key).trim().isNotEmpty || rest.isNotEmpty && !rest.startsWith('#')) return null;
    cuts.add((start, end));
  }
  if (cuts.isEmpty) return null;
  var out = patch;
  for (final (start, end) in cuts.reversed) {
    out = out.replaceRange(start, end, '');
  }
  return out;
}
