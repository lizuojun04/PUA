import 'dart:async';

import 'package:flutter/services.dart';

import 'voice_platform_events.dart';

class VoiceCapabilities {
  const VoiceCapabilities({
    required this.recognizer,
    required this.recorder,
    this.systemUnreliable = false,
    this.environmentId,
    this.languages = const [],
  });

  static const none = VoiceCapabilities(recognizer: false, recorder: false);

  final bool recognizer;

  final bool recorder;

  final bool systemUnreliable;
  final String? environmentId;

  final List<String> languages;
}

enum VoicePermission { granted, denied, blocked }

sealed class VoiceEvent {
  const VoiceEvent();
}

final class VoiceLevel extends VoiceEvent {
  const VoiceLevel(this.value);
  final double value;
}

final class VoicePartial extends VoiceEvent {
  const VoicePartial(this.text);
  final String text;
}

final class VoiceFinal extends VoiceEvent {
  const VoiceFinal(this.text);
  final String text;
}

final class VoiceError extends VoiceEvent {
  const VoiceError(this.code);
  final int code;

  static const network = {1, 2, 4, 11};
  static const noSpeech = {6, 7};
  static const audio = 3;
  static const busy = 8;
  static const permission = 9;
  static const language = {12, 13};

  static bool canFallback(int code) => !{6, 7, 9}.contains(code);

  static const recorderFailed = 100;
}

final class VoiceLimit extends VoiceEvent {
  const VoiceLimit();
}

final class VoiceEnd extends VoiceEvent {
  const VoiceEnd();
}

abstract class VoiceBridge {
  Future<VoiceCapabilities> capabilities();
  Future<VoicePermission> requestPermission();
  Future<void> openSettings();

  Stream<VoiceEvent> get events;

  Future<void> startRecognizer({String? language});

  Future<void> startRecorder({required int maxSeconds});

  Future<Uint8List?> stop();

  Future<void> cancel();
}

class MethodChannelVoiceBridge implements VoiceBridge {
  static const _methods = MethodChannel('dsh/voice');

  Stream<VoiceEvent>? _stream;
  static int _nextSession = 0;
  int _session = 0;

  @override
  Future<VoiceCapabilities> capabilities() async {
    try {
      final map = await _methods.invokeMapMethod<String, Object?>('capabilities');
      return VoiceCapabilities(
        recognizer: map?['recognizer'] == true,
        recorder: map?['recorder'] == true,
        systemUnreliable: map?['systemUnreliable'] == true,
        environmentId: map?['environmentId'] as String?,
        languages: [
          for (final language in map?['languages'] as List<Object?>? ?? const [])
            if (language is String) language,
        ],
      );
    } on MissingPluginException {
      return VoiceCapabilities.none;
    } on PlatformException {
      return VoiceCapabilities.none;
    }
  }

  @override
  Future<VoicePermission> requestPermission() async {
    final result = await _methods.invokeMethod<String>('requestPermission');
    return switch (result) {
      'granted' => VoicePermission.granted,
      'blocked' => VoicePermission.blocked,
      _ => VoicePermission.denied,
    };
  }

  @override
  Future<void> openSettings() async {
    try {
      await _methods.invokeMethod<void>('openSettings');
    } on PlatformException catch (_) {}
  }

  @override
  Stream<VoiceEvent> get events => _stream ??= voicePlatformEvents
      .map(_decode)
      .where((e) => e != null)
      .cast<VoiceEvent>();

  VoiceEvent? _decode(Object? raw) {
    if (raw is! Map || raw['sessionId'] != _session) return null;
    return switch (raw['type']) {
      'level' => VoiceLevel(((raw['value'] as num?) ?? 0).toDouble()),
      'partial' => VoicePartial(raw['text'] as String? ?? ''),
      'final' => VoiceFinal(raw['text'] as String? ?? ''),
      'error' => VoiceError((raw['code'] as num?)?.toInt() ?? 0),
      'limit' => const VoiceLimit(),
      'end' => const VoiceEnd(),
      _ => null,
    };
  }

  @override
  Future<void> startRecognizer({String? language}) {
    _session = ++_nextSession;
    return _methods.invokeMethod<void>('startRecognizer', {'language': ?language, 'sessionId': _session});
  }

  @override
  Future<void> startRecorder({required int maxSeconds}) {
    _session = ++_nextSession;
    return _methods.invokeMethod<void>('startRecorder', {'maxSeconds': maxSeconds, 'sessionId': _session});
  }

  @override
  Future<Uint8List?> stop() => _methods.invokeMethod<Uint8List>('stop');

  @override
  Future<void> cancel() async {
    _session = ++_nextSession;
    try {
      await _methods.invokeMethod<void>('cancel');
    } on PlatformException catch (_) {}
  }
}
