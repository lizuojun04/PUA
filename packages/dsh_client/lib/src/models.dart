library;

import 'dart:convert';

import 'json.dart';


sealed class Part {
  const Part();

  static Part fromJson(Object? json) {
    final map = asMapOrEmpty(json);
    final type = asString(map['type']) ?? '';
    switch (type) {
      case 'text':
        return TextPart(asString(map['text']) ?? '');
      case 'reasoning':
        return ReasoningPart(asString(map['text']) ?? '');
      case 'image':
        return ImagePart(ImageAttachment.fromJson(map['attachment']), offloaded: map['offloaded'] == true);
      case 'file':
        return FilePart(FileAttachment.fromJson(map['attachment']));
      case 'tool-call':
        return ToolCallPart(
          id: asString(map['id']) ?? '',
          name: asString(map['name']) ?? '',
          arguments: asString(map['arguments']) ?? '',
        );
      default:
        return UnknownPart(type, map);
    }
  }

  static List<Part> listFromJson(Object? json) => asListOrEmpty(json).map(Part.fromJson).toList(growable: false);
}

final class TextPart extends Part {
  const TextPart(this.text);
  final String text;
}

final class ReasoningPart extends Part {
  const ReasoningPart(this.text);
  final String text;
}

final class ImagePart extends Part {
  const ImagePart(this.attachment, {this.offloaded = false});
  final ImageAttachment attachment;

  final bool offloaded;
}

final class FilePart extends Part {
  const FilePart(this.attachment);
  final FileAttachment attachment;
}

final class ToolCallPart extends Part {
  const ToolCallPart({required this.id, required this.name, required this.arguments});
  final String id;
  final String name;
  final String arguments;

  Map<String, Object?>? get decodedArguments => asMap(tryDecodeJson(arguments));
}

final class UnknownPart extends Part {
  const UnknownPart(this.type, this.raw);
  final String type;
  final Map<String, Object?> raw;
}

class ImageAttachment {
  const ImageAttachment({
    required this.attachmentId,
    required this.mediaType,
    this.bytes,
    this.width,
    this.height,
    this.name,
    this.raw = const {},
  });

  factory ImageAttachment.fromJson(Object? json) {
    final map = asMapOrEmpty(json);
    return ImageAttachment(
      attachmentId: asString(map['attachmentId']) ?? '',
      mediaType: asString(map['mediaType']) ?? 'application/octet-stream',
      bytes: asInt(map['bytes']),
      width: asInt(map['width']),
      height: asInt(map['height']),
      name: asString(map['name']),
      raw: map,
    );
  }

  final String attachmentId;
  final String mediaType;
  final int? bytes;
  final int? width;
  final int? height;
  final String? name;
  final Map<String, Object?> raw;

  Map<String, Object?> toJson() => {
    'attachmentId': attachmentId,
    'mediaType': mediaType,
    'bytes': ?bytes,
    'width': ?width,
    'height': ?height,
    'name': ?name,
  };

  @override
  bool operator ==(Object other) =>
      other is ImageAttachment &&
      attachmentId == other.attachmentId &&
      mediaType == other.mediaType &&
      bytes == other.bytes &&
      width == other.width &&
      height == other.height &&
      name == other.name;

  @override
  int get hashCode => Object.hash(attachmentId, mediaType, bytes, width, height, name);
}

class FileAttachment {
  const FileAttachment({this.attachmentId, this.name, this.bytes, this.raw = const {}});

  factory FileAttachment.fromJson(Object? json) {
    final map = asMapOrEmpty(json);
    return FileAttachment(
      attachmentId: asString(map['attachmentId']),
      name: asString(map['name']),
      bytes: asInt(map['bytes']),
      raw: map,
    );
  }

  final String? attachmentId;
  final String? name;
  final int? bytes;
  final Map<String, Object?> raw;
}

enum MessageRole {
  system,
  developer,
  user,
  assistant,
  tool,
  unknown;

  static MessageRole parse(Object? value) => switch (value) {
    'system' => system,
    'developer' => developer,
    'user' => user,
    'assistant' => assistant,
    'tool' => tool,
    _ => unknown,
  };
}

class MessageSource {
  const MessageSource(this.kind, this.raw);

  factory MessageSource.fromJson(Object? json) {
    final map = asMapOrEmpty(json);
    return MessageSource(asString(map['kind']) ?? 'unknown', map);
  }

  final String kind;
  final Map<String, Object?> raw;

  bool get isHuman => kind == 'user';

  String? get requestId => asString(raw['rpcId']);
  String? get provider => asString(raw['provider']);
  String? get model => asString(raw['model']);
}

class Message {
  const Message({
    required this.id,
    required this.role,
    required this.parts,
    required this.source,
    this.toolCallId,
    this.isError = false,
    this.raw = const {},
  });

  factory Message.fromJson(Object? json) {
    final map = asMapOrEmpty(json);
    return Message(
      id: asString(map['id']) ?? '',
      role: MessageRole.parse(map['role']),
      parts: Part.listFromJson(map['content']),
      source: MessageSource.fromJson(map['source']),
      toolCallId: asString(map['toolCallId']),
      isError: map['isError'] == true,
      raw: map,
    );
  }

  final String id;
  final MessageRole role;
  final List<Part> parts;
  final MessageSource source;

  final String? toolCallId;
  final bool isError;
  final Map<String, Object?> raw;

  String get text => parts.whereType<TextPart>().map((p) => p.text).join();

  bool get isFinalAnswer {
    if (role != MessageRole.assistant || source.kind != 'model') return false;
    final replay = asMap(source.raw['replayState']);
    final response = asMap(replay?['response']);
    final blocks = asList(replay?['blocks']);
    if (response?['kind'] != 'pi-ai' || response?['version'] != 2 || blocks == null || blocks.length != parts.length) {
      return false;
    }
    for (var i = 0; i < parts.length; i++) {
      final part = parts[i];
      if (part is! TextPart || part.text.trim().isEmpty) continue;
      final block = asMap(blocks[i]);
      if (block?['type'] != 'text') continue;
      final signature = asString(block?['textSignature']);
      final metadata = signature == null ? null : asMap(tryDecodeJson(signature));
      if (metadata?['v'] == 1 &&
          metadata?['phase'] == 'final_answer' &&
          (asString(metadata?['id'])?.isNotEmpty ?? false)) {
        return true;
      }
    }
    return false;
  }

  String get reasoning => parts.whereType<ReasoningPart>().map((p) => p.text).join();

  List<ToolCallPart> get toolCalls => parts.whereType<ToolCallPart>().toList(growable: false);
}

class TokenUsage {
  const TokenUsage({
    required this.inputTokens,
    required this.outputTokens,
    this.totalTokens,
    this.cacheReadTokens,
    this.cacheWriteTokens,
    this.reasoningTokens,
  });

