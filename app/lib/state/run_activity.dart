enum ActivityKind {
  stopping,

  waiting,

  thinking,

  writing,

  tool,

  approval,

  question,

  retry,

  compaction,
}

typedef AfterTool = ({String name, String? command, bool failed});

class RunActivity {
  const RunActivity({
    required this.kind,
    required this.title,
    this.detail = '',
    this.detailIsCode = false,
    this.toolName,
    this.since,
    this.skew = Duration.zero,
    this.todoDone = 0,
    this.todoTotal = 0,
    this.turnStart,
    this.narration,
    this.firstStep = false,
    this.after,
    this.toolsDone = 0,
    this.rateLimited = false,
  });

  final ActivityKind kind;
  final String title;
  final String detail;
  final bool detailIsCode;
  final String? toolName;

  final DateTime? since;
  final Duration skew;
  final int todoDone;
  final int todoTotal;

  final DateTime? turnStart;

  final String? narration;

  final bool firstStep;

  final AfterTool? after;

  final int toolsDone;

  final bool rateLimited;

  bool get waiting => kind == ActivityKind.approval || kind == ActivityKind.question;

  bool get modelPhase => kind == ActivityKind.waiting || kind == ActivityKind.thinking || kind == ActivityKind.writing;

  @override
  bool operator ==(Object other) =>
      other is RunActivity &&
      other.kind == kind &&
      other.title == title &&
      other.detail == detail &&
      other.detailIsCode == detailIsCode &&
      other.toolName == toolName &&
      other.since == since &&
      other.skew == skew &&
      other.todoDone == todoDone &&
      other.todoTotal == todoTotal &&
      other.turnStart == turnStart &&
      other.narration == narration &&
      other.firstStep == firstStep &&
      other.after == after &&
      other.toolsDone == toolsDone &&
      other.rateLimited == rateLimited;

  @override
  int get hashCode => Object.hash(
    kind,
    title,
    detail,
    detailIsCode,
    toolName,
    since,
    skew,
    todoDone,
    todoTotal,
    turnStart,
    narration,
    firstStep,
    after,
    toolsDone,
    rateLimited,
  );
}
