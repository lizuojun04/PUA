import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../speech/voice_cloud.dart';
import '../../../state/account_state.dart';
import '../../../state/android_features.dart';
import '../../../state/connection_state.dart';
import '../../../state/hosts_state.dart' show HostKind, activeHostProvider;
import '../../../state/streaming_asr_state.dart';
import '../../../state/streaming_pcm_state.dart';
import '../../../state/voice_model_state.dart';
import '../../../state/voice_settings.dart';
import '../../../state/voice_state.dart';
import '../../../usage/usage_stats.dart';
import '../../../voice/live_words.dart';
import '../../../voice/live_words_model.dart';
import '../../../voice/streaming_pcm.dart';
import 'voice_controller.dart';

VoiceInputController chatVoiceInput(WidgetRef ref, TextEditingController input, bool Function() mounted) {
  final voice = VoiceInputController(
    input: input,
    bridge: ref.read(voiceBridgeProvider),
    allowRemote: ref.read(voiceSettingsProvider.notifier).allowsRemote,
    mode: () async {
      final mode = await ref.read(voiceSettingsProvider.notifier).ready();
      return mounted() && ref.read(harmonyLocalVoiceProvider) ? voiceModeOnHarmonyLocal(mode) : mode;
    },
    harmony: () => ref.read(operatingSystemProvider) == 'ohos',
    cloud: (mode) => ref.read(voiceCloudProvider)(mode),
    cloudLikely: () => ref.read(voiceCloudLikelyProvider)(),
    signedIn: () => ref.read(accountProvider).signedIn,
    liveWords: (onWords) async {
      final pcm = ref.read(streamingPcmCaptureProvider);
      final asr = ref.read(streamingAsrProvider);
      try {
        final chosen = await liveWordsModel(ref);
        if (chosen == null || !mounted()) return null;
        final live = LiveWords(pcm, asr, chosen.model, StreamingPcmSource.dictation, onWords, trial: chosen.trial);
        await live.start();
        return live;
      } on Object {
        return null;
      }
    },
    modelReady: () =>
        mounted() &&
        (ref.read(activeConnectionProvider).value?.isLocal ?? false) &&
        ref.read(voiceModelProvider).status == VoiceModelStatus.ready,
    client: () => mounted() ? ref.read(activeConnectionProvider).value?.client : null,
    inputOwner: () => mounted() ? ref.read(activeHostProvider) : null,
    onRecognized: () {
      if (mounted()) ref.read(usageStatsProvider.notifier).count(UsageCount.voice);
    },
  );
  ref.listenManual(voiceModelProvider.select((s) => s.status == VoiceModelStatus.ready), (_, _) {
    if (mounted() && (ref.read(activeConnectionProvider).value?.isLocal ?? false)) {
      unawaited(voice.refreshAfterModelChange());
    }
  });
  ref.listenManual(voiceSettingsProvider, (_, _) {
    if (mounted() && ref.read(activeConnectionProvider).value?.kind == HostKind.relay) {
      unawaited(voice.refreshAfterModelChange());
    }
  });
  return voice;
}
