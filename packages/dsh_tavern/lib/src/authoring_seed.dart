import 'dart:typed_data';

import 'authoring.dart';

final class TavernAuthoringSeedInput {
  const TavernAuthoringSeedInput({required this.kind, required this.bytes, this.fileName});

  final TavernAuthoringTargetKind kind;
  final Uint8List bytes;
  final String? fileName;
}

enum TavernAuthoringMediaSelection {
  none,

  seedCaptured,

  currentSource,
}

final class TavernAuthoringSaveAsReceipt {
  const TavernAuthoringSaveAsReceipt({
    required this.outcome,
    this.newTarget,
    this.copiedMedia = const [],
    this.issues = const [],
  });

  final TavernAuthoringReceipt outcome;
  final TavernAuthoringTarget? newTarget;

  final List<String> copiedMedia;
  final List<TavernAuthoringIssue> issues;

  String get operationId => outcome.operationId;
  bool? get committed => outcome.committed;
  TavernAuthorityRevision? get authorityRevision => outcome.adoptedRevision == null
      ? null
      : TavernAuthorityRevision(domainId: outcome.domainId, revision: outcome.adoptedRevision!);
}
