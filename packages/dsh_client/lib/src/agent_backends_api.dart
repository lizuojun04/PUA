library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'carrier.dart';
import 'connection.dart';
import 'errors.dart';
import 'hive/feed.dart';
import 'hive/node.dart';
import 'json.dart';
import 'mux.dart';
import 'session_api.dart';

part 'agent_backends_channels_api.dart';
part 'agent_backends_feeds.dart';
part 'agent_review.dart';
part 'agent_panel.dart';
part 'agent_backends_remote.dart';
part 'agent_session_catalog.dart';
part 'agent_host_ops.dart';
part 'hive_watch.dart';

const agentBackendsPath = '/pua/v1/agent-backends';
const agentBackendsChannelPath = '$agentBackendsPath/channel';
const agentBackendsCallEndpoint = 'agentBackends/call';
const agentBackendsWatchEndpoint = 'agentBackends/watch';
const agentBackendsImageEndpoint = 'agentBackends/image';

class AgentFeatures {
  const AgentFeatures([this._data = const {}]);
  List<({String id, bool needsTarget})> get nativePlugins => [
    for (final item in asListOrEmpty(_data['nativePlugins']))
      if (item case {'id': final String id, 'needsTarget': final bool target}) (id: id, needsTarget: target),
  ];
  final Map<String, dynamic> _data;
  bool get steer => _data['steer'] == true;
  bool get hostLogin => _data['hostLogin'] == true;
  String? get logout => asString(_data['logout']);
  String? get logoutNotice => asString(_data['logoutNotice']);
  String? get loginHint => asString(_data['loginHint']);
  bool get channelBinding => _data['channelBinding'] == true;
  bool get supportsApiKey => _data['supportsApiKey'] == true;
  String? get apiKeyForm => asString(_data['apiKeyForm']);
  bool get multiple => _data['multiple'] == true;
  bool get installable => _data['installable'] == true;
  bool get sessionSource => _data['sessionSource'] == true;
  bool get bundled => _data['bundled'] == true;
  bool get component => _data['component'] == true;
  bool get featured => _data['featured'] == true;
  bool get executableOverride => _data['executableOverride'] == true;
  bool get previewBeforeWake => _data['supportsPreviewBeforeWake'] == true;
  bool get usage => _data['supportsUsage'] == true;
  String? get modeCommand => asString(_data['modeCommand']);
  String? get loginCode => asString(_data['loginCode']);
  String? get installNotice => asString(_data['installNotice']);
  String? get defaultMode => asString(_data['defaultMode']);
  List<String> get defaultModes => asStringList(_data['defaultModes']);
}

class AgentBackendInfo {
  const AgentBackendInfo({
    required this.id,
    required this.label,
    required this.acp,
    required this.installed,
    this.features = const AgentFeatures(),
    this.settingsPage,
    this.auth,
    this.version,
    this.versioned = false,
    this.verifiedVersion,
    this.hint,
    this.stale = false,
    this.loginInSession = false,
    this.installVersion,
    this.uninstallTarget,
    this.enabled,
    this.resumable = false,
    this.apiKey,
    this.activeChannel,
    this.oauth,
    this.status,
    this.executablePath,
    this.source,
    this.offPath = false,
    this.diagnostic,
    this.overridePath,
    bool? cliFound,
  }) : _cliFound = cliFound;

  factory AgentBackendInfo.fromJson(Object? json) {
    final map = asMapOrEmpty(json);
    final id = asString(map['id']);
    if (id == null || id.isEmpty) throw const FormatException('agent-backends: backend without id');
    final activeChannelMap = asMap(map['activeChannel']);
    return AgentBackendInfo(
      id: id,
      label: asString(map['label']) ?? id,
      acp: map['kind'] == 'acp',
      installed: asBool(map['installed']) ?? false,
      features: AgentFeatures(asMapOrEmpty(map['features'])),
      settingsPage: asString(map['settingsPage']),
      auth: asString(map['auth']),
      version: asString(map['version']),
      versioned: map['versioned'] == true,
      verifiedVersion: asString(map['verifiedVersion']),
      hint: asString(map['hint']),
      stale: asBool(map['stale']) ?? false,
      loginInSession: asBool(map['loginInSession']) ?? false,
      uninstallTarget: _nonEmptyString(map['uninstallTarget']),
      enabled: map['enabled'] is bool ? map['enabled'] as bool : null,
      installVersion: asString(asMapOrEmpty(map['install'])['version']),
      resumable: asBool(map['resumable']) ?? false,
      apiKey: map['apiKey'] == null ? null : AgentApiKey.fromJson(map['apiKey']),
      activeChannel: activeChannelMap == null ? null : AgentActiveChannelSummary.fromJson(activeChannelMap),
      oauth: asString(map['oauth']),
      status: _nonEmptyString(map['status']),
      executablePath: _nonEmptyString(map['executablePath']),
      source: _nonEmptyString(map['source']),
      offPath: asBool(map['offPath']) ?? false,
      diagnostic: _nonEmptyString(map['diagnostic']),
      overridePath: _nonEmptyString(map['overridePath']),
      cliFound: asBool(map['cliFound']),
    );
  }

  final String id;
  final String label;

  final bool acp;
  final bool installed;
  final AgentFeatures features;
  final String? settingsPage;

  final String? auth;
  final String? version;
  final bool versioned;
  final String? verifiedVersion;

  final String? hint;

  final bool stale;

  final bool loginInSession;

  final String? installVersion;

  final String? uninstallTarget;

  final bool? enabled;
  final bool resumable;

  final AgentApiKey? apiKey;

  final AgentActiveChannelSummary? activeChannel;

  final String? oauth;

  final String? status;

  final String? executablePath;

  final String? source;

  final bool offPath;

  final String? diagnostic;

  final String? overridePath;

  final bool? _cliFound;

  bool get cliFound =>
      _cliFound ??
      (installed ||
          (executablePath != null && executablePath!.isNotEmpty) ||
          status == 'needs-component' ||
          status == 'broken' ||
          (installVersion != null && version != null && version!.isNotEmpty));

  String get effectiveStatus {
    if (status case final s? when s.isNotEmpty) return s;
    if (installed) return 'ready';
    if (installVersion != null && cliFound) return 'needs-component';
    return 'not-installed';
  }

  bool get isReady => effectiveStatus == 'ready';
  bool get isDegraded => effectiveStatus == 'degraded';
  bool get isNeedsComponent => effectiveStatus == 'needs-component';
  bool get isBroken => effectiveStatus == 'broken';
  bool get isChecking => effectiveStatus == 'checking';
  bool get isNotInstalled => effectiveStatus == 'not-installed';

  bool get available => installed && enabled != false;
  bool get signInMissing => available && auth == 'missing' && apiKey == null && activeChannel == null;

