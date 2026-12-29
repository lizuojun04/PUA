import 'dart:async';
import 'dart:collection';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show CharacterRange;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import '../speech/deepseek_speech.dart';
import '../speech/speech_out.dart';
import 'voice_output_source.dart';

enum SpeechOutputEventType { start, range, done, stopped, error, fallback }

class SpeechOutputEvent {
  const SpeechOutputEvent(this.type, this.id, {this.start, this.end, this.loudness});

  final SpeechOutputEventType type;
  final String id;

  final int? start;
  final int? end;

  final List<double>? loudness;
}

class SpeechOutput {
  SpeechOutput([MethodChannel? channel]) : _channel = channel ?? const MethodChannel('dsh/speech_voice') {
    _channel.setMethodCallHandler(_heard);
  }

  final MethodChannel _channel;
  final _events = StreamController<SpeechOutputEvent>.broadcast();

  static const pitch = 1.12;
  static const rate = 1.0;

  Stream<SpeechOutputEvent> get events => _events.stream;

  Future<void> _heard(MethodCall call) async {
    if (call.method != 'event') return;
    final args = call.arguments;
    if (args is! Map) return;
    final type = SpeechOutputEventType.values.asNameMap()[args['type']];
    final id = args['id'];
    if (type == null || id is! String) return;
    _events.add(
      SpeechOutputEvent(type, id, start: (args['start'] as num?)?.toInt(), end: (args['end'] as num?)?.toInt()),
    );
  }

  Future<bool> ready({String language = 'zh-CN'}) async {
    try {
      return await _channel.invokeMethod<bool>('ready', {'language': language}) ?? false;
    } on Object {
      return false;
    }
  }

  Future<bool> speak(String id, String text, {bool flush = false}) async {
    try {
      return await _channel.invokeMethod<bool>('speak', {
            'id': id,
            'text': text,
            'flush': flush,
            'pitch': pitch,
            'rate': rate,
          }) ??
          false;
    } on Object {
      return false;
    }
  }

  Future<bool> play(String id, String path) async {
    try {
      return await _channel.invokeMethod<bool>('play', {'id': id, 'path': path}) ?? false;
    } on Object {
      return false;
    }
  }

  Future<void> stop() async {
    try {
      await _channel.invokeMethod<void>('stop');
    } on Object catch (_) {}
  }

  void dispose() => unawaited(_events.close());
}

final speechOutputProvider = Provider<SpeechOutput>((ref) {
  final voice = SpeechOutput();
  ref.onDispose(voice.dispose);
  return voice;
});

final speechOutputClientProvider = Provider<http.Client Function()>((ref) => http.Client.new);
final speechOutputFolderProvider = Provider<Future<Directory> Function()>((ref) => getTemporaryDirectory);

class _Line {
  _Line(this.id, this.text, this.generation, this.audio);

  final String id;
  final String text;
  final int generation;
  final Future<SpeechOutputAudio?> audio;
}

class _VoiceDownload extends http.BaseClient {
  _VoiceDownload(this.client);

  final http.Client client;
  final cancelled = Completer<void>();
  bool _closed = false;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    if (_closed) throw const SpeechOutputError('cancelled');
    return client.send(request);
  }

  void cancel() {
    cancelled.complete();
    close();
  }

  @override
  void close() {
    if (_closed) return;
    _closed = true;
    client.close();
  }
}

class SpeechOutputSpeaker {
  SpeechOutputSpeaker(this._voice, this._client, this._folder, [this._deepseek]) {
    _native = _voice.events.listen(_heard);
  }

  final SpeechOutput _voice;
  final http.Client Function() _client;
  final Future<Directory> Function() _folder;

  final DeepSeekSpeechResolver? _deepseek;
  late final StreamSubscription<SpeechOutputEvent> _native;
  final _events = StreamController<SpeechOutputEvent>.broadcast();

  SpeechOutputSettings _settings = const SpeechOutputSettings();
  final _stops = StreamController<void>.broadcast(sync: true);
  bool _phoneReady = false;
  Future<void> _phoneLines = Future.value();
  int _generation = 0;
  static int _previews = 0;
  static const _fallbackPrefix = 'speech-fallback-';
  static int _fallbackSerial = 0;
  void Function(SpeechOutputEvent)? _fallbackReceipt;
  bool _pumping = false;
  final _queue = Queue<_Line>();
  final _downloads = <_VoiceDownload>{};
  final _ends = <String, Completer<void>>{};
  final _loudness = <String, List<double>>{};
  final _files = <String, File>{};
  var _cut = Completer<void>();

  String? lastError;

  Stream<SpeechOutputEvent> get events => _events.stream;
  Stream<void> get stops => _stops.stream;

  set settings(SpeechOutputSettings next) {
    if (next.source != _settings.source) stop();
    _settings = next;
  }

  Future<bool> ready(SpeechOutputSettings next) async {
    settings = next;
    if (next.source == SpeechOutputSource.system) return _phoneReady = await _voice.ready();
    unawaited(_voice.ready().then((ok) => _phoneReady = ok));
    if (next.source == SpeechOutputSource.deepseek) {
      final speech = await _deepseek?.call();
      speech?.close();
      return speech != null;
    }
    return next.configured;
  }