  static TokenUsage? fromJson(Object? json) {
    final map = asMap(json);
    if (map == null) return null;
    return TokenUsage(
      inputTokens: asInt(map['inputTokens']) ?? 0,
      outputTokens: asInt(map['outputTokens']) ?? 0,
      totalTokens: asInt(map['totalTokens']),
      cacheReadTokens: asInt(map['cacheReadTokens']),
      cacheWriteTokens: asInt(map['cacheWriteTokens']),
      reasoningTokens: asInt(map['reasoningTokens']),
    );
  }

  final int inputTokens;
  final int outputTokens;
  final int? totalTokens;
  final int? cacheReadTokens;
  final int? cacheWriteTokens;
  final int? reasoningTokens;
}

class LlmFailure {
  const LlmFailure({required this.message, required this.code, this.status, this.raw = const {}});

  static LlmFailure? fromJson(Object? json) {
    final map = asMap(json);
    if (map == null) return null;
    return LlmFailure(
      message: asString(map['message']) ?? '',
      code: asString(map['code']) ?? 'UNKNOWN',
      status: asInt(map['status']),
      raw: map,
    );
  }

  final String message;
  final String code;
  final int? status;
  final Map<String, Object?> raw;

  @override
  String toString() => '$code: $message';
}


sealed class StreamChunk {
  const StreamChunk();

  static StreamChunk fromJson(Object? json) {
    final map = asMapOrEmpty(json);
    final index = asInt(map['index']) ?? 0;
    switch (asString(map['type'])) {
      case 'block-start':
        return BlockStartChunk(index, asString(map['blockType']) ?? '');
      case 'text-delta':
        return TextDeltaChunk(index, asString(map['text']) ?? '');
      case 'reasoning-delta':
        return ReasoningDeltaChunk(index, asString(map['text']) ?? '');
      case 'tool-call-delta':
        return ToolCallDeltaChunk(
          index,
          id: asString(map['id']) ?? '',
          name: asString(map['name']),
          argumentsDelta: asString(map['argumentsDelta']) ?? '',
        );
      case 'block-end':
        return BlockEndChunk(index, Part.fromJson(map['block']));
      case 'usage':
        return UsageChunk(TokenUsage.fromJson(map['usage']) ?? const TokenUsage(inputTokens: 0, outputTokens: 0));
      case 'finish':
        final reason = asMapOrEmpty(map['reason']);
        return FinishChunk(asString(reason['kind']) ?? 'unknown', LlmFailure.fromJson(reason['failure']));
      default:
        return UnknownChunk(map);
    }
  }
}

final class BlockStartChunk extends StreamChunk {
  const BlockStartChunk(this.blockIndex, this.blockType);
  final int blockIndex;

  final String blockType;
}

final class TextDeltaChunk extends StreamChunk {
  const TextDeltaChunk(this.blockIndex, this.text);
  final int blockIndex;
  final String text;
}

final class ReasoningDeltaChunk extends StreamChunk {
  const ReasoningDeltaChunk(this.blockIndex, this.text);
  final int blockIndex;
  final String text;
}

final class ToolCallDeltaChunk extends StreamChunk {
  const ToolCallDeltaChunk(this.blockIndex, {required this.id, this.name, required this.argumentsDelta});
  final int blockIndex;
  final String id;
  final String? name;
  final String argumentsDelta;
}

final class BlockEndChunk extends StreamChunk {
  const BlockEndChunk(this.blockIndex, this.block);
  final int blockIndex;
  final Part block;
}

final class UsageChunk extends StreamChunk {
  const UsageChunk(this.usage);
  final TokenUsage usage;
}

final class FinishChunk extends StreamChunk {
  const FinishChunk(this.reason, this.failure);
  final String reason;
  final LlmFailure? failure;
}

final class UnknownChunk extends StreamChunk {
  const UnknownChunk(this.raw);
  final Map<String, Object?> raw;
}

class TimedChunk {
  const TimedChunk(this.time, this.chunk);
  final DateTime time;
  final StreamChunk chunk;
}

List<TimedChunk> expandCompactStream(Object? records) {
  final out = <TimedChunk>[];
  for (final record in asListOrEmpty(records)) {
    final map = asMapOrEmpty(record);
    final type = asString(map['type']);
    if (type == 'chunk') {
      out.add(
        TimedChunk(
          asEpochMs(map['time']) ?? DateTime.fromMillisecondsSinceEpoch(0),
          StreamChunk.fromJson(map['chunk']),
        ),
      );
      continue;
    }
    if (type != 'text-chunks' && type != 'reasoning-chunks' && type != 'tool-call-chunks') {
      continue;
    }
    final members = asStringList(type == 'tool-call-chunks' ? map['args'] : map['texts']);
    final dt = asListOrEmpty(map['dt']).map((v) => asInt(v) ?? 0).toList();
    final index = asInt(map['index']) ?? 0;
    var time = asInt(map['time0']) ?? 0;
    for (var i = 0; i < members.length; i++) {
      if (i > 0 && i - 1 < dt.length) time += dt[i - 1];
      final StreamChunk chunk = switch (type) {
        'text-chunks' => TextDeltaChunk(index, members[i]),
        'reasoning-chunks' => ReasoningDeltaChunk(index, members[i]),
        _ => ToolCallDeltaChunk(
          index,
          id: asString(map['id']) ?? '',
          name: asString(map['name']),
          argumentsDelta: members[i],
        ),
      };
      out.add(TimedChunk(DateTime.fromMillisecondsSinceEpoch(time), chunk));
    }
  }
  return out;
}


class ModelSelection {
  const ModelSelection({required this.provider, required this.model, this.reasoningEffort});

  static ModelSelection? fromJson(Object? json) {
    final map = asMap(json);
    if (map == null) return null;
    final provider = asString(map['provider']);
    final model = asString(map['model']);
    if (provider == null || model == null) return null;
    return ModelSelection(provider: provider, model: model, reasoningEffort: asString(map['reasoningEffort']));
  }

  final String provider;
  final String model;
  final String? reasoningEffort;

  Map<String, Object?> toJson() => {
    'provider': provider,
    'model': model,
    if (reasoningEffort != null) 'reasoningEffort': reasoningEffort,
  };

  @override
  String toString() => '$provider/$model${reasoningEffort == null ? '' : ' ($reasoningEffort)'}';
}

enum ModelDefaultSaveStatus { saved, skipped, failed, unknown }

class ModelDefaultSave {
  const ModelDefaultSave({required this.status, this.code});

  static ModelDefaultSave? fromJson(Object? json) {
    final map = asMap(json);
    if (map == null) return null;
    final status = switch (asString(map['status'])) {
      'saved' => ModelDefaultSaveStatus.saved,
      'skipped' => ModelDefaultSaveStatus.skipped,
      'failed' => ModelDefaultSaveStatus.failed,
      _ => ModelDefaultSaveStatus.unknown,
    };
    return ModelDefaultSave(status: status, code: asString(map['code']));
  }

  final ModelDefaultSaveStatus status;
  final String? code;
}

class ModelSelectionResult {
  const ModelSelectionResult({required this.selected, this.defaultSave});

  final ModelSelection selected;

  final ModelDefaultSave? defaultSave;
}

