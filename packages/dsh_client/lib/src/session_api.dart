library;

import 'dart:async';
import 'dart:convert';
import 'dart:io' show WebSocket;
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'agents_api.dart';
import 'background_session_read.dart';
import 'carrier.dart';
import 'companion_auxiliary_api.dart';
import 'session_activation.dart';
import 'connection.dart';
import 'endpoint_compat.dart';
import 'errors.dart';
import 'json.dart';
import 'models.dart';
import 'mux.dart';
import 'rpc.dart';
import 'rpc_envelope.dart';
import 'workspace_upload.dart';

enum SessionArchiveFilter {
  active,
  archived;

  static const capability = 'remote.session.list.archive-filter.v1';
}

abstract interface class SessionListCarrier implements DshCarrier {
  Future<RpcResult> callSessionList(SessionArchiveFilter archivedFilter);
}

enum PromptMode {
  queue('queue'),
  steer('steer');

  const PromptMode(this.wire);
  final String wire;
}

class PromptImage {
  const PromptImage({required this.mediaType, required this.base64Data, this.name});

  factory PromptImage.fromBytes(List<int> bytes, {required String mediaType, String? name}) =>
      PromptImage(mediaType: mediaType, base64Data: base64Encode(bytes), name: name);

  final String mediaType;
  final String base64Data;
  final String? name;

  Map<String, Object?> toJson() => {
    'type': 'image',
    'mediaType': mediaType,
    'data': base64Data,
    if (name != null) 'name': name,
  };
}

class TurnWindow {
  const TurnWindow(this.minMessages, this.minTurns);
  final int minMessages;
  final int minTurns;

  Map<String, Object?> toJson() => {'minMessages': minMessages, 'minTurns': minTurns};
}

class WatchOptions {
  const WatchOptions({
    this.assistantStream = true,
    this.activate = false,
    this.activationAllowed,
    this.onActivationChecked,
    this.turnWindow = const TurnWindow(50, 2),
    this.maxMessages = 500,
    this.includeHostEvents = true,
    this.includeConnectionEvents = true,
    this.includeSyncEvents = false,
    this.hostRequestGrace = const Duration(seconds: 3),
  });

  final bool activate;

  final bool Function()? activationAllowed;

  final void Function(bool supported)? onActivationChecked;

  final bool assistantStream;

  final TurnWindow? turnWindow;

  final int? maxMessages;

  final bool includeHostEvents;
  final bool includeConnectionEvents;

  final bool includeSyncEvents;

  final Duration hostRequestGrace;
}

class FileReceipt {
  const FileReceipt(this.receiptId, this.attachment);
  final String receiptId;
  final FileAttachment attachment;
}

class DirectoryListing {
  const DirectoryListing(this.path, this.home, this.entries, this.truncated);
  final String path;
  final String home;
  final List<({String name, String path, bool hidden})> entries;
  final bool truncated;
}

class CommandResult {
  const CommandResult(this.commandId, this.success, this.text);
  final String? commandId;
  final bool success;
  final String? text;
}

sealed class SessionControlUpdate {
  const SessionControlUpdate();
}

final class SessionControlBaseline extends SessionControlUpdate {
  const SessionControlBaseline(this.projections);
  final Map<String, SessionProjections> projections;
}

final class SessionControlProjection extends SessionControlUpdate {
  const SessionControlProjection(this.sessionId, this.key, this.value, this.seq);
  final String sessionId;
  final String key;
  final Object? value;
  final int seq;
}

/// final client = await DshClient.connect(launchUrl: 'http://127.0.0.1:3080/?token=...');
class DshClient {
  DshClient(
    DshConnection connection, {
    MuxOptions muxOptions = const MuxOptions(),
    bool backgroundSessionLists = false,
    bool backgroundLists = false,
  }) : this.withCarrier(
         DshHttpCarrier(connection),
         muxOptions: muxOptions,
         backgroundSessionLists: backgroundSessionLists,
         backgroundLists: backgroundLists,
       );

  Future<DshConnection?> Function()? agentHost;
  Future<WebSocket> Function()? agentRelay;
  bool thinHistory = false;

  DshClient.withCarrier(
    this.carrier, {
    MuxOptions muxOptions = const MuxOptions(),
    this.backgroundSessionLists = false,
    this.backgroundLists = false,
  }) : rpc = DshRpc(carrier),
       mux = DshMux(carrier, options: muxOptions);

  /// [launchUrl] accepts the `dsh web: http://...?token=...` line.
  static Future<DshClient> connect({
    Uri? baseUri,
    String? token,
    String? launchUrl,
    DshCookie? cookie,
    String? hostHeader,
    MuxOptions muxOptions = const MuxOptions(),
    DshTracer? tracer,
    bool backgroundSessionLists = false,
    bool backgroundLists = false,
    bool startMux = true,
    Duration readyTimeout = const Duration(seconds: 20),
  }) async {
    var base = baseUri;
    var launchToken = token;
    if (launchUrl != null) {
      final parsed = DshLaunchUrl.tryParse(launchUrl);
      if (parsed == null) throw ArgumentError.value(launchUrl, 'launchUrl', 'no URL with a token');
      base ??= parsed.baseUri;
      launchToken ??= parsed.token;
    }
    if (base == null) throw ArgumentError('baseUri or launchUrl is required');
    final connection = DshConnection(base, hostHeader: hostHeader, cookie: cookie, tracer: tracer);
    final client = DshClient(
      connection,
      muxOptions: muxOptions,
      backgroundSessionLists: backgroundSessionLists,
      backgroundLists: backgroundLists,
    );
    try {
      if (launchToken != null) {
        await connection.login(launchToken);
      } else if (cookie == null) {
        throw ArgumentError('token, launchUrl or cookie is required');
      }
      if (startMux) await client.mux.ready(timeout: readyTimeout);
      return client;
    } on Object {
      await client.close();
      rethrow;
    }
  }