  Map<String, Object?> toSummaryJson() => {
    'id': id,
    'label': label,
    'kind': acp ? 'acp' : 'native',
    if (features._data.isNotEmpty) 'features': features._data,
    'installed': installed,
    'settingsPage': ?settingsPage,
    'auth': ?auth,
    'version': ?version,
    if (versioned) 'versioned': true,
    'verifiedVersion': ?verifiedVersion,
    'hint': ?hint,
    if (stale) 'stale': true,
    if (loginInSession) 'loginInSession': true,
    'uninstallTarget': ?uninstallTarget,
    'enabled': ?enabled,
    if (installVersion != null) 'install': {'version': installVersion},
    if (resumable) 'resumable': true,
    if (apiKey case final key?) 'apiKey': {'id': key.id, 'name': key.name, 'keyTail': ?key.keyTail},
    if (activeChannel case final channel?)
      'activeChannel': {
        'id': channel.id,
        'name': channel.name,
        'transport': channel.transport,
        'protocol': ?channel.protocol,
        'host': ?channel.host,
      },
    'oauth': ?oauth,
    'status': ?status,
    'executablePath': ?executablePath,
    'source': ?source,
    if (offPath) 'offPath': true,
    'diagnostic': ?diagnostic,
    'overridePath': ?overridePath,
    if (_cliFound != null) 'cliFound': _cliFound,
  };
}

typedef AgentTurnTarget = ({String instanceId, int turnToken});

AgentTurnTarget? _turnOf(JsonMap map) {
  final instanceId = asString(map['instanceId']);
  final token = asInt(asMap(map['activeTurn'])?['turnToken']);
  return instanceId == null || token == null ? null : (instanceId: instanceId, turnToken: token);
}

class AgentSessionCost {
  const AgentSessionCost({required this.amount, required this.currency, required this.source});

  static AgentSessionCost? fromJson(Object? json) {
    final map = asMapOrEmpty(json);
    final amount = asNum(map['amount']);
    final currency = asString(map['currency']);
    final source = asString(map['source']);
    if (amount == null || currency == null || source == null) return null;
    return AgentSessionCost(amount: amount, currency: currency, source: source);
  }

  final num amount;
  final String currency;
  final String source;
}

class AgentLiveSession {
  const AgentLiveSession({
    required this.key,
    required this.backendId,
    required this.sessionId,
    required this.cwd,
    required this.status,
    this.model,
    this.title,
    this.turn,
    this.activity,
    this.cost,
    this.startedAt,
    this.lastActive,
    this.clients,
  });

  factory AgentLiveSession.fromJson(Object? json) {
    final map = asMapOrEmpty(json);
    return AgentLiveSession(
      key: asString(map['key']) ?? '',
      backendId: asString(map['backendId']) ?? '',
      sessionId: asString(map['sessionId']) ?? '',
      cwd: asString(map['cwd']) ?? '',
      status: asString(map['status']) ?? 'idle',
      model: asString(map['model']),
      title: asString(map['title']),
      turn: _turnOf(map),
      activity: asMap(map['activity']),
      cost: AgentSessionCost.fromJson(map['cost']),
      startedAt: _instant(map['startedAt']),
      lastActive: _instant(map['lastActive']),
      clients: asInt(map['clients']),
    );
  }

  static DateTime? _instant(Object? ms) => switch (asInt(ms)) {
    final value? when value > 0 => DateTime.fromMillisecondsSinceEpoch(value),
    _ => null,
  };

  final DateTime? startedAt;
  final DateTime? lastActive;
  final int? clients;

  final AgentTurnTarget? turn;
  final JsonMap? activity;

  final AgentSessionCost? cost;

  final String key;
  final String backendId;
  final String sessionId;
  final String cwd;

  final String status;
  final String? model;
  final String? title;
}

class AgentBackendsSnapshot {
  const AgentBackendsSnapshot({required this.backends, required this.live, this.maintenanceRevision});

  factory AgentBackendsSnapshot.fromJson(Object? json) {
    final map = asMapOrEmpty(json);
    return AgentBackendsSnapshot(
      backends: asListOrEmpty(map['backends']).map(AgentBackendInfo.fromJson).toList(growable: false),
      live: asListOrEmpty(map['live']).map(AgentLiveSession.fromJson).toList(growable: false),
      maintenanceRevision: asInt(map['maintenanceRevision']),
    );
  }

  final List<AgentBackendInfo> backends;
  final List<AgentLiveSession> live;
  final int? maintenanceRevision;

  AgentBackendsSnapshot copyWith({List<AgentBackendInfo>? backends, List<AgentLiveSession>? live}) =>
      AgentBackendsSnapshot(
        backends: backends ?? this.backends,
        live: live ?? this.live,
        maintenanceRevision: maintenanceRevision,
      );

  Map<String, Object?> toSummaryJson() => {
    'backends': [for (final backend in backends) backend.toSummaryJson()],
    'live': const <Object?>[],
  };
}

class AgentHostSettings {
  const AgentHostSettings({required this.idleMinutes, required this.maxLive, this.phone = false});

  factory AgentHostSettings.fromJson(Object? json) {
    final map = asMapOrEmpty(json);
    return AgentHostSettings(
      idleMinutes: asInt(map['idleMinutes']) ?? 10,
      maxLive: asInt(map['maxLive']) ?? 2,
      phone: asBool(map['phone']) ?? false,
    );
  }

  static const idleChoices = [0, 5, 10, 30, 60];

  final int idleMinutes;
  final int maxLive;

  final bool phone;
}

class AgentSessionSummary {
  const AgentSessionSummary({
    this.actions = const [],
    this.renameInCli,
    required this.id,
    required this.title,
    required this.cwd,
    this.updatedAt,
    this.model,
    this.pinned = false,
    this.running = false,
    this.archived = false,
  });

  factory AgentSessionSummary.fromJson(Object? json) {
    final map = asMapOrEmpty(json);
    return AgentSessionSummary(
      actions: asListOrEmpty(map['actions']).whereType<String>().toList(),
      renameInCli: switch (map['renameInCli']) {
        {'resume': final String resume, 'command': final String command} => (resume: resume, command: command),
        _ => null,
      },
      pinned: map['pinned'] == true,
      running: map['running'] == true,
      archived: map['archived'] == true,
      id: asString(map['id']) ?? '',
      title: asString(map['title']) ?? '',
      cwd: asString(map['cwd']) ?? '',
      updatedAt: AgentLiveSession._instant(map['updatedAt']),
      model: asString(map['model']),
    );
  }

  final List<String> actions;
  final ({String resume, String command})? renameInCli;
  final bool pinned;
  final bool running;
  final bool archived;
  final String id;
  final String title;
  final String cwd;
  final DateTime? updatedAt;
  final String? model;
}

class AgentOption {
  const AgentOption({required this.id, required this.label, this.description, this.group, this.reload = false});

  factory AgentOption.fromJson(Object? json) {
    final map = asMapOrEmpty(json);
    final id = asString(map['id']) ?? '';
    return AgentOption(
      id: id,
      label: asString(map['label']) ?? id,
      group: asString(map['group']),
      reload: map['reload'] == true,
      description: asString(map['description']),
    );
  }

  final String id;
  final String label;
  final String? description;
  final String? group;
  final bool reload;
}

class AgentConfigField {
  AgentConfigField.fromJson(Object? json) : this._(asMapOrEmpty(json));
  AgentConfigField._(JsonMap field)
    : id = asString(field['id'])!,
      label = asString(field['label'])!,
      description = asString(field['description']),
      category = asString(field['category']),
      primary = field['primary'] == true,
      current = field['current']!,
      options = asListOrEmpty(field['options']).map(AgentOption.fromJson).toList(growable: false);
  final String id, label;
  final String? category, description;
  final bool primary;
  final Object current;
  final List<AgentOption> options;
}

