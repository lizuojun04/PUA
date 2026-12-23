library;

import 'dart:convert';
import 'dart:typed_data';

import 'endpoint_compat.dart';
import 'errors.dart';
import 'json.dart';
import 'session_api.dart';

class SpeechProviderView {
  const SpeechProviderView({
    required this.id,
    required this.name,
    required this.location,
    required this.languages,
    required this.phase,
    this.preparation = const SpeechPreparation(phase: 'ready'),
    this.downloadSources = const [],
  });

  static SpeechProviderView? fromJson(Object? json) {
    final map = asMap(json);
    final id = asString(map?['id']);
    if (map == null || id == null || id.isEmpty) return null;
    final preparation = SpeechPreparation.fromJson(map['preparation']);
    return SpeechProviderView(
      id: id,
      name: asString(map['name']) ?? id,
      location: asString(map['location']) ?? 'host-local',
      languages: asStringList(map['languages']),
      phase: preparation.phase,
      preparation: preparation,
      downloadSources: asStringList(map['downloadSources']),
    );
  }

  final String id;
  final String name;

  final String location;
  final List<String> languages;

  final String phase;

  final SpeechPreparation preparation;

  final List<String> downloadSources;

  bool get usable => phase == 'ready' || phase == 'standby' || phase == 'waking';

  bool get preparing => const {'checking', 'downloading', 'loading', 'cancelling'}.contains(phase);
}

class SpeechPreparation {
  const SpeechPreparation({
    required this.phase,
    this.step,
    this.resource,
    this.completedBytes,
    this.totalBytes,
    this.message,
    this.failure,
    this.reason,
  });

  factory SpeechPreparation.fromJson(Object? json) {
    final map = asMap(json);
    return SpeechPreparation(
      phase: asString(map?['phase']) ?? 'ready',
      step: asString(map?['step']),
      resource: asString(map?['resource']),
      completedBytes: asInt(map?['completedBytes']),
      totalBytes: asInt(map?['totalBytes']),
      message: asString(map?['message']),
      failure: SpeechDownloadFailure.fromJson(map?['download']),
      reason: asString(map?['reason']),
    );
  }

  final String phase;

  final String? reason;

  final String? step;

  final String? resource;
  final int? completedBytes;
  final int? totalBytes;

  final String? message;

  final SpeechDownloadFailure? failure;
}

class SpeechDownloadFailure {
  const SpeechDownloadFailure({required this.resource, required this.source, required this.reason, this.code, this.status});

  static SpeechDownloadFailure? fromJson(Object? json) {
    final map = asMap(json);
    final reason = asString(map?['reason']);
    if (map == null || reason == null) return null;
    return SpeechDownloadFailure(
      resource: asString(map['resource']) ?? '',
      source: asString(map['source']) ?? '',
      reason: reason,
      code: asString(map['code']),
      status: asInt(map['status']),
    );
  }

  final String resource;

  final String source;

  final String reason;
  final String? code;
  final int? status;
}

class SpeechCatalog {
  const SpeechCatalog({
    required this.providers,
    required this.providerId,
    required this.language,
    required this.maxAudioBytes,
    required this.maxDurationSeconds,
    this.selectionMode,
  });

  static SpeechCatalog? fromJson(Object? json) {
    final map = asMap(json);
    if (map == null) return null;
    final selection = asMap(map['selection']);
    return SpeechCatalog(
      providers: [for (final p in asListOrEmpty(map['providers'])) ?SpeechProviderView.fromJson(p)],
      providerId: asString(selection?['providerId']),
      language: asString(selection?['language']),
      selectionMode: asString(selection?['mode']),
      maxAudioBytes: asInt(map['maxAudioBytes']) ?? 4 * 1024 * 1024,
      maxDurationSeconds: asNum(map['maxDurationSeconds'])?.toDouble() ?? 120,
    );
  }

  final List<SpeechProviderView> providers;
  final String? providerId;
  final String? language;

  final String? selectionMode;
  final int maxAudioBytes;
  final double maxDurationSeconds;

  SpeechProviderView? get selected => providers.where((p) => p.id == providerId).firstOrNull;

  int get maxSeconds {
    final byBytes = (maxAudioBytes - 44) ~/ 32000;
    final limit = maxDurationSeconds.floor();
    return byBytes < limit ? byBytes : limit;
  }
}

class SpeechTranscript {
  const SpeechTranscript(this.text, this.audioSeconds);

  final String text;
  final double audioSeconds;
}

extension SpeechApi on DshClient {
  bool get canTranscribe => supportsEndpoint('speech/catalog') && supportsEndpoint('speech/transcribe');

  Future<SpeechCatalog?> speechCatalog() async {
    const endpoint = 'speech/catalog';
    if (!canTranscribe) return null;
    try {
      return SpeechCatalog.fromJson(await rpc.call(endpoint));
    } on DshException catch (error) {
      if (isOptionalEndpointAbsent(error, endpoint)) return null;
      if (carrier.kind == 'remote-relay' && error is DshRemoteException && error.code == 'gateway/lookup-not-found') {
        final missing = error.details['endpoint'];
        if (missing == null || missing == endpoint) return null;
      }
      rethrow;
    }
  }

  Future<void> prepareSpeech(String providerId, {String? downloadSource}) async {
    await rpc.call('speech/prepare', {
      'providerId': providerId,
      if (downloadSource != null) 'options': {'downloadSource': downloadSource},
    });
  }

  Future<void> cancelSpeechPreparation(String providerId, {Duration? timeout}) async {
    await rpc.call('speech/cancelPreparation', {'providerId': providerId}, timeout);
  }

  Future<void> configureSpeech({String? providerId, String? language}) async {
    await rpc.call('speech/configure', {
      'patch': {'providerId': ?providerId, 'language': ?language},
    });
  }

  Future<SpeechTranscript> transcribe(Uint8List wav, {String? providerId, String? language, Duration? timeout}) async {
    final value = asMapOrEmpty(
      await rpc.call('speech/transcribe', {
        'request': {'audioBase64': base64Encode(wav), 'providerId': ?providerId, 'language': ?language},
      }, timeout),
    );
    return SpeechTranscript((asString(value['text']) ?? '').trim(), asNum(value['audioSeconds'])?.toDouble() ?? 0);
  }
}