  static Future<DshClient> connectCarrier(
    DshCarrier carrier, {
    MuxOptions muxOptions = const MuxOptions(),
    bool startMux = true,
    Duration readyTimeout = const Duration(seconds: 30),
  }) async {
    final client = DshClient.withCarrier(carrier, muxOptions: muxOptions);
    try {
      if (startMux) await client.mux.ready(timeout: readyTimeout);
      return client;
    } on Object {
      await client.close();
      rethrow;
    }
  }

  final bool backgroundSessionLists;

  final bool backgroundLists;

  Future<Object?>? tryBackgroundListRead(BackgroundListKind kind, {List<String> credentialRefs = const []}) {
    if (!backgroundLists && !(backgroundSessionLists && kind == BackgroundListKind.sessions)) return null;
    final transport = carrier;
    if (transport.runtimeType != DshHttpCarrier || transport is! DshHttpCarrier) return null;
    if (!transport.connection.canReadSessionsInBackground) return null;
    return transport.connection.readListInBackground(kind, credentialRefs: credentialRefs);
  }

  final DshCarrier carrier;
  final DshRpc rpc;
  final DshMux mux;

  DshConnection get connection => switch (carrier) {
    DshHttpCarrier(:final connection) => connection,
    _ => throw StateError(
      'DshClient.connection is only available on the HTTP carrier '
      '(this client uses ${carrier.kind})',
    ),
  };

  bool supportsEndpoint(String endpoint) => carrier.allowsEndpoint(endpoint);

  bool get supportsFileUpload => supportsEndpoint('fileUploads/upload') || supportsWorkspaceUpload;

  bool get supportsWorkspaceUpload =>
      carrier is WorkspaceUploadCarrier && (carrier as WorkspaceUploadCarrier).supportsWorkspaceUpload;

  Future<WorkspaceUploadedFile> uploadWorkspaceFile(String sessionId, List<int> bytes, {required String name}) {
    final transport = carrier is WorkspaceUploadCarrier ? carrier as WorkspaceUploadCarrier : null;
    if (transport == null || !transport.supportsWorkspaceUpload) {
      throw const DshRemoteException('WORKSPACE_UPLOAD_UNSUPPORTED', 'This Host does not support workspace uploads.');
    }
    return transport.uploadWorkspaceFile(sessionId, bytes, name: name);
  }

  Stream<HostEvent> get hostEvents => mux.hostEvents;


  Future<List<SessionSummary>> listSessions() async {
    final read = tryBackgroundListRead(BackgroundListKind.sessions);
    if (read != null) return (await read) as List<SessionSummary>;
    return _sessionRows(await rpc.call('session/list', {'_request': <String, Object?>{}}));
  }

  Future<List<SessionSummary>> listSessionsFor(SessionArchiveFilter archivedFilter) async {
    final transport = carrier;
    if (transport is! SessionListCarrier) return listSessions();
    return switch (await transport.callSessionList(archivedFilter)) {
      RpcOk(:final value) => _sessionRows(value),
      RpcError(:final error) => throw error,
    };
  }

  static List<SessionSummary> _sessionRows(Object? result) {
    final value = asMapOrEmpty(result);
    return asListOrEmpty(value['items']).map(SessionSummary.fromJson).toList(growable: false);
  }

  Future<SessionCreated> createSession({
    String? cwd,
    String? workspaceId,
    String? agentPreset,
    String? sessionId,
  }) async {
    final value = asMapOrEmpty(
      await rpc.call('session/create', {
        'request': {'workspaceId': ?workspaceId, 'cwd': ?cwd, 'sessionId': ?sessionId, 'agentPreset': ?agentPreset},
      }),
    );
    return SessionCreated(asString(value['sessionId']) ?? '', asString(value['agentPreset']));
  }

  Future<List<String>> archiveSession(String sessionId, {bool? stopActivity}) async {
    final value = asMapOrEmpty(
      await rpc.call('workspace/archiveSession', {
        'request': {'sessionId': sessionId, 'stopActivity': ?stopActivity},
      }),
    );
    return asStringList(value['archivedSessionIds']);
  }

  Future<List<String>> unarchiveSession(String sessionId) async {
    final value = asMapOrEmpty(
      await rpc.call('workspace/unarchiveSession', {
        'request': {'sessionId': sessionId},
      }),
    );
    return asStringList(value['archivedSessionIds']);
  }

  Future<String> renameSession(String sessionId, String title) async {
    final value = asMapOrEmpty(
      await rpc.call('session/rename', {
        'request': {'sessionId': sessionId, 'title': title},
      }),
    );
    return asString(value['title']) ?? title;
  }

  Future<String> forkSession(String sessionId, {int? atSeq}) async {
    final value = asMapOrEmpty(
      await rpc.call('session/fork', {
        'request': {'sessionId': sessionId, 'atSeq': ?atSeq},
      }),
    );
    return asString(value['sessionId']) ?? '';
  }

