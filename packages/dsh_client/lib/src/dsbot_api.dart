// SPDX-FileCopyrightText: 2026 Fei2411 and the DS Bot contributors
// SPDX-License-Identifier: Apache-2.0

library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'carrier.dart';
import 'connection.dart';
import 'errors.dart';
import 'json.dart';
import 'mux.dart';
import 'session_api.dart';


class DsBotSseEvent {
  const DsBotSseEvent(this.event, this.data);

  final String event;

  final Object? data;
}

abstract class DsBotTransport {
  Future<Object?> call(String endpoint, Map<String, Object?> payload, {Duration? timeout});

  Stream<DsBotSseEvent> openFeed();

  Future<void> close();
}

class DsBotHttpTransport implements DsBotTransport {
  DsBotHttpTransport(this.connection, {HttpClient? httpClient, this.feedIdle = const Duration(seconds: 50)})
    : _http = httpClient ?? connection.newHttpClient(),
      _ownsClient = httpClient == null;

  final DshConnection connection;

  final Duration feedIdle;
  final HttpClient _http;
  final bool _ownsClient;

  static const route = '/api/bot';
  static const feedRoute = '/api/bot/feed';

  @override
  Future<Object?> call(String endpoint, Map<String, Object?> payload, {Duration? timeout}) async {
    final response = await connection.postJson(route, {'endpoint': endpoint, 'payload': payload}, timeout: timeout);
    if (response.statusCode != 200) {
      throw DshHttpException(
        response.statusCode,
        response.statusCode == 404 ? 'DS Bot is not installed on this host' : 'HTTP ${response.statusCode} from $route',
        body: response.text,
      );
    }
    final decoded = asMap(tryDecodeJson(response.text));
    if (decoded == null || decoded['ok'] is! bool) {
      throw DshProtocolException('$route $endpoint: not a DS Bot answer');
    }
    if (decoded['ok'] == true) return decoded['value'];
    throw DshRemoteException.fromJson(decoded['error']);
  }

  @override
  Stream<DsBotSseEvent> openFeed() {
    late final StreamController<DsBotSseEvent> controller;
    HttpClientRequest? request;
    StreamSubscription<String>? lines;
    var cancelled = false;
    controller = StreamController<DsBotSseEvent>(
      onListen: () async {
        try {
          final req = request = await _http.openUrl('GET', connection.resolve(feedRoute));
          if (cancelled) {
            req.done.ignore();
            req.abort();
            return;
          }
          _applyHost(req.headers);
          if (connection.cookie case final cookie?) req.headers.set(HttpHeaders.cookieHeader, cookie.header);
          req.headers.set(HttpHeaders.acceptHeader, 'text/event-stream');
          req.followRedirects = false;
          final response = await req.close().timeout(connection.connectTimeout);
          if (cancelled) {
            await response.listen(null).cancel();
            return;
          }
          if (response.statusCode != 200) {
            await response.listen(null).cancel().catchError((_) {});
            throw DshHttpException(response.statusCode, 'HTTP ${response.statusCode} from $feedRoute');
          }
          final parser = SseParser();
          lines = response
              .timeout(feedIdle)
              .cast<List<int>>()
              .transform(utf8.decoder)
              .transform(const LineSplitter())
              .listen(
                (line) {
                  final event = parser.add(line);
                  if (event != null && !controller.isClosed) controller.add(event);
                },
                onError: (Object error) {
                  if (controller.isClosed) return;
                  controller.addError(
                    error is TimeoutException ? DshTransportException('feed went quiet', error) : error,
                  );
                  unawaited(controller.close());
                },
                onDone: () => unawaited(controller.close()),
                cancelOnError: true,
              );
        } on DshException catch (error) {
          if (!controller.isClosed) {
            controller.addError(error);
            unawaited(controller.close());
          }
        } on Object catch (error) {
          if (!controller.isClosed) {
            controller.addError(DshTransportException('feed failed: $error', error));
            unawaited(controller.close());
          }
        }
      },
      onCancel: () async {
        cancelled = true;
        request?.abort();
        await lines?.cancel();
      },
    );
    return controller.stream;
  }

  void _applyHost(HttpHeaders headers) {
    final override = connection.hostHeader;
    if (override == null) return;
    final parsed = Uri.tryParse('http://$override');
    if (parsed == null || parsed.host.isEmpty) return;
    headers.host = parsed.host;
    headers.port = parsed.hasPort ? parsed.port : 80;
  }

  @override
  Future<void> close() async {
    if (_ownsClient) _http.close(force: true);
  }
}

class DsBotRpcTransport implements DsBotTransport {
  DsBotRpcTransport(this.client);

  final DshClient client;

  static const callEndpoint = 'dsBot/call';
  static const feedEndpoint = 'dsBot/feed';

  static bool reachable(DshClient client) =>
      client.supportsEndpoint(callEndpoint) && client.supportsEndpoint(feedEndpoint);

  @override
  Future<Object?> call(String endpoint, Map<String, Object?> payload, {Duration? timeout}) async {
    final Object? answer;
    try {
      answer = await client.rpc.call(callEndpoint, {'endpoint': endpoint, 'payload': payload}, timeout);
    } on DshRemoteException catch (error) {
      if (error.code == 'gateway/invocation-unavailable') {
        throw DshHttpException(404, 'DS Bot is not reachable on this host: ${error.message}');
      }
      rethrow;
    }
    final decoded = asMap(answer);
    if (decoded == null || decoded['ok'] is! bool) {
      throw DshProtocolException('$callEndpoint $endpoint: not a DS Bot answer');
    }
    if (decoded['ok'] == true) return decoded['value'];
    throw DshRemoteException.fromJson(decoded['error']);
  }