class AgentCommand {
  const AgentCommand({
    required this.name,
    this.description,
    this.argumentHint,
    this.invocation,
    this.aliasOf,
    this.execution,
    this.panel,
    this.active,
    this.enabled = true,
    this.disabledReason,
  });

  factory AgentCommand.fromJson(Object? json) {
    final map = asMapOrEmpty(json);
    return AgentCommand(
      name: (asString(map['name']) ?? '').replaceFirst(RegExp(r'^/'), ''),
      description: asString(map['description']),
      argumentHint: asString(map['argumentHint']),
      invocation: asString(map['invocation']),
      aliasOf: asString(map['aliasOf']),
      execution: asString(map['execution']),
      panel: asString(map['panel']),
      active: asBool(map['active']),
      enabled: asBool(map['enabled']) ?? true,
      disabledReason: asString(map['disabledReason']),
    );
  }

  final String name;
  final String? description;
  final String? argumentHint;
  final String? invocation;
  final String? aliasOf;
  final String? execution;
  final String? panel;
  final bool? active;
  final bool enabled;
  final String? disabledReason;

  JsonMap toJson() => {
    'name': name,
    'description': ?description,
    'argumentHint': ?argumentHint,
    'invocation': ?invocation,
    'aliasOf': ?aliasOf,
    'execution': ?execution,
    'panel': ?panel,
    'active': ?active,
    if (!enabled) 'enabled': false,
    'disabledReason': ?disabledReason,
  };
}

class AgentImageLimits {
  const AgentImageLimits({
    required this.mediaTypes,
    required this.maxImageBytes,
    required this.maxMessageImageBytes,
    required this.maxImagesPerMessage,
    required this.maxImageDimension,
    required this.maxImagePixels,
  });

  static AgentImageLimits? fromJson(Object? json) {
    final map = asMap(json);
    if (map == null) return null;
    final bytes = asInt(map['maxImageBytes']);
    final total = asInt(map['maxMessageImageBytes']);
    final count = asInt(map['maxImagesPerMessage']);
    final side = asInt(map['maxImageDimension']);
    final pixels = asInt(map['maxImagePixels']);
    if (bytes == null || total == null || count == null || side == null || pixels == null) return null;
    return AgentImageLimits(
      mediaTypes: [for (final type in asListOrEmpty(map['mediaTypes'])) ?asString(type)],
      maxImageBytes: bytes,
      maxMessageImageBytes: total,
      maxImagesPerMessage: count,
      maxImageDimension: side,
      maxImagePixels: pixels,
    );
  }

  final List<String> mediaTypes;
  final int maxImageBytes;
  final int maxMessageImageBytes;
  final int maxImagesPerMessage;
  final int maxImageDimension;
  final int maxImagePixels;
}

typedef AgentInputImage = ({String mediaType, List<int> bytes, String? name});

class AgentSessionCapabilities {
  const AgentSessionCapabilities({
    this.permissions = false,
    this.questions = false,
    this.audio = false,
    this.embeddedContext = false,
    this.additionalDirectories = false,
    this.imageLimits,
    this.model,
    this.models = const [],
    this.mode,
    this.modes = const [],
    this.effort,
    this.efforts = const [],
    this.weeklyLeft,
    this.weeklyReset,
    this.contextUsed,
    this.contextMax,
    this.commands = const [],
    this.compact = false,
    this.init = false,
    this.context = false,
    this.tasks = false,
    this.account = false,
    this.login = false,
    this.queues = false,
    this.instructionFile = 'AGENTS.md',
    this.steerImages = false,
    this.usage = false,
    this.modeCommand,
    this.steer = false,
    this.goals = false,
    this.goalActions = const [],
    this.goalBudget = false,
    this.configuration = const [],
    this.inventorySections,
    this.queueOwner,
    this.subagents = false,
    this.subagentHistory = false,
    this.mcpReconnect = false,
    this.mcpToggle = false,
    this.rename = false,
    this.fork = false,
    this.rewind = false,
  });

  factory AgentSessionCapabilities.fromJson(Object? json) {
    final map = asMapOrEmpty(json);
    final models = asMap(map['models']);
    final modes = asMap(map['modes']);
    final effort = asMap(map['effort']);
    return AgentSessionCapabilities(
      permissions: asBool(map['permissions']) ?? false,
      questions: asBool(map['questions']) ?? false,
      audio: map['audio'] == true,
      embeddedContext: map['embeddedContext'] == true,
      additionalDirectories: map['additionalDirectories'] == true,
      imageLimits: AgentImageLimits.fromJson(map['images']),
      model: asString(models?['current']),
      models: asListOrEmpty(models?['options']).map(AgentOption.fromJson).toList(growable: false),
      mode: asString(modes?['current']) ?? asString(map['mode']),
      modes: asListOrEmpty(modes?['options']).map(AgentOption.fromJson).toList(growable: false),
      effort: asString(effort?['current']),
      weeklyLeft: asInt(asMap(map['weekly'])?['left']),
      weeklyReset: asInt(asMap(map['weekly'])?['resetsAt']),
      contextUsed: asInt(asMap(map['contextUsage'])?['used']),
      contextMax: asInt(asMap(map['contextUsage'])?['max']),
      efforts: asListOrEmpty(effort?['levels']).map(AgentOption.fromJson).toList(growable: false),
      commands: asListOrEmpty(map['commands']).map(AgentCommand.fromJson).toList(growable: false),
      compact: asBool(map['compact']) ?? false,
      init: asBool(map['init']) ?? false,
      context: asBool(map['context']) ?? false,
      tasks: asBool(map['tasks']) ?? false,
      account: asBool(map['account']) ?? false,
      login: asBool(asMap(map['auth'])?['login']) ?? false,
      queues: asBool(map['queues']) ?? false,
      instructionFile: asString(map['instructionFile']) ?? 'AGENTS.md',
      steerImages: map['steerImages'] == true,
      usage: map['usage'] == true,
      modeCommand: asString(map['modeCommand']),
      steer: asBool(map['steer']) ?? false,
      goals: asBool(map['goals']) ?? false,
      goalActions: asStringList(map['goalActions']),
      goalBudget: map['goalBudget'] == true,
      configuration: asListOrEmpty(map['configuration']).map(AgentConfigField.fromJson).toList(growable: false),
      inventorySections: map['inventorySections'] == null ? null : asStringList(map['inventorySections']),
      queueOwner: asString(map['queueOwner']),
      subagents: asBool(map['subagents']) ?? false,
      subagentHistory: asBool(map['subagentHistory']) ?? false,
      mcpReconnect: asBool(map['mcpReconnect']) ?? false,
      mcpToggle: asBool(map['mcpToggle']) ?? false,
      rename: asBool(map['rename']) ?? false,
      fork: asBool(map['fork']) ?? false,
      rewind: asBool(map['rewind']) ?? false,
    );
  }

  final bool permissions;
  final bool questions;

