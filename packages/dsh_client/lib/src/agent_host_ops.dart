part of 'agent_backends_api.dart';

class AgentAuthProvider {
  const AgentAuthProvider({required this.id, required this.name, this.signIn, this.subscription = false, this.apiKey,
    this.ready = false, this.via, this.source});

  factory AgentAuthProvider.fromJson(Object? json) {
    final map = asMapOrEmpty(json);
    return AgentAuthProvider(
      id: asString(map['id']) ?? '', name: asString(map['name']) ?? '', signIn: asString(map['signIn']),
      subscription: asBool(map['subscription']) ?? false, apiKey: asString(map['apiKey']),
      ready: map['state'] == 'ready', via: asString(map['via']), source: asString(map['source']),
    );
  }

  final String id;
  final String name;

  final String? signIn;

  final bool subscription;

  final String? apiKey;
  final bool ready;

  final String? via;
  final String? source;
}

class AgentAuthPrompt {
  const AgentAuthPrompt({required this.type, required this.message, this.placeholder, this.options = const []});

  static AgentAuthPrompt? fromJson(Object? json) {
    final map = asMap(json);
    final type = asString(map?['type']);
    if (map == null || type == null) return null;
    return AgentAuthPrompt(
      type: type, message: asString(map['message']) ?? '', placeholder: asString(map['placeholder']),
      options: [
        for (final option in asListOrEmpty(map['options']).map(asMapOrEmpty))
          (id: asString(option['id']) ?? '', label: asString(option['label']) ?? '', description: asString(option['description'])),
      ],
    );
  }

  final String type;
  final String message;
  final String? placeholder;
  final List<({String id, String label, String? description})> options;
}

class AgentBackendAuthView {
  const AgentBackendAuthView({required this.backend, required this.method, required this.command, required this.canLogin,
    this.requiresTerminal = false, this.auth, this.loginId, this.state, this.url, this.code, this.input, this.error,
    this.tail = const [], this.providers = const [], this.provider, this.message, this.prompt});

  factory AgentBackendAuthView.fromJson(Object? json) {
    final map = asMapOrEmpty(json);
    return AgentBackendAuthView(
      backend: asString(map['backend']) ?? '', method: asString(map['method']) ?? '', command: asString(map['command']) ?? '',
      canLogin: asBool(map['login']) ?? false, requiresTerminal: asBool(map['requiresTerminal']) ?? false,
      auth: asString(map['auth']), loginId: asString(map['loginId']), state: asString(map['state']),
      url: asString(map['url']), code: asString(map['code']), input: asString(map['input']), error: asString(map['error']),
      tail: asStringList(map['tail']),
      providers: asListOrEmpty(map['providers']).map(AgentAuthProvider.fromJson).toList(growable: false),
      provider: asString(map['provider']), message: asString(map['message']), prompt: AgentAuthPrompt.fromJson(map['prompt']),
    );
  }

  final String backend;
  final String method;
  final String command;
  final bool canLogin;
  final bool requiresTerminal;
  final String? auth;
  final String? loginId;
  final String? state;
  final String? url;
  final String? code;

  final String? input;

  final String? error;

  final List<String> tail;

  final List<AgentAuthProvider> providers;
  final String? provider;
  final String? message;
  final AgentAuthPrompt? prompt;
}

class AgentApiKey {
  const AgentApiKey({required this.id, required this.name, this.baseUrl, this.model, this.keyTail, this.api});

  factory AgentApiKey.fromJson(Object? json) {
    final map = asMapOrEmpty(json);
    return AgentApiKey(id: asString(map['id']) ?? '', name: asString(map['name']) ?? '', baseUrl: asString(map['baseUrl']),
      model: asString(map['model']), keyTail: asString(map['keyTail']), api: asString(map['api']));
  }

  final String id;
  final String name;
  final String? baseUrl;
  final String? model;
  final String? keyTail;

  final String? api;
}

Map<String, String> _asStringMap(Object? value) {
  final map = asMap(value);
  if (map == null || map.isEmpty) return const {};
  return {for (final entry in map.entries) entry.key: ?asString(entry.value)};
}

String? _nonEmptyString(Object? value) => switch (asString(value)) {
  final text? when text.isNotEmpty => text,
  _ => null,
};