  @override
  Stream<DsBotSseEvent> openFeed() {
    late final StreamController<DsBotSseEvent> controller;
    MuxStream? stream;
    StreamSubscription<Object?>? sub;
    controller = StreamController<DsBotSseEvent>(
      onListen: () {
        try {
          stream = client.mux.open(feedEndpoint, const {});
        } on Object catch (error) {
          controller.addError(error);
          unawaited(controller.close());
          return;
        }
        sub = stream!.items.listen(
          (item) {
            final map = asMap(item);
            final event = asString(map?['event']);
            if (event != null && !controller.isClosed) controller.add(DsBotSseEvent(event, map!['data']));
          },
          onError: (Object error) {
            if (controller.isClosed) return;
            controller.addError(error);
            unawaited(controller.close());
          },
          onDone: () => unawaited(controller.close()),
        );
      },
      onCancel: () async {
        await sub?.cancel();
        await stream?.cancel();
      },
    );
    return controller.stream;
  }

  @override
  Future<void> close() async {}
}

class SseParser {
  String _event = 'message';
  final List<String> _data = [];

  DsBotSseEvent? add(String line) {
    if (line.isEmpty) {
      if (_data.isEmpty) {
        _event = 'message';
        return null;
      }
      final text = _data.join('\n');
      final event = DsBotSseEvent(_event, tryDecodeJson(text));
      _event = 'message';
      _data.clear();
      return event;
    }
    if (line.startsWith(':')) return null;
    final colon = line.indexOf(':');
    final field = colon < 0 ? line : line.substring(0, colon);
    var value = colon < 0 ? '' : line.substring(colon + 1);
    if (value.startsWith(' ')) value = value.substring(1);
    if (field == 'event') _event = value;
    if (field == 'data') _data.add(value);
    return null;
  }
}


class DsBotHello {
  const DsBotHello({
    required this.api,
    required this.apiMin,
    required this.apiMax,
    required this.pluginVersion,
    required this.capabilities,
    required this.boot,
    required this.seq,
    required this.revision,
    this.readOnly,
    this.memory = true,
  });

  factory DsBotHello.fromJson(Object? json) {
    final map = asMapOrEmpty(json);
    final plugin = asMapOrEmpty(map['plugin']);
    return DsBotHello(
      api: asInt(map['api']),
      apiMin: asInt(map['apiMin']) ?? 1,
      apiMax: asInt(map['apiMax']) ?? 1,
      pluginVersion: asString(plugin['version']) ?? '',
      capabilities: asStringList(map['capabilities']).toSet(),
      boot: asString(map['boot']) ?? '',
      seq: asInt(map['seq']) ?? 0,
      revision: asInt(map['revision']) ?? 0,
      readOnly: asString(map['readOnly']),
      memory: asBool(map['memory']) ?? true,
    );
  }

  final int? api;
  final int apiMin;
  final int apiMax;
  final String pluginVersion;
  final Set<String> capabilities;

  final String boot;
  final int seq;
  final int revision;

  final String? readOnly;
  final bool memory;

  bool get compatible => api != null;
  bool supports(String capability) => capabilities.contains(capability);
}

class DsBot {
  const DsBot({
    required this.id,
    required this.name,
    this.role = '',
    this.instructions = '',
    this.color,
    this.shape,
    this.imageRef,
    this.model,
    this.appliedModel,
    this.effort,
    String? sessionId,
    this.parts = const [],
    this.waiting = false,
    this.createdAt,
    this.createdBy,
    this.workDir,
  }) : sessionId = sessionId ?? id;

  factory DsBot.fromJson(Object? json) {
    final map = asMapOrEmpty(json);
    final avatar = asMapOrEmpty(map['avatar']);
    final id = asString(map['id']) ?? '';
    final image = asString(avatar['image']);
    return DsBot(
      id: id,
      name: asString(map['name']) ?? '',
      role: asString(map['role']) ?? '',
      instructions: asString(map['instructions']) ?? '',
      color: asString(map['color']),
      shape: asString(avatar['shape']),
      imageRef: asString(avatar['imageRef']) ?? (image == null ? null : 'inline:${image.hashCode}'),
      model: asString(map['model']),
      appliedModel: asString(map['appliedModel']),
      effort: asString(map['effort']),
      sessionId: asString(map['sessionId']),
      parts: asStringList(map['parts']),
      waiting: asBool(map['waiting']) ?? false,
      createdAt: asEpochMs(map['createdAt']),
      createdBy: asString(map['createdBy']),
      workDir: asString(map['workDir']),
    );
  }

  final String id;
  final String name;

  final String role;
  final String instructions;

  final String? color;

  final String? shape;

  final String? imageRef;

  final String? model;
  final String? appliedModel;
  final String? effort;

  final String sessionId;
  final List<String> parts;

  final bool waiting;
  final DateTime? createdAt;
  final String? createdBy;
  final String? workDir;

  String get ink => dsBotIsColor(color) ? dsBotCurrentColor(color!) : dsBotDefaultColor(id);

  String? get modelRef => model ?? appliedModel;
}

class DsBotRoom {
  const DsBotRoom({
    required this.id,
    required this.name,
    this.members = const [],
    this.admin,
    this.mode = 'admin',
    this.relayLimit,
    this.relayLimitDefault,
    this.pausedCallIds = const [],
    this.notice = '',
    this.preview,
    this.createdAt,
    this.workDir,
    this.parts = const [],
  });

  factory DsBotRoom.fromJson(Object? json) {
    final map = asMapOrEmpty(json);
    return DsBotRoom(
      id: asString(map['id']) ?? '',
      name: asString(map['name']) ?? '',
      members: asStringList(map['members']),
      admin: asString(map['admin']),
      mode: asString(map['mode']) ?? 'admin',
      relayLimit: asInt(map['relayLimit']),
      relayLimitDefault: asInt(map['relayLimitDefault']),
      pausedCallIds: [
        for (final entry in asListOrEmpty(map['paused']))
          if (asString(asMapOrEmpty(entry)['id']) case final id? when id.isNotEmpty) id,
      ],
      notice: asString(map['notice']) ?? '',
      preview: asString(map['preview']),
      createdAt: asEpochMs(map['createdAt']),
      workDir: asString(map['workDir']),
      parts: asStringList(map['parts']),
    );
  }

