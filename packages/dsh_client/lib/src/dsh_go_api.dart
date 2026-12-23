library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'carrier.dart';
import 'connection.dart';
import 'errors.dart';
import 'json.dart';
import 'session_api.dart';

const dshGoProtocol = 1;

const dshGoCapabilitiesPath = '/pua/v1/capabilities';
const dshGoContributionsPath = '/pua/v1/contributions';
const dshGoViewsPath = '/pua/v1/views';
const dshGoStreamPath = '/pua/v1/stream';
const dshGoInvokePath = '/pua/v1/invoke';

String _pickedFilePath(String request, String operation) {
  if (!RegExp(r'^[A-Za-z0-9_-]{32}$').hasMatch(request)) throw ArgumentError('invalid file request');
  return '/pua/v1/files/$request/$operation';
}

abstract final class DshGoSurfaces {
  static const composerActions = 'composer.actions';
  static const messageActions = 'message.actions';
  static const composerStrip = 'composer.strip';

  static const panels = 'panels';

  static const panel = 'panel';

  static const v1 = [composerActions, messageActions, composerStrip, panels];

  static const composerTools = 'composer.tools';
  static const sessionActions = 'session.actions';
  static const turnNote = 'turn.note';

  static const all = [...v1, composerTools, sessionActions, turnNote, DshGoPanel.pluginPage];
}


class DshGoBridgeCapabilities {
  const DshGoBridgeCapabilities({required this.v, required this.bridge, required this.capabilities});

  final int v;

  final String bridge;
  final Set<String> capabilities;
}

class DshGoCaps {
  const DshGoCaps({
    this.versions = const [dshGoProtocol],
    this.app,
    this.locale,
    this.surfaces = DshGoSurfaces.v1,
    this.components = const [],
    this.features = const [],
  });

  final List<int> versions;

  final String? app;

  final String? locale;
  final List<String> surfaces;
  final List<String> components;

  final List<String> features;

  Map<String, String> get query => {
    'v': versions.join(','),
    'app': ?app,
    'locale': ?locale,
    if (surfaces.isNotEmpty) 'surfaces': surfaces.join(','),
    if (components.isNotEmpty) 'components': components.join(','),
    if (features.isNotEmpty) 'features': features.join(','),
  };

  @override
  bool operator ==(Object other) =>
      other is DshGoCaps &&
      other.app == app &&
      other.locale == locale &&
      other.versions.join(',') == versions.join(',') &&
      other.surfaces.join(',') == surfaces.join(',') &&
      other.components.join(',') == components.join(',') &&
      other.features.join(',') == features.join(',');

  @override
  int get hashCode =>
      Object.hash(app, locale, versions.join(','), surfaces.join(','), components.join(','), features.join(','));
}

class DshGoScope {
  const DshGoScope({this.sessionId, this.turnId, this.messageId, this.callId});

  static const none = DshGoScope();

  final String? sessionId;
  final String? turnId;
  final String? messageId;
  final String? callId;

  Map<String, String> toJson() => {
    if (callId case final v? when v.isNotEmpty) 'callId': v,
    if (messageId case final v? when v.isNotEmpty) 'messageId': v,
    if (sessionId case final v? when v.isNotEmpty) 'sessionId': v,
    if (turnId case final v? when v.isNotEmpty) 'turnId': v,
  };

  @override
  bool operator ==(Object other) =>
      other is DshGoScope &&
      other.sessionId == sessionId &&
      other.turnId == turnId &&
      other.messageId == messageId &&
      other.callId == callId;

  @override
  int get hashCode => Object.hash(sessionId, turnId, messageId, callId);

  @override
  String toString() => 'DshGoScope(${jsonEncode(toJson())})';
}


class DshGoIssue {
  const DshGoIssue({required this.path, required this.code, this.severity = 'warn', this.message = '', this.count});

  static DshGoIssue? fromJson(Object? json) {
    final map = asMap(json);
    final code = asString(map?['code']);
    if (map == null || code == null || code.isEmpty) return null;
    return DshGoIssue(
      path: asString(map['path']) ?? '',
      code: code,
      severity: asString(map['severity']) ?? 'warn',
      message: asString(map['message']) ?? '',
      count: asInt(map['count']),
    );
  }

  final String path;

  final String code;

  final String severity;

  final String message;

  final int? count;

  bool get isError => severity == 'error';

  @override
  bool operator ==(Object other) =>
      other is DshGoIssue && other.path == path && other.code == code && other.severity == severity;

  @override
  int get hashCode => Object.hash(path, code, severity);

  @override
  String toString() => '$path $code';
}

List<JsonMap> _effects(Object? value) => [
  if (asMap(value) case final one?) one else for (final item in asListOrEmpty(value)) ?asMap(item),
];

class DshGoAction {
  const DshGoAction({
    required this.id,
    required this.label,
    this.icon,
    this.effects = const [],
    this.ready = true,
    this.requires = const [],
  });

  static DshGoAction? fromJson(Object? json) {
    final map = asMap(json);
    final id = asString(map?['id']);
    final label = asString(map?['label']);
    if (map == null || id == null || id.isEmpty || label == null || label.isEmpty) return null;
    return DshGoAction(
      id: id,
      label: label,
      icon: asString(map['icon']),
      effects: _effects(map['effect']),
      ready: asBool(map['ready']) ?? true,
      requires: asStringList(map['requires']),
    );
  }

  final String id;
  final String label;
  final String? icon;

  final List<JsonMap> effects;

  final List<String> requires;

  final bool ready;
}

class DshGoStrip {
  const DshGoStrip({
    required this.id,
    this.icon,
    this.text,
    this.panel,
    this.ready = true,
    this.tappable = false,
    this.live = false,
  });

