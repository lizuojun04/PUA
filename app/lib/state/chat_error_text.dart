import 'dart:convert';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/foundation.dart';

import '../l10n/l10n.dart';
import 'engine_error_text.dart';

typedef ChatError = ({String text, String? detail});

ChatError chatError(Object error, {required String action}) {
  final detail = switch (error) {
    DshRemoteException(:final code, :final message, :final details) =>
      details.isEmpty ? '$code\n$message' : '$code\n$message\n${jsonEncode(details)}',
    _ => '$error',
  };
  debugPrint('$action: $detail');
  final reason = switch (error) {
    DshRemoteException(:final code, :final details) => switch (code) {
      'session/agent-busy' => appL10n.stateChatAgentBusy,
      'session/writer-held' => appL10n.stateChatWriterHeld,
      'session/model-unavailable' || 'session/provider-models-unavailable' => appL10n.stateChatModelUnavailable,
      'session/attachment-invalid' => appL10n.stateChatAttachmentInvalid,
      'session/fork-unavailable' => appL10n.stateChatForkUnavailable,
      'agent-preset/invalid' => appL10n.stateChatPresetBroken,
      'agent-preset/not-found' => switch (details['agentPreset']) {
        final String preset => appL10n.stateChatPresetGone(preset),
        _ => appL10n.stateChatPresetMissing,
      },
      'agent-preset/no-default' => appL10n.stateChatPresetMissing,
      'FRAME_TOO_LARGE' => appL10n.stateChatImagesTooLarge,
      'WORKSPACE_UPLOAD_UNSUPPORTED' => appL10n.stateRemoteUploadUnsupported,
      'WORKSPACE_UPLOAD_TOO_LARGE' => appL10n.stateRemoteUploadTooLarge,
      'UPLOAD_INVALID_NAME' => appL10n.stateRemoteUploadNameInvalid,
      'UPLOAD_WORKSPACE_UNAVAILABLE' => appL10n.stateRemoteUploadWorkspaceUnavailable,
      'UPLOAD_WORKSPACE_CHANGED' => appL10n.stateRemoteUploadWorkspaceChanged,
      'UPLOAD_LIMIT' => appL10n.stateRemoteUploadLimit,
      _ => engineErrorReason(error),
    },
    DshHttpException() => engineErrorReason(error) ?? appL10n.commonEngineUnreachable,
    _ => engineErrorReason(error),
  };
  return (text: reason == null ? action : appL10n.stateActionReason(action, reason), detail: detail);
}

String chatErrorText(Object error, {required String action}) => chatError(error, action: action).text;

String chatFailureCategory(Object error) => switch (error) {
  DshRemoteException(code: 'session/writer-held') => 'session_writer_held',
  DshRemoteException() => 'remote_other',
  DshTransportException() => 'transport',
  DshCarrierLostException() => 'carrier_lost',
  DshHttpException() => 'http',
  DshProtocolException() => 'protocol',
  DshCarrierRefusedException() => 'carrier_refused',
  DshClosedException() => 'closed',
  _ => 'unknown',
};

final _hostCode = RegExp(r'^[a-z][a-z0-9-]{0,31}(?:/[a-z0-9-]{1,48}){1,2}$');

String chatFailureCode(Object error) => switch (error) {
  DshRemoteException(:final code) when chatFailureCategory(error) == 'remote_other' && _hostCode.hasMatch(code) =>
    ' code=$code',
  _ => '',
};