  final String id;
  final String name;
  final List<String> members;
  final String? admin;

  final String mode;

  final int? relayLimit;
  final int? relayLimitDefault;

  final List<String> pausedCallIds;
  bool get paused => pausedCallIds.isNotEmpty;

  final String notice;

  final String? preview;
  final DateTime? createdAt;
  final String? workDir;

  final List<String> parts;

  bool get adminFirst => mode != 'everyone';
}

class DsBotOption {
  const DsBotOption(this.label, [this.description]);
  final String label;
  final String? description;
}

class DsBotQuestion {
  const DsBotQuestion({
    required this.id,
    required this.question,
    this.detail,
    this.options = const [],
    this.multiSelect = false,
    this.allowCustom = false,
    this.askedAt,
  });

  factory DsBotQuestion.fromJson(Object? json) {
    final map = asMapOrEmpty(json);
    return DsBotQuestion(
      id: asString(map['id']) ?? '',
      question: asString(map['question']) ?? '',
      detail: asString(map['detail']),
      options: [
        for (final option in asListOrEmpty(map['options']))
          if (asString(asMapOrEmpty(option)['label']) case final label?)
            DsBotOption(label, asString(asMapOrEmpty(option)['description'])),
      ],
      multiSelect: asBool(map['multiSelect']) ?? false,
      allowCustom: asBool(map['allowCustom']) ?? false,
      askedAt: asEpochMs(map['askedAt']),
    );
  }

  final String id;
  final String question;
  final String? detail;
  final List<DsBotOption> options;
  final bool multiSelect;
  final bool allowCustom;
  final DateTime? askedAt;
}

class DsBotViewCard {
  const DsBotViewCard({required this.id, required this.title, required this.view, this.askedAt});

  factory DsBotViewCard.fromJson(Object? json) {
    final map = asMapOrEmpty(json);
    return DsBotViewCard(
      id: asString(map['id']) ?? '',
      title: asString(map['title']) ?? '',
      view: asMapOrEmpty(map['view']),
      askedAt: asEpochMs(map['askedAt']),
    );
  }

  final String id;
  final String title;
  final JsonMap view;
  final DateTime? askedAt;
}

class DsBotModel {
  const DsBotModel({required this.ref, required this.name, this.providerName = '', this.needsKey = false});

  factory DsBotModel.fromJson(Object? json) {
    final map = asMapOrEmpty(json);
    return DsBotModel(
      ref: asString(map['ref']) ?? '',
      name: asString(map['name']) ?? asString(map['id']) ?? '',
      providerName: asString(map['providerName']) ?? '',
      needsKey: asBool(map['needsKey']) ?? false,
    );
  }

  final String ref;
  final String name;
  final String providerName;
  final bool needsKey;
}

class DsBotWork {
  const DsBotWork({
    this.botId,
    this.since,
    this.tool,
    this.note,
    this.target,
    this.roomId,
    this.switching = false,
    this.speaking = false,
  });

  factory DsBotWork.fromJson(Object? json, {String? botId}) {
    final map = asMapOrEmpty(json);
    return DsBotWork(
      botId: asString(map['botId']) ?? botId,
      since: asEpochMs(map['since']),
      tool: asString(map['tool']),
      note: asString(map['note']),
      target: asString(map['target']),
      roomId: asString(map['roomId']),
      switching: asBool(map['switching']) ?? false,
      speaking: asBool(map['speaking']) ?? false,
    );
  }

  final String? botId;
  final DateTime? since;
  final String? tool;

  final String? note;

  final String? target;
  final String? roomId;

  final bool switching;

  final bool speaking;
}

class DsBotApproval {
  const DsBotApproval({
    required this.id,
    required this.sessionId,
    required this.botId,
    this.roomId,
    this.tool = '',
    this.reason = '',
    this.at,
    this.answerable = false,
  });

  factory DsBotApproval.fromJson(Object? json) {
    final map = asMapOrEmpty(json);
    return DsBotApproval(
      id: asString(map['id']) ?? '',
      sessionId: asString(map['sessionId']) ?? '',
      botId: asString(map['botId']) ?? '',
      roomId: asString(map['roomId']),
      tool: asString(map['tool']) ?? '',
      reason: asString(map['reason']) ?? '',
      at: asEpochMs(map['at']),
      answerable: asBool(map['answerable']) ?? false,
    );
  }

  final String id;
  final String sessionId;
  final String botId;
  final String? roomId;
  final String tool;
  final String reason;
  final DateTime? at;
  final bool answerable;
}

class DsBotLive {
  const DsBotLive({
    this.activity = const {},
    this.bots = const {},
    this.rooms = const {},
    this.approvals = const [],
    this.memoryReviews = 0,
  });

  factory DsBotLive.fromJson(JsonMap map) {
    final work = asMapOrEmpty(map['work']);
    return DsBotLive(
      activity: {
        for (final entry in asMapOrEmpty(map['activity']).entries)
          if (entry.value is String) entry.key: entry.value! as String,
      },
      bots: {
        for (final entry in asMapOrEmpty(work['bots']).entries)
          entry.key: DsBotWork.fromJson(entry.value, botId: entry.key),
      },
      rooms: {
        for (final entry in asMapOrEmpty(work['rooms']).entries)
          entry.key: [for (final item in asListOrEmpty(entry.value)) DsBotWork.fromJson(item)],
      },
      approvals: [for (final item in asListOrEmpty(work['approvals'])) DsBotApproval.fromJson(item)],
      memoryReviews: asInt(map['memoryReviews']) ?? 0,
    );
  }

