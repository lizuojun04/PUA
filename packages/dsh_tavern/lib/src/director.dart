import 'dart:convert';

import 'api.dart' show TavernUsage;

class TavernDirectorRun {
  TavernDirectorRun({
    required this.id,
    required this.chatId,
    required this.sourceKind,
    this.sourceNodeId,
    required this.sourceFingerprint,
    required this.startedAt,
    required this.finishedAt,
    required this.success,
    required this.automatic,
    this.reportedUsage,
    this.failure,
    Map<String, Object?>? output,
    List<Map<String, Object?>> issues = const [],
  }) : _output = output == null ? null : jsonEncode(output),
       _issues = jsonEncode(issues);

  final String id;
  final String chatId;

  final String sourceKind;
  final String? sourceNodeId;
  final String sourceFingerprint;
  final DateTime startedAt;
  final DateTime finishedAt;
  final bool success;
  final bool automatic;
  final TavernUsage? reportedUsage;
  final String? failure;
  final String? _output;
  final String _issues;
  bool get notesSpoiler => true;
  Map<String, Object?>? get output => _output == null ? null : jsonDecode(_output) as Map<String, Object?>;
  List<Map<String, Object?>> get issues => [
    for (final item in jsonDecode(_issues) as List<Object?>) item as Map<String, Object?>,
  ];
  String? get notes => output?['notes'] as String?;
  String? get beat => output?['beat'] as String?;
  List<Map<String, Object?>> _rows(String key) => [
    for (final item in output?[key] as List<Object?>? ?? const []) item as Map<String, Object?>,
  ];
  List<Map<String, Object?>> get prefetch => _rows('prefetch');
  List<Map<String, Object?>> get suggestions => _rows('suggestions');

  List<Map<String, Object?>> get events => _rows('events');
}

class TavernDirectorSnapshot {
  TavernDirectorSnapshot({
    required this.chatId,
    required this.automaticEnabled,
    required this.pendingJobs,
    required this.running,
    this.latestSuccess,
    this.latestAttempt,
    required this.stale,
    List<Map<String, Object?>> issues = const [],
    Map<String, Object?>? story,
    Map<String, Object?>? eventRules,
  }) : _issues = jsonEncode(issues),
       _story = story == null ? null : jsonEncode(story),
       _eventRules = eventRules == null ? null : jsonEncode(eventRules);
  final String chatId;

  final bool automaticEnabled;

  final int pendingJobs;
  final bool running;
  final TavernDirectorRun? latestSuccess;
  final TavernDirectorRun? latestAttempt;
  final bool stale;
  final String _issues;
  final String? _story;
  final String? _eventRules;

  Map<String, Object?>? get story => _story == null ? null : jsonDecode(_story) as Map<String, Object?>;

  Map<String, Object?>? get eventRules => _eventRules == null ? null : jsonDecode(_eventRules) as Map<String, Object?>;
  List<Map<String, Object?>> get issues => [
    for (final item in jsonDecode(_issues) as List<Object?>) item as Map<String, Object?>,
  ];
}

class TavernDirectorEvent {
  const TavernDirectorEvent({
    required this.id,
    required this.runId,
    required this.chatId,
    required this.name,
    required this.data,
    required this.createdAt,
    required this.sourceKind,
    this.sourceNodeId,
    required this.sourceFingerprint,
  }) : unavailableReason = null;

  const TavernDirectorEvent.unavailable({required this.id, required this.chatId, required String reason})
    : unavailableReason = reason,
      runId = null,
      name = null,
      data = null,
      createdAt = null,
      sourceKind = null,
      sourceNodeId = null,
      sourceFingerprint = null;
  final String id;
  final String? runId;
  final String chatId;
  final String? name;
  final String? data;
  final DateTime? createdAt;
  final String? sourceKind;
  final String? sourceNodeId;
  final String? sourceFingerprint;
  final String? unavailableReason;
  bool get available => unavailableReason == null;
  String get status => available ? 'pending' : 'unavailable';
  String get source => 'director';
}
