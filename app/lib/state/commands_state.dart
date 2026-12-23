import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../l10n/l10n.dart';
import 'android_features.dart';
import 'connection_state.dart';
import 'features_state.dart';
import 'hosts_state.dart';

enum SlashCommandKind {
  host,

  app,

  skill,
}

class SlashCommand {
  const SlashCommand({
    required this.name,
    required this.label,
    required this.description,
    this.hint,
    this.kind = SlashCommandKind.host,
    this.acceptsAttachments = false,
    this.group,
  });

  final String name;

  final String label;
  final String description;

  final String? hint;
  final SlashCommandKind kind;
  final bool acceptsAttachments;

  final String? group;

  bool get takesInput => hint != null;
}

List<SlashCommand> appSlashCommands({bool harmony = false}) => [
  SlashCommand(
    name: 'new',
    label: appL10n.commonNewChat,
    description: appL10n.stateCommandNewDescription,
    kind: SlashCommandKind.app,
  ),
  SlashCommand(
    name: 'model',
    label: appL10n.stateModelLabel,
    description: appL10n.stateCommandModelDescription,
    kind: SlashCommandKind.app,
  ),
  SlashCommand(
    name: 'export',
    label: appL10n.stateCommandExportLabel,
    description: harmony
        ? appL10n.harmonyCommandExportDescription
        : wordsForIos
        ? appL10n.iosCommandExportDescription
        : appL10n.stateCommandExportDescription,
    kind: SlashCommandKind.app,
  ),
  SlashCommand(
    name: 'terminal',
    label: appL10n.botsTerminal,
    description: appL10n.terminalCommandHint,
    kind: SlashCommandKind.app,
  ),
  SlashCommand(
    name: 'features',
    label: appL10n.stateAllFeatures,
    description: appL10n.stateCommandFeaturesDescription,
    kind: SlashCommandKind.app,
  ),
];

Map<String, ({String name, String label, String description, String? hint})> get _firstParty => {
  '@deepseek-ai/dsh-command-compact': (
    name: 'compact',
    label: appL10n.stateCompactLabel,
    description: appL10n.stateCommandCompactDescription,
    hint: null,
  ),
  '@deepseek-ai/dsh-permission-presets': (
    name: 'permission',
    label: appL10n.statePermissionLabel,
    description: appL10n.stateCommandPermissionDescription,
    hint: appL10n.stateCommandPermissionHint,
  ),
  '@deepseek-ai/dsh-plan-mode': (
    name: 'plan',
    label: appL10n.statePlanLabel,
    description: appL10n.stateCommandPlanDescription,
    hint: appL10n.stateCommandPlanHint,
  ),
  '@deepseek-ai/dsh-command-goal': (
    name: 'goal',
    label: appL10n.stateGoalLabel,
    description: appL10n.stateCommandGoalDescription,
    hint: appL10n.stateCommandGoalHint,
  ),
  '@deepseek-ai/dsh-command-feedback': (
    name: 'feedback',
    label: appL10n.stateFeedbackLabel,
    description: appL10n.stateCommandFeedbackDescription,
    hint: appL10n.stateCommandFeedbackHint,
  ),
};

const _hiddenCommands = {'export'};

const _order = ['new', 'model', 'compact', 'permission', 'plan', 'goal', 'feedback', 'export', 'terminal', 'features'];

SlashCommand? slashCommandFromJson(Object? json) {
  if (json is! Map) return null;
  final name = json['name'];
  if (name is! String || name.isEmpty) return null;
  final description = json['description'];
  final input = json['input'];
  final definitionId = json['definitionId'];
  final hostHint = input is Map && input['hint'] is String ? input['hint'] as String : null;
  final attachments = input is Map && input['attachments'] == true;
  final face = definitionId is String
      ? _firstParty[definitionId]
      : _firstParty.values.where((f) => f.name == name).firstOrNull;
  if (face != null && face.name == name) {
    return SlashCommand(
      name: name,
      label: face.label,
      description: face.description,
      hint: input is Map ? (face.hint ?? hostHint) : null,
      acceptsAttachments: attachments,
    );
  }
  return SlashCommand(
    name: name,
    label: name,
    description: description is String ? description : '',
    hint: input is Map ? (hostHint ?? '') : null,
    acceptsAttachments: attachments,
  );
}

List<SlashCommand> parseCommandList(Object? value) {
  if (value is! List) return const [];
  return [
    for (final item in value)
      if (slashCommandFromJson(item) case final command? when !_hiddenCommands.contains(command.name)) command,
  ];
}

