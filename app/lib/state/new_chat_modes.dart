import 'dart:async';
import 'dart:convert';

import 'package:dsh_client/dsh_client.dart' show AgentPresetInfo, ModelSelection;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'hosts_state.dart' show HostRef;
import 'models_state.dart' show modelSelectionScopeProvider;

const hiddenNewChatPresets = {'pua-companion-full', 'pua-diagnostics'};

List<AgentPresetInfo> newChatPresets(List<AgentPresetInfo>? all) => [
  for (final preset in all ?? const <AgentPresetInfo>[])
    if (!hiddenNewChatPresets.contains(preset.id)) preset,
];

AgentPresetInfo? defaultPreset(List<AgentPresetInfo> presets) {
  for (final preset in presets) {
    if (preset.isDefault) return preset;
  }
  return presets.isEmpty ? null : presets.first;
}

AgentPresetInfo? presetInsteadOfMissing(List<AgentPresetInfo> all) => defaultPreset([
  for (final preset in newChatPresets(all))
    if (preset.broken == null) preset,
]);

class NewChatModes {
  const NewChatModes({this.preset, this.permission});

  final String? preset;

  final String? permission;

  bool get isEmpty => preset == null && permission == null;

  NewChatModes withPreset(String? value) => NewChatModes(preset: value, permission: permission);
  NewChatModes withPermission(String? value) => NewChatModes(preset: preset, permission: value);

  @override
  bool operator ==(Object other) => other is NewChatModes && other.preset == preset && other.permission == permission;

  @override
  int get hashCode => Object.hash(preset, permission);
}

class PendingNewChatModes extends Notifier<NewChatModes> {
  @override
  NewChatModes build() {
    ref.watch(modelSelectionScopeProvider);
    return const NewChatModes();
  }

  void selectPreset(String? preset) => state = state.withPreset(preset);

  void selectPermission(String? permission) => state = state.withPermission(permission);

  void clear() => state = const NewChatModes();
}

final pendingNewChatModesProvider = NotifierProvider<PendingNewChatModes, NewChatModes>(PendingNewChatModes.new);

class OwedSetup {
  const OwedSetup({this.preset, this.permission, this.model});

  final String? preset;
  final String? permission;
  final ModelSelection? model;

  bool get isEmpty => preset == null && permission == null && model == null;

  Map<String, Object?> toJson() => {
    if (preset != null) 'preset': preset,
    if (permission != null) 'permission': permission,
    if (model case final model?) 'model': model.toJson(),
  };

  static OwedSetup fromJson(Object? json) {
    if (json is! Map) return const OwedSetup();
    final preset = json['preset'];
    final permission = json['permission'];
    return OwedSetup(
      preset: preset is String ? preset : null,
      permission: permission is String ? permission : null,
      model: ModelSelection.fromJson(json['model']),
    );
  }
}

bool _sameModel(ModelSelection? a, ModelSelection b) =>
    a != null && a.provider == b.provider && a.model == b.model && a.reasoningEffort == b.reasoningEffort;

class OwedSetups extends Notifier<Map<String, OwedSetup>> {
  static const preferenceKey = 'new_chat_owed_setup_v1';

  static const limit = 20;

  late Future<void> _restored;

  final _touched = <String>{};

  static String key(HostRef host, String sessionId) => jsonEncode([host.kind.name, host.id, sessionId]);

  @override
  Map<String, OwedSetup> build() {
    _restored = _restore();
    return const {};
  }

  Future<void> _restore() async {
    final restored = <String, OwedSetup>{};
    try {
      final raw = (await SharedPreferences.getInstance()).getString(preferenceKey);
      if (raw != null) {
        for (final MapEntry(:key, :value) in (jsonDecode(raw) as Map).entries) {
          final setup = OwedSetup.fromJson(value);
          if (!setup.isEmpty) restored[key as String] = setup;
        }
      }
    } catch (_) {
    }
    if (!ref.mounted) return;
    restored.removeWhere((key, _) => _touched.contains(key));
    state = Map.unmodifiable({...restored, ...state});
  }

  OwedSetup? of(HostRef host, String sessionId) => state[key(host, sessionId)];

  void put(HostRef host, String sessionId, OwedSetup setup) {
    final k = key(host, sessionId);
    _touched.add(k);
    final next = {...state}..remove(k);
    if (!setup.isEmpty) next[k] = setup;
    final keep = next.entries.skip(next.length > limit ? next.length - limit : 0);
    state = Map.unmodifiable(Map.fromEntries(keep));
    unawaited(_write());
  }

  void settled(HostRef host, String sessionId, {String? preset, String? permission, ModelSelection? model}) {
    final owed = of(host, sessionId);
    if (owed == null) return;
    put(
      host,
      sessionId,
      OwedSetup(
        preset: preset != null && owed.preset == preset ? null : owed.preset,
        permission: permission != null && owed.permission == permission ? null : owed.permission,
        model: model != null && _sameModel(owed.model, model) ? null : owed.model,
      ),
    );
  }

  void dropModel(HostRef host, String sessionId) {
    final owed = of(host, sessionId);
    if (owed?.model == null) return;
    put(host, sessionId, OwedSetup(preset: owed!.preset, permission: owed.permission));
  }

  Future<void> _write() async {
    await _restored;
    if (!ref.mounted) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (state.isEmpty) {
        await prefs.remove(preferenceKey);
      } else {
        await prefs.setString(preferenceKey, jsonEncode({for (final e in state.entries) e.key: e.value.toJson()}));
      }
    } catch (_) {}
  }
}

final owedSetupsProvider = NotifierProvider<OwedSetups, Map<String, OwedSetup>>(OwedSetups.new);