class TodoItem {
  const TodoItem(this.content, this.status);

  factory TodoItem.fromJson(Object? json) {
    final map = asMapOrEmpty(json);
    return TodoItem(asString(map['content']) ?? '', asString(map['status']) ?? 'pending');
  }

  final String content;

  final String status;
}

class SessionProjections {
  const SessionProjections(this.asOfSeq, this.values);

  factory SessionProjections.fromJson(Object? json) {
    final map = asMapOrEmpty(json);
    return SessionProjections(asInt(map['asOfSeq']) ?? -1, asMapOrEmpty(map['values']));
  }

  static const empty = SessionProjections(-1, {});

  final int asOfSeq;
  final Map<String, Object?> values;

  bool has(String key) => values.containsKey(key);
  String? get title => asString(values['title']);
  String? get agentPreset => asString(values['agentPreset']);

  int? get conversationContinuation {
    final ending = asInt(values['conversationContinuation']);
    return ending != null && ending >= 0 ? ending : null;
  }

  String? get permissionPreset => asString(asMap(values['permissions'])?['currentValue']);
  ModelSelection? get lastUsedModel => ModelSelection.fromJson(asMap(values['modelSelection'])?['lastUsed']);

  ModelSelection? get nextModel => ModelSelection.fromJson(asMap(values['modelSelection'])?['next']) ?? lastUsedModel;
  List<TodoItem>? get todos {
    final list = asList(values['todos']);
    return list?.map(TodoItem.fromJson).toList(growable: false);
  }

  bool? get blank => asBool(asMap(values['sessionListMetadata'])?['blank']);

  List<Message> get queuedMessages => [
    ...asListOrEmpty(asMap(values['inbox'])?['next-turn']).map(Message.fromJson),
    ...asListOrEmpty(asMap(values['inbox'])?['next-step']).map(Message.fromJson),
  ];

  Map<String, List<Message>> get inbox => {
    for (final target in const ['next-turn', 'next-step'])
      target: asListOrEmpty(asMap(values['inbox'])?[target]).map(Message.fromJson).toList(),
  };

  Map<String, Object?>? get tokenUsage => asMap(values['tokenUsage']);
  Map<String, Object?>? get imageLimits => asMap(values['imageLimits']);

  SessionProjections withValue(String key, Object? value, int seq) {
    if (seq < asOfSeq) return this;
    return SessionProjections(seq, {...values, key: value});
  }
}

class SessionSummary {
  const SessionSummary({
    required this.sessionId,
    required this.updatedAt,
    required this.running,
    required this.blank,
    required this.agentAvailable,
    this.cwd,
    this.parentSessionId,
    this.origin,
    this.projections = SessionProjections.empty,
    this.projectionsKind,
    this.raw = const {},
  });

  factory SessionSummary.fromJson(Object? json) {
    final map = asMapOrEmpty(json);
    final hints = asMap(map['projections']);
    return SessionSummary(
      sessionId: asString(map['sessionId']) ?? '',
      updatedAt: asEpochMs(map['updatedAt']) ?? DateTime.fromMillisecondsSinceEpoch(0),
      running: map['running'] == true,
      blank: map['blank'] == true,
      agentAvailable: map['agentAvailable'] == true,
      cwd: asString(map['cwd']),
      parentSessionId: asString(map['parentSessionId']),
      origin: asString(map['origin']),
      projections: hints == null ? SessionProjections.empty : SessionProjections.fromJson(hints),
      projectionsKind: asString(hints?['kind']),
      raw: map,
    );
  }

  final String sessionId;
  final DateTime updatedAt;
  final bool running;

  final bool blank;

  final bool agentAvailable;
  final String? cwd;
  final String? parentSessionId;

  final String? origin;

  final SessionProjections projections;
  final String? projectionsKind;
  final Map<String, Object?> raw;

  String? get title => projections.title;
  bool get isSubagent => origin == 'subagent';

  SessionSummary copyWith({
    bool? running,
    DateTime? updatedAt,
    bool? blank,
    SessionProjections? projections,
    String? projectionsKind,
  }) => SessionSummary(
    sessionId: sessionId,
    updatedAt: updatedAt ?? this.updatedAt,
    running: running ?? this.running,
    blank: blank ?? this.blank,
    agentAvailable: agentAvailable,
    cwd: cwd,
    parentSessionId: parentSessionId,
    origin: origin,
    projections: projections ?? this.projections,
    projectionsKind: projectionsKind ?? this.projectionsKind,
    raw: raw,
  );
}

class SessionCreated {
  const SessionCreated(this.sessionId, this.agentPreset);
  final String sessionId;
  final String? agentPreset;
}

class SessionHeader {
  const SessionHeader({
    required this.id,
    required this.version,
    required this.createdAt,
    required this.isSeeded,
    this.cwd,
    this.parentSession,
    this.origin,
    this.agentPreset,
  });

  factory SessionHeader.fromJson(Object? json) {
    final map = asMapOrEmpty(json);
    return SessionHeader(
      id: asString(map['id']) ?? '',
      version: asInt(map['version']) ?? 0,
      createdAt: asEpochMs(map['createdAt']) ?? DateTime.fromMillisecondsSinceEpoch(0),
      isSeeded: map['isSeeded'] == true,
      cwd: asString(map['cwd']),
      parentSession: asString(map['parentSession']),
      origin: asString(map['origin']),
      agentPreset: asString(map['agentPreset']),
    );
  }

  final String id;

  final int version;
  final DateTime createdAt;
  final bool isSeeded;
  final String? cwd;
  final String? parentSession;
  final String? origin;
  final String? agentPreset;
}

class HistoryPage {
  const HistoryPage(this.events, this.hasMore);
  final List<SessionLogEvent> events;

  final bool hasMore;
}

class ReasoningEffort {
  const ReasoningEffort(this.id, this.name, this.description);
  final String id;
  final String name;
  final String? description;
}

typedef MinimumReasoning = ({String effort, int maxTokens, bool? adaptive});

MinimumReasoning? _minimumReasoning(Object? value) {
  final map = asMap(value);
  final effort = asString(map?['effort']);
  final maxTokens = asInt(map?['maxTokens']);
  if (effort == null || effort.isEmpty || maxTokens == null || maxTokens <= 0) return null;
  return (effort: effort, maxTokens: maxTokens, adaptive: asBool(map?['adaptive']));
}

class ModelInfo {
  const ModelInfo({
    required this.provider,
    required this.id,
    required this.name,
    this.description,
    this.efforts = const [],
    this.minimumReasoning,
    this.defaultEffort,
  });

  final String provider;
  final String id;
  final String name;
  final String? description;

  final List<ReasoningEffort> efforts;
  final MinimumReasoning? minimumReasoning;
  final String? defaultEffort;
}

class ProviderGroup {
  const ProviderGroup(this.id, this.name, this.models);
  final String id;
  final String name;
  final List<ModelInfo> models;
}

class ModelCatalog {
  const ModelCatalog({
    required this.defaultSelection,
    required this.routableProviders,
    required this.groups,
    required this.failures,
  });