  Future<SessionProjections?> projections(String sessionId) async {
    final value = await rpc.call('session/projections', {
      'request': {'sessionId': sessionId},
    });
    return value == null ? null : SessionProjections.fromJson(value);
  }

  Future<List<({String sessionId, String snippet})>> searchSessions(String query) async =>
      (await searchSessionsPage(query)).items;

  Future<({List<({String sessionId, String snippet})> items, bool hasMore})> searchSessionsPage(String query) async {
    final value = asMapOrEmpty(
      await rpc.call('session/search', {
        'request': {'query': query},
      }),
    );
    final items = asListOrEmpty(value['items'])
        .map((i) {
          final item = asMapOrEmpty(i);
          return (sessionId: asString(item['sessionId']) ?? '', snippet: asString(item['snippet']) ?? '');
        })
        .toList(growable: false);
    return (items: items, hasMore: value['hasMore'] == true);
  }


  Future<String> prompt(
    String sessionId,
    String text, {
    List<PromptImage> images = const [],
    List<String> fileReceiptIds = const [],
    String? requestId,
    PromptMode mode = PromptMode.queue,
    String? timeZone,
  }) async {
    final id = requestId ?? uuidV4();
    if (subagentRoute(sessionId) case final route?) {
      return promptSubagent(route, text, images: images, requestId: id, mode: mode, timeZone: timeZone);
    }
    await rpc.call('session/prompt', {
      'request': {
        'requestId': id,
        'sessionId': sessionId,
        'mode': mode.wire,
        'content': [
          if (text.isNotEmpty) {'type': 'text', 'text': text},
          for (final image in images) image.toJson(),
          for (final receipt in fileReceiptIds) {'type': 'file', 'receiptId': receipt},
        ],
        'clientTimeZone': ?timeZone,
      },
    });
    return id;
  }

  Future<void> cancel(String sessionId) async {
    if (subagentRoute(sessionId) case final route?) return interruptSubagent(route);
    await rpc.call('session/cancel', {
      'request': {'sessionId': sessionId},
    });
  }

  static const _maxInlineUploadBytes = 30 * 1024 * 1024;

  static Map<String, Object?> _uploadArgs(String sessionId, String? name, String data) => {
    'agentId': sessionId,
    'request': {'data': data, 'name': ?name},
  };

  Future<FileReceipt?> tryStagePromptFile(String sessionId, List<int> bytes, {required String name}) async {
    const endpoint = 'fileUploads/upload';
    if (!supportsEndpoint(endpoint)) return null;
    if (carrier case final InlineFileUploadCarrier tunnel) {
      if (subagentRoute(sessionId) != null || bytes.length > _maxInlineUploadBytes) return null;
      final args = _uploadArgs(sessionId, name, '');
      if (!tunnel.canSendInlineFile(args, ((bytes.length + 2) ~/ 3) * 4)) return null;
    }
    try {
      return await uploadFile(sessionId, bytes, name: name);
    } on DshRemoteException catch (error) {
      if (!supportsWorkspaceUpload || !isOptionalEndpointAbsent(error, endpoint)) rethrow;
      return null;
    }
  }

  static const _fileUploadBinaryPath = '/api/session/uploadFileBinary';

  bool _streamedUploadMissing = false;
  MuxGeneration? _streamedUploadGeneration;

  Future<FileReceipt> uploadFile(String sessionId, List<int> bytes, {String? name}) async {
    final streamed = await _uploadFileBinary(sessionId, bytes, name: name);
    if (streamed != null) return streamed;
    if (bytes.length > _maxInlineUploadBytes) {
      throw const DshProtocolException(
        'Host has no streaming file upload route; a file this large cannot be staged inline',
      );
    }
    final result = await rpc.call('fileUploads/upload', _uploadArgs(sessionId, name, base64Encode(bytes)));
    return _fileReceipt(result, 'fileUploads/upload');
  }

  Future<FileReceipt?> _uploadFileBinary(String sessionId, List<int> bytes, {String? name}) async {
    final carrier = this.carrier;
    if (carrier is! DshHttpCarrier) return null;
    final generation = mux.generation;
    if (generation == null || !identical(generation, _streamedUploadGeneration)) {
      _streamedUploadMissing = false;
      _streamedUploadGeneration = generation;
    }
    if (_streamedUploadMissing) return null;
    final response = await carrier.connection.postBytes(
      _fileUploadBinaryPath,
      bytes,
      query: {'sessionId': sessionId, 'name': ?name},
      followRedirects: false,
      maxResponseBytes: 64 * 1024,
      timeout: const Duration(minutes: 10),
    );
    if (response.statusCode == 404) {
      if (generation != null &&
          identical(mux.generation, generation) &&
          identical(_streamedUploadGeneration, generation)) {
        _streamedUploadMissing = true;
      }
      return null;
    }
    if (response.statusCode != 200) {
      throw DshHttpException(
        response.statusCode,
        httpRpcStatusMessage(response.statusCode, 'session/uploadFileBinary'),
        body: response.text,
      );
    }
    final decoded = asMap(tryDecodeJson(response.text));
    if (decoded == null) throw const DshProtocolException('session/uploadFileBinary: invalid response');
    if (decoded['ok'] != true) throw DshRemoteException.fromJson(decoded['error']);
    return _fileReceipt(decoded['value'], 'session/uploadFileBinary');
  }

