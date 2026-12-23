enum PhoneOperatorRequestOutcome { success, failure, cancelled }

final class PhoneOperatorRequestReceipt {
  const PhoneOperatorRequestReceipt({
    required this.requestId,
    required this.nativeTaskId,
    required this.startedAt,
    required this.endedAt,
    required this.outcome,
    required this.inputTokens,
    required this.outputTokens,
    required this.cachedInputTokens,
    required this.cachedInputSource,
  });

  final String requestId;
  final int nativeTaskId;
  final Duration startedAt;
  final Duration endedAt;
  final PhoneOperatorRequestOutcome outcome;

  final int? inputTokens;
  final int? outputTokens;
  final int? cachedInputTokens;

  final String? cachedInputSource;
}
