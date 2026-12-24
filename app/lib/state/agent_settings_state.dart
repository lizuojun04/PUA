import 'host_projection.dart';

import 'dart:async';
import 'dart:convert';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../l10n/l10n.dart';
import 'agent_backend_state.dart';
import 'agent_channel_models.dart';
import 'model_channels_state.dart';
import 'connection_state.dart';
import 'hosts_state.dart';

final agentApiKeysProvider = FutureProvider.autoDispose.family<AgentApiKeys?, String>((ref, backend) async {
  ref.watch(hostConfigProvider);
  final connection = ref.watch(activeConnectionProvider.select((connection) => connection.value));
  if (connection == null) return null;
  final channel = connection.client.openAgentChannel();
  try {
    return await channel.apiKeys(backend);
  } finally {
    unawaited(channel.dispose());
  }
}, retry: (_, _) => null);

bool agentOpUnsupported(Object? error) => error is DshRemoteException && error.code == 'agent-backends/unsupported';

final agentInventoryProvider = FutureProvider.autoDispose.family<AgentInventory?, String>((ref, backend) async {
  final key = ref.watch(agentChatProvider.select((v) => v.backendId == backend ? v.session?.key : null));
  if (key == null) return null;
  return ref.read(agentChatProvider.notifier).inventory();
}, retry: (_, _) => null);

Future<String?> installAgentBackend(
  DshClient client,
  String backend, {
  required ValueChanged<String> onLine,
  String? version,
  bool reload = false,
  bool exact = false,
}) async {
  final channel = client.openAgentChannel();
  final progress = channel.installProgress.listen((update) {
    final line = update.text?.trim();
    if (update.backend == backend && line != null && line.isNotEmpty) onLine(line);
  });
  try {
    final result = reload
        ? await channel.reloadBackend(backend)
        : version != null
        ? await channel.updateBackend(backend, version, exact: exact)
        : await channel.installBackend(backend);
    return result.ok ? null : (result.tail.isEmpty ? '' : result.tail.last);
  } finally {
    unawaited(progress.cancel());
    unawaited(channel.dispose());
  }
}

@immutable
class AgentChatDefaults {
  const AgentChatDefaults({
    this.model,
    this.mode,
    this.effort,
    this.loaded = false,
    this.learned = false,
    this.models = const [],
    this.modes = const [],
    this.efforts = const [],
    this.images = false,
    this.commands = const [],
  });

  factory AgentChatDefaults.fromJson(Object? json) {
    final map = json is Map ? json : const {};
    List<AgentOption> options(String name) => [
      for (final option in map[name] is List ? map[name] as List : const []) AgentOption.fromJson(option),
    ];
    String? pick(String name) => map[name] is String ? map[name] as String : null;
    return AgentChatDefaults(
      model: pick('model'),
      mode: pick('mode'),
      effort: pick('effort'),
      loaded: true,
      learned: map['learned'] == true,
      models: options('models'),
      modes: options('modes'),
      efforts: options('efforts'),
      images: map['images'] == true,
      commands: [
        for (final command in map['commands'] is List ? map['commands'] as List : const [])
          AgentCommand.fromJson(command),
      ],
    );
  }

  final String? model;
  final String? mode;
  final String? effort;

  final bool loaded;

  final bool learned;
  final List<AgentOption> models;
  final List<AgentOption> modes;
  final List<AgentOption> efforts;

  final bool images;

  final List<AgentCommand> commands;

  Map<String, Object?> toJson() {
    List<Map<String, Object?>> rows(List<AgentOption> options) => [
      for (final option in options) {'id': option.id, 'label': option.label, 'description': ?option.description},
    ];
    return {
      'learned': learned,
      'models': rows(models),
      'modes': rows(modes),
      'efforts': rows(efforts),
      'images': images,
      'commands': [
        for (final command in commands)
          {'name': command.name, 'description': ?command.description, 'argumentHint': ?command.argumentHint},
      ],
    };
  }
}

bool agentModeIsBypass(String? mode) =>
    mode == 'bypassPermissions' || mode == 'full-access' || mode == 'danger-full-access';

String agentBypassModeFor(String backendId, [List<AgentOption> modes = const []]) {
  for (final option in modes) {
    if (agentModeIsBypass(option.id)) return option.id;
  }
  return backendId == 'codex' ? 'full-access' : 'bypassPermissions';
}

