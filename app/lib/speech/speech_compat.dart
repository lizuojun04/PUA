import 'package:flutter/services.dart';
import '../companion/companion_voice_source.dart';
import '../diagnostics/diagnostics_channel.dart';

extension SpeechVoiceCompatibility on CompanionVoiceSettings {
  bool get usesDeepSeekSpeech => source == CompanionVoiceSource.deepseek;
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