  factory ModelCatalog.fromJson(Object? json) {
    final map = asMapOrEmpty(json);
    final groups = asListOrEmpty(map['groups'])
        .map((g) {
          final group = asMapOrEmpty(g);
          final providerId = asString(group['id']) ?? '';
          return ProviderGroup(
            providerId,
            asString(group['name']) ?? providerId,
            asListOrEmpty(group['models'])
                .map((m) {
                  final model = asMapOrEmpty(m);
                  final reasoning = asMap(model['reasoning']);
                  return ModelInfo(
                    provider: providerId,
                    id: asString(model['id']) ?? '',
                    name: asString(model['name']) ?? asString(model['id']) ?? '',
                    description: asString(model['description']),
                    efforts: asListOrEmpty(reasoning?['efforts'])
                        .map((e) {
                          final effort = asMapOrEmpty(e);
                          return ReasoningEffort(
                            asString(effort['id']) ?? '',
                            asString(effort['name']) ?? asString(effort['id']) ?? '',
                            asString(effort['description']),
                          );
                        })
                        .toList(growable: false),
                    minimumReasoning: _minimumReasoning(reasoning?['minimum']),
                    defaultEffort: asString(reasoning?['defaultEffort']),
                  );
                })
                .toList(growable: false),
          );
        })
        .toList(growable: false);
    return ModelCatalog(
      defaultSelection: ModelSelection.fromJson(map['default']),
      routableProviders: asStringList(map['routableProviders']),
      groups: groups,
      failures: asListOrEmpty(map['failures'])
          .map((f) {
            final failure = asMapOrEmpty(f);
            return (
              provider: asString(failure['id']) ?? '',
              name: asString(failure['name']) ?? '',
              message: asString(failure['message']) ?? '',
            );
          })
          .toList(growable: false),
    );
  }

  final ModelSelection? defaultSelection;

  final List<String> routableProviders;
  final List<ProviderGroup> groups;
  final List<({String provider, String name, String message})> failures;

  Iterable<ModelInfo> get models => groups.expand((g) => g.models);
}

class CredentialStatus {
  const CredentialStatus({required this.configured, required this.writable, this.source});

  factory CredentialStatus.fromJson(Object? json) {
    final map = asMapOrEmpty(json);
    return CredentialStatus(
      configured: map['configured'] == true,
      writable: map['writable'] == true,
      source: asString(map['source']),
    );
  }

  final bool configured;

  final bool writable;

  final String? source;
}

class Workspace {
  const Workspace({
    required this.workspaceId,
    required this.path,
    required this.title,
    required this.sessionIds,
    this.createdAt,
    this.updatedAt,
  });

  factory Workspace.fromJson(Object? json) {
    final map = asMapOrEmpty(json);
    return Workspace(
      workspaceId: asString(map['workspaceId']) ?? '',
      path: asString(map['path']) ?? '',
      title: asString(map['title']) ?? '',
      sessionIds: asStringList(map['sessionIds']),
      createdAt: DateTime.tryParse(asString(map['createdAt']) ?? ''),
      updatedAt: DateTime.tryParse(asString(map['updatedAt']) ?? ''),
    );
  }

  final String workspaceId;
  final String path;
  final String title;

  final List<String> sessionIds;
  final DateTime? createdAt;
  final DateTime? updatedAt;
}

sealed class WorkspaceUpdate {
  const WorkspaceUpdate();

  static WorkspaceUpdate fromJson(Object? json) {
    final map = asMapOrEmpty(json);
    switch (asString(map['type'])) {
      case 'baseline':
        final value = asMapOrEmpty(map['value']);
        return WorkspaceBaseline(
          asListOrEmpty(value['items']).map(Workspace.fromJson).toList(growable: false),
          asStringList(value['archivedSessionIds']),
          asStringList(value['pinnedSessionIds']),
        );
      case 'upsert':
        return WorkspaceUpsert(Workspace.fromJson(map['workspace']));
      case 'remove':
        return WorkspaceRemoved(asString(map['workspaceId']) ?? '');
      case 'order':
        return WorkspaceOrder(asStringList(map['workspaceIds']));
      case 'archived':
        return WorkspaceArchivedUpdate(asStringList(map['archivedSessionIds']));
      case 'pinned':
        return WorkspacePinnedUpdate(asStringList(map['pinnedSessionIds']));
      default:
        return UnknownWorkspaceUpdate(map);
    }
  }
}

final class WorkspaceBaseline extends WorkspaceUpdate {
  const WorkspaceBaseline(this.workspaces, this.archivedSessionIds, this.pinnedSessionIds);
  final List<Workspace> workspaces;
  final List<String> archivedSessionIds;
  final List<String> pinnedSessionIds;
}

final class WorkspaceUpsert extends WorkspaceUpdate {
  const WorkspaceUpsert(this.workspace);
  final Workspace workspace;
}

final class WorkspaceRemoved extends WorkspaceUpdate {
  const WorkspaceRemoved(this.workspaceId);
  final String workspaceId;
}

final class WorkspaceOrder extends WorkspaceUpdate {
  const WorkspaceOrder(this.workspaceIds);
  final List<String> workspaceIds;
}

final class WorkspaceArchivedUpdate extends WorkspaceUpdate {
  const WorkspaceArchivedUpdate(this.archivedSessionIds);
  final List<String> archivedSessionIds;
}

final class WorkspacePinnedUpdate extends WorkspaceUpdate {
  const WorkspacePinnedUpdate(this.pinnedSessionIds);
  final List<String> pinnedSessionIds;
}

final class UnknownWorkspaceUpdate extends WorkspaceUpdate {
  const UnknownWorkspaceUpdate(this.raw);
  final Map<String, Object?> raw;
}


enum ApprovalDecision {
  allowOnce('allowed-once'),

  reject('rejected'),

  pass('next');

  const ApprovalDecision(this.wire);
  final String wire;
}

enum ApprovalOutcome {
  allowedOnce,
  rejected,
  cancelled,
  unavailable,
  unknown;

  static ApprovalOutcome parse(Object? value) => switch (value) {
    'allowed-once' => allowedOnce,
    'rejected' => rejected,
    'cancelled' => cancelled,
    'unavailable' => unavailable,
    _ => unknown,
  };
}

class ApprovalRequest {
  const ApprovalRequest({
    required this.eventId,
    required this.sessionId,
    required this.toolName,
    this.callId,
    this.reason,
    this.displayReason = const {},
    this.raw = const {},
  });

  factory ApprovalRequest.fromWaterfall(String eventId, String agentId, Object? request) {
    final map = asMapOrEmpty(request);
    final display = asMapOrEmpty(map['displayReason']);
    return ApprovalRequest(
      eventId: eventId,
      sessionId: agentId,
      toolName: asString(map['toolName']) ?? 'tool',
      callId: asString(map['callId']),
      reason: asString(map['reason']),
      displayReason: {
        for (final entry in display.entries)
          if (entry.value is String) entry.key: entry.value! as String,
      },
      raw: map,
    );
  }