  static FileReceipt _fileReceipt(Object? response, String endpoint) {
    final value = asMapOrEmpty(response);
    final receiptId = asString(value['receiptId']);
    if (receiptId == null || receiptId.trim().isEmpty) {
      throw DshProtocolException('$endpoint: no receipt');
    }
    return FileReceipt(receiptId, FileAttachment.fromJson(value['file']));
  }

  bool? _attachmentReferenceSupported;
  MuxGeneration? _attachmentReferenceGeneration;

  Future<({ImageAttachment attachment, Uint8List bytes})> attachment(
    String sessionId,
    ImageAttachment reference,
  ) async {
    final generation = mux.generation;
    if (generation == null || !identical(generation, _attachmentReferenceGeneration)) {
      _attachmentReferenceSupported = null;
      _attachmentReferenceGeneration = generation;
    }
    final knownSupport = _attachmentReferenceSupported;
    void remember(bool supported) {
      if (generation != null &&
          identical(mux.generation, generation) &&
          identical(_attachmentReferenceGeneration, generation)) {
        _attachmentReferenceSupported = supported;
      }
    }

    Future<Object?> read(bool fullReference) => rpc.call('session/attachment', {
      'request': {
        'sessionId': sessionId,
        if (fullReference) 'attachment': reference.toJson() else 'attachmentId': reference.attachmentId,
      },
    });
    Object? response;
    if (knownSupport == false) {
      response = await read(false);
    } else {
      try {
        response = await read(true);
        remember(true);
      } on DshRemoteException catch (error) {
        if (knownSupport == true ||
            !const {'gateway/arguments-invalid', 'gateway/input-invalid'}.contains(error.code)) {
          rethrow;
        }
        response = await read(false);
        remember(false);
      }
    }
    final value = asMapOrEmpty(response);
    final attachment = ImageAttachment.fromJson(value['attachment']);
    final data = asString(value['data']) ?? '';
    return (
      attachment: attachment,
      bytes: data.length > 256 * 1024 ? await _decodeLargeAttachment(data) : base64Decode(data),
    );
  }

  Future<void> updateQueue(
    String sessionId,
    String itemId, {
    String? editText,
    bool remove = false,
    bool steer = false,
  }) async {
    final Map<String, Object?> action = remove
        ? {'kind': 'remove'}
        : steer
        ? {'kind': 'steer'}
        : {
            'kind': 'edit',
            'content': [
              {'type': 'text', 'text': editText ?? ''},
            ],
          };
    await rpc.call('session/updateQueue', {
      'request': {'sessionId': sessionId, 'itemId': itemId, 'action': action},
    });
  }


  Future<HistoryPage> history(
    String sessionId, {
    required int throughSeq,
    int? beforeSeq,
    int? maxMessages,
    TurnWindow? turnWindow,
  }) async {
    final value = asMapOrEmpty(
      await rpc.call('session/page', {
        'request': {
          'address': sessionAddressOf(sessionId),
          'throughSeq': throughSeq,
          'beforeSeq': ?beforeSeq,
          'maxMessages': ?maxMessages,
          if (turnWindow != null) 'turnWindow': turnWindow.toJson(),
        },
      }),
    );
    return HistoryPage(
      asListOrEmpty(
        value['records'],
      ).map((r) => SessionLogEvent.fromJson(asMapOrEmpty(r)['event'])).toList(growable: false),
      value['hasMore'] == true,
    );
  }

  Stream<DshEvent> watch(String sessionId, {WatchOptions options = const WatchOptions()}) =>
      _SessionWatch(this, sessionId, options).stream;


  Future<void> respondApproval(ApprovalRequest request, ApprovalDecision decision) => respondHostEvent(
    request.eventId,
    decision == ApprovalDecision.pass ? {'kind': 'next'} : {'kind': 'result', 'value': decision.wire},
  );

  Future<void> answerQuestion(UserQuestionRequest request, List<QuestionAnswer> answers) =>
      respondHostEvent(request.eventId, {
        'kind': 'result',
        'value': {'answers': answers.map((a) => a.toJson()).toList()},
      });

  Future<void> rejectQuestion(
    UserQuestionRequest request, {
    String name = 'UserQuestionError',
    String message = 'declined',
    String? code,
  }) => respondHostEvent(request.eventId, {
    'kind': 'rejected',
    'error': {'name': name, 'message': message, 'code': ?code},
  });

  MuxStream claimQuestionWait(String sessionId, String callId) =>
      mux.open('userQuestions/attachWait', {'agentId': sessionId, 'callId': callId});

  Future<bool> answerContinuedQuestion(String sessionId, String callId, List<QuestionAnswer> answers) async {
    final value = await rpc.call('userQuestions/answer', {
      'agentId': sessionId,
      'callId': callId,
      'answer': {'answers': answers.map((a) => a.toJson()).toList()},
    });
    return value == true;
  }

  Future<void> respondHostEvent(String eventId, Map<String, Object?> outcome) async {
    for (var attempt = 0; ; attempt++) {
      final generation = await mux.ready();
      try {
        await rpc.call(r'$events/result', {'clientId': generation.clientId, 'eventId': eventId, 'outcome': outcome});
        mux.resolvePendingRequest(eventId);
        return;
      } on DshRemoteException catch (error) {
        final stale = error.message.contains('identifies no active event stream');
        if (!stale || attempt >= 2) rethrow;
        await Future<void>.delayed(const Duration(milliseconds: 300));
      }
    }
  }