  final bool audio;
  final bool embeddedContext;
  final bool additionalDirectories;
  final AgentImageLimits? imageLimits;
  bool get images => imageLimits != null;

  final String? model;
  final List<AgentOption> models;
  final String? mode;
  final List<AgentOption> modes;

  final String? effort;
  final List<AgentOption> efforts;
  final int? weeklyLeft, weeklyReset, contextUsed, contextMax;
  final List<AgentCommand> commands;
  final bool compact;
  final bool init;
  final bool context;
  final bool tasks;
  final bool account;

  final bool login;

  final bool queues;
  final String instructionFile;
  final bool steerImages;
  final bool usage;
  final String? modeCommand;
  final bool steer;

  final bool goals;
  final List<String> goalActions;
  final bool goalBudget;
  final List<AgentConfigField> configuration;
  final List<String>? inventorySections;
  final String? queueOwner;

  Iterable<AgentConfigField> get extraOptions => configuration.where((field) => !field.primary);
  String? primaryLabel(String category) =>
      configuration.where((f) => f.primary && f.category == category).firstOrNull?.label;

  final bool subagents;
  final bool subagentHistory;

  final bool mcpReconnect;
  final bool mcpToggle;

  final bool rename;

  final bool fork;
  final bool rewind;

  bool get canSwitchModel => models.isNotEmpty;

  AgentSessionCapabilities copyWith({
    String? model,
    String? mode,
    Object? effort = _keep,
    List<AgentCommand>? commands,
    int? weeklyLeft,
    int? weeklyReset,
  }) => AgentSessionCapabilities(
    permissions: permissions,
    questions: questions,
    audio: audio,
    embeddedContext: embeddedContext,
    additionalDirectories: additionalDirectories,
    imageLimits: imageLimits,
    model: model ?? this.model,
    models: models,
    mode: mode ?? this.mode,
    modes: modes,
    effort: identical(effort, _keep) ? this.effort : effort as String?,
    efforts: efforts,
    commands: commands ?? this.commands,
    weeklyLeft: weeklyLeft ?? this.weeklyLeft,
    weeklyReset: weeklyReset ?? this.weeklyReset,
    contextUsed: contextUsed,
    contextMax: contextMax,
    compact: compact,
    init: init,
    context: context,
    tasks: tasks,
    account: account,
    login: login,
    queues: queues,
    instructionFile: instructionFile,
    steerImages: steerImages,
    usage: usage,
    modeCommand: modeCommand,
    steer: steer,
    goals: goals,
    goalActions: goalActions,
    goalBudget: goalBudget,
    configuration: configuration,
    inventorySections: inventorySections,
    queueOwner: queueOwner,
    subagents: subagents,
    subagentHistory: subagentHistory,
    mcpReconnect: mcpReconnect,
    mcpToggle: mcpToggle,
    rename: rename,
    fork: fork,
    rewind: rewind,
  );
}

class AgentContextUsage {
  const AgentContextUsage({
    required this.used,
    this.max,
    this.categories = const [],
    this.sections = const [],
    this.files = const [],
    this.skills = const [],
    this.tools = const [],
  });

  factory AgentContextUsage.fromJson(Object? json) {
    final map = asMapOrEmpty(json);
    List<({String name, int tokens})> items(String name) => [
      for (final c in asListOrEmpty(map[name]).map(asMapOrEmpty))
        (name: asString(c['name']) ?? '', tokens: asInt(c['tokens']) ?? 0),
    ];
    return AgentContextUsage(
      used: asInt(map['used']) ?? 0,
      max: asInt(map['max']),
      categories: items('categories'),
      sections: items('sections'),
      files: [
        for (final f in asListOrEmpty(map['files']).map(asMapOrEmpty))
          (path: asString(f['path']) ?? '', tokens: asInt(f['tokens']) ?? 0),
      ],
      skills: items('skills'),
      tools: [
        for (final t in asListOrEmpty(map['tools']).map(asMapOrEmpty))
          (name: asString(t['name']) ?? '', tokens: asInt(t['tokens']) ?? 0, server: asString(t['server'])),
      ],
    );
  }

  final int used;
  final int? max;
  final List<({String name, int tokens})> categories;

  final List<({String name, int tokens})> sections;

  final List<({String path, int tokens})> files;
  final List<({String name, int tokens})> skills;

  final List<({String name, int tokens, String? server})> tools;
}

class AgentAttachment {
  const AgentAttachment({
    required this.session,
    required this.capabilities,
    required this.events,
    this.submissions = const [],
    this.catalogPending = false,
    this.historyInstance,
  });

  final List<JsonMap> submissions;
  final bool catalogPending;
  final String? historyInstance;

  factory AgentAttachment.fromJson(Object? json) {
    final map = asMapOrEmpty(json);
    final caps = AgentSessionCapabilities.fromJson(map['capabilities']);
    return AgentAttachment(
      historyInstance: asMap(map['capabilities'])?['olderHistory'] == true ? asString(map['instanceId']) : null,
      catalogPending: asMap(map['capabilities'])?['catalogPending'] == true,
      submissions: asListOrEmpty(map['submissions']).map(asMapOrEmpty).toList(growable: false),
      session: AgentLiveSession.fromJson(map),
      capabilities: caps,
      events: asListOrEmpty(map['events']).map(asMapOrEmpty).toList(growable: false),
    );
  }

  final AgentLiveSession session;
  final AgentSessionCapabilities capabilities;

  final List<JsonMap> events;
}

class AgentSessionPreview {
  const AgentSessionPreview({required this.events, required this.hasEarlier});

  factory AgentSessionPreview.fromJson(Object? json) {
    final map = asMapOrEmpty(json);
    return AgentSessionPreview(
      events: asListOrEmpty(map['events']).map(asMapOrEmpty).toList(growable: false),
      hasEarlier: map['hasEarlier'] == true,
    );
  }

  final List<JsonMap> events;

  final bool hasEarlier;
}

class AgentSubmitReceipt {
  const AgentSubmitReceipt({
    required this.accepted,
    this.reason,
    this.dropped = false,
    this.command = false,
    this.review,
    this.panel,
    this.code,
  });

  factory AgentSubmitReceipt.fromJson(Object? json) {
    final map = asMapOrEmpty(json);
    return AgentSubmitReceipt(
      accepted: asBool(map['accepted']) ?? false,
      reason: asString(map['reason']),
      dropped: asBool(map['dropped']) ?? false,
      command: asBool(map['command']) ?? false,
      review: asMap(map['review']),
      panel: asMap(map['panel']),
      code: asString(map['code']),
    );
  }

  final bool accepted;
  final String? reason;
  final bool dropped;
  final bool command;
  final JsonMap? review;
  final JsonMap? panel;
  final String? code;
}

sealed class AgentChannelPush {
  const AgentChannelPush();
}

final class AgentEventsPush extends AgentChannelPush {
  const AgentEventsPush(this.key, this.events, {this.turn, this.cost, this.activity, this.reset = false});
  final String key;
  final List<JsonMap> events;

  final AgentTurnTarget? turn;
  final AgentSessionCost? cost;
  final JsonMap? activity;

  final bool reset;
}

final class AgentClosedPush extends AgentChannelPush {
  const AgentClosedPush(this.key, this.reason);
  final String key;
  final String reason;
}