  final String eventId;

  final String sessionId;
  final String toolName;

  final String? callId;
  final String? reason;

  final Map<String, String> displayReason;
  final Map<String, Object?> raw;

  String describe([String locale = 'en']) =>
      displayReason[locale] ?? displayReason['en'] ?? reason ?? 'Allow $toolName?';
}

class QuestionOption {
  const QuestionOption(this.label, this.description);
  final String label;
  final String? description;
}

class UserQuestion {
  const UserQuestion({
    required this.id,
    required this.question,
    this.detail,
    this.header,
    this.options = const [],
    this.multiSelect = false,
    this.optional = false,
    this.hideCustomInput = false,
    this.intent,
  });

  factory UserQuestion.fromJson(Object? json) {
    final map = asMapOrEmpty(json);
    return UserQuestion(
      id: asString(map['id']) ?? '',
      question: asString(map['question']) ?? '',
      detail: asString(map['detail']),
      header: asString(map['header']),
      options: asListOrEmpty(map['options'])
          .map((o) {
            final option = asMapOrEmpty(o);
            return QuestionOption(asString(option['label']) ?? '', asString(option['description']));
          })
          .toList(growable: false),
      multiSelect: map['multiSelect'] == true,
      optional: map['optional'] == true,
      hideCustomInput: map['hideCustomInput'] == true,
      intent: asMap(map['intent']),
    );
  }

  final String id;
  final String question;

  final String? detail;
  final String? header;
  final List<QuestionOption> options;
  final bool multiSelect;
  final bool optional;
  final bool hideCustomInput;

  final Map<String, Object?>? intent;
}

class QuestionAnswer {
  const QuestionAnswer(this.id, {this.selected = const [], this.custom});
  final String id;

  final List<String> selected;
  final String? custom;

  Map<String, Object?> toJson() => {'id': id, 'selected': selected, if (custom != null) 'custom': custom};
}

class UserQuestionRequest {
  const UserQuestionRequest({
    required this.eventId,
    required this.sessionId,
    required this.questions,
    this.waitCallId,
    this.timed = false,
    this.raw = const {},
  });

  factory UserQuestionRequest.fromWaterfall(String eventId, String agentId, Object? request) {
    final map = asMapOrEmpty(request);
    final wait = asMap(map['wait']);
    return UserQuestionRequest(
      eventId: eventId,
      sessionId: agentId,
      questions: asListOrEmpty(map['questions']).map(UserQuestion.fromJson).toList(growable: false),
      waitCallId: asString(wait?['callId']),
      timed: wait?['timed'] == true,
      raw: map,
    );
  }

  final String eventId;
  final String sessionId;
  final List<UserQuestion> questions;

  final String? waitCallId;

  final bool timed;
  final Map<String, Object?> raw;
}


sealed class DshEvent {
  const DshEvent();
}

enum DshConnectionState {
  idle,
  connecting,
  connected,

  reconnecting,

  unauthorized,
  closed,
}

final class ConnectionStateEvent extends DshEvent {
  const ConnectionStateEvent(this.state, {this.error});
  final DshConnectionState state;
  final Object? error;
}

class SessionFollowEpoch {
  SessionFollowEpoch({this.generation});

  final Object? generation;
  bool _current = true;
  bool get isCurrent => _current;

  void retire() => _current = false;
}

final class SessionSyncEvent extends DshEvent {
  const SessionSyncEvent(this.epoch);
  final SessionFollowEpoch epoch;
}

final class UnknownFrameEvent extends DshEvent {
  const UnknownFrameEvent(this.raw);
  final Object? raw;
}

final class SessionSnapshotEvent extends DshEvent {
  const SessionSnapshotEvent({
    required this.sessionId,
    required this.header,
    required this.cursor,
    required this.events,
    required this.hasMore,
    required this.projections,
    required this.assistantRevision,
    this.activeAttempt,
    this.isResync = false,
    this.followEpoch,
  });

  factory SessionSnapshotEvent.fromJson(String sessionId, Object? json, {bool isResync = false}) {
    final map = asMapOrEmpty(json);
    final stream = asMap(map['assistantStream']);
    final attempt = asMap(stream?['activeAttempt']);
    return SessionSnapshotEvent(
      sessionId: sessionId,
      header: SessionHeader.fromJson(map['header']),
      cursor: asInt(map['cursor']) ?? -1,
      events: asListOrEmpty(
        map['records'],
      ).map((r) => SessionLogEvent.fromJson(asMapOrEmpty(r)['event'])).toList(growable: false),
      hasMore: map['hasMore'] == true,
      projections: SessionProjections.fromJson(map['projections']),
      assistantRevision: asInt(stream?['revision']),
      activeAttempt: attempt == null ? null : ActiveAttempt.fromJson(attempt),
      isResync: isResync,
    );
  }

  final String sessionId;
  final SessionHeader header;

  final int cursor;
  final List<SessionLogEvent> events;

  final bool hasMore;
  final SessionProjections projections;

  final int? assistantRevision;

  final ActiveAttempt? activeAttempt;
  final bool isResync;

  final SessionFollowEpoch? followEpoch;

  SessionSnapshotEvent withEvents(List<SessionLogEvent> events, {SessionFollowEpoch? followEpoch}) =>
      SessionSnapshotEvent(
        sessionId: sessionId,
        header: header,
        cursor: cursor,
        events: events,
        hasMore: hasMore,
        projections: projections,
        assistantRevision: assistantRevision,
        activeAttempt: activeAttempt,
        isResync: isResync,
        followEpoch: followEpoch ?? this.followEpoch,
      );
}

class ActiveAttempt {
  const ActiveAttempt({
    required this.attemptId,
    required this.startedAfterSeq,
    required this.turn,
    required this.step,
    required this.nextIndex,
    required this.chunks,
  });

  factory ActiveAttempt.fromJson(Map<String, Object?> map) => ActiveAttempt(
    attemptId: asString(map['attemptId']) ?? '',
    startedAfterSeq: asInt(map['startedAfterSeq']) ?? -1,
    turn: asInt(map['turn']) ?? 0,
    step: asInt(map['step']) ?? 0,
    nextIndex: asInt(map['nextIndex']) ?? 0,
    chunks: expandCompactStream(map['stream']),
  );

  final String attemptId;
  final int startedAfterSeq;
  final int turn;
  final int step;

  final int nextIndex;
  final List<TimedChunk> chunks;
}


sealed class SessionLogEvent extends DshEvent {
  const SessionLogEvent(this.seq, this.time, this.type, this.data);

  final int seq;
  final DateTime time;
  final String type;

  final Map<String, Object?> data;

