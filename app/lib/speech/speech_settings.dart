import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../companion/companion_voice_source.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'speech_audio.dart';

const speechVoiceKeys = VoiceSettingsKeys(
  on: 'speech_voice_enabled',
  plain: 'speech_voice_v1',
  openaiKey: 'speech_voice_openai_key',
  headers: 'speech_voice_custom_headers',
  presetKeys: 'speech_voice_preset_keys',
);

class SpeechVoiceSettingsController extends VoiceOutputSettingsController {
  @override
  VoiceSettingsKeys get keys => speechVoiceKeys;

  @override
  CompanionVoiceSettings get defaults => const CompanionVoiceSettings(source: CompanionVoiceSource.deepseek);
}

final speechVoiceSettingsProvider = NotifierProvider<SpeechVoiceSettingsController, CompanionVoiceSettings?>(
  SpeechVoiceSettingsController.new,
);


class CloudAsrSettings {
  const CloudAsrSettings({this.base = '', this.key = '', this.model = ''});

  final String base;
  final String key;
  final String model;

  bool get configured => base.trim().isNotEmpty && model.trim().isNotEmpty;

  CloudAsrSettings copyWith({String? base, String? key, String? model}) =>
      CloudAsrSettings(base: base ?? this.base, key: key ?? this.key, model: model ?? this.model);
}

class CloudAsrController extends Notifier<CloudAsrSettings> {
  static const _plainKey = 'speech_asr_cloud_v1';
  static const _secretKey = 'speech_asr_cloud_key';
  static const _secure = FlutterSecureStorage();
  late Future<void> _loaded;

  @override
  CloudAsrSettings build() {
    _loaded = _load();
    return const CloudAsrSettings();
  }

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_plainKey);
      final json = raw == null ? null : jsonDecode(raw);
      var next = CloudAsrSettings(
        base: json is Map && json['base'] is String ? json['base'] as String : '',
        model: json is Map && json['model'] is String ? json['model'] as String : '',
      );
      try {
        next = next.copyWith(key: await _secure.read(key: _secretKey) ?? '');
      } on Object catch (_) {}
      if (ref.mounted) state = next;
    } on Object catch (_) {}
  }

  Future<CloudAsrSettings> ready() async {
    await _loaded;
    return state;
  }

  Future<void> update(CloudAsrSettings next) async {
    await _loaded;
    if (!ref.mounted) return;
    final before = state;
    state = next;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_plainKey, jsonEncode({'base': next.base.trim(), 'model': next.model.trim()}));
    if (before.key != next.key) {
      try {
        await _secure.write(key: _secretKey, value: next.key.trim());
      } on Object catch (_) {}
    }
  }
}

final cloudAsrProvider = NotifierProvider<CloudAsrController, CloudAsrSettings>(CloudAsrController.new);


enum CallBackdrop { sea, image }

enum CallVisual { ring, mono, glass }

class CallSettings {
  const CallSettings({
    this.bargeIn = true,
    this.spoken = true,
    this.speaker = true,
    this.backdrop = CallBackdrop.sea,
    this.image = '',
    this.cue = true,
    this.visual = CallVisual.glass,
    this.pause = CallPause.normal,
    this.background = true,
  });

  final bool bargeIn;

  final bool spoken;

  final bool speaker;
  final CallBackdrop backdrop;

  final String image;

  final bool cue;

  final CallVisual visual;

  final CallPause pause;

  final bool background;

  CallSettings copyWith({
    bool? bargeIn,
    bool? spoken,
    bool? speaker,
    CallBackdrop? backdrop,
    String? image,
    bool? cue,
    CallVisual? visual,
    CallPause? pause,
    bool? background,
  }) => CallSettings(
    bargeIn: bargeIn ?? this.bargeIn,
    spoken: spoken ?? this.spoken,
    speaker: speaker ?? this.speaker,
    backdrop: backdrop ?? this.backdrop,
    image: image ?? this.image,
    cue: cue ?? this.cue,
    visual: visual ?? this.visual,
    pause: pause ?? this.pause,
    background: background ?? this.background,
  );
}

class CallSettingsController extends Notifier<CallSettings> {
  static const _key = 'speech_call_v1';
  late Future<void> _loaded;

  @override
  CallSettings build() {
    _loaded = _load();
    return const CallSettings();
  }

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_key);
      final json = raw == null ? null : jsonDecode(raw);
      if (json is! Map || !ref.mounted) return;
      state = CallSettings(
        bargeIn: json['bargeIn'] != false,
        spoken: json['spoken'] != false,
        speaker: json['speaker'] != false,
        backdrop: CallBackdrop.values.asNameMap()[json['backdrop']] ?? CallBackdrop.sea,
        image: json['image'] is String ? json['image'] as String : '',
        cue: json['cue'] != false,
        visual: CallVisual.values.asNameMap()[json['visual']] ?? CallVisual.glass,
        pause: CallPause.values.asNameMap()[json['pause']] ?? CallPause.normal,
        background: json['background'] != false,
      );
    } on Object catch (_) {}
  }

  Future<CallSettings> ready() async {
    await _loaded;
    return state;
  }

  Future<void> edit(CallSettings Function(CallSettings saved) change) async {
    await _loaded;
    if (ref.mounted) await _keep(change(state));
  }

  Future<void> update(CallSettings next) async {
    await _loaded;
    if (ref.mounted) await _keep(next);
  }

  Future<void> _keep(CallSettings next) async {
    state = next;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _key,
      jsonEncode({
        'bargeIn': next.bargeIn,
        'spoken': next.spoken,
        'speaker': next.speaker,
        'backdrop': next.backdrop.name,
        'image': next.image,
        'cue': next.cue,
        'visual': next.visual.name,
        'pause': next.pause.name,
        'background': next.background,
      }),
    );
  }
}

final callSettingsProvider = NotifierProvider<CallSettingsController, CallSettings>(CallSettingsController.new);