final class AgentChannelDown extends AgentChannelPush {
  const AgentChannelDown();
}

class AgentChannel {
  AgentChannel(this._connect, {HiveNode? node, this.thinHistory = false}) : _remote = null, _node = node;
  AgentChannel._viaRemote(DshClient client, {HiveNode? node})
    : thinHistory = false,
      _connect = null,
      _remote = _AgentRemoteChannel(client),
      _node = node {
    _remote!._onUnlinked = () {
      _linked = null;
      _linkedValue = null;
      _feeds.down();
    };
  }

  final bool thinHistory;
  final Future<WebSocket> Function()? _connect;
  final _AgentRemoteChannel? _remote;
  final HiveNode? _node;
  final _pushes = StreamController<AgentChannelPush>.broadcast();
  final _installProgress = StreamController<AgentInstallProgress>.broadcast();
  final _pending = <int, Completer<Object?>>{};
  late final _feeds = _AgentFeeds((push) {
    if (!_closed) _remote == null ? _pushes.add(push) : _remote._pushes.add(push);
  }, _node);

  Future<bool>? _linked;
  bool? _linkedValue;
  final _detachSeq = <String, int>{};
  Future<WebSocket>? _socket;
  var _nextId = 1;
  var _closed = false;

  Stream<AgentChannelPush> get pushes => _remote?.pushes ?? _pushes.stream;

  Stream<AgentInstallProgress> get installProgress => _installProgress.stream;

  Future<AgentBackendsSnapshot> list({
    String lang = 'zh',
    bool refresh = false,
    List<String>? only,
    String? mode,
  }) async => AgentBackendsSnapshot.fromJson(
    await request('list', {
      'lang': lang,
      'refresh': refresh,
      'only': ?only,
      if (mode != null && mode.isNotEmpty) 'mode': mode,
    }),
  );

  Future<AgentAttachment> create(
    String backend, {
    List<String> additionalDirectories = const [],
    String? cwd,
    String lang = 'zh',
    String? mode,
  }) => _attachment('open', {
    'backend': backend,
    'target': {
      'kind': 'create',
      'cwd': ?cwd,
      if (additionalDirectories.isNotEmpty) 'additionalDirectories': additionalDirectories,
    },
    'lang': lang,
    'mode': ?mode,
  });

  Future<AgentAttachment> resume(
    String backend,
    String sessionId, {
    String? cwd,
    String lang = 'zh',
    String? mode,
    bool deferCatalog = false,
  }) => _attachment('open', {
    if (deferCatalog) 'deferCatalog': true,
    'backend': backend,
    'target': {'kind': 'resume', 'sessionId': sessionId, 'cwd': ?cwd},
    'lang': lang,
    'mode': ?mode,
  });

  Future<AgentSessionPreview?> preview(
    String backend,
    String sessionId, {
    String? cwd,
    int? limit,
    void Function(AgentSessionPreview)? onFirstPage,
  }) async {
    final pages = <AgentSessionPreview>[];
    int? before;
    var count = 0;
    while (true) {
      final result = await request('preview', {
        'backend': backend,
        'sessionId': sessionId,
        'cwd': ?cwd,
        'limit': ?limit,
        'before': ?before,
      }, timeout: const Duration(seconds: 20));
      if (result == null) return null;
      final page = AgentSessionPreview.fromJson(result);
      final next = asInt(asMapOrEmpty(result)['next']);
      if (pages.isEmpty) {
        if (next == null) return page;
        onFirstPage?.call(page);
      }
      pages.add(page);
      count += page.events.length;
      if (limit != null && count >= limit) break;
      if (next == null || (before != null && next >= before)) break;
      before = next;
    }
    return AgentSessionPreview(
      events: [for (final page in pages.reversed) ...page.events],
      hasEarlier: pages.last.hasEarlier,
    );
  }

  Future<AgentAttachment> attach(String key, {bool deferCatalog = false}) =>
      _attachment('attach', {'key': key, if (deferCatalog) 'deferCatalog': true});

  Future<void> detach(String key) async {
    _detachSeq[key] = (_detachSeq[key] ?? 0) + 1;
    _feeds.leave(key);
    await request('detach', {'key': key});
  }

  Future<AgentAttachment> _attachment(String op, Map<String, Object?> args) async {
    if (thinHistory) return AgentAttachment.fromJson(await request(op, {...args, 'thin': true}));
    var linked = _linkedValue;
    if (linked == null) {
      final key = op == 'attach' ? asString(args['key']) : null;
      final seq = key == null ? null : _detachSeq[key];
      linked = await (_linked ??= _link());
      if (_closed) throw const DshClosedException('agent channel closed');
      if (key != null && _detachSeq[key] != seq) {
        throw const DshClosedException('agent attachment detached');
      }
    }
    if (!linked) return AgentAttachment.fromJson(await request(op, args));
    return _feeds.follow(asMapOrEmpty(await request(op, {...args, 'feed': true})), const Duration(seconds: 90));
  }

  Future<bool> _link() async {
    try {
      final bool ok;
      if (_remote case final remote?) {
        ok = await remote.link(_feeds);
      } else {
        final host = asString(asMap(await request('link', {'node': _feeds.node.id}))?['node']);
        if (host == null) {
          ok = false;
        } else {
          final socket = await _socket;
          if (socket == null) throw const DshTransportException('agent channel dropped');
          _feeds.linked(host, (frame) => socket.add(jsonEncode(frame)));
          ok = true;
        }
      }
      _linkedValue = ok;
      return ok;
    } on DshRemoteException {
      _linkedValue = false;
      return false;
    } catch (_) {
      _linked = null;
      _linkedValue = null;
      rethrow;
    }
  }

  Future<void> close(String key) => request('close', {'key': key});

  Future<int> closeAll({String? backend}) async =>
      asInt(asMapOrEmpty(await request('close-all', {'backend': ?backend}))['closed']) ?? 0;

  Future<AgentHostSettings> settings({int? idleMinutes, int? maxLive}) async =>
      AgentHostSettings.fromJson(await request('settings', {'idleMinutes': ?idleMinutes, 'maxLive': ?maxLive}));

  Future<AgentBackendPathResult> setAgentBackendPath(String backendId, String? path) async =>
      AgentBackendPathResult.fromJson(
        await request('backend-path-set', {'backend': backendId, 'path': path}, timeout: const Duration(seconds: 30)),
      );

  Future<AgentSubmitReceipt> submit(
    String key,
    String text, {
    required String clientMessageId,
    String placement = 'turn',
    List<Map<String, Object>> attachments = const [],
    List<AgentInputImage> images = const [],
  }) async => AgentSubmitReceipt.fromJson(
    await request('submit', {
      'key': key,
      'input': {
        'text': text,
        'clientMessageId': clientMessageId,
        if (attachments.isNotEmpty) 'attachments': attachments,
        if (images.isNotEmpty)
          'images': [
            for (final image in images)
              {'mediaType': image.mediaType, 'base64': base64Encode(image.bytes), 'name': ?image.name},
          ],
      },
      'placement': placement,
    }),
  );