List<AgentOption> agentKnownModes(String backend) {
  final l10n = appL10n;
  AgentOption mode(String id, String label) => AgentOption(id: id, label: label);
  return switch (backend) {
    'dsh' || 'acp:dsh' => [mode('default', l10n.commonDefault), mode('bypassPermissions', l10n.agentModeBypass)],
    'claude' => [
      mode('default', l10n.commonDefault),
      mode('acceptEdits', l10n.agentModeAcceptEdits),
      mode('plan', l10n.agentModePlan),
      mode('bypassPermissions', l10n.agentModeBypass),
    ],
    'codex' => [
      mode('read-only', l10n.agentModeReadOnly),
      mode('auto', l10n.agentModeAuto),
      mode('full-access', l10n.agentModeFullAccess),
    ],
    'acp:agy' => [
      mode('default', l10n.commonDefault),
      mode('accept-edits', l10n.agentModeAcceptEdits),
      mode('auto', l10n.agentModeAuto),
      mode('plan', l10n.agentModePlan),
      mode('bypassPermissions', l10n.agentModeBypass),
    ],
    _ => const [],
  };
}

String _defaultsKey(HostRef host, String backend) => 'agent_capabilities.${host.kind.name}.${host.id}.$backend';

Future<AgentChatDefaults> readAgentChatDefaults(HostRef host, String backend) async {
  try {
    final stored = (await SharedPreferences.getInstance()).getString(_defaultsKey(host, backend));
    if (stored != null) {
      final defaults = AgentChatDefaults.fromJson(jsonDecode(stored));
      if (defaults.learned) return defaults;
    }
  } catch (_) {}
  return AgentChatDefaults(modes: agentKnownModes(backend), loaded: true);
}

typedef AgentHostBackend = ({HostRef host, String backend});

class AgentHostDefaultsController extends Notifier<AgentChatDefaults> {
  AgentHostDefaultsController(this._arg);

  final AgentHostBackend _arg;

  AgentChatDefaults _shared(AgentChatDefaults value, Map? prefs) {
    if (prefs == null) return value;
    final defaults = prefs['defaults'] as Map?;
    final fields = (defaults?[_arg.backend] as Map?) ?? const {};
    return AgentChatDefaults.fromJson({
      ...value.toJson(),
      for (final key in ['model', 'effort', 'mode']) key: fields[key],
    });
  }

  @override
  AgentChatDefaults build() {
    ref.listen(hostPreferencesProvider, (_, next) {
      if (ref.read(activeHostProvider) == _arg.host) state = _shared(state, next);
    });
    unawaited(
      readAgentChatDefaults(_arg.host, _arg.backend).then((stored) {
        if (ref.mounted && ref.read(activeHostProvider) == _arg.host) {
          state = _shared(stored, ref.read(hostPreferencesProvider));
        }
      }),
    );
    return AgentChatDefaults(modes: agentKnownModes(_arg.backend));
  }

  Future<void> pick({Object? model = _keep, Object? mode = _keep, Object? effort = _keep}) async {
    if (ref.read(activeHostProvider) != _arg.host) return;
    final prefs = await changeHostPreferences(ref, {
      'backend': _arg.backend,
      if (!identical(model, _keep)) 'model': model,
      if (!identical(mode, _keep)) 'mode': mode,
      if (!identical(effort, _keep)) 'effort': effort,
    });
    if (ref.mounted && ref.read(activeHostProvider) == _arg.host) state = _shared(state, prefs);
  }

  Future<void> learn(AgentSessionCapabilities caps) => _update(
    (d) => AgentChatDefaults(
      model: d.model,
      mode: d.mode,
      effort: d.effort,
      loaded: true,
      learned: true,
      models: caps.models,
      modes: caps.modes,
      efforts: caps.efforts,
      images: caps.images,
      commands: caps.commands.isEmpty ? d.commands : caps.commands,
    ),
  );

  Future<void> learnCommands(List<AgentCommand> commands) => _update(
    (d) => AgentChatDefaults(
      model: d.model,
      mode: d.mode,
      effort: d.effort,
      loaded: true,
      learned: d.learned,
      models: d.models,
      modes: d.modes,
      efforts: d.efforts,
      images: d.images,
      commands: commands,
    ),
  );