class AgentActiveChannelSummary {
  const AgentActiveChannelSummary({
    required this.id,
    required this.name,
    this.transport = 'gateway',
    this.protocol,
    this.host,
  });

  factory AgentActiveChannelSummary.fromJson(Object? json) {
    final map = asMapOrEmpty(json);
    final id = asString(map['id']) ?? '';
    return AgentActiveChannelSummary(
      id: id,
      name: asString(map['name']) ?? id,
      transport: _nonEmptyString(map['transport']) ?? 'gateway',
      protocol: asString(map['protocol']),
      host: asString(map['host']),
    );
  }

  final String id;
  final String name;

  final String transport;
  final String? protocol;
  final String? host;
}

class AgentGatewayRoute {
  const AgentGatewayRoute({
    required this.backend,
    this.channelId,
    this.channelName,
    this.upstreamProtocol,
    this.translated = false,
    this.requests = 0,
    this.failovers = 0,
    this.lastError,
    this.lastLatencyMs,
  });

  factory AgentGatewayRoute.fromJson(Object? json) {
    final map = asMapOrEmpty(json);
    return AgentGatewayRoute(
      backend: asString(map['backend']) ?? '',
      channelId: asString(map['channelId']),
      channelName: asString(map['channelName']),
      upstreamProtocol: asString(map['upstreamProtocol']),
      translated: asBool(map['translated']) ?? false,
      requests: asInt(map['requests']) ?? 0,
      failovers: asInt(map['failovers']) ?? 0,
      lastError: asString(map['lastError']),
      lastLatencyMs: asNum(map['lastLatencyMs'])?.round(),
    );
  }

  final String backend;
  final String? channelId;
  final String? channelName;
  final String? upstreamProtocol;
  final bool translated;
  final int requests;
  final int failovers;
  final String? lastError;
  final int? lastLatencyMs;
}

class AgentGatewayStatus {
  const AgentGatewayStatus({
    required this.running,
    this.host = '127.0.0.1',
    this.port = 0,
    this.routes = const [],
  });

  factory AgentGatewayStatus.fromJson(Object? json) {
    final map = asMapOrEmpty(json);
    return AgentGatewayStatus(
      running: asBool(map['running']) ?? false,
      host: _nonEmptyString(map['host']) ?? '127.0.0.1',
      port: asInt(map['port']) ?? 0,
      routes: asListOrEmpty(map['routes']).map(AgentGatewayRoute.fromJson).toList(growable: false),
    );
  }

  final bool running;
  final String host;
  final int port;
  final List<AgentGatewayRoute> routes;

  AgentGatewayRoute? routeFor(String backend) => routes.where((route) => route.backend == backend).firstOrNull;
}

class ModelChannel {
  const ModelChannel({
    required this.id,
    required this.name,
    this.endpoints = const {},
    this.modelOptions = const {},
    this.channelEfforts = const {},
    this.models = const [],
    this.keyTail,
    this.modelProvider,
    this.route,
    this.fits = const {},
    this.uses = const {},
    this.note = '',
    this.modelSlots = const {},
    this.authHeader = 'auto',
    this.headers = const {},
    this.extraEnv = const {},
    this.transport = 'gateway',
    this.fallbackIds = const [],
    bool? hasKey,
  }) : hasKey = hasKey ?? (keyTail != null && keyTail != '');

  factory ModelChannel.fromJson(Object? json) {
    final map = asMapOrEmpty(json);
    final keyTail = asString(map['keyTail']);
    return ModelChannel(
      id: asString(map['id']) ?? '',
      name: asString(map['name']) ?? '',
      endpoints: {for (final entry in asMapOrEmpty(map['endpoints']).entries) entry.key: asString(entry.value) ?? ''},
      modelOptions: {
        for (final e in asMapOrEmpty(map['modelOptions']).entries)
          e.key: asListOrEmpty(e.value).map(AgentOption.fromJson).toList(),
      },
      channelEfforts: {for (final e in asMapOrEmpty(map['channelEfforts']).entries) e.key: asStringList(e.value)},
      models: asStringList(map['models']),
      keyTail: keyTail,
      modelProvider: asString(map['modelProvider']),
      route: asString(map['route']),
      fits: asStringList(map['fits']).toSet(),
      uses: asStringList(map['uses']).toSet(),
      note: asString(map['note']) ?? '',
      modelSlots: _asStringMap(map['modelSlots']),
      authHeader: _nonEmptyString(map['authHeader']) ?? 'auto',
      headers: _asStringMap(map['headers']),
      extraEnv: _asStringMap(map['extraEnv']),
      transport: _nonEmptyString(map['transport']) ?? 'direct',
      fallbackIds: asStringList(map['fallbackIds']),
      hasKey: asBool(map['hasKey']) ?? (keyTail != null && keyTail.isNotEmpty),
    );
  }