  static SessionLogEvent fromJson(Object? json) {
    final map = asMapOrEmpty(json);
    final seq = asInt(map['seq']) ?? -1;
    final time = asEpochMs(map['time']) ?? DateTime.fromMillisecondsSinceEpoch(0);
    final type = asString(map['type']) ?? '';
    final rawData = map['data'];
    final data = asMapOrEmpty(rawData);
    int turn() => asInt(data['turn']) ?? 0;
    int step() => asInt(data['step']) ?? 0;
    switch (type) {
      case 'turn/start':
        return TurnStartedEvent(seq, time, data, turn: turn());
      case 'turn/end':
        return TurnEndedEvent(seq, time, data, turn: turn(), reason: TurnEndReason.fromJson(data['reason']));
      case 'step/start':
        return StepStartedEvent(seq, time, data, turn: turn(), step: step());
      case 'step/end':
        return StepEndedEvent(seq, time, data, turn: turn(), step: step());
      case 'user/message':
        return UserMessageEvent(seq, time, data, message: Message.fromJson(data));
      case 'assistant/message':
        return AssistantMessageEvent(
          seq,
          time,
          data,
          turn: turn(),
          step: step(),
          message: Message.fromJson(data['message']),
          usage: TokenUsage.fromJson(data['usage']),
          interrupted: data['interrupted'] == true,
        );
      case 'assistant/attempt':
        return AssistantAttemptEvent(seq, time, data, turn: turn(), step: step());
      case 'tool/call':
        return ToolCallEvent(
          seq,
          time,
          data,
          turn: turn(),
          step: step(),
          callId: asString(data['callId']) ?? '',
          name: asString(data['name']) ?? '',
          arguments: asString(data['arguments']) ?? '',
        );
      case 'tool/result':
        final message = Message.fromJson(data['message']);
        final error = asMap(data['error']);
        return ToolResultEvent(
          seq,
          time,
          data,
          turn: turn(),
          step: step(),
          message: message,
          isSurfaceReplacement: asMap(map['surfaceOp'])?['op'] == 'replace',
          callSeq: switch (map['sourceEventSeqs']) {
            [final int seq] when seq >= 0 => seq,
            _ => null,
          },
          failure: error == null
              ? null
              : ToolFailure(
                  asString(error['name']) ?? 'Error',
                  asString(error['code']) ?? 'UNKNOWN',
                  asString(error['reason']),
                ),
        );
      case 'session/title':
        return TitleChangedEvent(
          seq,
          time,
          data,
          title: asString(data['title']) ?? '',
          sourceKind: asString(asMap(data['source'])?['kind']) ?? 'unknown',
        );
      case 'model/selection':
        return ModelSelectedEvent(seq, time, data, selection: ModelSelection.fromJson(data));
      case 'approval/asked':
        return ApprovalAskedEvent(
          seq,
          time,
          data,
          approvalId: asString(data['id']) ?? '',
          toolName: asString(data['toolName']) ?? '',
          callId: asString(data['callId']),
          reason: asString(data['reason']),
        );
      case 'approval/decided':
        return ApprovalDecidedEvent(
          seq,
          time,
          data,
          approvalId: asString(data['id']) ?? '',
          outcome: ApprovalOutcome.parse(data['outcome']),
        );
      case 'approval/policy':
        return ApprovalPolicyChangedEvent(seq, time, data, policy: asString(data['policy']) ?? '');
      case 'permission/preset':
        return PermissionPresetChangedEvent(seq, time, data, preset: asString(data['preset']) ?? '');
      case 'sandbox/mode':
        return SandboxModeChangedEvent(seq, time, data, mode: asString(data['mode']) ?? '');
      case 'agent/inbox/spliced':
        return InboxSplicedEvent(
          seq,
          time,
          data,
          target: asString(data['target']) ?? '',
          start: asInt(data['start']) ?? 0,
          removedCount: asInt(data['removedCount']) ?? 0,
          inserted: asListOrEmpty(data['inserted']).map(Message.fromJson).toList(growable: false),
          canceled: data['outcome'] == 'canceled',
        );
      case 'llm/retry':
        return LlmRetryEvent(
          seq,
          time,
          data,
          turn: turn(),
          step: step(),
          retry: asInt(data['retry']) ?? 0,
          maxRetries: asInt(data['maxRetries']),
          delayMs: asInt(data['delayMs']) ?? 0,
          failure: LlmFailure.fromJson(data['failure']),
        );
      case 'todo/write':
        return TodoWriteEvent(
          seq,
          time,
          data,
          todos: asListOrEmpty(data['todos']).map(TodoItem.fromJson).toList(growable: false),
        );
      default:
        return UnknownEvent(seq, time, type, data, rawData: rawData);
    }
  }
}

final class TurnStartedEvent extends SessionLogEvent {
  const TurnStartedEvent(int seq, DateTime time, Map<String, Object?> data, {required this.turn})
    : super(seq, time, 'turn/start', data);
  final int turn;
}

class TurnEndReason {
  const TurnEndReason(this.kind, {this.cancelCause, this.error, this.raw = const {}});

  factory TurnEndReason.fromJson(Object? json) {
    final map = asMapOrEmpty(json);
    return TurnEndReason(
      asString(map['kind']) ?? 'unknown',
      cancelCause: asString(asMap(map['reason'])?['kind']),
      error: LlmFailure.fromJson(map['error']),
      raw: map,
    );
  }

  final String kind;

  final String? cancelCause;

  final LlmFailure? error;
  final Map<String, Object?> raw;

  bool get isCompleted => kind == 'completed';
  bool get isAborted => kind == 'aborted';
  bool get isError => kind == 'error';
}

final class TurnEndedEvent extends SessionLogEvent {
  const TurnEndedEvent(int seq, DateTime time, Map<String, Object?> data, {required this.turn, required this.reason})
    : super(seq, time, 'turn/end', data);
  final int turn;
  final TurnEndReason reason;
}

final class StepStartedEvent extends SessionLogEvent {
  const StepStartedEvent(int seq, DateTime time, Map<String, Object?> data, {required this.turn, required this.step})
    : super(seq, time, 'step/start', data);
  final int turn;
  final int step;
}

final class StepEndedEvent extends SessionLogEvent {
  const StepEndedEvent(int seq, DateTime time, Map<String, Object?> data, {required this.turn, required this.step})
    : super(seq, time, 'step/end', data);
  final int turn;
  final int step;
}

final class UserMessageEvent extends SessionLogEvent {
  const UserMessageEvent(int seq, DateTime time, Map<String, Object?> data, {required this.message})
    : super(seq, time, 'user/message', data);
  final Message message;

  bool get isHumanPrompt => message.source.isHuman;

  String? get requestId => message.source.requestId;
}

final class AssistantMessageEvent extends SessionLogEvent {
  const AssistantMessageEvent(
    int seq,
    DateTime time,
    Map<String, Object?> data, {
    required this.turn,
    required this.step,
    required this.message,
    this.usage,
    this.interrupted = false,
  }) : super(seq, time, 'assistant/message', data);
  final int turn;
  final int step;
  final Message message;
  final TokenUsage? usage;

  final bool interrupted;

  List<TimedChunk> get chunks => expandCompactStream(data['stream']);
}