  final Map<String, String> activity;

  final Map<String, DsBotWork> bots;

  final Map<String, List<DsBotWork>> rooms;
  final List<DsBotApproval> approvals;
  final int memoryReviews;

  bool isWorking(String botId) => bots.containsKey(botId);
}

class DsBotTeam {
  const DsBotTeam({
    required this.revision,
    this.mainBotIds = const [],
    this.bots = const [],
    this.rooms = const [],
    this.questions = const {},
    this.views = const {},
    this.models = const [],
    this.defaultModel,
    this.modelsKey,
    this.memory = true,
    this.readOnly,
  });

  factory DsBotTeam.fromJson(JsonMap map) => DsBotTeam(
    revision: asInt(map['revision']) ?? 0,
    mainBotIds: asStringList(map['mainBotIds']),
    bots: [for (final bot in asListOrEmpty(map['bots'])) DsBot.fromJson(bot)],
    rooms: [for (final room in asListOrEmpty(map['rooms'])) DsBotRoom.fromJson(room)],
    questions: {
      for (final entry in asMapOrEmpty(map['questions']).entries) entry.key: DsBotQuestion.fromJson(entry.value),
    },
    views: {for (final entry in asMapOrEmpty(map['views']).entries) entry.key: DsBotViewCard.fromJson(entry.value)},
    models: [for (final model in asListOrEmpty(map['models'])) DsBotModel.fromJson(model)],
    defaultModel: asString(map['defaultModel']),
    modelsKey: asString(map['modelsKey']),
    memory: asBool(map['memory']) ?? true,
    readOnly: asString(map['readOnly']),
  );

  final int revision;
  final List<String> mainBotIds;
  final List<DsBot> bots;
  final List<DsBotRoom> rooms;

  final Map<String, DsBotQuestion> questions;
  final Map<String, DsBotViewCard> views;
  final List<DsBotModel> models;
  final String? defaultModel;
  final String? modelsKey;
  final bool memory;
  final String? readOnly;

  DsBot? bot(String? id) {
    if (id == null) return null;
    for (final bot in bots) {
      if (bot.id == id) return bot;
    }
    return null;
  }

  DsBotRoom? room(String? id) {
    if (id == null) return null;
    for (final room in rooms) {
      if (room.id == id) return room;
    }
    return null;
  }

  bool isMain(String id) => mainBotIds.contains(id);

  DsBot? botOfSession(String sessionId) {
    for (final bot in bots) {
      if (bot.id == sessionId || bot.sessionId == sessionId || bot.parts.contains(sessionId)) return bot;
    }
    return null;
  }

  Set<String> get sessionIds => {
    for (final bot in bots) ...[bot.id, bot.sessionId, ...bot.parts],
    for (final room in rooms) ...[room.id, ...room.parts],
  };

  DsBotQuestion? questionOf(DsBot bot) => questions[bot.sessionId] ?? questions[bot.id];
  DsBotViewCard? viewOf(DsBot bot) => views[bot.sessionId] ?? views[bot.id];
}

class DsBotState {
  const DsBotState({required this.revision, required this.live, this.team});

  factory DsBotState.fromJson(Object? json) {
    final map = asMapOrEmpty(json);
    final unchanged = asBool(map['unchanged']) ?? false;
    return DsBotState(
      revision: asInt(map['revision']) ?? 0,
      live: DsBotLive.fromJson(map),
      team: unchanged ? null : DsBotTeam.fromJson(map),
    );
  }

  final int revision;
  final DsBotLive live;

  final DsBotTeam? team;
}

class DsBotLongText {
  const DsBotLongText(this.length, this.file);
  final int length;
  final JsonMap file;
}

class DsBotFileText {
  const DsBotFileText(this.text, {this.whole});

  factory DsBotFileText.fromJson(Object? value) {
    if (value is String) return DsBotFileText(value);
    final map = asMapOrEmpty(value);
    final text = map['text'];
    if (text is! String) throw const FormatException('DS Bot file-text response has no text');
    return DsBotFileText(text, whole: asBool(map['whole']));
  }

  final String text;
  final bool? whole;
}

enum DsBotItemKind { user, bot, event, answer, divider, unknown }

class DsBotItem {
  const DsBotItem({
    required this.kind,
    this.id,
    this.text = '',
    this.time,
    this.botId,
    this.name,
    this.color,
    this.event,
    this.code,
    this.role,
    this.roomId,
    this.images = 0,
    this.duration,
    this.live = false,
    this.whole,
  });

  factory DsBotItem.fromJson(Object? json) {
    final map = asMapOrEmpty(json);
    final whole = asMap(map['whole']);
    return DsBotItem(
      kind: switch (asString(map['kind'])) {
        'user' => DsBotItemKind.user,
        'bot' => DsBotItemKind.bot,
        'event' => DsBotItemKind.event,
        'answer' => DsBotItemKind.answer,
        'divider' => DsBotItemKind.divider,
        _ => DsBotItemKind.unknown,
      },
      id: asString(map['id']),
      text: asString(map['text']) ?? '',
      time: asEpochMs(map['time']),
      botId: asString(map['botId']),
      name: asString(map['name']),
      color: asString(map['color']),
      event: asString(map['event']),
      code: asString(map['code']),
      role: asString(map['role']),
      roomId: asString(map['roomId']),
      images: asInt(map['images']) ?? 0,
      duration: asInt(map['duration']) == null ? null : Duration(milliseconds: asInt(map['duration'])!),
      live: asBool(map['live']) ?? false,
      whole: whole == null ? null : DsBotLongText(asInt(whole['length']) ?? 0, asMapOrEmpty(whole['file'])),
    );
  }