  final String id;
  final String name;

  final Map<String, String> endpoints;
  final Map<String, List<AgentOption>> modelOptions;
  final Map<String, List<String>> channelEfforts;
  final List<String> models;
  final String? keyTail;

  final String? modelProvider;

  final String? route;

  final Set<String> fits;
  final Set<String> uses;
  final String note;

  final Map<String, String> modelSlots;

  final String authHeader;
  final Map<String, String> headers;
  final Map<String, String> extraEnv;

  final String transport;
  final List<String> fallbackIds;
  final bool hasKey;
}

class ModelChannelTarget {
  const ModelChannelTarget({
    required this.backend,
    required this.label,
    this.installed = false,
    this.many = false,
    this.active,
    this.account,
    String? oauth,
    this.oauthDetail,
    this.requiresModel = false,
    this.anyEndpoint = false,
    String? nativeProtocol,
    this.gatewayActive = false,
    this.liveCount = 0,
  }) : oauth = oauth ?? account ?? 'unknown',
       nativeProtocol = nativeProtocol ?? 'multi';

  factory ModelChannelTarget.fromJson(Object? json) {
    final map = asMapOrEmpty(json);
    final backend = asString(map['backend']) ?? asString(map['id']) ?? '';
    final account = asString(map['account']);
    return ModelChannelTarget(
      backend: backend,
      label: asString(map['label']) ?? '',
      installed: asBool(map['installed']) ?? false,
      many: map['mode'] == 'many',
      active: asString(map['active']),
      account: account,
      oauth: _nonEmptyString(map['oauth']) ?? _nonEmptyString(account) ?? 'unknown',
      oauthDetail: asString(map['oauthDetail']),
      requiresModel: map['requiresModel'] == true,
      anyEndpoint: map['anyEndpoint'] == true,
      nativeProtocol: _nonEmptyString(map['nativeProtocol']),
      gatewayActive: asBool(map['gatewayActive']) ?? false,
      liveCount: asInt(map['liveCount']) ?? 0,
    );
  }

  final String backend;
  final String label;
  final bool installed;
  final bool many;

  final String? active;

  final String? account;

  final String oauth;
  final String? oauthDetail;

  final bool requiresModel;
  final bool anyEndpoint;
  final String nativeProtocol;
  final bool gatewayActive;
  final int liveCount;
}

class ModelChannels {
  const ModelChannels({this.channelEffortLevels = const [], this.channels = const [], this.targets = const [], this.gateway});

  factory ModelChannels.fromJson(Object? json) {
    final map = asMapOrEmpty(json);
    final gatewayMap = asMap(map['gateway']);
    return ModelChannels(
      channelEffortLevels: asStringList(map['channelEffortLevels']),
      channels: asListOrEmpty(map['channels']).map(ModelChannel.fromJson).toList(growable: false),
      targets: asListOrEmpty(map['targets']).map(ModelChannelTarget.fromJson).toList(growable: false),
      gateway: gatewayMap == null ? null : AgentGatewayStatus.fromJson(gatewayMap),
    );
  }

  final List<String> channelEffortLevels;
  final List<ModelChannel> channels;
  final List<ModelChannelTarget> targets;
  final AgentGatewayStatus? gateway;

  ModelChannel? usedBy(String backend) => channels.where((channel) => channel.uses.contains(backend)).firstOrNull;
}

class ModelChannelUseResult {
  const ModelChannelUseResult({
    required this.state,
    this.hotSwitched = false,
    this.restartRequired = false,
    this.closedLive = 0,
  });