  static DshGoStrip? fromJson(Object? json) {
    final map = asMap(json);
    final id = asString(map?['id']);
    if (map == null || id == null || id.isEmpty) return null;
    final panel = asString(map['panel']);
    return DshGoStrip(
      id: id,
      icon: asString(map['icon']),
      text: asString(map['text']),
      panel: panel,
      ready: asBool(map['ready']) ?? true,
      tappable: asBool(map['tappable']) ?? panel != null,
      live: asBool(map['live']) ?? false,
    );
  }

  final String id;
  final String? icon;

  final String? text;

  final String? panel;
  final bool ready;

  final bool tappable;

  final bool live;
}

class DshGoPanel {
  const DshGoPanel({
    required this.id,
    required this.title,
    this.icon,
    this.placement = const [sessionTab],
    this.ready = true,
    this.live = false,
    this.micro,
    this.presentation = page,
  });

  static DshGoPanel? fromJson(Object? json) {
    final map = asMap(json);
    final id = asString(map?['id']);
    if (map == null || id == null || id.isEmpty) return null;
    final placement = map['placement'];
    return DshGoPanel(
      id: id,
      title: asString(map['title']) ?? id,
      icon: asString(map['icon']),
      placement: placement == null
          ? const [sessionTab]
          : placement is String
          ? [placement]
          : asStringList(placement),
      ready: asBool(map['ready']) ?? true,
      live: asBool(map['live']) ?? false,
      micro: asString(map['micro']),
      presentation: asString(map['presentation']) == sheet ? sheet : page,
    );
  }

  static const sessionTab = 'session.tab';
  static const features = 'features';
  static const chatPanel = 'chat.panel';

  static const pluginPage = 'plugin';

  static const page = 'page';
  static const sheet = 'sheet';

  final String presentation;

  final String id;
  final String title;
  final String? icon;
  final List<String> placement;
  final bool ready;

  final bool live;

  final String? micro;
}

class DshGoPlugin {
  const DshGoPlugin({
    required this.pkg,
    this.version,
    this.title,
    this.icon,
    this.wants = const {},
    this.state = 'ok',
    this.native = true,
    this.composerActions = const [],
    this.messageActions = const [],
    this.strips = const [],
    this.panels = const [],
    this.composerTools = const [],
    this.sessionActions = const [],
    this.turnNotes = const [],
    this.issues = const [],
    this.capabilities = const {},
    this.media = const [],
    this.micro = const [],
    this.overlays = const [],
  });

  static DshGoPlugin? fromJson(Object? json) {
    final map = asMap(json);
    final pkg = asString(map?['pkg']);
    if (map == null || pkg == null || pkg.isEmpty) return null;
    final contributes = asMapOrEmpty(map['contributes']);
    List<T> list<T>(String key, T? Function(Object?) parse) => [
      for (final item in asListOrEmpty(contributes[key])) ?parse(item),
    ];
    final state = asString(map['state']) ?? 'ok';
    return DshGoPlugin(
      pkg: pkg,
      version: asString(map['version']),
      title: asString(map['title']),
      icon: asString(map['icon']),
      wants: asStringList(map['wants']).toSet(),
      state: state,
      native: asBool(map['native']) ?? state == 'ok',
      composerActions: list(DshGoSurfaces.composerActions, DshGoAction.fromJson),
      messageActions: list(DshGoSurfaces.messageActions, DshGoAction.fromJson),
      strips: list(DshGoSurfaces.composerStrip, DshGoStrip.fromJson),
      panels: list(DshGoSurfaces.panels, DshGoPanel.fromJson),
      composerTools: list(DshGoSurfaces.composerTools, DshGoAction.fromJson),
      sessionActions: list(DshGoSurfaces.sessionActions, DshGoAction.fromJson),
      turnNotes: [
        for (final item in asListOrEmpty(contributes[DshGoSurfaces.turnNote]))
          if (asMap(item) case final note? when asBool(note['ready']) ?? false) ?asString(note['id']),
      ],
      issues: [for (final item in asListOrEmpty(map['issues'])) ?DshGoIssue.fromJson(item)],
      capabilities: asStringList(map['capabilities']).where(dshGoFeatures.contains).toSet(),
      media: list('media', dshGoResourceId).take(2).toList(),
      micro: list('micro', dshGoResourceId).take(2).toList(),
      overlays: list('overlays', DshGoOverlay.fromJson).take(2).toList(),
    );
  }

  final String pkg;
  final String? version;

  final String? title;
  final String? icon;

  final Set<String> wants;

  final String state;

  final List<DshGoAction> composerTools;
  final List<DshGoAction> sessionActions;
  final List<String> turnNotes;

  final bool native;
  final List<DshGoAction> composerActions;
  final List<DshGoAction> messageActions;
  final List<DshGoStrip> strips;
  final List<DshGoPanel> panels;
  final List<DshGoIssue> issues;

  final Set<String> capabilities;
  final List<String> media;
  final List<String> micro;
  final List<DshGoOverlay> overlays;
}

class DshGoContributions {
  const DshGoContributions({
    this.v = dshGoProtocol,
    this.bridge,
    this.rev,
    this.bootRev,
    this.limits = const {},
    this.plugins = const [],
  });

  static DshGoContributions? fromJson(Object? json) {
    final map = asMap(json);
    final plugins = map?['plugins'];
    if (map == null || plugins is! List) return null;
    return DshGoContributions(
      v: asInt(map['v']) ?? dshGoProtocol,
      bridge: asString(map['bridge']),
      rev: asString(map['rev']),
      bootRev: asString(map['bootRev']),
      limits: asMapOrEmpty(map['limits']),
      plugins: [for (final item in plugins) ?DshGoPlugin.fromJson(item)],
    );
  }

  final int v;

  final String? bridge;

  final String? rev;
  final String? bootRev;

  final JsonMap limits;
  final List<DshGoPlugin> plugins;
}