  final DsBotItemKind kind;

  final String? id;
  final String text;
  final DateTime? time;
  final String? botId;
  final String? name;
  final String? color;

  final String? event;
  final String? code;

  final String? role;
  final String? roomId;
  final int images;
  final Duration? duration;

  final bool live;
  final DsBotLongText? whole;

  bool sameAs(DsBotItem other) =>
      id != null && other.id != null ? id == other.id : kind == other.kind && time == other.time && text == other.text;
}

class DsBotChatPage {
  const DsBotChatPage({required this.sessionId, required this.items, this.cursor});

  factory DsBotChatPage.fromJson(Object? json) {
    final map = asMapOrEmpty(json);
    return DsBotChatPage(
      sessionId: asString(map['sessionId']) ?? '',
      items: [for (final item in asListOrEmpty(map['items'])) DsBotItem.fromJson(item)],
      cursor: map['cursor'],
    );
  }

  final String sessionId;
  final List<DsBotItem> items;

  final Object? cursor;
}

class DsBotRoomPage {
  const DsBotRoomPage({required this.roomId, required this.items, this.cursor, this.running = false, this.speaking});

  factory DsBotRoomPage.fromJson(Object? json) {
    final map = asMapOrEmpty(json);
    return DsBotRoomPage(
      roomId: asString(map['roomId']) ?? '',
      items: [for (final item in asListOrEmpty(map['items'])) DsBotItem.fromJson(item)],
      cursor: map['cursor'],
      running: asBool(map['running']) ?? false,
      speaking: asString(map['speaking']),
    );
  }

  final String roomId;
  final List<DsBotItem> items;
  final Object? cursor;

  final bool running;

  final String? speaking;
}

abstract final class DsBotNoticeKind {
  static const message = 'message';
  static const group = 'group';
  static const done = 'done';
  static const question = 'question';
  static const view = 'view';
  static const approval = 'approval';

  static bool attention(String kind) => kind == question || kind == view || kind == approval;
}

class DsBotNotice {
  const DsBotNotice({
    required this.seq,
    required this.kind,
    required this.botId,
    this.name = '',
    this.roomId,
    this.title,
    this.sessionId,
    this.text = '',
    this.time,
  });

  factory DsBotNotice.fromJson(Object? json) {
    final map = asMapOrEmpty(json);
    return DsBotNotice(
      seq: asInt(map['seq']) ?? 0,
      kind: asString(map['kind']) ?? '',
      botId: asString(map['botId']) ?? '',
      name: asString(map['name']) ?? '',
      roomId: asString(map['roomId']),
      title: asString(map['title']),
      sessionId: asString(map['sessionId']),
      text: asString(map['text']) ?? '',
      time: asEpochMs(map['time']),
    );
  }

  final int seq;
  final String kind;
  final String botId;

  final String name;
  final String? roomId;

  final String? title;
  final String? sessionId;
  final String text;
  final DateTime? time;

  String get conversationId => roomId ?? botId;
}

class DsBotNotices {
  const DsBotNotices({required this.boot, required this.seq, required this.reset, required this.notices});

  factory DsBotNotices.fromJson(Object? json) {
    final map = asMapOrEmpty(json);
    return DsBotNotices(
      boot: asString(map['boot']) ?? '',
      seq: asInt(map['seq']) ?? 0,
      reset: asBool(map['reset']) ?? false,
      notices: [for (final notice in asListOrEmpty(map['notices'])) DsBotNotice.fromJson(notice)],
    );
  }

  final String boot;
  final int seq;

  final bool reset;
  final List<DsBotNotice> notices;
}

class DsBotMemoryEntry {
  const DsBotMemoryEntry({required this.scope, required this.text, this.topic, this.added, this.by, this.source});

  factory DsBotMemoryEntry.fromJson(Object? json) {
    final map = asMapOrEmpty(json);
    return DsBotMemoryEntry(
      scope: asString(map['scope']) ?? 'own',
      text: asString(map['text']) ?? '',
      topic: asString(map['topic']),
      added: asString(map['added']),
      by: asString(map['by']),
      source: asString(map['source']),
    );
  }

  final String scope;
  final String text;
  final String? topic;

  final String? added;

  final String? by;
  final String? source;
}

class DsBotMemoryView {
  const DsBotMemoryView({required this.entries, this.summary, this.summarizing = false, this.error});

  factory DsBotMemoryView.fromJson(Object? json) {
    final map = asMapOrEmpty(json);
    return DsBotMemoryView(
      entries: [for (final entry in asListOrEmpty(map['entries'])) DsBotMemoryEntry.fromJson(entry)],
      summary: asString(asMapOrEmpty(map['summary'])['text']),
      summarizing: asBool(map['summarizing']) ?? false,
      error: asString(map['error']),
    );
  }

  final List<DsBotMemoryEntry> entries;
  final String? summary;
  final bool summarizing;
  final String? error;
}

class DsBotUsageTotals {
  const DsBotUsageTotals({this.input = 0, this.cacheRead = 0, this.cacheWrite = 0, this.output = 0, this.calls = 0});

  factory DsBotUsageTotals.fromJson(Object? json) {
    final map = asMapOrEmpty(json);
    int read(String key) => asNum(map[key])?.toInt() ?? 0;
    return DsBotUsageTotals(
      input: read('input'),
      cacheRead: read('cacheRead'),
      cacheWrite: read('cacheWrite'),
      output: read('output'),
      calls: read('calls'),
    );
  }

  final int input;
  final int cacheRead;
  final int cacheWrite;
  final int output;
  final int calls;

  int get total => input + cacheRead + cacheWrite + output;
}

class DsBotUsageSummary {
  const DsBotUsageSummary({
    this.day = const DsBotUsageTotals(),
    this.week = const DsBotUsageTotals(),
    this.month = const DsBotUsageTotals(),
    this.models = const [],
    this.scanning = false,
  });