final class AssistantAttemptEvent extends SessionLogEvent {
  const AssistantAttemptEvent(
    int seq,
    DateTime time,
    Map<String, Object?> data, {
    required this.turn,
    required this.step,
  }) : super(seq, time, 'assistant/attempt', data);
  final int turn;
  final int step;

  List<TimedChunk> get chunks => expandCompactStream(data['stream']);

  LlmFailure? get failure {
    for (final timed in chunks.reversed) {
      final chunk = timed.chunk;
      if (chunk is FinishChunk) return chunk.failure;
    }
    return null;
  }
}

final class ToolCallEvent extends SessionLogEvent {
  const ToolCallEvent(
    int seq,
    DateTime time,
    Map<String, Object?> data, {
    required this.turn,
    required this.step,
    required this.callId,
    required this.name,
    required this.arguments,
  }) : super(seq, time, 'tool/call', data);
  final int turn;
  final int step;
  final String callId;
  final String name;

  final String arguments;

  String? get phoneRunId {
    final id = data['phoneRunId'];
    return name == 'mcp__phone__task' && id is String && id.trim().isNotEmpty ? id : null;
  }

  Map<String, Object?>? get decodedArguments => asMap(tryDecodeJson(arguments));
}

class ToolFailure {
  const ToolFailure(this.name, this.code, this.reason);
  final String name;
  final String code;

  final String? reason;
}

final class ToolResultEvent extends SessionLogEvent {
  const ToolResultEvent(
    int seq,
    DateTime time,
    Map<String, Object?> data, {
    required this.turn,
    required this.step,
    required this.message,
    this.callSeq,
    this.failure,
    this.isSurfaceReplacement = false,
  }) : super(seq, time, 'tool/result', data);
  final int turn;
  final int step;

  final Message message;
  final ToolFailure? failure;

  final bool isSurfaceReplacement;

  final int? callSeq;

  String get callId => message.toolCallId ?? '';
  bool get isError => message.isError;

  Object? get meta => data['meta'];
}

final class TitleChangedEvent extends SessionLogEvent {
  const TitleChangedEvent(
    int seq,
    DateTime time,
    Map<String, Object?> data, {
    required this.title,
    required this.sourceKind,
  }) : super(seq, time, 'session/title', data);
  final String title;

  final String sourceKind;
}

final class ModelSelectedEvent extends SessionLogEvent {
  const ModelSelectedEvent(int seq, DateTime time, Map<String, Object?> data, {required this.selection})
    : super(seq, time, 'model/selection', data);
  final ModelSelection? selection;
}

final class ApprovalAskedEvent extends SessionLogEvent {
  const ApprovalAskedEvent(
    int seq,
    DateTime time,
    Map<String, Object?> data, {
    required this.approvalId,
    required this.toolName,
    this.callId,
    this.reason,
  }) : super(seq, time, 'approval/asked', data);
  final String approvalId;
  final String toolName;
  final String? callId;
  final String? reason;
}

final class ApprovalDecidedEvent extends SessionLogEvent {
  const ApprovalDecidedEvent(
    int seq,
    DateTime time,
    Map<String, Object?> data, {
    required this.approvalId,
    required this.outcome,
  }) : super(seq, time, 'approval/decided', data);
  final String approvalId;
  final ApprovalOutcome outcome;
}

final class ApprovalPolicyChangedEvent extends SessionLogEvent {
  const ApprovalPolicyChangedEvent(int seq, DateTime time, Map<String, Object?> data, {required this.policy})
    : super(seq, time, 'approval/policy', data);

  final String policy;
}

final class PermissionPresetChangedEvent extends SessionLogEvent {
  const PermissionPresetChangedEvent(int seq, DateTime time, Map<String, Object?> data, {required this.preset})
    : super(seq, time, 'permission/preset', data);
  final String preset;
}

final class SandboxModeChangedEvent extends SessionLogEvent {
  const SandboxModeChangedEvent(int seq, DateTime time, Map<String, Object?> data, {required this.mode})
    : super(seq, time, 'sandbox/mode', data);

  final String mode;
}

final class InboxSplicedEvent extends SessionLogEvent {
  const InboxSplicedEvent(
    int seq,
    DateTime time,
    Map<String, Object?> data, {
    required this.target,
    required this.start,
    required this.removedCount,
    required this.inserted,
    this.canceled = false,
  }) : super(seq, time, 'agent/inbox/spliced', data);

  final String target;
  final int start;
  final int removedCount;
  final List<Message> inserted;
  final bool canceled;
}

final class LlmRetryEvent extends SessionLogEvent {
  const LlmRetryEvent(
    int seq,
    DateTime time,
    Map<String, Object?> data, {
    required this.turn,
    required this.step,
    required this.retry,
    required this.delayMs,
    this.maxRetries,
    this.failure,
  }) : super(seq, time, 'llm/retry', data);
  final int turn;
  final int step;
  final int retry;
  final int? maxRetries;
  final int delayMs;
  final LlmFailure? failure;
}

final class TodoWriteEvent extends SessionLogEvent {
  const TodoWriteEvent(int seq, DateTime time, Map<String, Object?> data, {required this.todos})
    : super(seq, time, 'todo/write', data);
  final List<TodoItem> todos;
}

final class UnknownEvent extends SessionLogEvent {
  const UnknownEvent(super.seq, super.time, super.type, super.data, {this.rawData});

  final Object? rawData;

  bool get isKnownType => knownSessionEventTypes.contains(type);
}

const Set<String> knownSessionEventTypes = {
  'agent-preset/selected',
  'agent/inbox/spliced',
  'approval/asked',
  'approval/decided',
  'approval/policy',
  'assistant/attempt',
  'assistant/message',
  'command/done',
  'command/run',
  'compaction/end',
  'compaction/prune',
  'compaction/start',
  'compaction/summary',
  'deliverables/presented',
  'developer/message',
  'feedback/message-delete',
  'feedback/message-put',
  'feedback/record',
  'goal/change',
  'hook/invoked',
  'hook/result',
  'image/offload',
  'job/registered',
  'job/settled',
  'llm/retry',
  'llm/retry-started',
  'model/selection',
  'permission/preset',
  'plan/mode',
  'request/context',
  'request/header',
  'sandbox/mode',
  'schedule/change',
  'session-log-deepseek/delivery-accepted',
  'session/end-seed',
  'session/title',
  'session/title-llm-request',
  'step/end',
  'step/start',
  'subagent/catalog',
  'subagent/descriptor',
  'subagent/model-selection-policy',
  'system/message',
  'team/member',
  'team/message/delivered',
  'team/message/queued',
  'team/task',
  'todo/write',
  'tool-workflow/agent-end',
  'tool-workflow/agent-start',
  'tool-workflow/run-end',
  'tool-workflow/run-start',
  'tool/call',
  'tool/ptc-dispatch',
  'tool/ptc-dispatch-start',
  'tool/result',
  'turn/end',
  'turn/start',
  'user/message',
  'web/deepseek-search-llm-request',
  'workspace/changes',
};


sealed class AssistantStreamEvent extends DshEvent {
  const AssistantStreamEvent(this.attemptId, this.revision);
  final String attemptId;