class DshGoView {
  const DshGoView({
    required this.pkg,
    required this.id,
    this.title,
    this.view,
    this.data,
    this.rev,
    this.live = false,
    this.issues = const [],
    this.bytes = 0,
  });

  static DshGoView fromJson(Object? json, {required String pkg, required String id, int bytes = 0}) {
    final map = asMapOrEmpty(json);
    return DshGoView(
      pkg: asString(map['pkg']) ?? pkg,
      id: asString(map['id']) ?? id,
      title: asString(map['title']),
      view: map['view'],
      data: map['data'],
      rev: asString(map['rev']),
      live: asBool(map['live']) ?? false,
      issues: [for (final item in asListOrEmpty(map['issues'])) ?DshGoIssue.fromJson(item)],
      bytes: asInt(asMap(map['stats'])?['bytes']) ?? bytes,
    );
  }

  final String pkg;
  final String id;
  final String? title;
  final Object? view;
  final Object? data;

  final String? rev;

  final bool live;
  final List<DshGoIssue> issues;

  final int bytes;
}

class DshGoInvocation {
  const DshGoInvocation({
    required this.pkg,
    required this.id,
    required this.surface,
    this.action,
    this.value,
    this.scope = DshGoScope.none,
    this.draft,
    this.clipboard,
    this.message,
    this.locale,
    this.stream,
    this.userGesture,
  });

  final String pkg;

  final String id;

  final String surface;

  final String? action;

  final Object? value;
  final DshGoScope scope;

  final String? draft;

  final String? clipboard;

  final String? message;
  final String? locale;

  final String? stream;

  final bool? userGesture;

  Map<String, Object?> toJson() {
    final context = {'draft': ?draft, 'clipboard': ?clipboard, 'message': ?message};
    return {
      'v': dshGoProtocol,
      'pkg': pkg,
      'id': id,
      'surface': surface,
      'action': ?action,
      'value': ?value,
      'scope': scope.toJson(),
      if (context.isNotEmpty) 'context': context,
      'locale': ?locale,
      'stream': ?stream,
      'userGesture': ?userGesture,
    };
  }
}

class DshGoPending {
  const DshGoPending({required this.id, this.label, this.timeout = const Duration(seconds: 30)});

  static DshGoPending? fromJson(Object? json) {
    final map = asMap(json);
    final id = asString(map?['id']);
    if (map == null || id == null || id.isEmpty) return null;
    final ms = asInt(map['timeoutMs']) ?? 30000;
    return DshGoPending(
      id: id,
      label: asString(map['label']),
      timeout: Duration(milliseconds: ms.clamp(1000, 60000)),
    );
  }

  final String id;

  final String? label;
  final Duration timeout;
}

class DshGoInvokeResult {
  const DshGoInvokeResult({
    this.effects = const [],
    this.issues = const [],
    this.pending,
    this.elapsed = Duration.zero,
  });

  static DshGoInvokeResult fromJson(Object? json, {Duration elapsed = Duration.zero}) {
    final map = asMap(json);
    return DshGoInvokeResult(
      effects: _effects(map?['effects']),
      issues: [for (final item in asListOrEmpty(map?['issues'])) ?DshGoIssue.fromJson(item)],
      pending: DshGoPending.fromJson(map?['pending']),
      elapsed: elapsed,
    );
  }

  final List<JsonMap> effects;

  final DshGoPending? pending;

  final List<DshGoIssue> issues;

  final Duration elapsed;
}


extension DshGoApi on DshClient {
  bool get canReachDshGo => carrier is DshHttpCarrier;

  Future<DshGoBridgeCapabilities?> readDshGoBridgeCapabilities({Duration timeout = const Duration(seconds: 8)}) async {
    final response = await _dshGoConnection(dshGoCapabilitiesPath).get(dshGoCapabilitiesPath, timeout: timeout);
    if (response.statusCode == 404) {
      final code = asString(_dshGoErrorBody(response)?['code']);
      if (code == null || code == 'route-not-found') return null;
    }
    if (response.statusCode != 200) throw _dshGoHttpError(dshGoCapabilitiesPath, response);
    final body = asMap(tryDecodeJson(response.text));
    final version = _dshGoVersion(dshGoCapabilitiesPath, body?['v']);
    final bridge = asString(body?['bridge']);
    final capabilities = asList(body?['capabilities']);
    if (bridge == null || capabilities == null || capabilities.any((value) => value is! String)) {
      throw const DshProtocolException('$dshGoCapabilitiesPath: not a capabilities object');
    }
    return DshGoBridgeCapabilities(
      v: version,
      bridge: bridge,
      capabilities: Set<String>.unmodifiable(capabilities.cast<String>()),
    );
  }

  Future<DshGoContributions?> readDshGoContributions({
    DshGoCaps caps = const DshGoCaps(),
    DshGoContributions? previous,
    Duration timeout = const Duration(seconds: 8),
  }) async {
    final rev = previous?.rev;
    final response = await _dshGoConnection(dshGoContributionsPath).get(
      dshGoContributionsPath,
      query: caps.query,
      headers: rev == null ? null : {'if-none-match': '"$rev"'},
      timeout: timeout,
    );
    if (response.statusCode == 304 && previous != null) return previous;
    if (response.statusCode == 404) {
      final code = asString(_dshGoErrorBody(response)?['code']);
      if (code == 'route-not-found') return null;
      if (code == null) {
        final bridge = await readDshGoBridgeCapabilities(timeout: timeout);
        if (bridge == null || !bridge.capabilities.contains('native-ui')) return null;
      }
    }
    if (response.statusCode != 200) throw _dshGoHttpError(dshGoContributionsPath, response);
    final body = tryDecodeJson(response.text);
    _dshGoVersion(dshGoContributionsPath, asMap(body)?['v']);
    final contributions = DshGoContributions.fromJson(body);
    if (contributions == null) {
      throw const DshProtocolException('$dshGoContributionsPath: not a contributions object');
    }
    return contributions;
  }