  Future<void> cancel(String key, {AgentTurnTarget? turn}) async {
    final receipt = asMapOrEmpty(
      await request('cancel', {
        'key': key,
        if (turn != null) 'target': {'instanceId': turn.instanceId, 'turnToken': turn.turnToken},
      }),
    );
    final outcome = asString(receipt['outcome']);
    if (outcome != 'unknown' && outcome != 'failed') return;
    throw DshRemoteException(
      outcome == 'unknown' ? 'agent-backends/cancel-result-unknown' : 'agent-backends/cancel-failed',
      asString(asMap(receipt['error'])?['message']) ?? 'The Host reported the cancellation as $outcome',
      receipt,
    );
  }

  Future<String?> respondPermission(
    String key,
    String requestId,
    String decision, {
    String? optionId,
    String? message,
  }) async {
    final trimmed = message?.trim();
    final result = await request('permission', {
      'key': key,
      'requestId': requestId,
      'decision': {
        'kind': decision,
        'optionId': ?optionId,
        if (trimmed != null && trimmed.isNotEmpty) 'message': trimmed,
      },
    });
    return asString(asMap(result)?['already']);
  }

  Future<void> answerQuestion(String key, String requestId, List<({List<String> selected, String? custom})>? answers) =>
      request('question', {
        'key': key,
        'requestId': requestId,
        'answers': answers == null
            ? null
            : {
                'answers': [
                  for (final answer in answers) {'selected': answer.selected, 'custom': ?answer.custom},
                ],
              },
      });

  Future<bool> setModel(String key, String model) async =>
      asMapOrEmpty(await request('model', {'key': key, 'model': model}))['kind'] == 'switched';

  Future<String> setMode(String key, String mode) async {
    final reply = asMap(await request('mode', {'key': key, 'mode': mode}));
    return asString(reply?['mode'])!;
  }

  Future<AgentSessionCapabilities> capabilities(String key) async =>
      AgentSessionCapabilities.fromJson(await request('capabilities', {'key': key}));

  Future<void> setEffort(String key, String? effort) => request('effort', {'key': key, 'effort': effort});

  Future<void> compact(String key) => request('compact', {'key': key}, timeout: const Duration(minutes: 5));

  Future<void> init(String key) => request('init', {'key': key});

  Future<AgentHandoff> handoff(String key) async => AgentHandoff.fromJson(await request('handoff', {'key': key}));

  Future<void> login(String key) =>
      request('auth', {'key': key, 'action': 'login'}, timeout: const Duration(minutes: 15));

  Future<({int? weeklyLeft, int? weeklyReset, AgentContextUsage? context})> harnessUsage(String key) async {
    final data = asMapOrEmpty(await request('harness-usage', {'key': key, 'detail': 'full'}));
    final weekly = asMap(data['weekly']);
    return (
      weeklyLeft: asInt(weekly?['left']),
      weeklyReset: asInt(weekly?['resetsAt']),
      context: data['contextUsage'] == null ? null : AgentContextUsage.fromJson(data['contextUsage']),
    );
  }

  Future<AgentContextUsage> contextUsage(String key, {bool full = false}) async =>
      AgentContextUsage.fromJson(await request('context', {'key': key, if (full) 'detail': 'full'}));

  Future<({List<JsonMap> events, int? next})> olderHistory(String key, String instanceId, int cursor) async {
    final page = asMapOrEmpty(await request('history-older', {'key': key, 'instanceId': instanceId, 'cursor': cursor}));
    return (events: asListOrEmpty(page['events']).map(asMapOrEmpty).toList(), next: asInt(page['next']));
  }

  Future<void> configure(String key, String option, Object value) =>
      request('configure', {'key': key, 'option': option, 'value': value});

  Future<void> setGoal(String key, String objective, {int? tokenBudget, String action = 'set'}) =>
      request('goal', {'key': key, 'action': action, 'objective': objective, 'tokenBudget': ?tokenBudget});

  Future<void> pauseGoal(String key) => request('goal', {'key': key, 'action': 'pause'});

  Future<void> resumeGoal(String key) => request('goal', {'key': key, 'action': 'resume'});

  Future<void> clearGoal(String key) => request('goal', {'key': key, 'action': 'clear'});

  Future<bool> stopSubagent(String key, String agentId) async =>
      asBool(asMapOrEmpty(await request('subagent-stop', {'key': key, 'agentId': agentId}))['stopped']) ?? false;

  Future<AgentSubagentPage> subagentHistory(
    String key,
    String agentId, {
    AgentSubagentPage? before,
    int count = 400,
  }) async => AgentSubagentPage.fromJson(
    await request('subagent-history', {
      'key': key,
      'agentId': agentId,
      if (before != null)
        'window': {'count': count, 'skipFromStart': before.skippedFromStart, 'sourceCursor': ?before.sourceCursor},
    }),
  );

  Future<void> reconnectMcpServer(String key, String server) =>
      request('mcp-reconnect', {'key': key, 'server': server});

  Future<void> setMcpServerEnabled(String key, String server, {required bool enabled}) =>
      request('mcp-toggle', {'key': key, 'server': server, 'enabled': enabled});

  Future<void> rename(String key, String title) => request('rename', {'key': key, 'title': title});

  Future<void> stopTask(String key, String taskId) => request('task-stop', {'key': key, 'taskId': taskId});

  Future<String?> taskOutput(String key, String taskId) async =>
      asString(asMapOrEmpty(await request('task-output', {'key': key, 'taskId': taskId}))['text']);

  Future<JsonMap> account(String key) async => asMapOrEmpty(await request('account', {'key': key}));

  Future<AgentInventory> inventory(String key) async =>
      AgentInventory.fromJson(await request('inventory', {'key': key}));

  Future<String> instructionFile(String key, String path) async =>
      asString(asMapOrEmpty(await request('instruction-file', {'key': key, 'path': path}))['text']) ?? '';

  Future<void> saveInstructionFile(String key, String path, String text) =>
      request('instruction-file-save', {'key': key, 'path': path, 'text': text});

  Future<String> putFile(String key, String name, Uint8List bytes) async {
    const chunk = 2 * 1024 * 1024;
    String? upload;
    for (var at = 0; ; at += chunk) {
      final end = math.min(at + chunk, bytes.length);
      final more = end < bytes.length;
      final reply = asMapOrEmpty(
        await request('put-file', {
          'key': key,
          'name': name,
          'data': base64Encode(Uint8List.sublistView(bytes, at, end)),
          'upload': ?upload,
          if (more) 'more': true,
        }),
      );
      if (!more) return asString(reply['path']) ?? '';
      upload = asString(reply['upload']);
    }
  }

  Future<List<AgentCommand>> commands(String key) async => asListOrEmpty(
    asMapOrEmpty(await request('commands', {'key': key}))['commands'],
  ).map(AgentCommand.fromJson).toList(growable: false);

  Future<AgentBackendAuthView> backendAuthStatus(String backend, {String? loginId}) async =>
      AgentBackendAuthView.fromJson(
        await request('auth', {'backend': backend, 'action': 'status', 'loginId': ?loginId}),
      );

