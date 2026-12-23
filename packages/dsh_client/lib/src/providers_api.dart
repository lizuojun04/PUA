library;

import 'background_session_read.dart';
import 'engine_settings_api.dart';
import 'features_api.dart';
import 'json.dart';
import 'session_api.dart';

const String piAiSettingsNs = 'llm-pi-ai';

enum ProviderApi {
  openaiCompletions('openai-completions'),
  openaiResponses('openai-responses'),
  anthropicMessages('anthropic-messages');

  const ProviderApi(this.wire);

  final String wire;

  static ProviderApi? fromWire(String? wire) {
    for (final api in values) {
      if (api.wire == wire) return api;
    }
    return null;
  }
}

final RegExp providerRoutePattern = RegExp(r'^[a-z][a-z0-9]*(?:-[a-z0-9]+)*$');

String deriveProviderKeyRef(String route) => '${route.toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]+'), '_')}_API_KEY';

const int piAiDefaultContextWindow = 1000000;

const int piAiDefaultMaxTokens = 128000;

const List<String> piAiThinkingLevels = ['off', 'minimal', 'low', 'medium', 'high', 'xhigh', 'max'];

class ProviderModelSpec {
  const ProviderModelSpec({
    required this.id,
    this.name,
    this.contextWindow,
    this.maxTokens,
    this.input,
    this.extra = const {},
  });

  static ProviderModelSpec? fromJson(Object? json) {
    final map = asMap(json);
    final id = asString(map?['id'])?.trim();
    if (map == null || id == null || id.isEmpty) return null;
    final input = asList(map['input']);
    return ProviderModelSpec(
      id: id,
      name: asString(map['name']),
      contextWindow: asInt(map['contextWindow']),
      maxTokens: asInt(map['maxTokens']),
      input: input?.whereType<String>().toList(growable: false),
      extra: {
        for (final entry in map.entries)
          if (!_modelFields.contains(entry.key))
            entry.key: entry.key == 'reasoningEfforts' ? _knownReasoningEfforts(entry.value) : entry.value,
      },
    );
  }

  static const _modelFields = {'id', 'name', 'contextWindow', 'maxTokens', 'input'};

  static Object? _knownReasoningEfforts(Object? raw) {
    if (raw is! Map) return raw;
    final known = <String, Object?>{
      for (final MapEntry(:key, :value) in raw.entries)
        if (key is String && piAiThinkingLevels.contains(key)) key: value,
    };
    return known.keys.any((level) => level != 'off') ? known : false;
  }

  final String id;

  final String? name;
  final int? contextWindow;
  final int? maxTokens;

  final List<String>? input;
  final Map<String, Object?> extra;

  String get label => (name == null || name!.trim().isEmpty) ? id : name!;

  Map<String, String?>? get reasoningEfforts {
    final raw = extra['reasoningEfforts'];
    if (raw is! Map) return null;
    final levels = <String, String?>{};
    for (final MapEntry(:key, :value) in raw.entries) {
      if (key is! String || (value != null && value is! String)) return null;
      levels[key] = value as String?;
    }
    return levels;
  }

  List<String> get thinkingLevels {
    final efforts = reasoningEfforts;
    if (efforts == null) return const [];
    return [
      for (final level in piAiThinkingLevels)
        if (efforts.containsKey(level)) level,
    ];
  }

  bool get thinks => thinkingLevels.any((level) => level != 'off');

  bool acceptsImages({List<String> routeDefault = const ['text']}) =>
      (input == null || input!.isEmpty ? routeDefault : input!).contains('image');

  ProviderModelSpec withReasoningEfforts(Iterable<String>? levels) {
    final before = reasoningEfforts ?? const <String, String?>{};
    final wanted = {...?levels};
    final next = {...extra};
    if (wanted.isEmpty) {
      if (next['reasoningEfforts'] != false) next.remove('reasoningEfforts');
    } else {
      next['reasoningEfforts'] = _knownReasoningEfforts(<String, String?>{
        for (final level in piAiThinkingLevels)
          if (wanted.contains(level))
            level: before.containsKey(level) && (before[level] != null || level == 'off')
                ? before[level]
                : (level == 'off' ? null : level),
      });
    }
    return ProviderModelSpec(
      id: id,
      name: name,
      contextWindow: contextWindow,
      maxTokens: maxTokens,
      input: input,
      extra: next,
    );
  }

  Map<String, Object?> toJson() => {
    ...extra,
    'id': id,
    if (name != null && name!.isNotEmpty) 'name': name,
    'contextWindow': ?contextWindow,
    'maxTokens': ?maxTokens,
    'input': ?input,
  };
}