  Future<DshGoView> readDshGoView(
    String pkg,
    String id, {
    DshGoScope scope = DshGoScope.none,
    DshGoCaps caps = const DshGoCaps(),
    Duration timeout = const Duration(seconds: 8),
  }) async {
    final path = dshGoViewPath(pkg, id);
    final response = await _dshGoConnection(
      path,
    ).get(path, query: {...caps.query, ...scope.toJson()}, timeout: timeout);
    if (response.statusCode != 200) throw _dshGoHttpError(path, response);
    final json = tryDecodeJson(response.text);
    if (asMap(json) == null) throw DshProtocolException('$path: not a view object');
    return DshGoView.fromJson(json, pkg: pkg, id: id, bytes: response.body.length);
  }

  Future<DshGoInvokeResult> invokeDshGo(
    DshGoInvocation invocation, {
    Duration timeout = const Duration(seconds: 8),
  }) async {
    final watch = Stopwatch()..start();
    final response = await _dshGoConnection(
      dshGoInvokePath,
    ).postJson(dshGoInvokePath, invocation.toJson(), timeout: timeout);
    watch.stop();
    if (response.statusCode != 200) throw _dshGoHttpError(dshGoInvokePath, response);
    final json = tryDecodeJson(response.text);
    if (json != null && asMap(json) == null) throw const DshProtocolException('$dshGoInvokePath: not an object');
    return DshGoInvokeResult.fromJson(json, elapsed: watch.elapsed);
  }

  Future<void> uploadDshGoPickedFile(
    String request,
    Uint8List bytes, {
    required String stream,
    required String name,
    String mediaType = 'application/octet-stream',
  }) async {
    final path = _pickedFilePath(request, 'upload');
    if (bytes.length > 8 * 1024 * 1024) throw ArgumentError('picked file exceeds 8 MiB');
    final response = await _dshGoConnection(path).postBytes(
      path,
      bytes,
      query: {'stream': stream, 'name': name, 'mediaType': mediaType},
      followRedirects: false,
      maxResponseBytes: 4096,
      timeout: const Duration(seconds: 30),
    );
    if (response.statusCode != 200) throw _dshGoHttpError(path, response);
    final body = asMap(tryDecodeJson(response.text));
    if (body?['v'] != 1 || asMap(body?['file']) == null) throw DshProtocolException('$path: invalid file receipt');
  }

  Future<DshGoInvokeResult> completeDshGoFileSelection(
    String request, {
    required String stream,
    required String status,
  }) async {
    if (!{'selected', 'cancelled', 'error'}.contains(status)) throw ArgumentError.value(status, 'status');
    final path = _pickedFilePath(request, 'complete');
    final watch = Stopwatch()..start();
    final response = await _dshGoConnection(path).postBytes(
      path,
      utf8.encode(jsonEncode({'status': status})),
      query: {'stream': stream},
      contentType: 'application/json',
      followRedirects: false,
      maxResponseBytes: 96 * 1024,
      timeout: const Duration(seconds: 8),
    );
    watch.stop();
    if (response.statusCode != 200) throw _dshGoHttpError(path, response);
    final json = tryDecodeJson(response.text);
    if (asMap(json) == null) throw DshProtocolException('$path: invalid callback response');
    return DshGoInvokeResult.fromJson(json, elapsed: watch.elapsed);
  }

  DshGoStream openDshGoStream({String? locale, List<String> features = const []}) {
    final connection = _dshGoConnection(dshGoStreamPath);
    return DshGoStream(
      () async => DshGoSocket.io(await connection.connectWebSocket(dshGoStreamPath)),
      locale: locale,
      features: features,
    );
  }

  Future<DshGoMedia> readDshGoMedia(
    String pkg,
    String id, {
    required String lease,
    String? key,
    int maxBytes = dshGoMediaMaxBytes,
    Duration timeout = const Duration(seconds: 35),
  }) async {
    if (!dshGoValidId(id) || lease.isEmpty || lease.length > 256) {
      throw ArgumentError('invalid media reference');
    }
    String segments(String s) => s.split('/').map((p) => Uri.encodeComponent(p).replaceAll('%40', '@')).join('/');
    final path = '/pua/v1/media/${segments(pkg)}/${Uri.encodeComponent(id)}';
    final response = await _dshGoConnection(
      path,
    ).getBounded(path, query: {'lease': lease, 'key': ?key}, maxBytes: maxBytes, timeout: timeout);
    if (response.statusCode != 200) throw _dshGoHttpError(path, response);
    final type = response.contentType;
    if (response.body.isEmpty || !dshGoAudioTypes.contains(type)) {
      throw DshProtocolException('$path: not a supported audio clip');
    }
    return DshGoMedia(response.body, type);
  }

  DshConnection _dshGoConnection(String path) {
    final carrier = this.carrier;
    if (carrier is! DshHttpCarrier) {
      throw DshRemoteException('pua/unsupported', 'This connection cannot reach the pua bridge', {'path': path});
    }
    return carrier.connection;
  }
}

String dshGoViewPath(String pkg, String id) {
  String segment(String s) => Uri.encodeComponent(s).replaceAll('%40', '@');
  return '$dshGoViewsPath/${pkg.split('/').map(segment).join('/')}/${segment(id)}';
}

int _dshGoVersion(String path, Object? value) {
  final version = asInt(value);
  if (version == null) throw DshProtocolException('$path: missing or invalid protocol version');
  if (version != dshGoProtocol) {
    throw DshRemoteException('pua/unsupported-version', '$path: unsupported protocol version $version', {
      'path': path,
      'v': version,
    });
  }
  return version;
}

Map<String, Object?>? _dshGoErrorBody(DshHttpResponse response) {
  final body = asMap(tryDecodeJson(response.text));
  return asMap(body?['error']) ?? body;
}