  factory DsBotUsageSummary.fromJson(Object? json) {
    final map = asMapOrEmpty(json);
    return DsBotUsageSummary(
      scanning: asBool(map['scanning']) ?? false,
      day: DsBotUsageTotals.fromJson(map['day']),
      week: DsBotUsageTotals.fromJson(map['week']),
      month: DsBotUsageTotals.fromJson(map['month']),
      models: [
        for (final model in asListOrEmpty(map['models']))
          (
            key: asString(asMapOrEmpty(model)['key']) ?? '',
            name: asString(asMapOrEmpty(model)['name']) ?? '',
            totals: DsBotUsageTotals.fromJson(model),
          ),
      ],
    );
  }

  final bool scanning;

  final DsBotUsageTotals day;
  final DsBotUsageTotals week;
  final DsBotUsageTotals month;

  final List<({String key, String name, DsBotUsageTotals totals})> models;
}


sealed class DsBotFeedEvent {
  const DsBotFeedEvent();

  static DsBotFeedEvent parse(DsBotSseEvent raw) {
    final data = asMapOrEmpty(raw.data);
    switch (raw.event) {
      case 'hello':
        return DsBotFeedHello(
          revision: asInt(data['revision']) ?? 0,
          api: asInt(data['api']),
          boot: asString(data['boot']),
          seq: asInt(data['seq']),
        );
      case 'revision':
        return DsBotFeedRevision(asInt(data['revision']) ?? 0);
      case 'live':
        return const DsBotFeedLive();
      case 'message':
        return DsBotFeedMessage(
          botId: asString(data['botId']) ?? '',
          sessionId: asString(data['sessionId']) ?? '',
          item: DsBotItem.fromJson(data['item']),
        );
      case 'stream':
        return DsBotFeedStream(
          botId: asString(data['botId']) ?? '',
          sessionId: asString(data['sessionId']) ?? '',
          attemptId: asString(data['attemptId']) ?? '',
          phase: asString(data['phase']),
          text: asString(data['text']),
        );
      case 'notice':
        return DsBotFeedNotice(DsBotNotice.fromJson(data));
      case 'room':
        return DsBotFeedRoom(asString(data['roomId']) ?? '');
      default:
        return DsBotFeedOther(raw.event, raw.data);
    }
  }
}

final class DsBotFeedHello extends DsBotFeedEvent {
  const DsBotFeedHello({required this.revision, this.api, this.boot, this.seq});
  final int revision;

  final int? api;
  final String? boot;
  final int? seq;
}

final class DsBotFeedRevision extends DsBotFeedEvent {
  const DsBotFeedRevision(this.revision);
  final int revision;
}

final class DsBotFeedLive extends DsBotFeedEvent {
  const DsBotFeedLive();
}

final class DsBotFeedMessage extends DsBotFeedEvent {
  const DsBotFeedMessage({required this.botId, required this.sessionId, required this.item});
  final String botId;
  final String sessionId;
  final DsBotItem item;
}

final class DsBotFeedStream extends DsBotFeedEvent {
  const DsBotFeedStream({required this.botId, required this.sessionId, required this.attemptId, this.phase, this.text});
  final String botId;
  final String sessionId;
  final String attemptId;
  final String? phase;
  final String? text;
}

final class DsBotFeedNotice extends DsBotFeedEvent {
  const DsBotFeedNotice(this.notice);
  final DsBotNotice notice;
}

final class DsBotFeedRoom extends DsBotFeedEvent {
  const DsBotFeedRoom(this.roomId);
  final String roomId;
}

final class DsBotFeedLost extends DsBotFeedEvent {
  const DsBotFeedLost(this.error);
  final Object? error;
}

final class DsBotFeedOther extends DsBotFeedEvent {
  const DsBotFeedOther(this.event, this.data);
  final String event;
  final Object? data;
}

class DsBotFeed {
  DsBotFeed(this._transport, {this.backoff = defaultBackoff});

  static const defaultBackoff = [
    Duration(milliseconds: 500),
    Duration(seconds: 1),
    Duration(seconds: 2),
    Duration(seconds: 5),
    Duration(seconds: 10),
  ];

  final DsBotTransport _transport;
  final List<Duration> backoff;
  final _events = StreamController<DsBotFeedEvent>.broadcast();
  StreamSubscription<DsBotSseEvent>? _link;
  Timer? _retry;
  int _failures = 0;
  bool _running = false;
  bool _connected = false;

  Stream<DsBotFeedEvent> get events => _events.stream;

  bool get connected => _connected;

  void start() {
    if (_running) return;
    _running = true;
    _connect();
  }

  void kick() {
    if (!_running || _link != null) return;
    _retry?.cancel();
    _failures = 0;
    _connect();
  }

  void _connect() {
    if (!_running) return;
    _retry?.cancel();
    _link = _transport.openFeed().listen(
      (raw) {
        final event = DsBotFeedEvent.parse(raw);
        if (event is DsBotFeedHello) {
          _failures = 0;
          _connected = true;
        }
        _events.add(event);
      },
      onError: (Object error) => _lost(error),
      onDone: () => _lost(null),
      cancelOnError: true,
    );
  }

  void _lost(Object? error) {
    _link = null;
    final was = _connected;
    _connected = false;
    if (!_running) return;
    if (was || error != null) _events.add(DsBotFeedLost(error));
    final delay = backoff[math.min(_failures, backoff.length - 1)];
    _failures += 1;
    _retry = Timer(delay, _connect);
  }

  Future<void> close() async {
    _running = false;
    _connected = false;
    _retry?.cancel();
    await _link?.cancel();
    _link = null;
    await _events.close();
  }
}


