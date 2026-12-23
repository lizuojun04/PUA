part of '../spreset.dart';

abstract interface class TavernSPresetToolCapabilityHost {
  FutureOr<TavernSPresetToolModelLookup> lookupSPresetToolModel(
    TavernSPresetToolCapabilityRequest request,
    TavernScriptCancellation cancellation,
  );
}

final class TavernSPresetToolCapabilityRequest {
  const TavernSPresetToolCapabilityRequest({
    required this.generationId,
    required this.chatId,
    required this.source,
    required this.model,
  });
  final String generationId, chatId, source, model;
  Map<String, Object?> toJson() => {'generationId': generationId, 'chatId': chatId, 'source': source, 'model': model};
}

enum TavernSPresetToolModelLookupKind { notSupplied, noMatch, matched }

final class TavernSPresetToolModelLookup {
  const TavernSPresetToolModelLookup.notSupplied({this.reason})
    : kind = TavernSPresetToolModelLookupKind.notSupplied,
      _row = null;
  const TavernSPresetToolModelLookup.noMatch()
    : kind = TavernSPresetToolModelLookupKind.noMatch,
      _row = null,
      reason = null;
  TavernSPresetToolModelLookup.matched(Map<String, Object?> row)
    : kind = TavernSPresetToolModelLookupKind.matched,
      _row = _spObjectCopy(row),
      reason = null;

  final TavernSPresetToolModelLookupKind kind;
  final String? reason;
  final Map<String, Object?>? _row;
  Map<String, Object?>? get row => _row == null ? null : _spObjectCopy(_row);
}

bool spresetToolModelSupportsTools(String source, TavernSPresetToolModelLookup lookup) {
  final row = lookup._row;
  if (lookup.kind == TavernSPresetToolModelLookupKind.matched && row != null) {
    switch (source) {
      case 'pollinations':
        return presetTruthy(row['tools']);
      case 'fireworks':
        return presetTruthy(row['supports_tools']);
      case 'openrouter':
        return _spresetCapabilityIncludes(row['supported_parameters'], 'tools');
      case 'mistralai':
        return presetTruthy(_spMap(row['capabilities'])['function_calling']);
      case 'aimlapi':
        return _spresetCapabilityIncludes(row['features'], 'openai/chat-completion.function');
      case 'chutes':
        return _spresetCapabilityIncludes(row['supported_features'], 'tools');
      case 'electronhub':
        return presetTruthy(_spMap(row['metadata'])['function_call']);
      case 'workers_ai':
        final properties = row['properties'];
        if (properties is! List<Object?>) return false;
        for (final property in properties) {
          if (property == null) {
            throw const SPresetException('ToolCapability', 'Cannot read property_id of a null model property.');
          }
          final item = _spMap(property);
          if (item['property_id'] == 'function_calling' && item['value'] == 'true') return true;
        }
        return false;
    }
  }
  return const {
    'openai',
    'custom',
    'mistralai',
    'claude',
    'openrouter',
    'aimlapi',
    'groq',
    'cohere',
    'deepseek',
    'makersuite',
    'vertexai',
    'ai21',
    'xai',
    'pollinations',
    'moonshot',
    'fireworks',
    'cometapi',
    'chutes',
    'electronhub',
    'azure_openai',
    'zai',
    'siliconflow',
    'nanogpt',
    'workers_ai',
    'minimax',
  }.contains(source);
}

bool _spresetCapabilityIncludes(Object? value, String needle) {
  if (value == null) return false;
  if (value is List<Object?>) return value.contains(needle);
  if (value is String) return value.contains(needle);
  throw const SPresetException('ToolCapability', 'The model capability includes member is not callable.');
}