  Future<ModelCatalog> listModels() async {
    const kind = BackgroundListKind.models;
    final background = tryBackgroundListRead(kind);
    if (background != null) return (await background) as ModelCatalog;
    return ModelCatalog.fromJson(await rpc.call(kind.endpoint));
  }

  Future<void> initializeDefaultModel() async {
    const current = 'models/initializeDefaultModel';
    await rpc.call(current);
  }

  Future<ModelSelection> setModel(
    String sessionId, {
    required String provider,
    required String model,
    String? reasoningEffort,
  }) async =>
      (await setModelResult(sessionId, provider: provider, model: model, reasoningEffort: reasoningEffort)).selected;

  Future<ModelSelectionResult> setModelResult(
    String sessionId, {
    required String provider,
    required String model,
    String? reasoningEffort,
  }) async {
    final value = asMapOrEmpty(
      await rpc.call('session/selectModel', {
        'request': {'sessionId': sessionId, 'provider': provider, 'model': model, 'reasoningEffort': ?reasoningEffort},
      }),
    );
    invalidateCompanionAuxiliaryCapability(sessionId);
    return ModelSelectionResult(
      selected:
          ModelSelection.fromJson(value['selected']) ??
          ModelSelection(provider: provider, model: model, reasoningEffort: reasoningEffort),
      defaultSave: ModelDefaultSave.fromJson(value['defaultSave']),
    );
  }

  Future<List<({String id, String name})>> listProviders() async {
    final read = tryBackgroundListRead(BackgroundListKind.providers);
    if (read != null) return (await read) as List<({String id, String name})>;
    final value = asListOrEmpty(await rpc.call('llm/listProviders'));
    return value
        .map((p) {
          final map = asMapOrEmpty(p);
          return (id: asString(map['id']) ?? '', name: asString(map['name']) ?? '');
        })
        .toList(growable: false);
  }

  Future<Map<String, CredentialStatus>> describeCredentials(List<String> refs) async {
    final read = tryBackgroundListRead(BackgroundListKind.credentials, credentialRefs: refs);
    if (read != null) return (await read) as Map<String, CredentialStatus>;
    final value = asMapOrEmpty(await rpc.call('credentials/describe', {'refs': refs}));
    return value.map((key, v) => MapEntry(key, CredentialStatus.fromJson(v)));
  }

  Future<void> setProviderKey(String apiKey, {String ref = 'DEEPSEEK_API_KEY'}) async {
    _checkRef(ref);
    if (apiKey.trim().isEmpty) throw ArgumentError.value('<empty>', 'apiKey', 'must not be empty');
    await rpc.call('credentials/set', {'ref': ref, 'value': apiKey});
  }

  Future<void> clearProviderKey({String ref = 'DEEPSEEK_API_KEY'}) async {
    _checkRef(ref);
    await rpc.call('credentials/unset', {'ref': ref});
  }

  Future<
    ({
      List<({String value, String name, String? description})> options,
      List<({String value, String name, String? description})> defaultOptions,
      String defaultPreset,
    })
  >
  permissionPresets() async {
    final value = asMapOrEmpty(await rpc.call('permissionPresets/catalog'));
    List<({String value, String name, String? description})> parseOptions(Object? raw) => asListOrEmpty(raw)
        .map((o) {
          final map = asMapOrEmpty(o);
          return (
            value: asString(map['value']) ?? '',
            name: asString(map['name']) ?? '',
            description: asString(map['description']),
          );
        })
        .toList(growable: false);
    final options = parseOptions(value['options']);
    return (
      options: options,
      defaultOptions: value['defaultOptions'] is List
          ? parseOptions(value['defaultOptions'])
          : options.where((option) => option.value != 'auto').toList(growable: false),
      defaultPreset: asString(value['defaultPreset']) ?? '',
    );
  }

  Future<CommandResult> setPermissionPreset(String sessionId, String preset) =>
      executeCommand(sessionId, '/permission $preset');

  Future<CommandResult> executeCommand(String sessionId, String line) async {
    final compact = RegExp(r'^/compact(?:\s|$)').hasMatch(line.trim());
    final value = asMap(
      await rpc.call('commands/execute', {
        'agentId': sessionId,
        'line': line,
        'submittedAttachments': <Object?>[],
      }, compact ? const Duration(minutes: 30) : null),
    );
    final result = asMapOrEmpty(value?['result']);
    return CommandResult(asString(value?['commandId']), result['kind'] == 'success', asString(result['text']));
  }


  Future<({Workspace workspace, bool created})> createWorkspace(String path) async {
    final value = asMapOrEmpty(
      await rpc.call('workspace/create', {
        'request': {'path': path},
      }),
    );
    return (workspace: Workspace.fromJson(value['workspace']), created: value['created'] == true);
  }

  Future<DirectoryListing> listDirectory([String? path]) async {
    final value = asMapOrEmpty(await rpc.call('directoryPicker/list', {'path': ?path}));
    return DirectoryListing(
      asString(value['path']) ?? '',
      asString(value['home']) ?? '',
      asListOrEmpty(value['entries'])
          .map((e) {
            final map = asMapOrEmpty(e);
            return (
              name: asString(map['name']) ?? '',
              path: asString(map['path']) ?? '',
              hidden: map['hidden'] == true,
            );
          })
          .toList(growable: false),
      value['truncated'] == true,
    );
  }