  factory ModelChannelUseResult.fromJson(Object? json) {
    final map = asMapOrEmpty(json);
    final stateSource = asMap(map['state']) ?? map;
    return ModelChannelUseResult(
      state: ModelChannels.fromJson(stateSource),
      hotSwitched: asBool(map['hotSwitched']) ?? false,
      restartRequired: asBool(map['restartRequired']) ?? false,
      closedLive: asInt(map['closedLive']) ?? 0,
    );
  }

  final ModelChannels state;
  final bool hotSwitched;
  final bool restartRequired;
  final int closedLive;
}

class ModelChannelTestResult {
  const ModelChannelTestResult({
    required this.ok,
    this.status,
    this.latencyMs,
    this.method,
    this.protocol,
    this.modelCount,
    this.models = const [],
    this.error,
    this.hint,
  });

  factory ModelChannelTestResult.fromJson(Object? json) {
    final map = asMapOrEmpty(json);
    final models = asStringList(map['models']);
    return ModelChannelTestResult(
      ok: asBool(map['ok']) ?? false,
      status: asInt(map['status']),
      latencyMs: asNum(map['latencyMs'])?.round(),
      method: asString(map['method']),
      protocol: asString(map['protocol']),
      modelCount: asInt(map['modelCount']) ?? (map['models'] is List ? models.length : null),
      models: models,
      error: asString(map['error']),
      hint: asString(map['hint']),
    );
  }

  final bool ok;
  final int? status;
  final int? latencyMs;
  final String? method;
  final String? protocol;
  final int? modelCount;
  final List<String> models;
  final String? error;
  final String? hint;
}

class AgentApiKeys {
  const AgentApiKeys({required this.backend, this.active, this.keys = const []});

  factory AgentApiKeys.fromJson(Object? json) {
    final map = asMapOrEmpty(json);
    return AgentApiKeys(backend: asString(map['backend']) ?? '', active: asString(map['active']),
      keys: asListOrEmpty(map['keys']).map(AgentApiKey.fromJson).toList(growable: false));
  }

  final String backend;
  final String? active;
  final List<AgentApiKey> keys;

  AgentApiKey? get current => keys.where((key) => key.id == active).firstOrNull;
}

class AgentCustomAgent {
  const AgentCustomAgent({required this.id, required this.label, required this.command, required this.args});

  factory AgentCustomAgent.fromJson(Object? json) {
    final map = asMapOrEmpty(json);
    return AgentCustomAgent(id: asString(map['id']) ?? '', label: asString(map['label']) ?? '',
      command: asString(map['command']) ?? '', args: asStringList(map['args']));
  }

  final String id;
  final String label;
  final String command;
  final List<String> args;
}

class AgentUpdateInfo {
  const AgentUpdateInfo({
    required this.backend,
    this.current,
    this.latest,
    this.source,
    this.maintenance,
    this.error,
    this.available = false,
    this.canUpdate = false,
  });

  factory AgentUpdateInfo.fromJson(Object? json) {
    final map = asMapOrEmpty(json);
    return AgentUpdateInfo(
      backend: asString(map['backend']) ?? '',
      current: asString(map['current']),
      latest: asString(map['latest']),
      source: asString(map['source']),
      maintenance: asString(map['maintenance']),
      error: asString(map['error']),
      available: map['available'] == true,
      canUpdate: map['canUpdate'] == true,
    );
  }

  final String backend;
  final String? current, latest, source, maintenance, error;
  final bool available, canUpdate;
}

class AgentInstallResult {
  const AgentInstallResult({required this.ok, this.tail = const []});

  factory AgentInstallResult.fromJson(Object? json) {
    final map = asMapOrEmpty(json);
    return AgentInstallResult(ok: map['ok'] == true, tail: asStringList(map['tail']));
  }

  final bool ok;
  final List<String> tail;
}

class AgentInstallProgress {
  const AgentInstallProgress({required this.backend, required this.stage, this.requestId, this.manager, this.text, this.registry});

  factory AgentInstallProgress.fromJson(Object? json) {
    final map = asMapOrEmpty(json);
    return AgentInstallProgress(backend: asString(map['backend']) ?? '', stage: asString(map['stage']) ?? '',
      requestId: asInt(map['requestId']), manager: asString(map['manager']), text: asString(map['text']), registry: asString(map['registry']));
  }

