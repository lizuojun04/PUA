library;

import 'dart:convert';

import 'errors.dart';

const _safeInteger = 9007199254740991;
const _tools = {
  'mcp__phone__open',
  'mcp__phone__intent',
  'mcp__phone__notify',
  'mcp__phone__clipboard',
  'mcp__phone__handoff',
};

Never _invalid() => throw const DshProtocolException('Invalid phone callback envelope');

Map<String, Object?> _object(Object? raw, Set<String> fields) {
  if (raw is! Map || raw.length != fields.length || raw.keys.any((key) => key is! String || !fields.contains(key))) {
    _invalid();
  }
  return raw.cast<String, Object?>();
}

String _id(Object? value) {
  if (value is! String || value.isEmpty || value.length > 256 || value.contains('\u0000')) _invalid();
  return value;
}

int _positive(Object? value) {
  if (value is! int || value < 1 || value > _safeInteger) _invalid();
  return value;
}

String _uuid(Object? value) {
  if (value is! String ||
      !RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$').hasMatch(value)) {
    _invalid();
  }
  return value;
}

Object? _freezeJson(Object? value) {
  if (value == null || value is String || value is bool || value is num && value.isFinite) return value;
  if (value is List) return List<Object?>.unmodifiable(value.map(_freezeJson));
  if (value is Map && value.keys.every((key) => key is String)) {
    return Map<String, Object?>.unmodifiable(value.map((key, item) => MapEntry(key as String, _freezeJson(item))));
  }
  _invalid();
}

final class DshPhoneRequest {
  DshPhoneRequest._(
    this.engineId,
    this.bridgeGeneration,
    this.requestId,
    this.sessionId,
    this.callId,
    this.tool,
    this.args,
    this.timeoutMs,
    this.deadlineMs,
  );

  factory DshPhoneRequest.fromJson(Object? raw) {
    final map = _object(raw, {
      'v',
      'engineId',
      'bridgeGeneration',
      'requestId',
      'sessionId',
      'callId',
      'tool',
      'args',
      'timeoutMs',
      'deadlineMs',
    });
    final tool = map['tool'];
    final args = _freezeJson(map['args']);
    if (map['v'] != 1 || tool is! String || !_tools.contains(tool) || args is! Map<String, Object?>) _invalid();
    final budget = tool == 'mcp__phone__handoff' ? 600000 : 30000;
    if (map['timeoutMs'] != budget) _invalid();
    final deadline = _positive(map['deadlineMs']);
    if (deadline < budget) _invalid();
    return DshPhoneRequest._(
      _id(map['engineId']),
      _positive(map['bridgeGeneration']),
      _uuid(map['requestId']),
      _id(map['sessionId']),
      _id(map['callId']),
      tool,
      args,
      budget,
      deadline,
    );
  }

  final String engineId;
  final int bridgeGeneration;
  final String requestId;
  final String sessionId;
  final String callId;
  final String tool;
  final Map<String, Object?> args;
  final int timeoutMs;
  final int deadlineMs;
  bool get isHandoff => tool == 'mcp__phone__handoff';

  Map<String, Object?> toJson() => {
    'v': 1,
    'engineId': engineId,
    'bridgeGeneration': bridgeGeneration,
    'requestId': requestId,
    'sessionId': sessionId,
    'callId': callId,
    'tool': tool,
    'args': args,
    'timeoutMs': timeoutMs,
    'deadlineMs': deadlineMs,
  };

  @override
  String toString() => 'DshPhoneRequest($tool)';
}

enum DshPhoneStatus {
  succeeded('succeeded'),
  failed('failed'),
  cancelled('cancelled'),
  timedOut('timed_out'),
  unknown('unknown');

  const DshPhoneStatus(this.wire);
  final String wire;
}

enum DshPhoneEffect {
  none('none'),
  openedUi('opened_ui'),
  notificationPublished('notification_published'),
  clipboardWritten('clipboard_written'),
  reminderScheduled('reminder_scheduled');

  const DshPhoneEffect(this.wire);
  final String wire;
}

enum DshPhoneEvidence {
  openedUi('opened_ui'),
  userConfirmed('user_confirmed'),
  unknown('unknown');

  const DshPhoneEvidence(this.wire);
  final String wire;
}

T _enum<T extends Enum>(List<T> values, Object? raw, String Function(T) wire) {
  for (final value in values) {
    if (wire(value) == raw) return value;
  }
  _invalid();
}

final class DshPhoneResult {
  const DshPhoneResult({
    required this.status,
    required this.effect,
    required this.evidence,
    required this.dispatched,
    required this.code,
    required this.message,
  });

  factory DshPhoneResult.fromJson(Object? raw) {
    final map = _object(raw, {'status', 'effect', 'evidence', 'dispatched', 'code', 'message'});
    final code = map['code'];
    final message = map['message'];
    if (map['dispatched'] is! bool ||
        code is! String ||
        !RegExp(r'^[a-z][a-z0-9_]{0,63}$').hasMatch(code) ||
        message is! String ||
        utf8.encode(message).length > 8192) {
      _invalid();
    }
    return DshPhoneResult(
      status: _enum(DshPhoneStatus.values, map['status'], (value) => value.wire),
      effect: _enum(DshPhoneEffect.values, map['effect'], (value) => value.wire),
      evidence: _enum(DshPhoneEvidence.values, map['evidence'], (value) => value.wire),
      dispatched: map['dispatched'] as bool,
      code: code,
      message: message,
    );
  }

  final DshPhoneStatus status;
  final DshPhoneEffect effect;
  final DshPhoneEvidence evidence;
  final bool dispatched;
  final String code;
  final String message;

  void validateFor(DshPhoneRequest request) {
    DshPhoneResult.fromJson(toJson());
    if (status != DshPhoneStatus.succeeded) {
      if (effect != DshPhoneEffect.none || evidence != DshPhoneEvidence.unknown) _invalid();
      return;
    }
    if (effect == DshPhoneEffect.reminderScheduled) {
      if (!dispatched ||
          evidence != DshPhoneEvidence.unknown ||
          request.tool != 'mcp__phone__intent' ||
          !const {'alarm', 'timer'}.contains(request.args['kind'])) {
        _invalid();
      }
      return;
    }
    final expected = switch (request.tool) {
      'mcp__phone__open' || 'mcp__phone__intent' => (DshPhoneEffect.openedUi, DshPhoneEvidence.openedUi),
      'mcp__phone__notify' => (DshPhoneEffect.notificationPublished, DshPhoneEvidence.unknown),
      'mcp__phone__clipboard' => (DshPhoneEffect.clipboardWritten, DshPhoneEvidence.unknown),
      'mcp__phone__handoff' => (DshPhoneEffect.none, DshPhoneEvidence.userConfirmed),
      _ => _invalid(),
    };
    if (!dispatched || effect != expected.$1 || evidence != expected.$2) _invalid();
  }

  Map<String, Object?> toJson() => {
    'status': status.wire,
    'effect': effect.wire,
    'evidence': evidence.wire,
    'dispatched': dispatched,
    'code': code,
    'message': message,
  };

  @override
  String toString() => 'DshPhoneResult(${status.name}, ${effect.name}, $code)';
}