DshRemoteException _dshGoHttpError(String path, DshHttpResponse response) {
  final error = _dshGoErrorBody(response);
  final code = asString(error?['code']);
  return DshRemoteException(
    code == null ? 'pua/http-${response.statusCode}' : 'pua/$code',
    asString(error?['message']) ?? '$path: HTTP ${response.statusCode}',
    {'path': path, 'status': response.statusCode},
  );
}


sealed class DshGoEvent {
  const DshGoEvent();
}

final class DshGoData extends DshGoEvent {
  const DshGoData(this.data, this.rev, {this.bytes = 0});

  final Object? data;
  final String? rev;

  final int bytes;
}

final class DshGoStale extends DshGoEvent {
  const DshGoStale();
}

final class DshGoEnded extends DshGoEvent {
  const DshGoEnded(this.reason, {this.code});

  final String reason;
  final String? code;
}

sealed class DshGoOutcome {
  const DshGoOutcome();
}

final class DshGoDone extends DshGoOutcome {
  const DshGoDone(this.effects, {this.issues = const []});

  final List<JsonMap> effects;
  final List<DshGoIssue> issues;
}

final class DshGoVoid extends DshGoOutcome {
  const DshGoVoid(this.reason);

  final String reason;
}

abstract interface class DshGoSocket {
  factory DshGoSocket.io(WebSocket socket) = _IoSocket;

  Stream<Object?> get messages;
  void send(String text);

  Future<void> close([int? code]);
}

class _IoSocket implements DshGoSocket {
  _IoSocket(this._socket);

  final WebSocket _socket;

  @override
  Stream<Object?> get messages => _socket;

  @override
  void send(String text) => _socket.add(text);

  @override
  Future<void> close([int? code]) => _socket.close(code).catchError((Object _) => null);
}


const dshGoFeatures = {'audio', 'voice', 'micro', 'overlay', 'files'};

const dshGoAudioTypes = {'audio/mpeg', 'audio/wav', 'audio/ogg', 'audio/mp4', 'audio/aac'};

const dshGoMediaMaxBytes = 16 * 1024 * 1024;

const dshGoCapabilityEvents = {
  'audio.ended',
  'audio.stopped',
  'audio.error',
  'voice.speechStart',
  'voice.speechEnd',
  'voice.stopped',
  'voice.error',
  'overlay.closed',
};

final _dshGoId = RegExp(r'^[A-Za-z0-9][A-Za-z0-9_.-]{0,39}$');

bool dshGoValidId(String value) => _dshGoId.hasMatch(value);

String? dshGoResourceId(Object? value) {
  final id = asString(asMap(value)?['id']);
  return id != null && dshGoValidId(id) ? id : null;
}

class DshGoOverlay {
  const DshGoOverlay(this.id, {this.channel, this.text});

  static DshGoOverlay? fromJson(Object? value) {
    final map = asMap(value);
    final id = dshGoResourceId(value);
    final channel = asString(map?['channel']);
    final text = asString(map?['text']);
    if (id == null || (channel != null && !dshGoValidId(channel))) return null;
    if (text != null && (text.runes.length > 240 || utf8.encode(text).length > 1024)) return null;
    if (channel == null && text == null) return null;
    return DshGoOverlay(id, channel: channel, text: text);
  }

  final String id;
  final String? channel;
  final String? text;

  @override
  bool operator ==(Object other) =>
      other is DshGoOverlay && other.id == id && other.channel == channel && other.text == text;

  @override
  int get hashCode => Object.hash(id, channel, text);
}

class DshGoMedia {
  const DshGoMedia(this.bytes, this.contentType);

  final Uint8List bytes;
  final String contentType;
}

JsonMap? dshGoMicroData(Object? value) {
  final map = asMap(value);
  if (map == null || map.isEmpty || map.keys.any((k) => k != 'text' && k != 'progress')) return null;
  final text = map['text'];
  if (map.containsKey('text') && (text is! String || text.runes.length > 240)) return null;
  final progress = map['progress'];
  if (progress != null && (progress is! num || !progress.isFinite || progress < 0 || progress > 1)) return null;
  if (utf8.encode(jsonEncode(map)).length > 1024) return null;
  return Map.unmodifiable(map);
}

final _microRev = RegExp(r'^([0-9a-f]{16})\.([1-9][0-9]{0,15})$');

class _MicroSubscription {
  _MicroSubscription(this.sid, this.pkg, this.id, this.scope, this.controller);

  final String sid;
  final String pkg;
  final String id;
  final DshGoScope scope;
  final StreamController<DshGoEvent> controller;

  int sentEpoch = -1;
  String? _epoch;
  int _seq = 0;
  String? _delivered;
  DateTime? _last;
  DshGoData? _pending;
  Timer? _timer;

  void reset() {
    _timer?.cancel();
    _timer = null;
    _pending = null;
    _epoch = null;
    _seq = 0;
    _delivered = null;
    _last = null;
    sentEpoch = -1;
  }

  void accept(DshGoData event) {
    final match = _microRev.firstMatch(event.rev ?? '');
    final seq = match == null ? null : int.tryParse(match.group(2)!);
    if (match == null || seq == null || seq > 9007199254740991) return;
    if ((_epoch != null && _epoch != match.group(1)) || seq <= _seq) return;
    _epoch = match.group(1);
    _seq = seq;
    _pending = event;
    final last = _last;
    final wait = last == null ? Duration.zero : const Duration(milliseconds: 100) - DateTime.now().difference(last);
    if (wait <= Duration.zero) {
      _flush();
    } else {
      _timer ??= Timer(wait, _flush);
    }
  }

  void _flush() {
    _timer = null;
    final event = _pending;
    _pending = null;
    if (event == null || controller.isClosed) return;
    final encoded = jsonEncode(event.data);
    if (encoded == _delivered) return;
    _delivered = encoded;
    _last = DateTime.now();
    controller.add(event);
  }
}