class ModelOverride {
  const ModelOverride({this.name, this.contextWindow, this.maxTokens, this.input, this.extra = const {}});

  static ModelOverride? fromJson(Object? json) {
    final map = asMap(json);
    if (map == null) return null;
    final input = asList(map['input']);
    return ModelOverride(
      name: asString(map['name']),
      contextWindow: asInt(map['contextWindow']),
      maxTokens: asInt(map['maxTokens']),
      input: input?.whereType<String>().toList(growable: false),
      extra: {
        for (final entry in map.entries)
          if (!_fields.contains(entry.key)) entry.key: entry.value,
      },
    );
  }

  static const _fields = {'contextWindow', 'maxTokens', 'name', 'input'};

  final String? name;

  final int? contextWindow;
  final int? maxTokens;

  final List<String>? input;

  final Map<String, Object?> extra;

  bool get isEmpty =>
      name == null && contextWindow == null && maxTokens == null && (input?.isEmpty ?? true) && extra.isEmpty;

  ModelOverride withContextWindow(int? value) => ModelOverride(
    name: name,
    contextWindow: value,
    maxTokens: maxTokens,
    input: input,
    extra: extra,
  );

  Map<String, Object?> toJson() => {
    ...extra,
    if (name != null && name!.isNotEmpty) 'name': name,
    'contextWindow': ?contextWindow,
    'maxTokens': ?maxTokens,
    'input': ?input,
  };
}

class ProviderProfile {
  const ProviderProfile({
    required this.route,
    this.displayName,
    this.api,
    this.baseUrl,
    this.apiKeyEnv,
    this.models = const [],
    this.headers = const {},
    this.modelOverrides = const {},
    this.defaultContextWindow,
    this.defaultMaxTokens,
    this.defaultInput,
  });

  factory ProviderProfile.fromJson(String route, Object? json) {
    final map = asMapOrEmpty(json);
    final headers = asMapOrEmpty(map['headers']);
    final overrides = <String, ModelOverride>{};
    for (final entry in asMapOrEmpty(map['modelOverrides']).entries) {
      final override = ModelOverride.fromJson(entry.value);
      if (override != null) overrides[entry.key] = override;
    }
    return ProviderProfile(
      route: route,
      displayName: asString(map['displayName']),
      api: asString(map['api']),
      baseUrl: asString(map['baseURL']),
      apiKeyEnv: asString(map['apiKeyEnv']),
      models: [for (final m in asListOrEmpty(map['models'])) ?ProviderModelSpec.fromJson(m)],
      headers: {
        for (final entry in headers.entries)
          if (entry.value is String) entry.key: entry.value as String,
      },
      modelOverrides: overrides,
      defaultContextWindow: asInt(map['defaultContextWindow']),
      defaultMaxTokens: asInt(map['defaultMaxTokens']),
      defaultInput: asList(map['defaultInput'])?.whereType<String>().toList(growable: false),
    );
  }

  final String route;
  final String? displayName;

  final String? api;
  final String? baseUrl;

  final String? apiKeyEnv;
  final List<ProviderModelSpec> models;
  final Map<String, String> headers;

  final Map<String, ModelOverride> modelOverrides;

  final int? defaultContextWindow;
  final int? defaultMaxTokens;
  final List<String>? defaultInput;

  ProviderApi? get protocol => ProviderApi.fromWire(api);

  String get label => (displayName == null || displayName!.trim().isEmpty) ? route : displayName!;

  bool get handDeclared => protocol != null && (baseUrl?.isNotEmpty ?? false) && models.isNotEmpty;

  Map<String, Object?> toJson() => {
    if (displayName != null && displayName!.isNotEmpty) 'displayName': displayName,
    'api': ?api,
    'baseURL': ?baseUrl,
    'apiKeyEnv': ?apiKeyEnv,
    'models': [for (final m in models) m.toJson()],
    if (headers.isNotEmpty) 'headers': headers,
    if (modelOverrides.isNotEmpty)
      'modelOverrides': {for (final entry in modelOverrides.entries) entry.key: entry.value.toJson()},
    'defaultContextWindow': ?defaultContextWindow,
    'defaultMaxTokens': ?defaultMaxTokens,
    'defaultInput': ?defaultInput,
  };
}

class ProviderSettings {
  const ProviderSettings({
    required this.profiles,
    required this.revision,
    this.writable = true,
    this.userRoutes = const {},
    this.baseRoutes = const {},
  });