  Future<bool> warmPhone() async => _phoneReady = await _voice.ready();

  void speak(String id, String text, {bool flush = false}) {
    if (flush) stop();
    if (_settings.source == SpeechOutputSource.system) {
      final generation = _generation;
      _phoneLines = _phoneLines.then((_) async {
        if (generation != _generation) return;
        if (!_phoneReady) await warmPhone();
        if (generation != _generation) return;
        final accepted = await _voice.speak(id, text, flush: flush);
        if (!accepted && generation == _generation && !_events.isClosed) {
          _events.add(SpeechOutputEvent(SpeechOutputEventType.error, id));
        }
      });
      return;
    }
    _queue.add(_Line(id, text, _generation, _fetch(_settings, text)));
    unawaited(_pump());
  }

  void stop() {
    _generation++;
    _phoneLines = Future.value();
    _queue.clear();
    for (final download in _downloads) {
      download.cancel();
    }
    _downloads.clear();
    for (final end in _ends.values) {
      if (!end.isCompleted) end.complete();
    }
    _ends.clear();
    if (!_cut.isCompleted) _cut.complete();
    _cut = Completer<void>();
    if (!_stops.isClosed) _stops.add(null);
    unawaited(_voice.stop());
  }

  Future<String?> preview(SpeechOutputSettings next, String text) async {
    settings = next;
    stop();
    final generation = _generation;
    final id = 'preview-${++_previews}';
    if (next.source == SpeechOutputSource.system) {
      final ready = await _voice.ready();
      if (generation != _generation) return 'cancelled';
      if (!ready) return 'no-phone-voice';
      final accepted = await _voice.speak(id, text, flush: true);
      if (generation != _generation) return 'cancelled';
      return accepted ? null : 'no-phone-voice';
    }
    if (!next.configured) return 'not-set-up';
    try {
      final audio = await _download(next, text);
      if (generation != _generation) return 'cancelled';
      final file = await _write(id, audio);
      _files[id] = file;
      if (generation != _generation) return 'cancelled';
      final accepted = await _voice.play(id, file.path);
      if (generation != _generation) return 'cancelled';
      return accepted ? null : 'cannot play ${audio.ext}';
    } on SpeechOutputError catch (error) {
      return generation == _generation ? error.reason : 'cancelled';
    } finally {
      _finish(id);
    }
  }

  Future<SpeechOutputAudio?> _fetch(SpeechOutputSettings settings, String text) async {
    final generation = _generation;
    try {
      final audio = await _download(settings, text);
      if (generation == _generation) lastError = null;
      return audio;
    } on SpeechOutputError catch (error) {
      if (generation == _generation) lastError = error.reason;
      return null;
    }
  }

  Future<SpeechOutputAudio> _download(SpeechOutputSettings settings, String text) async {
    if (settings.source == SpeechOutputSource.deepseek) {
      try {
        return await fetchDeepSeekSpeechOutput(settings, text, _deepseek, stopped: _stops.stream);
      } on http.ClientException catch (error) {
        throw SpeechOutputError(error.message);
      }
    }
    final download = _VoiceDownload(_client());
    try {
      final audio = fetchSpeechOutput(settings, text, download);
      _downloads.add(download);
      return await Future.any([
        audio,
        download.cancelled.future.then<SpeechOutputAudio>((_) => throw const SpeechOutputError('cancelled')),
      ]);
    } on http.ClientException catch (error) {
      throw SpeechOutputError(error.message);
    } finally {
      _downloads.remove(download);
      download.close();
    }
  }

  Future<File> _write(String id, SpeechOutputAudio audio) async {
    final file = File('${(await _folder()).path}/speech-voice-$id.${audio.ext}');
    await file.writeAsBytes(audio.bytes, flush: true);
    return file;
  }

  Future<void> _pump() async {
    if (_pumping) return;
    _pumping = true;
    try {
      while (_queue.isNotEmpty) {
        final line = _queue.removeFirst();
        if (line.generation != _generation) continue;
        final cut = _cut.future;
        SpeechOutputAudio? audio;
        await Future.any([
          line.audio.then<void>((a) {
            audio = a;
          }),
          cut,
        ]);
        if (line.generation != _generation) continue;
        final end = _ends[line.id] = Completer<void>();
        try {
          var started = false;
          if (audio case final fetched?) {
            try {
              final file = await _write(line.id, fetched);
              _files[line.id] = file;
              if (line.generation != _generation) continue;
              if (fetched.ext == 'wav') {
                if (speechOutputLoudness(fetched.bytes) case final levels?) _loudness[line.id] = levels;
              }
              started = await _voice.play(line.id, file.path);
            } on FileSystemException {
              started = false;
            }
          }
          if (line.generation != _generation) continue;
          if (!started && !_phoneReady) {
            await Future.any([warmPhone(), cut]);
            if (line.generation != _generation) continue;
          }
          if (!started && _phoneReady) {
            _events.add(SpeechOutputEvent(SpeechOutputEventType.fallback, line.id));
            if (line.text.length > _systemSpeechLimit) {
              await _speakLongFallback(line);
              continue;
            }
            started = await Future.any([_voice.speak(line.id, line.text), cut.then((_) => false)]);
            if (line.generation != _generation) continue;
          }
          if (!started) {
            _events.add(SpeechOutputEvent(SpeechOutputEventType.error, line.id));
          } else {
            await end.future.timeout(const Duration(minutes: 1), onTimeout: () {});
          }
        } finally {
          _finish(line.id);
        }
      }
    } finally {
      _pumping = false;
    }
  }