  Stream<WorkspaceUpdate> watchWorkspaces() => _resilient('workspace/follow', const {}, WorkspaceUpdate.fromJson);

  Stream<SessionControlUpdate> watchSessionControl() =>
      _resilient('session/control', const {}, (value) => value).expand((value) {
        final map = asMapOrEmpty(value);
        if (map['type'] == 'baseline') {
          final projections = asMapOrEmpty(asMap(map['value'])?['projections']);
          return [SessionControlBaseline(projections.map((id, v) => MapEntry(id, SessionProjections.fromJson(v))))];
        }
        final sessionId = asString(map['sessionId']) ?? '';
        final seq = asInt(map['seq']) ?? -1;
        if (map['changes'] is List) {
          return asListOrEmpty(map['changes']).map((change) {
            final entry = asMapOrEmpty(change);
            return SessionControlProjection(sessionId, asString(entry['key']) ?? '', entry['val'], seq);
          });
        }
        return [SessionControlProjection(sessionId, asString(map['key']) ?? '', map['value'], seq)];
      });

  Future<void> close() async {
    await mux.close();
    await carrier.close();
  }


  static final RegExp _refPattern = RegExp(r'^[A-Za-z_][A-Za-z0-9_]*$');

  static void _checkRef(String ref) {
    if (!_refPattern.hasMatch(ref)) {
      throw ArgumentError.value(ref, 'ref', 'credential refs are POSIX environment variable names');
    }
  }

  Stream<T> _resilient<T>(String endpoint, Map<String, Object?> args, T Function(Object?) parse) {
    late final StreamController<T> controller;
    var stopped = false;
    MuxStream? current;
    MuxReadyWait? readyWait;
    Future<void> run() async {
      while (!stopped) {
        try {
          final wait = readyWait = mux.waitReady();
          if (stopped) wait.cancel();
          await wait.future;
        } on Object catch (error) {
          if (!stopped) controller.addError(error);
          break;
        } finally {
          readyWait = null;
        }
        if (stopped) break;
        try {
          final stream = mux.open(endpoint, args);
          current = stream;
          await for (final item in stream.items) {
            if (stopped) break;
            controller.add(parse(item));
          }
          if (stopped) break;
          await Future<void>.delayed(const Duration(milliseconds: 500));
        } on DshCarrierLostException {
          continue;
        } on DshClosedException {
          break;
        } on Object catch (error) {
          if (!stopped) controller.addError(error);
          break;
        }
      }
      if (!controller.isClosed) await controller.close();
    }

    controller = StreamController<T>(
      onListen: () => unawaited(run()),
      onCancel: () async {
        stopped = true;
        readyWait?.cancel();
        await current?.cancel();
      },
    );
    return controller.stream;
  }
}

class _Resync implements Exception {
  const _Resync(this.reason);
  final String reason;
}

class _SessionWatch {
  _SessionWatch(this.client, this.sessionId, this.options) {
    _controller = StreamController<DshEvent>(onListen: _start, onCancel: _stop);
  }

  final DshClient client;
  final String sessionId;
  final WatchOptions options;
  late final StreamController<DshEvent> _controller;
  final Set<String> _forwarded = {};
  StreamSubscription<HostEvent>? _hostSub;
  StreamSubscription<DshConnectionState>? _stateSub;
  MuxReadyWait? _readyWait;
  MuxStream? _current;
  bool _stopped = false;
  int _lastSeq = -1;
  int? _assistantRevision;
  int _failures = 0;
  int _resyncs = 0;
  final Random _random = Random();
  Completer<bool>? _wake;
  Timer? _reconcileTimer;
  SessionFollowEpoch? _epoch;
  MuxGeneration? _epochGeneration;

  Stream<DshEvent> get stream => _controller.stream;

  void _emit(DshEvent event) {
    if (event is SessionSyncEvent && !options.includeSyncEvents) return;
    if (!_stopped && !_controller.isClosed) _controller.add(event);
  }

  void _start() {
    if (options.includeHostEvents) {
      for (final pending in client.mux.pendingRequests) {
        _forwardHost(pending);
      }
      _hostSub = client.mux.hostEvents.listen(_forwardHost);
    }
    if (options.includeConnectionEvents) {
      _stateSub = client.mux.states.listen((state) {
        if (state != DshConnectionState.connected) _epoch?.retire();
        _emit(ConnectionStateEvent(state, error: client.mux.lastError));
      });
    }
    unawaited(_loop());
  }

  Future<void> _stop() async {
    _stopped = true;
    _readyWait?.cancel();
    _epoch?.retire();
    if (_wake case final wake? when !wake.isCompleted) wake.complete(false);
    _reconcileTimer?.cancel();
    await _hostSub?.cancel();
    await _stateSub?.cancel();
    await _current?.cancel();
  }

