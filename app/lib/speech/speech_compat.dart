import 'package:flutter/services.dart';
import '../speech/voice_output_source.dart';
import '../diagnostics/diagnostics_channel.dart';

extension SpeechVoiceCompatibility on SpeechOutputSettings {
  bool get usesDeepSeekSpeech => source == SpeechOutputSource.deepseek;
}

extension SpeechDiagnosticsCompatibility on DiagnosticsChannel {
  Future<void> recordVoiceStage(String stage, {String backend = 'unknown', int? code}) async {
    const stages = {'synthesis_requested', 'playback_opening', 'playback_started', 'failed'};
    if (!stages.contains(stage) || !{'deepseek', 'unknown'}.contains(backend)) return;
    try {
      await channel.invokeMethod<void>('recordVoiceStage', {'stage': stage, 'backend': backend, 'code': ?code});
    } on MissingPluginException catch (_) {} on PlatformException catch (_) {}
  }
}