enum DshGoLink { idle, connecting, open, backoff, background, closed }

class DshGoChanged {
  const DshGoChanged();
}

class _Subscription {
  _Subscription(this.sid, this.pkg, this.id, this.scope, this.controller, {this.data, this.rev});

  final String sid;
  final String pkg;
  final String id;
  final DshGoScope scope;
  final StreamController<DshGoEvent> controller;

  Object? data;
  String? rev;

  Map<String, Object?> get message => {
    't': 'sub',
    'sub': sid,
    'pkg': pkg,
    'id': id,
    if (scope.toJson().isNotEmpty) 'scope': scope.toJson(),
    'rev': ?rev,
  };
}

class DshGoStream {
  DshGoStream(
    this._connect, {
    this.locale,
    this.features = const [],
    this.backgroundGrace = const Duration(seconds: 60),
    this.silence = const Duration(seconds: 60),
    Duration Function(int attempt)? backoff,
  }) : _backoff = backoff ?? _defaultBackoff;

  final Future<DshGoSocket> Function() _connect;

  final String? locale;

  final List<String> features;

  Set<String> negotiatedFeatures = const {};
  final Duration backgroundGrace;
  final Duration silence;
  final Duration Function(int attempt) _backoff;

  static Duration _defaultBackoff(int attempt) => Duration(seconds: attempt >= 5 ? 30 : 1 << attempt);

  final _subs = <String, _Subscription>{};
  final _microSubs = <String, _MicroSubscription>{};
  final _changes = StreamController<DshGoChanged>.broadcast();
  final _links = StreamController<DshGoLink>.broadcast();
  DshGoSocket? _socket;
  StreamSubscription<Object?>? _socketSub;
  Timer? _graceTimer;
  Timer? _retryTimer;
  Timer? _silenceTimer;
  Timer? _probeTimer;
  int _attempt = 0;
  int _nextSid = 0;
  int _epoch = 0;
  bool _inBackground = false;
  bool _closed = false;
  bool _welcomed = false;
  DshGoLink _link = DshGoLink.idle;

  String? bridge;

  String? conn;

  int _holds = 0;
  final _welcome = <Completer<String?>>[];
  final _pendings = <String, Completer<DshGoOutcome>>{};

  final _early = <String, (DshGoOutcome, DateTime)>{};

  DshGoLink get link => _link;
  Stream<DshGoLink> get links => _links.stream;

  Stream<DshGoChanged> get changes => _changes.stream;

  int get subscriptionCount => _subs.length;

  Stream<DshGoEvent> subscribe({
    required String pkg,
    required String id,
    DshGoScope scope = DshGoScope.none,
    String? rev,
    Object? data,
  }) {
    if (_closed) return const Stream.empty();
    final sid = 's${++_nextSid}';
    late final StreamController<DshGoEvent> controller;
    controller = StreamController<DshGoEvent>(
      onListen: () {
        final sub = _Subscription(sid, pkg, id, scope, controller, data: data, rev: rev);
        _subs[sid] = sub;
        if (_link == DshGoLink.open) {
          _send(sub.message);
        } else {
          _ensureConnected();
        }
      },
      onCancel: () {
        if (_subs.remove(sid) == null) return;
        if (_link == DshGoLink.open) _send({'t': 'unsub', 'sub': sid});
        if (_subs.isEmpty && _holds == 0) _disconnect(DshGoLink.idle);
      },
    );
    return controller.stream;
  }

  Stream<DshGoEvent> subscribeMicro({required String pkg, required String id, DshGoScope scope = DshGoScope.none}) {
    if (_closed || !features.contains('micro') || !dshGoValidId(id)) {
      return Stream.value(const DshGoEnded('unsupported'));
    }
    final sid = 'm${++_nextSid}';
    late final StreamController<DshGoEvent> controller;
    controller = StreamController<DshGoEvent>(
      onListen: () {
        if (_microSubs.length >= 8 || _microSubs.values.where((s) => s.pkg == pkg).length >= 2) {
          controller.add(const DshGoEnded('limit'));
          unawaited(controller.close());
          return;
        }
        final sub = _MicroSubscription(sid, pkg, id, scope, controller);
        _microSubs[sid] = sub;
        unawaited(
          hold().then((_) {
            if (_microSubs[sid] == sub) _sendMicro(sub);
          }),
        );
      },
      onCancel: () {
        final sub = _microSubs.remove(sid);
        if (sub == null) return;
        sub.reset();
        if (_link == DshGoLink.open) _send({'t': 'micro.unsub', 'sub': sid});
        release();
      },
    );
    return controller.stream;
  }

  void _sendMicro(_MicroSubscription sub) {
    if (conn == null || sub.sentEpoch == _epoch) return;
    if (!negotiatedFeatures.contains('micro')) {
      _endMicro(sub, const DshGoEnded('unsupported'));
      return;
    }
    sub.sentEpoch = _epoch;
    _send({
      't': 'micro.sub',
      'sub': sub.sid,
      'pkg': sub.pkg,
      'id': sub.id,
      if (sub.scope.toJson().isNotEmpty) 'scope': sub.scope.toJson(),
    });
  }

  void _endMicro(_MicroSubscription sub, DshGoEnded event) {
    if (_microSubs.remove(sub.sid) == null) return;
    sub.reset();
    if (!sub.controller.isClosed) sub.controller.add(event);
    unawaited(sub.controller.close());
    release();
  }

  void _onMicro(JsonMap map, int bytes) {
    if (bytes > 4096 || !negotiatedFeatures.contains('micro')) return;
    final sub = _microSubs[asString(map['sub'])];
    if (sub == null || sub.sentEpoch != _epoch) return;
    if (map['t'] == 'micro.end') {
      _endMicro(sub, DshGoEnded(asString(map['reason']) ?? 'error'));
      return;
    }
    final data = dshGoMicroData(map['data']);
    final rev = asString(map['rev']);
    if (data == null || rev == null) return;
    sub.accept(DshGoData(data, rev, bytes: bytes));
  }