  final String backend;
  final String stage;
  final int? requestId;
  final String? manager;
  final String? text;
  final String? registry;
}

class AgentHandoff {
  const AgentHandoff({
    this.goal,
    this.userMessages = const [],
    this.completed = const [],
    this.todo = const [],
    this.changedFiles = const [],
    this.checks = const [],
  });

  factory AgentHandoff.fromJson(Object? json) {
    final map = asMapOrEmpty(json);
    List<Map<String, Object?>> rows(String name) => asListOrEmpty(map[name]).map(asMapOrEmpty).toList();
    List<String> texts(String name, String field) => [
      for (final row in rows(name))
        if (asString(row[field]) case final text? when text.trim().isNotEmpty) text,
    ];
    return AgentHandoff(
      goal: rows('goals').map((g) => asString(g['objective'])).nonNulls.firstOrNull,
      userMessages: texts('userMessages', 'text'),
      completed: texts('completed', 'text'),
      todo: texts('todo', 'text'),
      changedFiles: {
        for (final file in rows('files'))
          if (file['kind'] != 'read' && file['kind'] != 'search') ?asString(file['path']),
      }.toList(),
      checks: [
        for (final check in rows('verifications'))
          if (asString(check['title']) case final title? when title.isNotEmpty)
            (title: title, exitCode: asInt(check['exitCode']), failed: asBool(check['isError']) ?? false),
      ],
    );
  }

  final String? goal;
  final List<String> userMessages;
  final List<String> completed;
  final List<String> todo;
  final List<String> changedFiles;

  final List<({String title, int? exitCode, bool failed})> checks;
}

class AgentInventory {
  const AgentInventory({
    this.sections,
    this.mcpServers = const [],
    this.skills = const [],
    this.subagents = const [],
    this.instructionFiles = const [],
  });

  factory AgentInventory.fromJson(Object? json) {
    final map = asMapOrEmpty(json);
    List<T> rows<T>(String name, String id, T Function(JsonMap row, String id) read) => [
      for (final row in asListOrEmpty(map[name]).map(asMapOrEmpty))
        if (asString(row[id]) case final value? when value.isNotEmpty) read(row, value),
    ];
    return AgentInventory(
      sections: map['sections'] == null ? null : asStringList(map['sections']),
      mcpServers: rows('mcpServers', 'name', (row, name) => (
        name: name,
        status: asString(row['status']) ?? 'pending',
        toolCount: asInt(row['toolCount']),
        scope: asString(row['scope']),
      )),
      skills: rows('skills', 'name', (row, name) => (
        name: name,
        description: asString(row['description']),
        scope: asString(row['scope']),
      )),
      subagents: rows('subagents', 'name', (row, name) => (name: name, description: asString(row['description']))),
      instructionFiles: rows('instructionFiles', 'path', (row, path) => (
        path: path,
        scope: asString(row['scope']) ?? 'project',
        exists: asBool(row['exists']) ?? false,
      )),
    );
  }

  final List<String>? sections;
  final List<({String name, String status, int? toolCount, String? scope})> mcpServers;
  final List<({String name, String? description, String? scope})> skills;
  final List<({String name, String? description})> subagents;

  final List<({String path, String scope, bool exists})> instructionFiles;
}

class AgentSubagentPage {
  const AgentSubagentPage({this.events = const [], this.parentAgentId, this.hasOlder = false, this.skippedFromStart = 0,
    this.sourceCursor});

  factory AgentSubagentPage.fromJson(Object? json) {
    final map = asMapOrEmpty(json);
    return AgentSubagentPage(
      events: asListOrEmpty(map['events']).map(asMapOrEmpty).toList(growable: false),
      parentAgentId: asString(map['parentAgentId']), hasOlder: asBool(map['hasOlder']) ?? false,
      skippedFromStart: asInt(map['skippedFromStart']) ?? 0, sourceCursor: asString(map['sourceCursor']),
    );
  }

  final List<JsonMap> events;

  final String? parentAgentId;
  final bool hasOlder;

  final int skippedFromStart;
  final String? sourceCursor;
}