  Future<void> _speakLongFallback(_Line line) async {
    var announced = false;
    var offset = 0;
    try {
      for (final part in speechOutputSystemSpeechParts(line.text, limit: SpeechChunker().target)) {
        final nativeId = '$_fallbackPrefix${++_fallbackSerial}';
        final end = _ends[line.id] = Completer<void>();
        var result = SpeechOutputEventType.error;
        void finish(SpeechOutputEventType type) {
          if (end.isCompleted) return;
          result = type;
          end.complete();
        }

        Timer? watchdog;
        void progress() {
          watchdog?.cancel();
          watchdog = Timer(const Duration(minutes: 1), () => finish(SpeechOutputEventType.error));
        }

        _fallbackReceipt = (event) {
          if (event.id != nativeId || end.isCompleted || line.generation != _generation) return;
          switch (event.type) {
            case SpeechOutputEventType.start:
              progress();
              if (announced) return;
              announced = true;
              _events.add(SpeechOutputEvent(event.type, line.id));
            case SpeechOutputEventType.range:
              progress();
              _events.add(
                SpeechOutputEvent(
                  event.type,
                  line.id,
                  start: event.start == null ? null : offset + event.start!,
                  end: event.end == null ? null : offset + event.end!,
                ),
              );
            case SpeechOutputEventType.done || SpeechOutputEventType.stopped || SpeechOutputEventType.error:
              finish(event.type);
            case SpeechOutputEventType.fallback:
              break;
          }
        };
        progress();
        unawaited(
          _voice.speak(nativeId, part).then((ok) {
            if (!ok) finish(SpeechOutputEventType.error);
          }),
        );
        await end.future;
        watchdog?.cancel();
        if (line.generation != _generation) {
          if (!_events.isClosed) _events.add(SpeechOutputEvent(SpeechOutputEventType.stopped, line.id));
          return;
        }
        if (result != SpeechOutputEventType.done) {
          _events.add(SpeechOutputEvent(result, line.id));
          return;
        }
        offset += part.length;
      }
      _events.add(SpeechOutputEvent(SpeechOutputEventType.done, line.id));
    } finally {
      _fallbackReceipt = null;
    }
  }

  void _heard(SpeechOutputEvent event) {
    if (event.id.startsWith(_fallbackPrefix)) {
      _fallbackReceipt?.call(event);
      return;
    }
    switch (event.type) {
      case SpeechOutputEventType.start:
        _events.add(SpeechOutputEvent(event.type, event.id, loudness: _loudness[event.id]));
        return;
      case SpeechOutputEventType.done || SpeechOutputEventType.stopped || SpeechOutputEventType.error:
        final end = _ends.remove(event.id);
        if (end != null && !end.isCompleted) end.complete();
      case SpeechOutputEventType.range || SpeechOutputEventType.fallback:
        break;
    }
    _events.add(event);
  }

  void _finish(String id) {
    _ends.remove(id);
    _loudness.remove(id);
    final file = _files.remove(id);
    if (file != null) unawaited(file.delete().then((_) {}, onError: (Object _) {}));
  }

  void dispose() {
    stop();
    unawaited(_native.cancel());
    unawaited(_stops.close());
    unawaited(_events.close());
  }
}

final speechSpeakerProvider = Provider<SpeechOutputSpeaker>((ref) {
  final speaker = SpeechOutputSpeaker(
    ref.watch(speechOutputProvider),
    ref.watch(speechOutputClientProvider),
    ref.watch(speechOutputFolderProvider),
    ref.watch(deepSeekSpeechProvider),
  );
  ref.onDispose(speaker.dispose);
  return speaker;
});

const _systemSpeechLimit = 3999;
final speechOutputSentenceEnd = RegExp(r'[。！？!?…~～]');

Iterable<String> speechOutputSystemSpeechParts(String text, {int limit = _systemSpeechLimit}) sync* {
  for (var start = 0; start < text.length;) {
    var end = text.length;
    if (end - start > limit) {
      end = start + limit;
      final whole = CharacterRange.at(text, end).stringBeforeLength;
      if (whole > start) {
        final stop = speechOutputSentenceEnd.allMatches(text.substring(start, whole)).lastOrNull;
        end = stop == null ? whole : text.length - CharacterRange.at(text, start + stop.end).stringAfterLength;
      } else if ((text.codeUnitAt(end - 1) & 0xfc00) == 0xd800) {
        end--;
      }
    }
    yield text.substring(start, end);
    start = end;
  }
}
