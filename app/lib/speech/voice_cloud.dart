import 'dart:async';
import 'dart:convert';

import 'package:dsh_client/dsh_client.dart';
import 'package:dsh_remote/dsh_remote.dart' show RemoteDshClient;
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

import '../state/account_state.dart';
import '../state/connection_state.dart';
import '../state/settings_state.dart';
import '../state/voice_settings.dart';
import 'deepseek_speech.dart';
import 'speech_settings.dart';

abstract class VoiceCloud {
  int get maxSeconds;

  Future<String> transcribe(Uint8List wav);
}

class DeepSeekVoiceCloud implements VoiceCloud {
  DeepSeekVoiceCloud(this._resolve, {DeepSeekSpeechFailure Function()? gap}) : _gap = gap ?? _noCredential;
  final DeepSeekSpeechResolver _resolve;

  final DeepSeekSpeechFailure Function() _gap;

  static DeepSeekSpeechFailure _noCredential() => DeepSeekSpeechFailure.noCredential;

  @override
  int get maxSeconds => deepSeekAsrMaxSeconds;

  @override
  Future<String> transcribe(Uint8List wav) async {
    final speech = await _resolve();
    if (speech == null) throw DeepSeekSpeechError(_gap());
    try {
      return await speech.transcribe(wav);
    } finally {
      speech.close();
    }
  }
}

bool cloudBaseSafe(String base) {
  final uri = Uri.tryParse(base.trim());
  if (uri == null || !uri.hasScheme) return false;
  if (uri.scheme == 'https') return true;
  if (uri.scheme != 'http') return false;
  final host = uri.host.toLowerCase();
  return host == 'localhost' || host == '127.0.0.1' || host == '::1' || host == '[::1]';
}

class OpenAiVoiceCloud implements VoiceCloud {
  OpenAiVoiceCloud(this.settings, this._client);
  final CloudAsrSettings settings;
  final http.Client Function() _client;

  @override
  int get maxSeconds => 300;

  @override
  Future<String> transcribe(Uint8List wav) async {
    final base = settings.base.trim().replaceAll(RegExp(r'/+$'), '');
    final request = http.MultipartRequest('POST', Uri.parse('$base/audio/transcriptions'))
      ..fields['model'] = settings.model.trim()
      ..fields['response_format'] = 'json'
      ..files.add(http.MultipartFile.fromBytes('file', wav, filename: 'speech.wav'));
    if (settings.key.trim().isNotEmpty) {
      if (!cloudBaseSafe(base)) throw const DeepSeekSpeechError(DeepSeekSpeechFailure.insecure);
      request.headers['authorization'] = 'Bearer ${settings.key.trim()}';
    }
    final client = _client();
    final http.Response response;
    try {
      response = await () async {
        return http.Response.fromStream(await client.send(request));
      }().timeout(const Duration(seconds: 90));
    } on TimeoutException {
      throw const DeepSeekSpeechError(DeepSeekSpeechFailure.busy, 'timeout');
    } on Object catch (error) {
      throw DeepSeekSpeechError(DeepSeekSpeechFailure.network, error.toString().split('\n').first);
    } finally {
      client.close();
    }
    final note = utf8.decode(response.bodyBytes.take(200).toList(), allowMalformed: true).replaceAll('\n', ' ');
    if (response.statusCode != 200) {
      throw DeepSeekSpeechError(switch (response.statusCode) {
        401 || 403 => DeepSeekSpeechFailure.unauthorized,
        402 => DeepSeekSpeechFailure.insufficientBalance,
        413 => DeepSeekSpeechFailure.tooLarge,
        429 => DeepSeekSpeechFailure.rateLimited,
        >= 500 => DeepSeekSpeechFailure.busy,
        _ => DeepSeekSpeechFailure.rejected,
      }, note);
    }
    try {
      final json = jsonDecode(utf8.decode(response.bodyBytes));
      if (json is Map && json['text'] is String) return (json['text'] as String).trim();
    } on FormatException {
      return utf8.decode(response.bodyBytes).trim();
    }
    throw DeepSeekSpeechError(DeepSeekSpeechFailure.protocol, note);
  }
}

typedef VoiceCloudResolver = Future<VoiceCloud?> Function(VoiceMode mode);

final voiceCloudProvider = Provider<VoiceCloudResolver>((ref) {
  return (mode) async {
    switch (mode) {
      case VoiceMode.deepseek || VoiceMode.auto:
        final resolve = ref.read(deepSeekSpeechProvider);
        final speech = await resolve();
        if (speech == null) return null;
        speech.close();
        return DeepSeekVoiceCloud(resolve, gap: ref.read(deepSeekSpeechGapProvider));
      case VoiceMode.cloud:
        final settings = await ref.read(cloudAsrProvider.notifier).ready();
        return settings.configured ? OpenAiVoiceCloud(settings, ref.read(deepSeekSpeechHttpProvider)) : null;
      case VoiceMode.system || VoiceMode.engine:
        return null;
    }
  };
});

final voiceCloudLikelyProvider = Provider<bool Function()>(
  (ref) =>
      () => switch (ref.read(voiceSettingsProvider)) {
        VoiceMode.deepseek => true,
        VoiceMode.cloud => ref.read(cloudAsrProvider).configured,
        VoiceMode.auto =>
          ref.read(settingsProvider).apiKey.trim().isNotEmpty ||
              ref.read(accountProvider).phase == AccountPhase.signedIn,
        VoiceMode.system || VoiceMode.engine => false,
      },
);

class EngineVoiceCloud implements VoiceCloud {
  EngineVoiceCloud(this._client, this._catalog, {this.allowRemote});
  final DshClient _client;
  final SpeechCatalog _catalog;
  final bool Function(DshClient client)? allowRemote;

  @override
  int get maxSeconds => _catalog.maxSeconds;

  @override
  Future<String> transcribe(Uint8List wav) async {
    if (_client.isRemote && allowRemote?.call(_client) != true) {
      throw const DeepSeekSpeechError(DeepSeekSpeechFailure.busy);
    }
    try {
      final transcript = await _client.transcribe(wav, providerId: _catalog.providerId, language: _catalog.language);
      return transcript.text;
    } on Object catch (error) {
      throw DeepSeekSpeechError(DeepSeekSpeechFailure.busy, error.toString().split('\n').first);
    }
  }
}

final callRecognizerProvider = Provider<Future<VoiceCloud?> Function()>((ref) {
  return () async {
    final settings = ref.read(voiceSettingsProvider.notifier);
    final mode = await settings.ready();
    final cloud = ref.read(voiceCloudProvider);
    Future<VoiceCloud?> engine() async {
      final client = ref.read(activeConnectionProvider).value?.client;
      if (client == null || (client.isRemote && !settings.allowsRemote(client))) return null;
      try {
        final catalog = await client.speechCatalog().timeout(const Duration(seconds: 4));
        if (catalog?.selected?.usable ?? false) {
          return EngineVoiceCloud(client, catalog!, allowRemote: settings.allowsRemote);
        }
      } catch (_) {
      }
      return null;
    }

    return switch (mode) {
      VoiceMode.engine => await engine() ?? await cloud(VoiceMode.deepseek),
      VoiceMode.cloud => await cloud(VoiceMode.cloud) ?? await cloud(VoiceMode.deepseek) ?? await engine(),
      VoiceMode.auto || VoiceMode.deepseek || VoiceMode.system => await cloud(VoiceMode.deepseek) ?? await engine(),
    };
  };
});