  Future<void> _update(AgentChatDefaults Function(AgentChatDefaults) change) async {
    final next = change(await readAgentChatDefaults(_arg.host, _arg.backend));
    try {
      await (await SharedPreferences.getInstance()).setString(
        _defaultsKey(_arg.host, _arg.backend),
        jsonEncode(next.toJson()),
      );
    } catch (_) {}
    if (ref.mounted && ref.read(activeHostProvider) == _arg.host) {
      state = _shared(next, ref.read(hostPreferencesProvider));
    }
  }
}

final agentHostDefaultsProvider =
    NotifierProvider.family<AgentHostDefaultsController, AgentChatDefaults, AgentHostBackend>(
      AgentHostDefaultsController.new,
    );

class AgentChatDefaultsController extends Notifier<AgentChatDefaults> {
  AgentChatDefaultsController(this._backend);

  final String _backend;
  late HostRef _host;

  @override
  AgentChatDefaults build() {
    _host = ref.watch(activeHostProvider);
    final defaults = ref.watch(agentHostDefaultsProvider((host: _host, backend: _backend)));
    final active = ref.watch(
      agentBackendsProvider.select(
        (s) => s.value?.backends.where((b) => b.id == _backend).firstOrNull?.activeChannel?.id,
      ),
    );
    if (active == null) return defaults;
    final channels = ref.watch(modelChannelsProvider).value;
    if (channels == null) return defaults;
    final models = [
      for (final channel in channels.channels)
        if (channel.uses.contains(_backend) && (channel.id == active || _backend == 'acp:pi'))
          ...channelModelOptions(_backend, channel),
    ];
    if (models.isEmpty) return defaults;
    return AgentChatDefaults(
      model: resolveChatModel(models, defaults.model) ?? models.first.id,
      mode: defaults.mode,
      effort: defaults.effort,
      loaded: defaults.loaded,
      learned: true,
      models: models,
      modes: defaults.modes,
      efforts: defaults.efforts,
      images: defaults.images,
      commands: defaults.commands,
    );
  }

  Future<void> pick({Object? model = _keep, Object? mode = _keep, Object? effort = _keep}) => ref
      .read(agentHostDefaultsProvider((host: _host, backend: _backend)).notifier)
      .pick(model: model, mode: mode, effort: effort);

  Future<void> learn(AgentSessionCapabilities caps) =>
      ref.read(agentHostDefaultsProvider((host: _host, backend: _backend)).notifier).learn(caps);

  Future<void> learnCommands(List<AgentCommand> commands) =>
      ref.read(agentHostDefaultsProvider((host: _host, backend: _backend)).notifier).learnCommands(commands);
}

const _keep = Object();

final agentChatDefaultsProvider = NotifierProvider.family<AgentChatDefaultsController, AgentChatDefaults, String>(
  AgentChatDefaultsController.new,
);

final agentChatControlsProvider = Provider<({AgentChatView view, bool unknown})>((ref) {
  final view = ref.watch(agentChatProvider);
  if (view.started) return (view: view, unknown: false);
  final defaults = ref.watch(agentChatDefaultsProvider(view.backendId));
  final modes = defaults.modes.isNotEmpty ? defaults.modes : agentKnownModes(view.backendId);
  return (
    view: view.withCapabilities(
      AgentSessionCapabilities(
        model: defaults.model,
        models: defaults.models,
        mode: view.saved != null ? (view.pendingMode ?? view.transcript.mode) : defaults.mode,
        modes: modes,
        effort: defaults.effort,
        efforts: defaults.efforts,
      ),
    ),
    unknown: !defaults.learned,
  );
});

Future<void> pickAgentModel(WidgetRef ref, String model) {
  final view = ref.read(agentChatProvider);
  if (view.started) return ref.read(agentChatProvider.notifier).setModel(model);
  return ref.read(agentChatDefaultsProvider(view.backendId).notifier).pick(model: model);
}

Future<void> pickAgentEffort(WidgetRef ref, String? effort) {
  final view = ref.read(agentChatProvider);
  if (view.started) return ref.read(agentChatProvider.notifier).setEffort(effort);
  return ref.read(agentChatDefaultsProvider(view.backendId).notifier).pick(effort: effort);
}

Future<String?> pickAgentMode(WidgetRef ref, String mode) async {
  final view = ref.read(agentChatProvider);
  if (view.started) return ref.read(agentChatProvider.notifier).setMode(mode);
  if (view.saved != null) {
    ref.read(agentChatProvider.notifier).setPendingMode(mode);
    return null;
  }
  await ref.read(agentChatDefaultsProvider(view.backendId).notifier).pick(mode: mode);
  return null;
}