  bool capabilityEvent(String lease, int seq, String event, {String? reason}) {
    if (_link != DshGoLink.open ||
        conn == null ||
        lease.isEmpty ||
        lease.length > 256 ||
        seq < 1 ||
        !dshGoCapabilityEvents.contains(event) ||
        !negotiatedFeatures.contains(event.split('.').first)) {
      return false;
    }
    final short = reason == null ? null : String.fromCharCodes(reason.runes.take(120));
    _send({'t': 'cap.event', 'lease': lease, 'seq': seq, 'event': event, 'reason': ?short});
    return true;
  }

  Future<String?> hold({Duration timeout = const Duration(seconds: 2)}) {
    if (_closed) return Future.value();
    _holds++;
    if (_link == DshGoLink.open && conn != null) return Future.value(conn);
    final waiter = Completer<String?>();
    _welcome.add(waiter);
    _ensureConnected();
    return waiter.future.timeout(
      timeout,
      onTimeout: () {
        _welcome.remove(waiter);
        return null;
      },
    );
  }

  void release() {
    if (_holds == 0) return;
    _holds--;
    if (_holds == 0 && _subs.isEmpty && !_closed) _disconnect(DshGoLink.idle);
  }

  Future<DshGoOutcome> outcome(String id, {required Duration timeout}) {
    final early = _early.remove(id);
    if (early != null) return Future.value(early.$1);
    final completer = _pendings[id] ??= Completer<DshGoOutcome>();
    return completer.future.timeout(
      timeout,
      onTimeout: () {
        _pendings.remove(id);
        return const DshGoVoid('timeout');
      },
    );
  }

  void cancel(String id) {
    if (_link == DshGoLink.open) _send({'t': 'cancel', 'pending': id});
  }

  void _settle(String id, DshGoOutcome outcome) {
    final waiter = _pendings.remove(id);
    if (waiter != null) {
      if (!waiter.isCompleted) waiter.complete(outcome);
      return;
    }
    final now = DateTime.now();
    _early.removeWhere((_, v) => now.difference(v.$2) > const Duration(seconds: 5));
    _early[id] = (outcome, now);
  }

  void _voidAll() {
    conn = null;
    _welcomed = false;
    negotiatedFeatures = const {};
    for (final sub in _microSubs.values) {
      sub.reset();
    }
    final waiting = [..._pendings.values];
    _pendings.clear();
    _early.clear();
    for (final w in waiting) {
      if (!w.isCompleted) w.complete(const DshGoVoid('disconnected'));
    }
  }

  void background() {
    if (_closed || _inBackground) return;
    _inBackground = true;
    _backgroundAt = DateTime.now();
    _scheduleBackgroundClose();
  }

  DateTime? _backgroundAt;
  DateTime? _systemSelectionUntil;

  void Function() holdSystemSelection({Duration timeout = const Duration(minutes: 5)}) {
    final bounded = timeout > const Duration(minutes: 5) ? const Duration(minutes: 5) : timeout;
    final deadline = DateTime.now().add(bounded);
    if (_systemSelectionUntil != null || _closed) return () {};
    _systemSelectionUntil = deadline;
    if (_inBackground) _scheduleBackgroundClose();
    return () {
      if (_systemSelectionUntil != deadline) return;
      _systemSelectionUntil = null;
      if (_inBackground) _scheduleBackgroundClose();
    };
  }

  void _scheduleBackgroundClose() {
    _graceTimer?.cancel();
    if (_closed || !_inBackground || _backgroundAt == null) return;
    var deadline = _backgroundAt!.add(backgroundGrace);
    if (_systemSelectionUntil case final until? when until.isAfter(deadline)) deadline = until;
    final remaining = deadline.difference(DateTime.now());
    _graceTimer = Timer(remaining.isNegative ? Duration.zero : remaining, () {
      _graceTimer = null;
      if (_inBackground) _disconnect(DshGoLink.background);
    });
  }

  void foreground() {
    if (_closed) return;
    _inBackground = false;
    _backgroundAt = null;
    _graceTimer?.cancel();
    _graceTimer = null;
    if (_subs.isEmpty && _holds == 0) {
      if (_link == DshGoLink.background) _setLink(DshGoLink.idle);
    } else if (_link != DshGoLink.open && _link != DshGoLink.connecting) {
      _retryTimer?.cancel();
      _attempt = 0;
      _setLink(DshGoLink.idle);
      _ensureConnected();
    }
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _graceTimer?.cancel();
    _retryTimer?.cancel();
    for (final sub in _microSubs.values.toList()) {
      sub.reset();
      unawaited(sub.controller.close());
    }
    _microSubs.clear();
    final subs = [..._subs.values];
    _subs.clear();
    _disconnect(DshGoLink.closed);
    for (final w in _welcome) {
      if (!w.isCompleted) w.complete(null);
    }
    _welcome.clear();
    for (final sub in subs) {
      await sub.controller.close();
    }
    await _changes.close();
    await _links.close();
  }

  void _setLink(DshGoLink link) {
    if (_link == link) return;
    _link = link;
    if (!_links.isClosed) _links.add(link);
  }

