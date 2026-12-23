import '../l10n/l10n.dart';

const modelRefusalCodes = {'CLIENT_UPGRADE_REQUIRED', 'MODEL_UNSUPPORTED', 'UNSUPPORTED_REASONING_EFFORT'};

final _forbidden = RegExp(r'\b403\b|permission[_ ](denied|error)', caseSensitive: false);

String turnFailureText(String? code, {String? message}) => switch (code) {
  'AUTH' when message != null && _forbidden.hasMatch(message) => appL10n.chatErrForbidden,
  'AUTH' || 'INVALID_CREDENTIAL' => appL10n.chatErrApiKey,
  'QUOTA' => appL10n.chatErrBalance,
  'ACCOUNT_QUOTA' => appL10n.chatErrAccountQuota,
  'SIWC_SIGN_IN_REQUIRED' => appL10n.chatSubscriptionExpired('OpenAI'),
  'subscription_sharing_usage_limit_exceeded' => appL10n.chatErrRateLimit,
  'RATE_LIMIT' => appL10n.chatErrRateLimit,
  'CONTEXT_WINDOW_EXCEEDED' => appL10n.chatErrContextLength,
  'SERVER' => appL10n.chatErrModelUnavailable,
  final value? when RegExp(r'^HTTP_5\d\d$').hasMatch(value) => appL10n.chatErrModelUnavailable,
  'TIMEOUT' => appL10n.chatErrModelTimeout,
  'TRANSPORT' => appL10n.chatErrModelConnection,
  'EMPTY_RESPONSE' => appL10n.chatErrModelEmpty,
  'CLIENT_UPGRADE_REQUIRED' => appL10n.chatErrEngineOutdated,
  'MODEL_UNSUPPORTED' => appL10n.chatErrModelUnsupported,
  'UNSUPPORTED_REASONING_EFFORT' => appL10n.chatErrReasoningEffortUnsupported,
  _ => appL10n.chatErrTurn,
};
