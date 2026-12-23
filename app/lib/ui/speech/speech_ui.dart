import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../speech/call/voice_call.dart';
import '../../speech/deepseek_speech.dart';
import '../../speech/read_aloud.dart';
import '../chat/secret_mask.dart';
import '../common/brief_notice.dart';

String speechErrorText(L10n l10n, Object error, {bool listening = false}) => switch (error) {
  ReadAloudNotSetUp() => l10n.speechNotSetUp,
  CallSendFailed() => l10n.speechCallSendFailed,
  DeepSeekSpeechError(:final failure) => switch (failure) {
    DeepSeekSpeechFailure.noCredential => l10n.speechNoCredential,
    DeepSeekSpeechFailure.accountUnusable => l10n.speechAccountUnusable,
    DeepSeekSpeechFailure.signIn => l10n.speechSignIn,
    DeepSeekSpeechFailure.unauthorized => l10n.speechUnauthorized,
    DeepSeekSpeechFailure.insufficientBalance => l10n.speechBalance,
    DeepSeekSpeechFailure.rateLimited => l10n.speechRateLimited,
    DeepSeekSpeechFailure.rejected => listening ? l10n.speechNotHeard : l10n.speechNothingToRead,
    DeepSeekSpeechFailure.tooLarge => l10n.speechTooLong,
    DeepSeekSpeechFailure.busy => l10n.speechBusy,
    DeepSeekSpeechFailure.network => l10n.speechNetwork,
    DeepSeekSpeechFailure.protocol => listening ? l10n.speechListenFailed : l10n.speechReadFailed,
    DeepSeekSpeechFailure.insecure => l10n.speechInsecure,
  },
  _ => listening ? l10n.speechListenFailed : l10n.speechReadFailed,
};

void readAloudReply(BuildContext context, String id, String markdown) {
  final l10n = context.l10n;
  final messenger = ScaffoldMessenger.maybeOf(context);
  unawaited(
    ProviderScope.containerOf(context, listen: false)
        .read(readAloudProvider.notifier)
        .toggle(
          id,
          maskSecrets(markdown, mark: ''),
          onError: (error) => messenger?.showBriefNotice(speechErrorText(l10n, error)),
        ),
  );
}