List<SlashCommand> mergeSlashCommands(
  List<SlashCommand> host, {
  List<SlashCommand> skills = const [],
  bool harmony = false,
}) {
  final app = appSlashCommands(harmony: harmony);
  final appNames = {for (final c in app) c.name};
  final hostNames = {for (final c in host) c.name};
  final all = [
    ...app,
    for (final c in host)
      if (!appNames.contains(c.name)) c,
    for (final c in skills)
      if (!appNames.contains(c.name) && !hostNames.contains(c.name)) c,
  ];
  int rank(SlashCommand c) {
    final i = _order.indexOf(c.name);
    return i < 0 ? _order.length : i;
  }

  final indexed = all.indexed.toList()
    ..sort((a, b) {
      final byRank = rank(a.$2).compareTo(rank(b.$2));
      return byRank != 0 ? byRank : a.$1.compareTo(b.$1);
    });
  return [for (final (_, c) in indexed) c];
}

class SlashInput {
  const SlashInput(this.token, this.rest);

  final String token;

  final String? rest;

  bool get hasArgs => rest != null;
}

SlashInput? parseSlashInput(String text) {
  text = text.trimLeft();
  if (!text.startsWith('/')) return null;
  final match = RegExp(r'\s').firstMatch(text);
  if (match == null) return SlashInput(text.substring(1), null);
  return SlashInput(text.substring(1, match.start), text.substring(match.start));
}

List<SlashCommand> filterSlashCommands(List<SlashCommand> all, String token) {
  final query = token.trim().toLowerCase();
  if (query.isEmpty) return all;
  int? score(SlashCommand c) {
    final name = c.name.toLowerCase();
    final label = c.label.toLowerCase();
    if (name.startsWith(query)) return 0;
    if (label.startsWith(query)) return 1;
    if (name.contains(query) || label.contains(query)) return 2;
    if (_isSubsequence(query, name)) return 3;
    return null;
  }

  final scored = <(int, int, SlashCommand)>[
    for (final (i, c) in all.indexed)
      if (score(c) case final s?) (s, i, c),
  ]..sort((a, b) => a.$1 != b.$1 ? a.$1.compareTo(b.$1) : a.$2.compareTo(b.$2));
  return [for (final (_, _, c) in scored) c];
}

SlashCommand? resolveSlashCommand(List<SlashCommand> all, String token) {
  final query = token.trim().toLowerCase();
  if (query.isEmpty) return null;
  for (final c in all) {
    if (c.name.toLowerCase() == query || c.label.toLowerCase() == query) {
      return c;
    }
  }
  return null;
}

bool _isSubsequence(String needle, String haystack) {
  var i = 0;
  for (var j = 0; j < haystack.length && i < needle.length; j++) {
    if (haystack.codeUnitAt(j) == needle.codeUnitAt(i)) i++;
  }
  return i == needle.length;
}

final Map<HostRef, List<SlashCommand>> _lastHostCommands = {};

final hostCommandsProvider = FutureProvider.autoDispose.family<List<SlashCommand>, String?>((ref, sessionId) async {
  final conn = ref.watch(activeConnectionProvider).value;
  final host = ref.watch(activeHostProvider);
  if (conn == null) return const [];
  if (sessionId == null) return _lastHostCommands[host] ?? const [];
  final sub = conn.client.hostEvents.listen((event) {
    if (event is HostReadyEvent ||
        (event is UnknownHostEvent && (event.event == 'commands/change' || event.event == 'agent-preset/selected'))) {
      ref.invalidateSelf();
    }
  });
  ref.onDispose(() => unawaited(sub.cancel()));
  try {
    final value = await conn.client.rpc.call('commands/list', {'agentId': sessionId});
    final commands = parseCommandList(value);
    if (ref.mounted) _lastHostCommands[host] = commands;
    return commands;
  } catch (_) {
    return _lastHostCommands[host] ?? const [];
  }
});

final skillCommandsProvider = Provider.autoDispose.family<List<SlashCommand>, String?>((ref, sessionId) {
  if (sessionId == null) return const [];
  final skills = ref.watch(skillsProvider(sessionId)).value ?? const [];
  return [
    for (final s in skills)
      SlashCommand(name: s.name, label: s.name, description: s.description, hint: '', kind: SlashCommandKind.skill),
  ];
});

final slashCommandsProvider = Provider.autoDispose.family<List<SlashCommand>, String?>((ref, sessionId) {
  final host = ref.watch(hostCommandsProvider(sessionId)).value ?? const [];
  return mergeSlashCommands(
    host,
    skills: ref.watch(skillCommandsProvider(sessionId)),
    harmony: ref.watch(operatingSystemProvider) == 'ohos',
  );
});
