library;

import 'errors.dart';
import 'json.dart';
import 'models.dart';
import 'session_api.dart';

enum FeedbackRating {
  positive,
  negative;

  static FeedbackRating? parse(Object? wire) => switch (wire) {
    'positive' => positive,
    'negative' => negative,
    _ => null,
  };
}

enum FeedbackCategory {
  taskResult('task-result'),
  instructionFollowing('instruction-following'),
  productInteraction('product-interaction'),
  serviceStability('service-stability'),
  resourceCost('resource-cost'),
  securityPrivacyPermission('security-privacy-permission'),
  other('other');

  const FeedbackCategory(this.wire);
  final String wire;

  static FeedbackCategory? parse(Object? wire) {
    for (final category in values) {
      if (category.wire == wire) return category;
    }
    return null;
  }
}

class MessageFeedback {
  const MessageFeedback({
    required this.messageId,
    required this.rating,
    required this.version,
    this.note,
    this.category,
    this.createdAt,
    this.updatedAt,
  });

  static MessageFeedback? fromJson(Object? json) {
    final map = asMap(json);
    if (map == null) return null;
    final messageId = asString(map['messageId']);
    final rating = FeedbackRating.parse(map['rating']);
    final version = asString(map['version']);
    if (messageId == null || rating == null || version == null) return null;
    return MessageFeedback(
      messageId: messageId,
      rating: rating,
      version: version,
      note: asString(map['note']),
      category: FeedbackCategory.parse(map['category']),
      createdAt: asEpochMs(map['createdAt']),
      updatedAt: asEpochMs(map['updatedAt']),
    );
  }

  final String messageId;
  final FeedbackRating rating;

  final String version;
  final String? note;
  final FeedbackCategory? category;
  final DateTime? createdAt;
  final DateTime? updatedAt;
}

class MessageFeedbackException implements Exception {
  const MessageFeedbackException(this.code, {this.current, this.details = const {}});

  final String code;

  final MessageFeedback? current;
  final JsonMap details;

  bool get isConflict => code == 'version-conflict';

  @override
  String toString() => 'MessageFeedbackException($code)';
}

class ForkOutcome {
  const ForkOutcome(this.sessionId, {this.title, this.leftQueued = 0, this.queueStateUnknown = false});

  final String sessionId;

  final String? title;

  final int leftQueued;

  final bool queueStateUnknown;
}

extension MessageActions on DshClient {
  Future<ForkOutcome> forkAt(
    String sessionId,
    int atSeq, {
    String? sourceTitle,
    bool bumpTitle = true,
  }) async {
    final child = await forkSession(sessionId, atSeq: atSeq);
    SessionProjections? projections;
    try {
      projections = await this.projections(child);
    } catch (_) {
      projections = null;
    }
    var left = 0;
    for (final queued in [...?projections?.inbox['next-step'], ...?projections?.inbox['next-turn']]) {
      try {
        await updateQueue(child, queued.id, remove: true);
      } on DshRemoteException catch (e) {
        if (e.code != 'session/queue-item-not-found') left++;
      } catch (_) {
        left++;
      }
    }
    final inherited = projections?.title;
    final source = sourceTitle?.trim().isNotEmpty == true ? sourceTitle : null;
    String? title = bumpTitle ? null : inherited;
    final desired = bumpTitle
        ? (inherited == null || inherited.trim().isEmpty ? null : bumpedForkTitle(source ?? inherited))
        : source;
    if (desired != null && (bumpTitle || desired != inherited)) {
      try {
        title = await renameSession(child, desired);
      } catch (_) {
      }
    }
    return ForkOutcome(child, title: title, leftQueued: left, queueStateUnknown: projections == null);
  }

  Future<List<MessageFeedback>> listMessageFeedback(String sessionId) async {
    final value = _unwrapFeedback(
      await rpc.call('messageFeedback/list', {
        'request': {'sessionId': sessionId},
      }),
    );
    return [for (final item in asListOrEmpty(asMap(value)?['items'])) ?MessageFeedback.fromJson(item)];
  }

  Future<MessageFeedback> putMessageFeedback(
    String sessionId,
    String messageId,
    FeedbackRating rating, {
    required String? ifVersion,
    String? note,
    FeedbackCategory? category,
  }) async {
    final value = _unwrapFeedback(
      await rpc.call('messageFeedback/put', {
        'request': {
          'sessionId': sessionId,
          'messageId': messageId,
          'rating': rating.name,
          'note': ?note,
          'category': ?category?.wire,
          'ifVersion': ifVersion,
        },
      }),
    );
    final item = MessageFeedback.fromJson(value);
    if (item == null) throw const DshProtocolException('messageFeedback/put returned no item');
    return item;
  }

  Future<void> deleteMessageFeedback(String sessionId, String messageId, {required String ifVersion}) async {
    _unwrapFeedback(
      await rpc.call('messageFeedback/delete', {
        'request': {'sessionId': sessionId, 'messageId': messageId, 'ifVersion': ifVersion},
      }),
    );
  }
}

Object? _unwrapFeedback(Object? result) {
  final map = asMapOrEmpty(result);
  if (map['ok'] == true) return map['value'];
  final error = asMapOrEmpty(map['error']);
  throw MessageFeedbackException(
    asString(error['code']) ?? 'unknown',
    current: MessageFeedback.fromJson(error['current']),
    details: error,
  );
}

String bumpedForkTitle(String title) {
  final ascii = RegExp(r'^(.*?)\((\d+)\)$').firstMatch(title);
  if (ascii != null) return '${ascii[1]}(${BigInt.parse(ascii[2]!) + BigInt.one})';
  final fullWidth = RegExp(r'^(.*?)（(\d+)）$').firstMatch(title);
  if (fullWidth != null) return '${fullWidth[1]}（${BigInt.parse(fullWidth[2]!) + BigInt.one}）';
  return '$title (1)';
}

int? forkPointAfterReply(Iterable<SessionLogEvent> events, int replySeq) {
  var found = false;
  for (final event in events) {
    if (!found) {
      if (event.seq < replySeq) continue;
      if (event.seq > replySeq || event is! AssistantMessageEvent || event.message.text.trim().isEmpty) return null;
      found = true;
      continue;
    }
    switch (event) {
      case TurnEndedEvent(:final reason):
        return reason.isError ? null : event.seq;
      case AssistantMessageEvent() || ToolCallEvent() || ToolResultEvent() || LlmRetryEvent():
        return null;
      default:
        break;
    }
  }
  return null;
}

int? forkPointBeforePrompt(Iterable<SessionLogEvent> events, int promptSeq) {
  final before = [
    for (final event in events)
      if (event.seq < promptSeq) event,
  ];
  var expected = promptSeq - 1;
  for (var i = before.length - 1; i >= 0; i--) {
    final event = before[i];
    if (event.seq != expected) return null;
    expected--;
    if (!_deliversPrompt(event)) return event.seq;
  }
  return null;
}

bool _deliversPrompt(SessionLogEvent event) =>
    event is InboxSplicedEvent ||
    event is TurnStartedEvent ||
    event is StepStartedEvent ||
    event.type == 'system/message';