  Future<AgentBackendAuthView> loginBackend(
    String backend, {
    bool force = false,
    String? provider,
    String? type,
  }) async => AgentBackendAuthView.fromJson(
    await request('auth', {
      'backend': backend,
      'action': 'login',
      if (force) 'force': true,
      'provider': ?provider,
      'type': ?type,
    }),
  );

  Future<AgentBackendAuthView> logoutBackend(String backend, {String? provider}) async => AgentBackendAuthView.fromJson(
    await request('auth', {'backend': backend, 'action': 'logout', 'provider': ?provider}),
  );

  Future<AgentBackendAuthView> cancelBackendLogin(String backend, String loginId) async =>
      AgentBackendAuthView.fromJson(
        await request('auth', {'backend': backend, 'action': 'cancel', 'loginId': loginId}),
      );

  Future<AgentBackendAuthView> submitBackendLoginCode(String backend, String loginId, String code) async =>
      AgentBackendAuthView.fromJson(
        await request('auth', {'backend': backend, 'action': 'submit', 'loginId': loginId, 'code': code}),
      );

  Future<AgentApiKeys> apiKeys(String backend) async =>
      AgentApiKeys.fromJson(await request('api-keys', {'backend': backend}));

  Future<AgentApiKeys> saveApiKey(
    String backend, {
    required String name,
    String? baseUrl,
    required String key,
    String? model,
    String? api,
  }) async => AgentApiKeys.fromJson(
    await request('api-key-save', {
      'backend': backend,
      'name': name,
      'baseUrl': ?baseUrl,
      'key': key,
      'model': ?model,
      'api': ?api,
    }),
  );

  Future<AgentApiKeys> useApiKey(String backend, String? id) async =>
      AgentApiKeys.fromJson(await request('api-key-use', {'backend': backend, 'keyId': id}));

  Future<AgentApiKeys> removeApiKey(String backend, String id) async =>
      AgentApiKeys.fromJson(await request('api-key-remove', {'backend': backend, 'keyId': id}));

  Future<List<AgentCustomAgent>> customAgents() async => asListOrEmpty(
    asMapOrEmpty(await request('custom-agents', {}))['agents'],
  ).map(AgentCustomAgent.fromJson).toList(growable: false);

  Future<AgentCustomAgent> addCustomAgent({
    required String label,
    required String command,
    required List<String> args,
  }) async => AgentCustomAgent.fromJson(
    await request('custom-agent-add', {
      'agent': {'label': label, 'command': command, 'args': args},
    }),
  );

  Future<void> removeCustomAgent(String id) => request('custom-agent-remove', {'backend': id});

  Future<({int revision, Map<String, AgentUpdateInfo>? updates})> backendUpdates({
    String? backend,
    bool refresh = false,
    int? ifRevision,
  }) async {
    final result = asMapOrEmpty(
      await request('backend-updates', {
        'backend': ?backend,
        'refresh': refresh,
        'ifRevision': ?ifRevision,
      }, timeout: const Duration(seconds: 40)),
    );
    final rows = asListOrEmpty(result['updates']).map(AgentUpdateInfo.fromJson);
    return (
      revision: result['revision'] as int,
      updates: result.containsKey('updates') ? {for (final row in rows) row.backend: row} : null,
    );
  }

  Future<({String? current, String? latest, List<String> versions})> backendVersions(String backend) async {
    final data = asMapOrEmpty(await request('backend-versions', {'backend': backend}));
    return (
      current: asString(data['current']),
      latest: asString(data['latest']),
      versions: asListOrEmpty(data['versions']).cast<String>(),
    );
  }

  Future<AgentInstallResult> updateBackend(
    String backend,
    String version, {
    bool exact = false,
    bool verified = false,
  }) async => AgentInstallResult.fromJson(
    await request('backend-update', {
      'backend': backend,
      'version': version,
      if (exact) 'exact': true,
      if (verified) 'verified': true,
    }, timeout: const Duration(minutes: 15)),
  );

  Future<AgentInstallResult> reloadBackend(String backend) async => AgentInstallResult.fromJson(
    await request('backend-reload', {'backend': backend}, timeout: const Duration(minutes: 5)),
  );

  Future<AgentInstallResult> installBackend(String backend) async =>
      AgentInstallResult.fromJson(await request('install', {'backend': backend}, timeout: const Duration(minutes: 10)));

  Future<void> setBackendEnabled(String backend, bool enabled) async {
    final result = await request('backend-enabled', {'backend': backend, 'enabled': enabled});
    if (asMapOrEmpty(result)['enabled'] != enabled) {
      throw const DshRemoteException('agent-backends/agent-setting-failed', 'Host did not confirm agent availability');
    }
  }

  Future<void> uninstallBackend(String backend, String target) async {
    final result = await request('uninstall', {'backend': backend, 'target': target});
    if (asMapOrEmpty(result)['removed'] != true) {
      throw const DshRemoteException('agent-backends/uninstall-failed', 'Host did not confirm removal');
    }
  }

  Future<Object?> request(
    String op,
    Map<String, Object?> args, {
    Duration timeout = const Duration(seconds: 90),
  }) async {
    if (_closed) throw const DshClosedException('agent channel closed');
    final remote = _remote;
    if (remote != null) return remote.request(op, args, timeout: timeout);
    final socket = await (_socket ??= _open());
    final id = _nextId++;
    final reply = Completer<Object?>();
    _pending[id] = reply;
    socket.add(jsonEncode({'id': id, 'op': op, ...args}));
    try {
      return await reply.future.timeout(timeout);
    } on TimeoutException {
      throw DshTransportException('agent channel: $op timed out');
    } finally {
      _pending.remove(id);
    }
  }

  Future<WebSocket> _open() async {
    try {
      final socket = await _connect!();
      socket.listen(_receive, onDone: _down, onError: (Object _) => _down(), cancelOnError: true);
      return socket;
    } catch (_) {
      _socket = null;
      rethrow;
    }
  }

  void _receive(Object? data) {
    final json = data is String ? tryDecodeJson(data) : null;
    if (json is List<Object?>) return _feeds.receive(json);
    final message = asMap(json);
    if (message == null) return;
    final id = asInt(message['id']);
    if (id != null) {
      final reply = _pending.remove(id);
      if (reply == null) return;
      if (message['ok'] == true) {
        reply.complete(message['result']);
      } else {
        final error = asMapOrEmpty(message['error']);
        reply.completeError(
          DshRemoteException('agent-backends/${asString(error['code']) ?? 'failed'}', asString(error['message']) ?? ''),
        );
      }
      return;
    }
    switch (message['op']) {
      case 'events':
        _pushes.add(
          AgentEventsPush(
            asString(message['key']) ?? '',
            asListOrEmpty(message['events']).map(asMapOrEmpty).toList(growable: false),
            turn: _turnOf(message),
            activity: asMap(message['activity']),
            cost: AgentSessionCost.fromJson(message['cost']),
          ),
        );
      case 'host-state':
        _pushes.add(AgentHostUpdate(message));
      case 'session-catalog':
        _pushes.add(AgentCatalogPush.fromJson(message));
      case 'closed':
        _pushes.add(AgentClosedPush(asString(message['key']) ?? '', asString(message['reason']) ?? 'closed'));
      case 'install-progress':
        _installProgress.add(AgentInstallProgress.fromJson(message));
    }
  }