  void _ensureConnected() {
    if (_closed || _inBackground && _graceTimer == null) return;
    if (_link == DshGoLink.open || _link == DshGoLink.connecting) return;
    _retryTimer?.cancel();
    _retryTimer = null;
    _setLink(DshGoLink.connecting);
    final epoch = ++_epoch;
    _connect().then(
      (socket) {
        if (epoch != _epoch || _closed || _subs.isEmpty && _holds == 0) {
          unawaited(socket.close(1000));
          if (epoch == _epoch && !_closed) _setLink(DshGoLink.idle);
          return;
        }
        _socket = socket;
        _attempt = 0;
        _setLink(DshGoLink.open);
        _socketSub = socket.messages.listen(
          (raw) => _onMessage(raw, epoch),
          onDone: () => _onDropped(epoch),
          onError: (Object _) => _onDropped(epoch),
          cancelOnError: true,
        );
        _send({
          't': 'hello',
          'v': [dshGoProtocol],
          'locale': ?locale,
          if (features.isNotEmpty) 'features': features,
        });
        for (final sub in _subs.values) {
          _send(sub.message);
        }
        _armSilence(epoch);
      },
      onError: (Object _) {
        if (epoch == _epoch) _scheduleRetry();
      },
    );
  }

  void _armSilence(int epoch) {
    _silenceTimer?.cancel();
    _probeTimer?.cancel();
    _probeTimer = Timer(silence ~/ 2, () {
      if (epoch != _epoch || _link != DshGoLink.open || !_welcomed || _subs.isEmpty && _holds == 0) return;
      _send({'t': 'ping'});
    });
    _silenceTimer = Timer(silence, () {
      if (epoch != _epoch || _link != DshGoLink.open) return;
      _disconnect(DshGoLink.idle);
      _scheduleRetry();
    });
  }

  void _onDropped(int epoch) {
    if (epoch != _epoch) return;
    _voidAll();
    _silenceTimer?.cancel();
    _probeTimer?.cancel();
    _socketSub = null;
    _socket = null;
    _scheduleRetry();
  }

  void _scheduleRetry() {
    if (_closed) return;
    if (_subs.isEmpty && _holds == 0) {
      _setLink(DshGoLink.idle);
      return;
    }
    if (_inBackground && _graceTimer == null) {
      _setLink(DshGoLink.background);
      return;
    }
    _setLink(DshGoLink.backoff);
    final delay = _backoff(_attempt++);
    _retryTimer?.cancel();
    _retryTimer = Timer(delay, () {
      _retryTimer = null;
      if (_link == DshGoLink.backoff) {
        _setLink(DshGoLink.idle);
        _ensureConnected();
      }
    });
  }

  void _disconnect(DshGoLink to) {
    _epoch++;
    _voidAll();
    _retryTimer?.cancel();
    _retryTimer = null;
    _silenceTimer?.cancel();
    _silenceTimer = null;
    _probeTimer?.cancel();
    _probeTimer = null;
    unawaited(_socketSub?.cancel());
    _socketSub = null;
    final socket = _socket;
    _socket = null;
    if (socket != null) unawaited(socket.close(1000));
    _setLink(to);
  }

  void _send(Map<String, Object?> message) {
    try {
      _socket?.send(jsonEncode(message));
    } catch (_) {
    }
  }

  void _emit(_Subscription sub, DshGoEvent event) {
    if (!sub.controller.isClosed) sub.controller.add(event);
  }

  void _onMessage(Object? raw, int epoch) {
    if (raw is! String || epoch != _epoch) return;
    _armSilence(epoch);
    final map = asMap(tryDecodeJson(raw));
    if (map == null) return;
    final type = asString(map['t']);
    switch (type) {
      case 'welcome':
        _welcomed = map['v'] == dshGoProtocol;
        bridge = asString(map['bridge']);
        conn = asString(map['conn']);
        negotiatedFeatures = asStringList(map['features']).where(features.contains).toSet();
        for (final sub in _microSubs.values.toList()) {
          _sendMicro(sub);
        }
        final waiting = [..._welcome];
        _welcome.clear();
        for (final w in waiting) {
          if (!w.isCompleted) w.complete(conn);
        }
        return;
      case 'done':
        if (asString(map['pending']) case final id?) {
          _settle(
            id,
            DshGoDone(
              _effects(map['effects']),
              issues: [for (final item in asListOrEmpty(map['issues'])) ?DshGoIssue.fromJson(item)],
            ),
          );
        }
        return;
      case 'void':
        if (asString(map['pending']) case final id?) _settle(id, DshGoVoid(asString(map['reason']) ?? 'error'));
        return;
      case 'changed':
        if (!_changes.isClosed) _changes.add(const DshGoChanged());
        return;
      case 'ping':
        _send({'t': 'pong', 'at': ?map['at']});
        return;
      case 'micro.data' || 'micro.end':
        _onMicro(map, utf8.encode(raw).length);
        return;
      case 'data' || 'patch' || 'sync' || 'stale' || 'end':
        break;
      default:
        return;
    }
    final sub = _subs[asString(map['sub'])];
    if (sub == null) return;
    switch (type) {
      case 'data':
        sub
          ..data = map['data']
          ..rev = asString(map['rev']);
        _emit(sub, DshGoData(sub.data, sub.rev, bytes: utf8.encode(raw).length));
      case 'patch':
        final base = asString(map['base']);
        if (base == null || base != sub.rev) {
          _send(sub.message);
          return;
        }
        sub
          ..data = mergePatch(sub.data, map['merge'])
          ..rev = asString(map['rev']);
        _emit(sub, DshGoData(sub.data, sub.rev, bytes: utf8.encode(raw).length));
      case 'stale':
        _emit(sub, const DshGoStale());
      case 'end':
        _subs.remove(sub.sid);
        _emit(sub, DshGoEnded(asString(map['reason']) ?? 'error', code: asString(map['code'])));
        unawaited(sub.controller.close());
        if (_subs.isEmpty && _holds == 0) _disconnect(DshGoLink.idle);
      default:
        break;
    }
  }
}

Object? mergePatch(Object? target, Object? patch) {
  final p = asMap(patch);
  if (p == null) return patch;
  final out = <String, Object?>{...?asMap(target)};
  for (final MapEntry(:key, :value) in p.entries) {
    if (value == null) {
      out.remove(key);
    } else {
      out[key] = mergePatch(out[key], value);
    }
  }
  return out;
}
