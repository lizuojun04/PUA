import '../js_string.dart';
import 'preset.dart';

enum ToolReasoningMode {
  disabled('disabled'),
  sinceLastUser('since_last_user'),
  activeChain('active_chain');

  const ToolReasoningMode(this.value);
  final String value;
}

ToolReasoningMode effectiveToolReasoningMode(Map<String, Object?> settings, {required String source}) {
  if (!const {'openrouter', 'custom'}.contains(source) || !presetTruthy(settings['show_thoughts'])) {
    return ToolReasoningMode.disabled;
  }
  final value = presetString(settings['tool_reasoning_mode'] ?? '');
  return switch (value) {
    'since_last_user' => ToolReasoningMode.sinceLastUser,
    'active_chain' => ToolReasoningMode.activeChain,
    _ => ToolReasoningMode.disabled,
  };
}

final class ToolReasoningHistoryRow {
  ToolReasoningHistoryRow.fromJson(Map<String, Object?> value) : _data = _freeze(value) as Map<String, Object?>;

  final Map<String, Object?> _data;
  Object? get role => _data['role'];
  Object? get content => _copy(_data['content']);
  Object? get reasoning => _copy(_data['reasoning']);

  List<Map<String, Object?>>? get invocations {
    final value = _data['invocations'];
    return value is List<Object?> ? [for (final item in value) _copy(item) as Map<String, Object?>] : null;
  }

  bool get _hasInvocations => _data['invocations'] is List<Object?>;
  Map<String, Object?> toJson() => _copy(_data) as Map<String, Object?>;
}

ToolReasoningHistoryRow projectToolReasoningProvenance(
  ToolReasoningHistoryRow row, {
  required String source,
  required String model,
  required Object? originSource,
  required Object? originModel,
  bool group = false,
  String characterName = '',
}) {
  final result = row.toJson();
  final sameModel = originSource == source && originModel == model;
  final otherGroupMember = group && result['name'] != characterName;
  result['reasoning'] = sameModel && !otherGroupMember ? presetString(result['reasoning'] ?? '') : '';
  if (!sameModel || otherGroupMember) result['signature'] = null;

  final invocations = row.invocations;
  if (invocations != null) {
    if (!sameModel) {
      for (final invocation in invocations) {
        if (presetTruthy(invocation['signature']) || presetTruthy(invocation['reasoning'])) {
          invocation
            ..remove('signature')
            ..remove('reasoning');
        }
      }
    }
    result['invocations'] = invocations;
  }
  return ToolReasoningHistoryRow.fromJson(result);
}

final class ToolReasoningProjection {
  ToolReasoningProjection._(List<Map<String, Object?>> invocations, this.reasoning)
    : _invocations = _freeze(invocations) as List<Object?>;

  final List<Object?> _invocations;
  final String? reasoning;
  List<Map<String, Object?>> get invocations => [for (final item in _invocations) _copy(item) as Map<String, Object?>];
}

ToolReasoningProjection? projectToolReasoning(
  List<ToolReasoningHistoryRow> history,
  int index, {
  required ToolReasoningMode mode,
  bool toolsSupported = true,
}) {
  final row = history[index];
  if (!toolsSupported) return null;
  final invocations = row.invocations;
  if (invocations == null) return null;

  final promptIndex = history.indexOf(row);
  final lastUser = history.lastIndexWhere((candidate) => candidate.role == 'user');
  final eligible = mode != ToolReasoningMode.disabled && promptIndex > lastUser;
  var previousReasoning = '';
  if (eligible) {
    for (var prior = promptIndex - 1; prior > lastUser; prior--) {
      final candidate = history[prior];
      final hasAssistantText =
          candidate.role == 'assistant' &&
          !candidate._hasInvocations &&
          candidate._data['content'] is String &&
          trimJsWhitespace(candidate._data['content']! as String).isNotEmpty;
      if (mode == ToolReasoningMode.activeChain) {
        if (candidate.role == 'tool' || candidate.role == 'assistant' && candidate._hasInvocations) continue;
        if (hasAssistantText) previousReasoning = presetString(candidate._data['reasoning'] ?? '');
        break;
      }
      if (!hasAssistantText) continue;
      final reasoning = presetString(candidate._data['reasoning'] ?? '');
      if (reasoning.isNotEmpty) {
        previousReasoning = reasoning;
        break;
      }
    }
  }
  for (final invocation in invocations) {
    if (!eligible) {
      invocation.remove('reasoning');
    } else if (previousReasoning.isNotEmpty && !presetTruthy(invocation['reasoning'])) {
      invocation['reasoning'] = previousReasoning;
    }
  }
  String? messageReasoning;
  if (mode != ToolReasoningMode.disabled) {
    for (final invocation in invocations) {
      final reasoning = invocation['reasoning'];
      if (reasoning is String && reasoning.isNotEmpty) {
        messageReasoning = reasoning;
        break;
      }
    }
  }
  return ToolReasoningProjection._(invocations, messageReasoning);
}

Object? _freeze(Object? value) => switch (value) {
  Map<String, Object?>() => Map<String, Object?>.unmodifiable({
    for (final entry in value.entries) entry.key: _freeze(entry.value),
  }),
  List<Object?>() => List<Object?>.unmodifiable(value.map(_freeze)),
  _ => value,
};

Object? _copy(Object? value) => switch (value) {
  Map<String, Object?>() => {for (final entry in value.entries) entry.key: _copy(entry.value)},
  List<Object?>() => value.map(_copy).toList(),
  _ => value,
};
