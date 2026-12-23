import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../l10n/l10n.dart';
import 'engine_settings_state.dart';

const mcpManagerNs = 'mcp-manager';

final mcpServerNamePattern = RegExp(r'^[A-Za-z0-9_-]{1,32}$');

@immutable
class McpHostServer {
  const McpHostServer(this.name, this.entry, {required this.own});

  final String name;

  final Map<String, Object?> entry;

  final bool own;

  bool get http => entry['transport'] == 'streamable-http';
  bool get enabled => entry['enabled'] != false;
}

final mcpHostServersProvider = Provider<List<McpHostServer>?>((ref) {
  final view = ref.watch(engineSettingsProvider.select((s) => s.value?[mcpManagerNs]));
  if (view == null) return null;
  Map<String, Object?> servers(Map<String, Object?>? layer) => switch (layer?['servers']) {
    final Map map => map.cast<String, Object?>(),
    _ => const {},
  };
  final own = servers(view.user);
  final base = servers(view.base);
  return [
    for (final MapEntry(:key, :value) in servers(view.value).entries)
      if (value is Map)
        McpHostServer(key, value.cast<String, Object?>(), own: own.containsKey(key) && !base.containsKey(key)),
  ];
});

final mcpHostWritableProvider = Provider<bool>(
  (ref) => ref.watch(engineSettingsProvider.select((s) => s.value?.canWrite(mcpManagerNs) ?? false)),
);

final mcpHostActionsProvider = Provider<McpHostServerActions>(McpHostServerActions.new);

class McpHostServerActions {
  McpHostServerActions(this._ref);

  final Ref _ref;

  SettingsEditSession? session() {
    final settings = _ref.read(engineSettingsProvider).value;
    return settings == null ? null : _ref.read(engineSettingsProvider.notifier).edit(settings);
  }

  FieldRef _field(String name, [List<String> rest = const []]) => FieldRef(mcpManagerNs, ['servers', name, ...rest]);

  Future<String?> save(SettingsEditSession session, String name, Map<String, Object?> entry, {Map<String, Object?>? base}) =>
      _guarded(session, name, base, adding: base == null, () => _write(session, [SettingsOp.set(['servers', name], entry)], _field(name)));

  Future<String?> remove(SettingsEditSession session, String name, {required Map<String, Object?> base}) =>
      _guarded(session, name, base, () => _write(session, [SettingsOp.unset(['servers', name])], _field(name)));

  Future<String?> setEnabled(String name, bool on) async {
    final session = this.session();
    if (session == null) return appL10n.commonEngineUnreachable;
    return _write(session, [SettingsOp.set(['servers', name, 'enabled'], on)], _field(name, ['enabled']));
  }

  Future<String?> _guarded(
    SettingsEditSession session,
    String name,
    Map<String, Object?>? base,
    Future<String?> Function() write, {
    bool adding = false,
  }) async {
    if (!session.active) return appL10n.pluginsOperationHostChanged;
    final now = _ref.read(mcpHostServersProvider)?.where((s) => s.name == name).firstOrNull;
    if (adding && now != null) return appL10n.mcpProblemNameTaken;
    if (!adding && (now == null || jsonEncode(now.entry) != jsonEncode(base))) return appL10n.mcpChangedElsewhere;
    return write();
  }

  Future<String?> _write(SettingsEditSession session, List<SettingsOp> ops, FieldRef field) async {
    if (await session.write(mcpManagerNs, ops, fields: [field])) return null;
    if (!session.active) return appL10n.pluginsOperationHostChanged;
    return _ref.read(engineSettingsProvider).value?.errorOf(field) ?? appL10n.commonSaveFailed;
  }
}