  void _down() {
    _socket = null;
    _linked = null;
    _linkedValue = null;
    _feeds.down();
    for (final reply in _pending.values) {
      if (!reply.isCompleted) reply.completeError(const DshTransportException('agent channel dropped'));
    }
    _pending.clear();
    if (!_closed) _pushes.add(const AgentChannelDown());
  }

  Future<void> dispose() async {
    _closed = true;
    _feeds.dispose();
    await _remote?.dispose();
    final socket = _socket;
    _socket = null;
    try {
      await (await socket)?.close();
    } catch (_) {}
    await Future.wait([_pushes.close(), _installProgress.close()]);
  }
}

extension AgentBackendsApi on DshClient {
  bool get canReachAgentBackends =>
      carrier is DshHttpCarrier ||
      (supportsEndpoint(agentBackendsCallEndpoint) && supportsEndpoint(agentBackendsWatchEndpoint));

  Future<AgentBackendsSnapshot> agentBackends({
    String lang = 'zh',
    bool refresh = false,
    List<String>? only,
    String? mode,
  }) async {
    if (agentRelay != null) {
      final channel = openAgentChannel();
      try {
        return await channel.list(lang: lang, refresh: refresh, only: only, mode: mode);
      } finally {
        await channel.dispose();
      }
    }
    if (carrier is! DshHttpCarrier) {
      return AgentBackendsSnapshot.fromJson(
        await _agentRemoteCall(this, {
          'op': 'list',
          'lang': lang,
          'refresh': refresh,
          'only': ?only,
          if (mode != null && mode.isNotEmpty) 'mode': mode,
        }, const Duration(seconds: 45)),
      );
    }
    final response = await (await _agentConnection()).get(
      agentBackendsPath,
      query: {
        'lang': lang,
        if (refresh) 'refresh': '1',
        if (only != null) 'only': jsonEncode(only),
        if (mode != null && mode.isNotEmpty) 'mode': mode,
      },
      timeout: const Duration(seconds: 45),
    );
    return AgentBackendsSnapshot.fromJson(_agentJson(agentBackendsPath, response));
  }

  Future<String> nativePlugin(String backend, String action, {String? target}) async {
    final channel = openAgentChannel();
    try {
      final result = await channel.request('backend-plugin', {'backend': backend, 'action': action, 'target': ?target});
      return asMapOrEmpty(result)['output'] as String;
    } finally {
      unawaited(channel.dispose());
    }
  }

  Future<String> agentLaunchArgs(String backendId, {String? args}) async {
    final channel = openAgentChannel();
    try {
      final result = await channel.request('backend-launch-args', {'backend': backendId, 'args': ?args});
      return asMapOrEmpty(result)['args'] as String;
    } finally {
      unawaited(channel.dispose());
    }
  }

  Future<AgentBackendPathResult> setAgentBackendPath(String backendId, String? path) async {
    if (carrier is! DshHttpCarrier) {
      return AgentBackendPathResult.fromJson(
        await _agentRemoteCall(this, {
          'op': 'backend-path-set',
          'backend': backendId,
          'path': path,
        }, const Duration(seconds: 30)),
      );
    }
    final channel = openAgentChannel();
    try {
      return await channel.setAgentBackendPath(backendId, path);
    } finally {
      unawaited(channel.dispose());
    }
  }

  Future<List<AgentSessionSummary>> agentBackendSessions(String backend, {String? cwd, String lang = 'zh'}) async {
    if (agentRelay != null) {
      final channel = openAgentChannel();
      try {
        final result = await channel.request('sessions', {'backend': backend, 'cwd': ?cwd, 'lang': lang});
        return asListOrEmpty(
          asMapOrEmpty(result)['sessions'],
        ).map(AgentSessionSummary.fromJson).toList(growable: false);
      } finally {
        await channel.dispose();
      }
    }
    if (carrier is! DshHttpCarrier) {
      final result = asMapOrEmpty(
        await _agentRemoteCall(this, {
          'op': 'sessions',
          'backend': backend,
          'cwd': ?cwd,
          'lang': lang,
        }, const Duration(seconds: 45)),
      );
      return asListOrEmpty(result['sessions']).map(AgentSessionSummary.fromJson).toList(growable: false);
    }
    const path = '$agentBackendsPath/sessions';
    final response = await (await _agentConnection()).get(
      path,
      query: {'backend': backend, 'cwd': ?cwd, 'lang': lang},
      timeout: const Duration(seconds: 45),
    );
    return asListOrEmpty(
      asMapOrEmpty(_agentJson(path, response))['sessions'],
    ).map(AgentSessionSummary.fromJson).toList(growable: false);
  }

  Future<List<int>> agentImage(String key, String id) async {
    if (carrier is! DshHttpCarrier) return _agentRemoteImage(this, key, id);
    final response = await (await _agentConnection()).get(
      '$agentBackendsPath/image',
      query: {'key': key, 'id': id},
      timeout: const Duration(seconds: 60),
      maxResponseBytes: 26 << 20,
    );
    if (response.statusCode != 200) {
      throw DshRemoteException('agent-backends/image', 'image $id answered ${response.statusCode}');
    }
    return response.body;
  }

  AgentChannel openAgentChannel({HiveNode? node}) {
    if (carrier is! DshHttpCarrier && canReachAgentBackends) return AgentChannel._viaRemote(this, node: node);
    return AgentChannel(
      () async => agentRelay?.call() ?? (await _agentConnection()).connectWebSocket(agentBackendsChannelPath),
      node: node,
      thinHistory: thinHistory || agentRelay != null,
    );
  }

  Future<DshConnection> _agentConnection() async {
    if (await agentHost?.call() case final host?) return host;
    final carrier = this.carrier;
    if (carrier is! DshHttpCarrier) {
      throw const DshRemoteException('agent-backends/unsupported', 'This connection cannot reach agent backends');
    }
    return carrier.connection;
  }
}

Object? _agentJson(String path, DshHttpResponse response) {
  final json = tryDecodeJson(response.text);
  if (response.statusCode == 200 && asMap(json) != null) return json;
  final error = asMapOrEmpty(asMapOrEmpty(json)['error']);
  if (response.statusCode == 404 && error.isEmpty) {
    throw const DshRemoteException('agent-backends/unsupported', 'This Host has no agent backends');
  }
  throw DshRemoteException(
    'agent-backends/${asString(error['code']) ?? 'http-${response.statusCode}'}',
    asString(error['message']) ?? '$path answered ${response.statusCode}',
  );
}

const _keep = Object();

class AgentBackendPathResult {
  const AgentBackendPathResult({required this.backend, this.overridePath, this.item});

  factory AgentBackendPathResult.fromJson(Object? json) {
    final map = asMapOrEmpty(json);
    final rawItem = asMap(map['item']);
    return AgentBackendPathResult(
      backend: asString(map['backend']) ?? '',
      overridePath: _nonEmptyString(map['overridePath']),
      item: rawItem != null && _nonEmptyString(rawItem['id']) != null ? AgentBackendInfo.fromJson(rawItem) : null,
    );
  }

  final String backend;
  final String? overridePath;

  final AgentBackendInfo? item;
}