  void _forwardHost(HostEvent event) {
    switch (event) {
      case HostReadyEvent():
        final generation = client.mux.provenanceFor(event)?.generation;
        final stale = Set<String>.of(_forwarded);
        _reconcileTimer?.cancel();
        _reconcileTimer = Timer(options.hostRequestGrace, () {
          if (generation == null || !identical(client.mux.generation, generation)) return;
          final pending = <String>{};
          for (final request in client.mux.pendingRequests) {
            switch (request) {
              case ApprovalRequestedEvent(:final request):
                pending.add(request.eventId);
              case UserQuestionRequestedEvent(:final request):
                pending.add(request.eventId);
              case UnknownHostEvent(:final eventId?):
                pending.add(eventId);
              default:
                break;
            }
          }
          for (final id in stale) {
            if (!pending.contains(id) && _forwarded.remove(id)) _emit(HostRequestCancelledEvent(id));
          }
        });
      case ApprovalRequestedEvent(:final request) when request.sessionId == sessionId:
        _forwarded.add(request.eventId);
        _emit(event);
      case UserQuestionRequestedEvent(:final request) when request.sessionId == sessionId:
        _forwarded.add(request.eventId);
        _emit(event);
      case UnknownHostEvent(:final eventId?, :final agentId) when agentId == sessionId:
        _forwarded.add(eventId);
        _emit(event);
      case HostRequestCancelledEvent(:final eventId) when _forwarded.remove(eventId):
        _emit(event);
      case SessionStatusEvent(sessionId: final id) when id == sessionId:
        _emit(event);
      case SessionErrorEvent(sessionId: final id) when id == sessionId:
        _emit(event);
      case SessionRemovedEvent(sessionId: final id) when id == sessionId:
        _emit(event);
      default:
        break;
    }
  }

  Map<String, Object?> _followRequest() => {
    'address': client.sessionAddressOf(sessionId),
    if (options.assistantStream) 'assistantStream': true,
    if (options.maxMessages != null) 'maxMessages': options.maxMessages,
    if (options.turnWindow != null) 'turnWindow': options.turnWindow!.toJson(),
  };

  Future<bool> _sleep(Duration delay) async {
    final wake = _wake = Completer<bool>();
    final timer = Timer(delay, () {
      if (!wake.isCompleted) wake.complete(true);
    });
    final awake = await wake.future;
    timer.cancel();
    return awake && !_stopped;
  }

  Future<bool> _backoff(int attempt) {
    final caps = client.mux.options.retryCaps;
    return _sleep(caps[min(attempt, caps.length - 1)] * (0.5 + _random.nextDouble() * 0.5));
  }

  Future<bool> _nextGeneration() async {
    final current = client.mux.generation;
    if (current != null && !identical(current, _epochGeneration)) return !_stopped;
    final wake = _wake = Completer<bool>();
    void done(bool ready) {
      if (!wake.isCompleted) wake.complete(ready);
    }

    final sub = client.mux.generations.listen((_) => done(true), onDone: () => done(false));
    final ready = await wake.future;
    await sub.cancel();
    return ready && !_stopped;
  }

  Future<bool> _recover(Object error) async {
    if (_stopped) return false;
    if (error is DshCarrierRefusedException ||
        error is DshHttpException && (error.statusCode == 401 || error.statusCode == 403)) {
      return _nextGeneration();
    }
    final transient =
        error is DshTransportException ||
        error is DshProtocolException ||
        error is DshHttpException && (error.statusCode >= 500 || error.statusCode == 408 || error.statusCode == 429) ||
        error is DshRemoteException && (error.code == 'gateway/internal' || error.details['retryable'] == true);
    if (!transient || ++_failures >= 6) return false;
    return _backoff(_failures - 1);
  }

  Future<void> _loop() async {
    while (!_stopped) {
      _epoch?.retire();
      var epoch = _epoch = SessionFollowEpoch();
      _emit(SessionSyncEvent(epoch));
      try {
        final wait = _readyWait = client.mux.waitReady();
        if (_stopped) wait.cancel();
        try {
          _epochGeneration = await wait.future;
        } finally {
          _readyWait = null;
        }
        if (_stopped) break;
        epoch.retire();
        epoch = _epoch = SessionFollowEpoch(generation: _epochGeneration);
        _emit(SessionSyncEvent(epoch));
      } on Object catch (error) {
        epoch.retire();
        if (await _recover(error)) continue;
        if (!_stopped) _controller.addError(error);
        break;
      }
      if (_stopped) break;
      MuxStream? stream;
      try {
        stream = client.mux.open('session/follow', {'request': _followRequest()});
        _current = stream;
        var opened = false;
        await for (final item in stream.items) {
          if (_stopped) break;
          if (!opened) {
            final first = parseFollowFrame(sessionId, item, isResync: _lastSeq >= 0);
            if (first is! SessionSnapshotEvent) throw const _Resync('follow opened without snapshot');
            await _onSnapshot(first);
            opened = true;
            if (options.activate) {
              unawaited(
                client.activateSessionForInteraction(
                  sessionId,
                  epoch: epoch,
                  allowed: () => !_stopped && (options.activationAllowed?.call() ?? true),
                  onActivationChecked: options.onActivationChecked,
                ),
              );
            }
          } else {
            await _onFrame(item);
            _resyncs = 0;
          }
        }
        if (_stopped) break;
        epoch.retire();
        _emit(SessionSyncEvent(epoch));
        if (!await _sleep(const Duration(milliseconds: 500))) break;
      } on DshCarrierLostException {
        epoch.retire();
        continue;
      } on DshClosedException {
        epoch.retire();
        break;
      } on _Resync catch (error) {
        if (!epoch.isCurrent || !identical(epoch.generation, client.mux.generation)) continue;
        epoch.retire();
        _emit(SessionSyncEvent(epoch));
        await stream?.cancel();
        if (_stopped) break;
        if (!identical(epoch.generation, client.mux.generation)) continue;
        if (++_resyncs >= 6) {
          _controller.addError(DshProtocolException(error.reason));
          break;
        }
        if (_resyncs > 1 && !await _backoff(_resyncs - 2)) break;
      } on Object catch (error) {
        if (client.mux.state == DshConnectionState.closed) {
          epoch.retire();
          if (!_stopped) _controller.addError(error);
          break;
        }
        if (!epoch.isCurrent || !identical(epoch.generation, client.mux.generation)) continue;
        epoch.retire();
        _emit(SessionSyncEvent(epoch));
        await stream?.cancel();
        if (_stopped) break;
        if (!identical(epoch.generation, client.mux.generation)) continue;
        if (await client.adoptSubagentRoute(sessionId, error)) continue;
        if (!identical(epoch.generation, client.mux.generation)) continue;
        if (await _recover(error)) continue;
        if (!identical(epoch.generation, client.mux.generation)) continue;
        if (!_stopped) _controller.addError(error);
        break;
      }
    }
    _epoch?.retire();
    _reconcileTimer?.cancel();
    await _hostSub?.cancel();
    await _stateSub?.cancel();
    if (!_controller.isClosed) await _controller.close();
  }