  final int revision;

  static DshEvent fromFrame(Object? json) {
    final frame = asMapOrEmpty(json);
    final attemptId = asString(frame['attemptId']) ?? '';
    final revision = asInt(frame['revision']) ?? -1;
    switch (asString(frame['type'])) {
      case 'start':
        return AssistantStreamStarted(
          attemptId,
          revision,
          turn: asInt(frame['turn']) ?? 0,
          step: asInt(frame['step']) ?? 0,
          startedAfterSeq: asInt(frame['startedAfterSeq']) ?? -1,
        );
      case 'chunk':
        return AssistantChunkEvent(
          attemptId,
          revision,
          index: asInt(frame['index']) ?? 0,
          time: asEpochMs(frame['time']) ?? DateTime.now(),
          chunk: StreamChunk.fromJson(frame['chunk']),
        );
      case 'end':
        final outcome = asMapOrEmpty(frame['outcome']);
        return AssistantStreamEnded(
          attemptId,
          revision,
          index: asInt(frame['index']) ?? 0,
          committed: outcome['kind'] == 'committed',
          committedEventType: asString(outcome['eventType']),
          committedSeq: asInt(outcome['seq']),
        );
      default:
        return UnknownFrameEvent(frame);
    }
  }
}

final class AssistantStreamStarted extends AssistantStreamEvent {
  const AssistantStreamStarted(
    super.attemptId,
    super.revision, {
    required this.turn,
    required this.step,
    required this.startedAfterSeq,
  });
  final int turn;
  final int step;
  final int startedAfterSeq;
}

final class AssistantChunkEvent extends AssistantStreamEvent {
  const AssistantChunkEvent(
    super.attemptId,
    super.revision, {
    required this.index,
    required this.time,
    required this.chunk,
  });
  final int index;
  final DateTime time;
  final StreamChunk chunk;
}

final class AssistantStreamEnded extends AssistantStreamEvent {
  const AssistantStreamEnded(
    super.attemptId,
    super.revision, {
    required this.index,
    required this.committed,
    this.committedEventType,
    this.committedSeq,
  });
  final int index;
  final bool committed;
  final String? committedEventType;
  final int? committedSeq;
}


sealed class HostEvent extends DshEvent {
  const HostEvent();

  static HostEvent fromFrame(Object? json) {
    final frame = asMapOrEmpty(json);
    switch (asString(frame['type'])) {
      case 'ready':
        return HostReadyEvent(asString(frame['clientId']) ?? '', asString(asMap(frame['host'])?['home']) ?? '');
      case 'emit':
        return _emit(asString(frame['event']) ?? '', asListOrEmpty(frame['args']));
      case 'waterfall':
        final event = asString(frame['event']) ?? '';
        final eventId = asString(frame['eventId']) ?? '';
        final agentId = asString(frame['agentId']) ?? '';
        if (event == 'approval/request') {
          return ApprovalRequestedEvent(ApprovalRequest.fromWaterfall(eventId, agentId, frame['request']));
        }
        if (event == 'user-questions/request') {
          return UserQuestionRequestedEvent(UserQuestionRequest.fromWaterfall(eventId, agentId, frame['request']));
        }
        return UnknownHostEvent(event, frame, eventId: eventId, agentId: agentId);
      case 'cancel':
        return HostRequestCancelledEvent(asString(frame['eventId']) ?? '');
      default:
        return UnknownHostEvent(asString(frame['type']) ?? '', frame);
    }
  }

  static HostEvent _emit(String event, List<Object?> args) {
    Object? arg(int i) => i < args.length ? args[i] : null;
    switch (event) {
      case 'api-session/added':
        return SessionAddedEvent(SessionSummary.fromJson(arg(0)));
      case 'api-session/removed':
        return SessionRemovedEvent(asString(arg(0)) ?? '');
      case 'api-session/status':
        return SessionStatusEvent(asString(arg(0)) ?? '', arg(1) == true);
      case 'api-session/activity':
        return SessionActivityEvent(asString(arg(0)) ?? '', asEpochMs(arg(1)) ?? DateTime.now());
      case 'api-session/error':
        return SessionErrorEvent(asString(arg(0)) ?? '', asString(arg(1)) ?? '');
      case 'credentials/reference-updated':
        return CredentialUpdatedEvent(asString(arg(0)) ?? '');
      case 'settings/document-updated':
        return SettingsUpdatedEvent(asString(arg(0)) ?? '', asInt(arg(1)));
      default:
        return UnknownHostEvent(event, {'type': 'emit', 'event': event, 'args': args});
    }
  }
}

final class HostReadyEvent extends HostEvent {
  const HostReadyEvent(this.clientId, this.home);

  final String clientId;

  final String home;
}

final class SessionAddedEvent extends HostEvent {
  const SessionAddedEvent(this.summary);
  final SessionSummary summary;
}

final class SessionRemovedEvent extends HostEvent {
  const SessionRemovedEvent(this.sessionId);
  final String sessionId;
}

final class SessionStatusEvent extends HostEvent {
  const SessionStatusEvent(this.sessionId, this.running);
  final String sessionId;
  final bool running;
}

final class SessionActivityEvent extends HostEvent {
  const SessionActivityEvent(this.sessionId, this.updatedAt);
  final String sessionId;
  final DateTime updatedAt;
}

final class SessionErrorEvent extends HostEvent {
  const SessionErrorEvent(this.sessionId, this.message);
  final String sessionId;
  final String message;
}

final class CredentialUpdatedEvent extends HostEvent {
  const CredentialUpdatedEvent(this.ref);
  final String ref;
}

final class SettingsUpdatedEvent extends HostEvent {
  const SettingsUpdatedEvent(this.namespace, this.revision);
  final String namespace;
  final int? revision;
}

final class ApprovalRequestedEvent extends HostEvent {
  const ApprovalRequestedEvent(this.request);
  final ApprovalRequest request;
}

final class UserQuestionRequestedEvent extends HostEvent {
  const UserQuestionRequestedEvent(this.request);
  final UserQuestionRequest request;
}

final class HostRequestCancelledEvent extends HostEvent {
  const HostRequestCancelledEvent(this.eventId);
  final String eventId;
}

final class UnknownHostEvent extends HostEvent {
  const UnknownHostEvent(this.event, this.raw, {this.eventId, this.agentId});
  final String event;
  final Map<String, Object?> raw;

  final String? eventId;
  final String? agentId;
}

DshEvent parseFollowFrame(String sessionId, Object? value, {bool isResync = false}) {
  final map = asMap(value);
  switch (asString(map?['type'])) {
    case 'snapshot':
      return SessionSnapshotEvent.fromJson(sessionId, map, isResync: isResync);
    case 'event':
      return SessionLogEvent.fromJson(map!['event']);
    case 'assistant-stream':
      return AssistantStreamEvent.fromFrame(map!['frame']);
    default:
      return UnknownFrameEvent(value);
  }
}

String prettyJson(Object? value) => const JsonEncoder.withIndent('  ').convert(value);
