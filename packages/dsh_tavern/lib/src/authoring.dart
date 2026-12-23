import 'import_report.dart';
import 'regex/regex_types.dart';

final class TavernAuthoringException implements Exception {
  const TavernAuthoringException(
    this.code,
    this.message, {
    this.physicalResourceId,
    this.changeId,
    this.receipt,
    this.cause,
    this.blockedOperationId,
    this.blockedDomainId,
  });

  final String code;
  final String message;
  final String? physicalResourceId;
  final String? changeId;
  final TavernAuthoringReceipt? receipt;
  final Object? cause;
  final String? blockedOperationId;
  final String? blockedDomainId;

  String? get operationId => receipt?.operationId;
  String? get domainId => receipt?.domainId;
  bool? get committed => receipt?.committed;

  @override
  String toString() => 'TavernAuthoringException($code): $message';
}

enum TavernAuthoringTargetKind { character, lorebook, regexLibrary, preset }

enum TavernAuthoringSourceOrigin { existing, seed }

final class TavernAuthoringTarget {
  const TavernAuthoringTarget({required this.kind, required this.id});

  final TavernAuthoringTargetKind kind;
  final String id;

  String get physicalResourceId => switch (kind) {
    TavernAuthoringTargetKind.character => 'character:$id',
    TavernAuthoringTargetKind.lorebook => 'lorebook:$id',
    TavernAuthoringTargetKind.regexLibrary => 'regex-library',
    TavernAuthoringTargetKind.preset => 'preset:$id',
  };
}

final class TavernAuthorityRevision {
  const TavernAuthorityRevision({required this.domainId, required this.revision});

  final String domainId;
  final int revision;

  @override
  bool operator ==(Object other) =>
      other is TavernAuthorityRevision && other.domainId == domainId && other.revision == revision;

  @override
  int get hashCode => Object.hash(domainId, revision);
}

final class TavernAuthoringSource {
  const TavernAuthoringSource({
    required this.target,
    required this.sourceFormat,
    required this.base,
    this.mediaRefs = const [],
    this.authorityRevision,
    this.applySupported = false,
    this.origin = TavernAuthoringSourceOrigin.existing,
  });

  final TavernAuthoringTarget target;
  final TavernAuthoringSourceOrigin origin;
  String get physicalResourceId => target.physicalResourceId;
  final String sourceFormat;
  final Map<String, Object?> base;
  final List<String> mediaRefs;
  final TavernAuthorityRevision? authorityRevision;

  final bool applySupported;
}

enum TavernAuthoringChangeKind { set, remove }

final class TavernAuthoringChange {
  const TavernAuthoringChange({
    required this.id,
    required this.physicalResourceId,
    required this.path,
    required this.operation,
    this.value,
    this.dependsOn = const [],
  });

  final String id;
  final String physicalResourceId;
  final String path;
  final TavernAuthoringChangeKind operation;
  final Object? value;
  final List<String> dependsOn;
}

final class TavernAuthoringDiff {
  const TavernAuthoringDiff({
    required this.changeId,
    required this.physicalResourceId,
    required this.path,
    required this.beforeExists,
    required this.before,
    required this.afterExists,
    required this.after,
  });

  final String changeId;
  final String physicalResourceId;
  final String path;
  final bool beforeExists;
  final Object? before;
  final bool afterExists;
  final Object? after;
}

final class TavernAuthoringDraft {
  const TavernAuthoringDraft({
    required this.id,
    required this.draftRevision,
    required this.sources,
    required this.changes,
    required this.createdAt,
    required this.updatedAt,
  });

  final String id;
  final int draftRevision;
  final List<TavernAuthoringSource> sources;
  final List<TavernAuthoringChange> changes;
  final DateTime createdAt;
  final DateTime updatedAt;
}

final class TavernAuthoringDraftSummary {
  const TavernAuthoringDraftSummary({
    required this.id,
    required this.draftRevision,
    required this.targets,
    required this.updatedAt,
  });

  final String id;
  final int draftRevision;
  final List<TavernAuthoringTarget> targets;
  final DateTime updatedAt;
}

final class TavernAuthoringPreview {
  const TavernAuthoringPreview({
    required this.draftId,
    required this.draftRevision,
    required this.changeIds,
    required this.candidates,
    required this.diffs,
    required this.reports,
    required this.issues,
  });

  final String draftId;
  final int draftRevision;
  final List<String> changeIds;
  final Map<String, Map<String, Object?>> candidates;
  final List<TavernAuthoringDiff> diffs;
  final Map<String, List<TavernImportReport>> reports;
  final Map<String, List<TavernImportFinding>> issues;
}

final class TavernAuthoringRegexTest {
  const TavernAuthoringRegexTest({
    required this.draftId,
    required this.draftRevision,
    required this.physicalResourceId,
    required this.scriptPath,
    required this.compilation,
    this.match,
  });

  final String draftId;
  final int draftRevision;
  final String physicalResourceId;
  final String scriptPath;
  final RegexCompileResult compilation;
  final RegexMatchResult? match;
}

enum TavernAuthoringOperationState { prepared, notAdopted, unconfirmed, adopted, published, noChange }

final class TavernAuthoringIssue {
  const TavernAuthoringIssue({required this.type, required this.message});
  final String type;
  final String message;
}

final class TavernAuthoringReceipt {
  const TavernAuthoringReceipt({
    required this.domainId,
    required this.operationId,
    required this.physicalResourceId,
    required this.state,
    this.adoptedRevision,
    required this.historyPending,
    this.issue,
  });

  final String domainId;
  final String operationId;
  final String physicalResourceId;
  final TavernAuthoringOperationState state;
  final int? adoptedRevision;
  final bool historyPending;
  final TavernAuthoringIssue? issue;

  bool? get committed => switch (state) {
    TavernAuthoringOperationState.prepared || TavernAuthoringOperationState.unconfirmed => null,
    TavernAuthoringOperationState.notAdopted || TavernAuthoringOperationState.noChange => false,
    TavernAuthoringOperationState.adopted || TavernAuthoringOperationState.published => true,
  };
}

final class TavernAuthoringOperation extends TavernAuthoringReceipt {
  const TavernAuthoringOperation({
    required super.domainId,
    required super.operationId,
    required super.physicalResourceId,
    required super.state,
    super.adoptedRevision,
    required super.historyPending,
    super.issue,
    required this.request,
    required this.before,
    required this.after,
    required this.createdAt,
    required this.updatedAt,
  });

  final Map<String, Object?> request;
  final Map<String, Object?> before;
  final Map<String, Object?> after;
  final DateTime createdAt;
  final DateTime updatedAt;
}

final class TavernAuthoringRevisionSummary {
  const TavernAuthoringRevisionSummary({
    required this.domainId,
    required this.physicalResourceId,
    required this.revision,
    required this.operationId,
    required this.at,
  });
  final String domainId;
  final String physicalResourceId;
  final int revision;
  final String operationId;
  final DateTime at;
}