  Future<void> _onSnapshot(SessionSnapshotEvent snapshot) async {
    final epoch = _epoch!;
    _assistantRevision = snapshot.assistantRevision;
    var events = snapshot.events;
    if (_lastSeq >= 0 && snapshot.cursor > _lastSeq) {
      final firstSeq = events.isEmpty ? snapshot.cursor + 1 : events.first.seq;
      if (firstSeq > _lastSeq + 1) {
        final filled = await _fill(from: _lastSeq + 1, before: firstSeq, through: snapshot.cursor);
        _checkHistoryOwner(epoch);
        if (options.includeSyncEvents) {
          var expected = _lastSeq + 1;
          for (final event in filled) {
            if (event.seq != expected++) throw const _Resync('incomplete snapshot history repair');
          }
          if (expected != firstSeq) throw const _Resync('incomplete snapshot history repair');
        }
        events = [...filled, ...events];
      }
    }
    if (_stopped || !epoch.isCurrent || !identical(_epochGeneration, client.mux.generation)) {
      throw const DshCarrierLostException('follow snapshot belongs to a retired generation');
    }
    _lastSeq = snapshot.cursor;
    _failures = 0;
    _emit(snapshot.withEvents(events, followEpoch: epoch));
  }

  Future<void> _onFrame(Object? item) async {
    final event = parseFollowFrame(sessionId, item);
    switch (event) {
      case SessionLogEvent():
        if (event.seq <= _lastSeq) return;
        if (event.seq > _lastSeq + 1) {
          if (options.includeSyncEvents) throw _Resync('resync after gap before seq ${event.seq}');
          final epoch = _epoch!;
          final filled = await _fill(from: _lastSeq + 1, before: event.seq, through: event.seq - 1);
          _checkHistoryOwner(epoch);
          if (filled.isEmpty || filled.first.seq != _lastSeq + 1 || filled.last.seq != event.seq - 1) {
            throw _Resync('unrepairable gap before seq ${event.seq}');
          }
          filled.forEach(_emit);
        }
        _lastSeq = event.seq;
        _emit(event);
      case AssistantStreamEvent():
        final expected = (_assistantRevision ?? 0) + 1;
        if (event.revision != expected) {
          throw _Resync('assistant stream skipped revision $expected');
        }
        _assistantRevision = event.revision;
        _emit(event);
      case SessionSnapshotEvent():
        throw const _Resync('unexpected second snapshot');
      default:
        _emit(event);
    }
  }

  void _checkHistoryOwner(SessionFollowEpoch epoch) {
    if (_stopped || client.mux.state == DshConnectionState.closed) throw const DshClosedException();
    if (!epoch.isCurrent || !identical(epoch.generation, client.mux.generation)) {
      throw const DshCarrierLostException('history repair belongs to a retired follow');
    }
  }

  Future<List<SessionLogEvent>> _fill({required int from, required int before, required int through}) async {
    final epoch = _epoch!;
    final out = <SessionLogEvent>[];
    var beforeSeq = before;
    while (beforeSeq > from) {
      _checkHistoryOwner(epoch);
      final HistoryPage page;
      try {
        page = await client.history(sessionId, throughSeq: through, beforeSeq: beforeSeq, maxMessages: 500);
      } catch (_) {
        if (!_stopped && client.mux.state == DshConnectionState.closed) rethrow;
        _checkHistoryOwner(epoch);
        rethrow;
      }
      _checkHistoryOwner(epoch);
      final usable = page.events.where((e) => e.seq >= from && e.seq < beforeSeq).toList();
      if (usable.isEmpty) break;
      out.addAll(usable.reversed);
      beforeSeq = usable.first.seq;
      if (!page.hasMore) break;
    }
    return out.reversed.toList();
  }
}

Future<Uint8List> _decodeLargeAttachment(String data) => Isolate.run(() => base64Decode(data));