class DsBotFolders {
  DsBotFolders.fromJson(Object? value) {
    final map = asMapOrEmpty(value);
    team = asString(map['team']);
    final items = map['folders'];
    folders = [
      if (items is List)
        for (final item in items)
          if (asString(asMapOrEmpty(item)['path']) case final String path when path.isNotEmpty)
            (path: path, title: asString(asMapOrEmpty(item)['title']) ?? path),
    ];
  }

  late final String? team;
  late final List<({String path, String title})> folders;
}

class DsBotApi {
  DsBotApi(this.transport);

  static DsBotApi? of(DshClient client) {
    final carrier = client.carrier;
    if (carrier is DshHttpCarrier) return DsBotApi(DsBotHttpTransport(carrier.connection));
    if (DsBotRpcTransport.reachable(client)) return DsBotApi(DsBotRpcTransport(client));
    return null;
  }

  static const supportedApi = [1];

  final DsBotTransport transport;

  Future<Object?> call(String endpoint, [Map<String, Object?> payload = const {}, Duration? timeout]) =>
      transport.call(endpoint, payload, timeout: timeout);

  DsBotFeed feed({List<Duration> backoff = DsBotFeed.defaultBackoff}) => DsBotFeed(transport, backoff: backoff);

  Future<DsBotHello> hello({String client = 'pua', String? version, String platform = 'android'}) async =>
      DsBotHello.fromJson(
        await call('hello', {
          'client': {'name': client, 'version': ?version, 'platform': platform},
          'api': supportedApi,
        }),
      );

  Future<DsBotState> state({int? since, String? modelsKey, String locale = 'zh-CN'}) async => DsBotState.fromJson(
    await call('state', {'since': ?since, 'models': ?modelsKey, 'locale': locale, 'avatars': 'ref'}),
  );

  Future<({String? ref, String? image})> avatar(String botId) async {
    final map = asMapOrEmpty(await call('avatar', {'botId': botId}));
    return (ref: asString(map['ref']), image: asString(map['image']));
  }

  Future<DsBotChatPage> chat(String botId, {Object? cursor}) async =>
      DsBotChatPage.fromJson(await call('chat', {'botId': botId, 'cursor': ?cursor}));

  Future<DsBotRoomPage> roomChat(String roomId, {Object? cursor}) async =>
      DsBotRoomPage.fromJson(await call('room-chat', {'roomId': roomId, 'cursor': ?cursor}));

  Future<void> send(String conversationId, String text) =>
      call('send', {'sessionId': conversationId, 'text': text}, const Duration(seconds: 40));

  Future<DsBotFileText> readFileText(DsBotLongText long) async =>
      DsBotFileText.fromJson(await call('file-text', {'file': long.file}));

  Future<String> fileText(DsBotLongText long) async {
    final value = await call('file-text', {'file': long.file});
    return asString(asMapOrEmpty(value)['text']) ?? asString(value) ?? '';
  }

  Future<DsBot> duplicateBot(String id) async => DsBot.fromJson(await call('duplicate-bot', {'id': id}));

  Future<DsBot> createBot({
    required String name,
    String? role,
    String? instructions,
    String? color,
    String? model,
    String? effort,
    String? brief,
  }) async => DsBot.fromJson(
    await call('create-bot', {
      'name': name,
      'role': ?role,
      'instructions': ?instructions,
      'color': ?color,
      'model': ?model,
      'effort': ?effort,
      'brief': ?brief,
    }),
  );

  Future<void> updateBot(
    String id, {
    String? name,
    String? role,
    String? instructions,
    String? color,
    String? model,
    String? effort,
  }) => call('update-bot', {
    'id': id,
    'name': ?name,
    'role': ?role,
    'instructions': ?instructions,
    'color': ?color,
    'model': ?model,
    'effort': ?effort,
  });

  Future<DsBotFolders> folders() async => DsBotFolders.fromJson(await call('folders'));

  Future<void> setBotWorkDir(String id, String path) => call('update-bot', {'id': id, 'workDir': path});

  Future<void> setRoomWorkDir(String id, String path) => call('update-room', {'id': id, 'workDir': path});

  Future<void> deleteBot(String id) => call('delete-bot', {'id': id});

  Future<void> setMain(String id, {required bool main}) => call('set-main', {'id': id, 'main': main});

  Future<DsBotRoom> createRoom({required List<String> members, String? name, String? admin, bool greet = true}) async =>
      DsBotRoom.fromJson(
        await call('create-room', {'members': members, 'name': ?name, 'admin': ?admin, 'greet': greet}),
      );

  Future<void> updateRoom(
    String id, {
    String? name,
    String? notice,
    String? mode,
    String? admin,
    List<String>? add,
    List<String>? remove,
  }) => call('update-room', {
    'id': id,
    'name': ?name,
    'notice': ?notice,
    'mode': ?mode,
    'admin': ?admin,
    'add': ?add,
    'remove': ?remove,
  });

  Future<void> setRoomRelayLimit(String roomId, int? limit) {
    if (limit != null && (limit < 1 || limit > 200)) {
      throw RangeError.range(limit, 1, 200, 'limit');
    }
    return call('update-room', {'id': roomId, 'relayLimit': limit});
  }

  Future<void> deleteRoom(String id) => call('delete-room', {'id': id});

  Future<void> continueRoom(String roomId) => call('room-continue', {'roomId': roomId});

  Future<bool> stopMemberWork(String roomId, String botId) async =>
      asBool(await call('stop-member-work', {'roomId': roomId, 'botId': botId})) ?? false;

  Future<void> answerApproval(String id, {required bool allow}) =>
      call('approval-answer', {'id': id, 'choice': allow ? 'allow' : 'reject'});

  Future<void> answerQuestion(DsBot bot, DsBotQuestion question, {List<String> selected = const [], String? custom}) =>
      call('answer-question', {
        'sessionId': bot.sessionId,
        'questionId': question.id,
        'answer': {'selected': selected, 'custom': ?custom},
      });

