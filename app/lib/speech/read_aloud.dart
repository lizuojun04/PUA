import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../companion/companion_voice.dart';
import '../companion/companion_voice_source.dart';
import 'deepseek_speech.dart';
import 'speech_audio.dart';
import 'speech_out.dart';
import 'speech_settings.dart';

enum ReadAloudPhase { idle, loading, playing }

class ReadAloudState {
  const ReadAloudState({this.id, this.phase = ReadAloudPhase.idle});

  final String? id;
  final ReadAloudPhase phase;

  ReadAloudPhase phaseOf(String messageId) => messageId == id ? phase : ReadAloudPhase.idle;
}

class ReadAloudController extends Notifier<ReadAloudState> {
  SpeechOut? _out;

  int _run = 0;
  StreamSubscription<SpeechOutEvent>? _sub;

  @override
  ReadAloudState build() {
    ref.onDispose(() {
      _out?.stop();
      unawaited(_sub?.cancel());
    });
    return const ReadAloudState();
  }

  Future<void> toggle(String messageId, String markdown, {void Function(Object error)? onError}) async {
    final reading = state.id;
    stop();
    if (reading == messageId) return;
    final text = speakable(markdown);
    if (text.isEmpty) {
      onError?.call(const DeepSeekSpeechError(DeepSeekSpeechFailure.rejected));
      return;
    }
    state = ReadAloudState(id: messageId, phase: ReadAloudPhase.loading);
    final run = ++_run;
    final settings = await ref.read(speechVoiceSettingsProvider.notifier).ready();
    if (run != _run || !ref.mounted) return;
    final speaker = ref.read(speechSpeakerProvider);
    if (settings.source != CompanionVoiceSource.deepseek && !await speaker.ready(settings)) {
      if (run != _run || !ref.mounted) return;
      state = const ReadAloudState();
      onError?.call(const ReadAloudNotSetUp());
      return;
    }
    if (run != _run || !ref.mounted) return;
    final out = speechOutFor(
      settings,
      deepseek: ref.read(deepSeekSpeechProvider),
      audio: ref.read(speechAudioProvider),
      speaker: speaker,
      gap: ref.read(deepSeekSpeechGapProvider),
    );
    _out = out;
    _sub = out.events.listen((event) {
      if (!identical(_out, out)) return;
      switch (event) {
        case SpeechOutStarted():
          state = ReadAloudState(id: messageId, phase: ReadAloudPhase.playing);
        case SpeechOutDone():
          _clear(out);
        case SpeechOutFailed(:final error):
          _clear(out);
          onError?.call(error);
        case SpeechOutLevel():
          break;
      }
    });
    out
      ..add(text)
      ..finish();
  }

  void _clear(SpeechOut out) {
    if (!identical(_out, out)) return;
    _out = null;
    unawaited(_sub?.cancel());
    _sub = null;
    state = const ReadAloudState();
  }

  void stopWhere(bool Function(String id) reading) {
    if (!ref.mounted) return;
    final id = state.id;
    if (id != null && reading(id)) stop();
  }

  void stop() {
    _run++;
    final out = _out;
    _out = null;
    unawaited(_sub?.cancel());
    _sub = null;
    out?.stop();
    if (state.id != null) state = const ReadAloudState();
  }
}

class ReadAloudNotSetUp implements Exception {
  const ReadAloudNotSetUp();
}

final readAloudProvider = NotifierProvider<ReadAloudController, ReadAloudState>(ReadAloudController.new);