  factory ProviderSettings.fromSection(SettingsSection section, {ConfigurableProvider? target}) {
    if (target != null) {
      final path = target._profilePath;
      final value = asMap(lookupPath(section.value, path).$2);
      final legacyEntry =
          target._settingsNamespace == piAiSettingsNs &&
          path.length == 2 &&
          path[0] == 'providers' &&
          path[1] == target.provider;
      return ProviderSettings(
        profiles: [if (value != null) ProviderProfile.fromJson(target.provider, value)],
        revision: section.revision,
        writable: section.writable,
        userRoutes: {if (legacyEntry && lookupPath(section.user, path).$1) target.provider},
        baseRoutes: {if (lookupPath(section.base, path).$1) target.provider},
      );
    }
    Set<String> routes(Map<String, Object?>? layer) => asMapOrEmpty(layer?['providers']).keys.toSet();
    final providers = asMapOrEmpty(section.value['providers']);
    return ProviderSettings(
      profiles: [for (final entry in providers.entries) ProviderProfile.fromJson(entry.key, entry.value)],
      revision: section.revision,
      writable: section.writable,
      userRoutes: routes(section.user),
      baseRoutes: routes(section.base),
    );
  }

  final List<ProviderProfile> profiles;
  final int revision;
  final bool writable;

  final Set<String> userRoutes;

  final Set<String> baseRoutes;

  ProviderProfile? byRoute(String route) {
    for (final p in profiles) {
      if (p.route == route) return p;
    }
    return null;
  }

  bool removable(String route) => userRoutes.contains(route) && !baseRoutes.contains(route);
}

class DiscoveredModel {
  const DiscoveredModel({required this.id, this.name, this.contextWindow, this.maxTokens, this.inputModalities});

  static DiscoveredModel? fromJson(Object? json) {
    final map = asMap(json);
    final id = asString(map?['id']);
    if (map == null || id == null || id.isEmpty) return null;
    final input = asList(map['inputModalities']);
    return DiscoveredModel(
      id: id,
      name: asString(map['name']),
      contextWindow: asInt(map['contextWindow']),
      maxTokens: asInt(map['maxTokens']),
      inputModalities: input?.whereType<String>().toList(growable: false),
    );
  }

  final String id;
  final String? name;
  final int? contextWindow;
  final int? maxTokens;
  final List<String>? inputModalities;

  ProviderModelSpec toSpec() => ProviderModelSpec(
    id: id,
    name: name == null || name == id ? null : name,
    contextWindow: contextWindow,
    maxTokens: maxTokens,
    input: inputModalities,
  );
}

class ConfigurableProvider {
  const ConfigurableProvider({
    required this.provider,
    required this.displayName,
    required this.settingsNs,
    List<String>? settingsPath,
    this.declared,
    this.defaultBaseUrl,
    this.error,
  }) : settingsPath = settingsPath ?? const [],
       _hasSettingsPath = settingsPath != null;

  static ConfigurableProvider? fromJson(Object? json) {
    final map = asMap(json);
    final provider = asString(map?['provider']);
    if (map == null || provider == null) return null;
    return ConfigurableProvider(
      provider: provider,
      displayName: asString(map['displayName']) ?? provider,
      settingsNs: asString(map['settingsNs']) ?? '',
      settingsPath: asList(map['settingsPath']) == null ? null : asStringList(map['settingsPath']),
      declared: asBool(map['declared']),
      defaultBaseUrl: asString(map['defaultBaseURL']),
      error: asString(map['error']),
    );
  }

  final String provider;
  final String displayName;
  final String settingsNs;
  final List<String> settingsPath;
  final bool _hasSettingsPath;

  bool get hasSettingsAddress => settingsNs.isNotEmpty && _hasSettingsPath;

  String get _settingsNamespace => hasSettingsAddress ? settingsNs : piAiSettingsNs;
  List<String> get _profilePath => hasSettingsAddress ? settingsPath : ['providers', provider];

  final bool? declared;
  final String? defaultBaseUrl;

  final String? error;
}

extension ProvidersApi on DshClient {
  Future<ProviderSettings?> providerSettings({ConfigurableProvider? target}) async {
    if (target != null) {
      final section = (await describeSettings()).namespaces[target._settingsNamespace]?.section;
      return section == null ? null : ProviderSettings.fromSection(section, target: target);
    }
    final read = tryBackgroundListRead(BackgroundListKind.providerSettings);
    if (read != null) return (await read) as ProviderSettings?;
    final section = await settingsSection(piAiSettingsNs);
    return section == null ? null : ProviderSettings.fromSection(section);
  }