  Future<void> dismissQuestion(DsBot bot) => call('dismiss-question', {'sessionId': bot.sessionId});

  Future<void> answerView(DsBot bot, DsBotViewCard view, String action, Map<String, Object?> values) =>
      call('view-reply', {'sessionId': bot.sessionId, 'viewId': view.id, 'action': action, 'values': values});

  Future<void> dismissView(DsBot bot) => call('dismiss-view', {'sessionId': bot.sessionId});

  Future<DsBotMemoryView> memory({String? botId, String? roomId}) async =>
      DsBotMemoryView.fromJson(await call('memory-view', _target(botId, roomId)));

  Future<DsBotMemoryView> forgetMemory(DsBotMemoryEntry entry, {String? botId, String? roomId}) async =>
      DsBotMemoryView.fromJson(
        await call('memory-forget', {
          ..._target(botId, roomId),
          'scope': entry.scope,
          'topic': entry.topic,
          'text': entry.text,
        }),
      );

  Future<DsBotMemoryView> editMemory(DsBotMemoryEntry entry, String next, {String? botId, String? roomId}) async =>
      DsBotMemoryView.fromJson(
        await call('memory-edit', {
          ..._target(botId, roomId),
          'scope': entry.scope,
          'topic': entry.topic,
          'text': entry.text,
          'next': next,
        }),
      );

  Future<DsBotMemoryView> addMemory(String text, {String? botId, String? roomId, String? scope}) async =>
      DsBotMemoryView.fromJson(await call('memory-add', {..._target(botId, roomId), 'scope': ?scope, 'text': text}));

  Future<DsBotUsageSummary> usageSummary(String botId, {String? timeZone}) async =>
      DsBotUsageSummary.fromJson(await call('usage-summary', {'botId': botId, 'timeZone': ?timeZone}));

  Future<DsBotNotices> notices({String? boot, int? since}) async =>
      DsBotNotices.fromJson(await call('notices', {'boot': ?boot, 'since': ?since}));

  Map<String, Object?> _target(String? botId, String? roomId) =>
      roomId != null ? {'roomId': roomId} : {'botId': botId ?? ''};

  Future<void> close() => transport.close();
}


const Map<String, (int, int)> dsBotInks = {
  'deepseek': (0xFF4D6BFE, 0xFF6A84FF),
  'charcoal': (0xFF141416, 0xFFF1F2F4),
  'graphite': (0xFF2D2D2D, 0xFFD6D6DA),
  'rose': (0xFFEC2F6B, 0xFFFF5A7A),
  'sky': (0xFF0AA8D6, 0xFF2EE6E0),
  'tangerine': (0xFFFF6900, 0xFFFF8A2E),
  'cobalt': (0xFF082DFF, 0xFF5C78FF),
  'black': (0xFF000000, 0xFFFFFFFF),
  'brown': (0xFFA27952, 0xFF855C36),
  'red': (0xFFFF3E51, 0xFFE02135),
  'orange': (0xFFFF781C, 0xFFFF6700),
  'yellow': (0xFFFFAF38, 0xFFFF9800),
  'green': (0xFF00C972, 0xFF009957),
  'cyan': (0xFF1CC3B0, 0xFF00A592),
  'blue': (0xFF2A92FE, 0xFF0E74E0),
  'violet': (0xFFA97EFE, 0xFF804EE0),
  'magenta': (0xFFFF5EB1, 0xFFE02A88),
  'gray': (0xFF959595, 0xFF777777),
  'aurora': (0xFF00B8D4, 0xFF2EE6E0),
};

const dsBotPickerColors = ['red', 'orange', 'yellow', 'green', 'cyan', 'blue', 'violet', 'magenta', 'gray', 'deepseek'];

const _legacyInks = {
  'kimi': 'charcoal',
  'zai': 'graphite',
  'minimax': 'rose',
  'stepfun': 'sky',
  'mimo': 'tangerine',
  'qwen': 'cobalt',
};
const _defaultColors = ['red', 'orange', 'yellow', 'green', 'cyan', 'blue', 'violet', 'magenta'];
final _hex = RegExp(r'^#[0-9a-fA-F]{6}$');

String dsBotCurrentColor(String color) => _legacyInks[color] ?? color;

bool dsBotIsColor(String? color) =>
    color != null && (_hex.hasMatch(color) || dsBotInks.containsKey(dsBotCurrentColor(color)));

int dsBotInkArgb(String color, {required bool dark}) {
  if (_hex.hasMatch(color)) return 0xFF000000 | int.parse(color.substring(1), radix: 16);
  final ink = dsBotInks[dsBotCurrentColor(color)] ?? dsBotInks['gray']!;
  return dark ? ink.$2 : ink.$1;
}

int _u32(int value) => value & 0xFFFFFFFF;

int _imul(int a, int b) {
  final ah = (a >> 16) & 0xFFFF, al = a & 0xFFFF;
  final bh = (b >> 16) & 0xFFFF, bl = b & 0xFFFF;
  return _u32(al * bl + _u32((ah * bl + al * bh) << 16));
}

int dsBotFnv1a(String text) {
  var value = 2166136261;
  for (final unit in text.codeUnits) {
    value = _imul(_u32(value ^ unit), 16777619);
  }
  return value;
}

String dsBotDefaultColor(String id) {
  final t = _u32(dsBotFnv1a(id) + 1831565813);
  var n = _imul(t ^ (t >> 15), 1 | t);
  n = _u32(_u32(n + _imul(n ^ (n >> 7), 61 | n)) ^ n);
  final unit = _u32(n ^ (n >> 14)) / 4294967296;
  return _defaultColors[(unit * _defaultColors.length).floor()];
}