  Future<ProviderSettings> saveProvider(ProviderProfile profile, {int? expectedRevision}) async {
    _checkRoute(profile.route);
    final section = await mutateSettings(piAiSettingsNs, [
      SettingsOp.set(['providers', profile.route], profile.toJson()),
    ], expectedRevision: expectedRevision);
    return ProviderSettings.fromSection(section);
  }

  Future<ProviderSettings> updateProvider(
    String route, {
    String? displayName,
    ProviderApi? api,
    String? baseUrl,
    String? apiKeyEnv,
    List<ProviderModelSpec>? models,
    Map<String, String>? headers,
    int? expectedRevision,
    ConfigurableProvider? target,
  }) async {
    _checkRoute(route);
    final path = target?._profilePath ?? ['providers', route];
    List<String> at(String field) => [...path, field];
    final ops = [
      if (displayName != null) SettingsOp.set(at('displayName'), displayName),
      if (api != null) SettingsOp.set(at('api'), api.wire),
      if (baseUrl != null) SettingsOp.set(at('baseURL'), baseUrl),
      if (apiKeyEnv != null) SettingsOp.set(at('apiKeyEnv'), apiKeyEnv),
      if (models != null) SettingsOp.set(at('models'), [for (final m in models) m.toJson()]),
      if (headers != null) SettingsOp.set(at('headers'), headers),
    ];
    if (ops.isEmpty) throw ArgumentError('nothing to update');
    final section = await mutateSettings(
      target?._settingsNamespace ?? piAiSettingsNs,
      ops,
      expectedRevision: expectedRevision,
    );
    return ProviderSettings.fromSection(section, target: target);
  }

  Future<ProviderSettings> setModelOverride(
    String route,
    String modelId,
    ModelOverride override, {
    int? expectedRevision,
    ConfigurableProvider? target,
  }) async {
    _checkRoute(route);
    final id = modelId.trim();
    if (id.isEmpty) throw ArgumentError.value(modelId, 'modelId', 'must not be empty');
    final path = target?._profilePath ?? ['providers', route];
    final section = await mutateSettings(target?._settingsNamespace ?? piAiSettingsNs, [
      SettingsOp.set([...path, 'modelOverrides', id], override.toJson()),
    ], expectedRevision: expectedRevision);
    return ProviderSettings.fromSection(section, target: target);
  }

  Future<ProviderSettings> clearModelOverride(
    String route,
    String modelId, {
    bool last = false,
    int? expectedRevision,
    ConfigurableProvider? target,
  }) async {
    _checkRoute(route);
    final path = [
      ...(target?._profilePath ?? ['providers', route]),
      'modelOverrides',
    ];
    final section = await mutateSettings(target?._settingsNamespace ?? piAiSettingsNs, [
      SettingsOp.unset(last ? path : [...path, modelId.trim()]),
    ], expectedRevision: expectedRevision);
    return ProviderSettings.fromSection(section, target: target);
  }

  Future<ProviderSettings> removeProvider(String route, {int? expectedRevision}) async {
    _checkRoute(route);
    final section = await mutateSettings(piAiSettingsNs, [
      SettingsOp.unset(['providers', route]),
    ], expectedRevision: expectedRevision);
    return ProviderSettings.fromSection(section);
  }

  Future<List<DiscoveredModel>> discoverModels({
    String settingsNs = piAiSettingsNs,
    String? provider,
    String? baseUrl,
    ProviderApi? api,
    String? apiKey,
    Map<String, String>? headers,
    Duration timeout = const Duration(seconds: 30),
  }) async {
    final method = headers == null ? 'llm/discoverModels' : 'llm/discoverModelsWithHeaders';
    final value = await rpc.call(method, {
      'settingsNs': settingsNs,
      'request': {
        'provider': ?provider,
        'baseURL': ?baseUrl,
        'api': ?api?.wire,
        'apiKey': ?apiKey,
        if (headers != null)
          'headers': [
            for (final entry in headers.entries) {'name': entry.key, 'value': entry.value},
          ],
      },
    }, timeout);
    return [for (final m in asListOrEmpty(value)) ?DiscoveredModel.fromJson(m)];
  }

  Future<List<ConfigurableProvider>> listConfigurableProviders() async {
    final read = tryBackgroundListRead(BackgroundListKind.configurableProviders);
    if (read != null) return (await read) as List<ConfigurableProvider>;
    return [
      for (final p in asListOrEmpty(await rpc.call('llm/listConfigurableProviders'))) ?ConfigurableProvider.fromJson(p),
    ];
  }

  static void _checkRoute(String route) {
    if (!providerRoutePattern.hasMatch(route)) {
      throw ArgumentError.value(
        route,
        'route',
        'lower-case letters, digits and single hyphens, starting with a letter',
      );
    }
  }
}
