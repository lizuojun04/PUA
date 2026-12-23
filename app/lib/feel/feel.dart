import 'dart:async';
import 'dart:io';
import 'dart:math' show max;

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'feel_patterns.dart';

export 'feel_patterns.dart' show Haptic;

enum Cue {
  send('send'),
  done('done'),
  approval('approval'),
  question('question'),
  error('error'),
  micOn('mic_on'),
  micOff('mic_off'),
  launch('launch'),
  on('switch_on'),
  off('switch_off'),
  press('press'),
  thud('thud'),
  stopped('stopped'),
  settle('settle');

  const Cue(this.file);
  final String file;
}

enum StreamBeat { words, paragraph, code }

final _paragraphBreak = RegExp(r'\n[ \t]*\n|\n(?:#{1,6} |[-*+] |\d+[.)] |> )');

class StreamTexture {
  int _last = -1;

  String _tail = '';

  int _fences = 0;

  int _tickRun = 0;

  StreamBeat? next(String text) {
    final last = _last;
    final grown = last >= 0 && text.length >= last && text.startsWith(_tail, last - _tail.length);
    if (!grown) {
      _fences = 0;
      _tickRun = 0;
      _fencesIn(text, 0);
      _remember(text);
      return null;
    }
    if (text.length == last) return null;
    final fences = _fencesIn(text, last);
    _remember(text);
    if (fences > 0) return StreamBeat.paragraph;
    if (_fences.isOdd) return StreamBeat.code;
    if (_paragraphBreak.allMatches(text, max(0, last - 8)).any((m) => m.end > last)) return StreamBeat.paragraph;
    return StreamBeat.words;
  }

  int _fencesIn(String text, int from) {
    var fences = 0;
    for (var i = from; i < text.length; i++) {
      if (text.codeUnitAt(i) == 0x60) {
        if (++_tickRun == 3) fences++;
      } else {
        _tickRun = 0;
      }
    }
    _fences += fences;
    return fences;
  }

  void reset() {
    _last = -1;
    _tail = '';
    _fences = 0;
    _tickRun = 0;
  }

  void _remember(String text) {
    _last = text.length;
    _tail = text.substring(max(0, text.length - 8));
  }
}

VoidCallback? feelTap(VoidCallback? onTap, [Haptic kind = Haptic.tap]) =>
    onTap == null ? null : () => Feel.unlessFelt(onTap, kind);

VoidCallback? feelPress(VoidCallback? onLongPress) => feelTap(onLongPress, Haptic.press);

ValueChanged<bool?>? feelCheck(ValueChanged<bool?>? onChanged) => onChanged == null
    ? null
    : (value) {
        Feel.toggle(value ?? false);
        onChanged(value);
      };

ValueChanged<T>? feelPick<T>(ValueChanged<T>? onChanged) => onChanged == null
    ? null
    : (value) {
        Feel.tick();
        onChanged(value);
      };

Future<void> Function() feelRefresh(Future<void> Function() onRefresh) => () {
  Feel.threshold();
  return onRefresh();
};

ValueChanged<bool>? feelToggle(ValueChanged<bool>? onChanged) => onChanged == null
    ? null
    : (value) {
        Feel.toggle(value);
        onChanged(value);
      };

@immutable
class FeelPrefs {
  const FeelPrefs({this.haptics = true, this.streamHaptics = true, this.sounds = true, this.launchSound = true});

  final bool haptics;

  final bool streamHaptics;
  final bool sounds;

  final bool launchSound;

  FeelPrefs copyWith({bool? haptics, bool? streamHaptics, bool? sounds, bool? launchSound}) => FeelPrefs(
    haptics: haptics ?? this.haptics,
    streamHaptics: streamHaptics ?? this.streamHaptics,
    sounds: sounds ?? this.sounds,
    launchSound: launchSound ?? this.launchSound,
  );
}

abstract final class Feel {
  static const _channel = MethodChannel('dsh/feel');
  static const _hapticsKey = 'feel.haptics';
  static const _streamKey = 'feel.stream_haptics';
  static const _soundsKey = 'feel.sounds';
  static const _launchKey = 'feel.launch_sound';

  static const streamGap = Duration(milliseconds: 90);

  static const breakGap = Duration(milliseconds: 45);

  static final prefs = ValueNotifier(const FeelPrefs());

  static bool _nativeHaptics = false;
  static bool _nativeSounds = false;
  static final _fineMotor = ValueNotifier(true);
  static DateTime? _lastDetent;

  static int _asked = 0;
  static bool _probeDone = false;
  static bool _restDeferred = false;
  static Future<bool>? _launchLoading;
  static Future<bool>? _restLoading;
  static Future<Directory>? _soundsDirFuture;
  static DateTime? _lastTexture;

  static final _restCues = [
    for (final cue in Cue.values)
      if (cue != Cue.launch) cue,
  ];

  @visibleForTesting
  static const soundDigests = <Cue, String>{
    Cue.send: '2a8db7e4',
    Cue.done: '3845468a',
    Cue.approval: '991481f9',
    Cue.question: 'ea6b830a',
    Cue.error: '579be1ec',
    Cue.micOn: '179df6b5',
    Cue.micOff: '6b75ac6e',
    Cue.launch: 'e83317b',
    Cue.on: '69555071',
    Cue.off: 'f20e2a9b',
    Cue.press: '4bd1fe5a',
    Cue.thud: '85c02e36',
    Cue.stopped: 'b1c01f1b',
    Cue.settle: 'bf32ca5d',
  };

  static Object? _pendingLaunch;

  static Completer<void>? _launchReady;

  static bool _launchLoaded = false;

  static bool _restLoaded = false;

  static Completer<void>? _prefsLoaded;

  static AppLifecycleListener? _lifecycle;

  static void _launchSettled() {
    final ready = _launchReady;
    if (ready != null && !ready.isCompleted) ready.complete();
  }

  static Future<void> load({bool deferRest = false}) async {
    final prefsLoaded = _prefsLoaded = Completer<void>();
    _launchReady = Completer<void>();
    _restDeferred = deferRest;
    _probeDone = false;
    try {
      final stored = await SharedPreferences.getInstance();
      prefs.value = FeelPrefs(
        haptics: stored.getBool(_hapticsKey) ?? true,
        streamHaptics: stored.getBool(_streamKey) ?? true,
        sounds: stored.getBool(_soundsKey) ?? true,
        launchSound: stored.getBool(_launchKey) ?? true,
      );
      prefsLoaded.complete();
      try {
        final probe = await _channel.invokeMapMethod<String, Object?>('probe');
        _nativeHaptics = probe?['haptics'] == true;
        _nativeSounds = probe?['sounds'] == true;
        _fineMotor.value = _nativeHaptics && (probe?['motor'] == 'composed' || probe?['motor'] == 'tuned');
        _probeDone = true;
        if (_nativeSounds) _watchPending();
        if (_nativeHaptics) {
          await _channel.invokeMethod<void>('patterns', {
            for (final h in Haptic.values) h.name: [for (final b in h.beats) b.wire],
          });
        }
      } on MissingPluginException {
        return;
      }
      if (prefs.value.sounds) {
        final launchOk = await _loadLaunchSound();
        if (launchOk && !_restDeferred && prefs.value.sounds) {
          await _loadRestSounds();
        }
      }
    } finally {
      if (!prefsLoaded.isCompleted) prefsLoaded.complete();
      _launchSettled();
    }
  }

  static Future<void> loadRestSounds() async {
    _restDeferred = false;
    if (!_probeDone || !_nativeSounds || !prefs.value.sounds) return;
    await _loadRestSounds();
  }

  static Future<void> set(FeelPrefs value) async {
    if (!value.haptics) _cancelTimedBeats();
    prefs.value = value;
    if (value.sounds) {
      _restDeferred = false;
      unawaited(_loadAllSounds());
    }
    final stored = await SharedPreferences.getInstance();
    await Future.wait([
      stored.setBool(_hapticsKey, value.haptics),
      stored.setBool(_streamKey, value.streamHaptics),
      stored.setBool(_soundsKey, value.sounds),
      stored.setBool(_launchKey, value.launchSound),
    ]);
  }

  static void tick() => haptic(Haptic.tick);
  static void tap() => haptic(Haptic.tap);

  static const detentGap = Duration(milliseconds: 35);

  static void detent() {
    final now = clock.now();
    final since = _lastDetent == null ? null : now.difference(_lastDetent!);
    if (since != null && !since.isNegative && since < detentGap) return;
    _lastDetent = now;
    haptic(Haptic.detent);
  }

  static void threshold() => haptic(Haptic.threshold);

  static void unlessFelt(VoidCallback handler, [Haptic kind = Haptic.tap]) {
    final asked = _asked;
    handler();
    if (_asked == asked) haptic(kind);
  }

  static ValueListenable<bool> get fineMotor => _fineMotor;

  static void press() => moment(Haptic.press, Cue.press);

  static void thud() => moment(Haptic.thud, Cue.thud);

  static void toggle(bool on) => on ? moment(Haptic.on, Cue.on) : moment(Haptic.off, Cue.off);

  static void finished({Object? once}) {
    if (once != null) {
      final now = clock.now();
      _finishedAt.removeWhere((_, at) => now.difference(at) >= finishedOnce);
      if (_finishedAt.containsKey(once)) return;
      _finishedAt[once] = now;
    }
    moment(Haptic.success, Cue.done);
  }

  static const finishedOnce = Duration(seconds: 5);
  static final _finishedAt = <Object, DateTime>{};

  static void moment(Haptic kind, [Cue? sound]) {
    haptic(kind);
    if (sound != null) cue(sound);
  }

  static void stream([StreamBeat beat = StreamBeat.words]) => _texture(switch (beat) {
    StreamBeat.words => Haptic.stream,
    StreamBeat.paragraph => Haptic.streamBreak,
    StreamBeat.code => Haptic.streamCode,
  });

  static void tool({bool? ok}) => _texture(switch (ok) {
    null => Haptic.toolStart,
    true => Haptic.toolDone,
    false => Haptic.toolFail,
  });

  static void _texture(Haptic kind) {
    if (!prefs.value.streamHaptics) return;
    final now = clock.now();
    final last = _lastTexture;
    final gap = kind == Haptic.stream || kind == Haptic.streamCode ? streamGap : breakGap;
    if (last != null && now.difference(last) < gap) return;
    _lastTexture = now;
    haptic(kind);
  }

  static void haptic(Haptic kind) {
    _asked++;
    if (!prefs.value.haptics || !_inFront) return;
    if (kind.isFine && !_fineMotor.value) return;
    if (_nativeHaptics) {
      unawaited(_channel.invokeMethod<void>('haptic', kind.name).catchError((Object _) {}));
      return;
    }
    final taps = [
      for (final beat in kind.beats)
        if (beat.swell == 0) beat,
    ];
    if (taps.isEmpty) return;
    if (!_timedBeats) {
      _flutterBeat(taps.reduce((a, b) => b.intensity > a.intensity ? b : a));
      return;
    }
    for (final beat in taps) {
      if (beat.at == 0) {
        _flutterBeat(beat);
      } else {
        _watchPending();
        final timers = _beatsToCome.putIfAbsent(kind, () => []);
        late final Timer timer;
        timer = Timer(Duration(milliseconds: beat.at), () {
          timers.remove(timer);
          if (_inFront && prefs.value.haptics) _flutterBeat(beat);
        });
        timers.add(timer);
      }
    }
  }

  static bool _timedBeats = Platform.operatingSystem == 'ohos';

  static final _beatsToCome = <Haptic, List<Timer>>{};

  static void _cancelTimedBeats() {
    for (final timers in _beatsToCome.values) {
      for (final timer in timers) {
        timer.cancel();
      }
    }
    _beatsToCome.clear();
  }

  @visibleForTesting
  static set debugTimedBeats(bool value) => _timedBeats = value;

  static void _flutterBeat(Beat beat) => unawaited(switch (beat.intensity) {
    < .42 => HapticFeedback.selectionClick(),
    < .62 => HapticFeedback.lightImpact(),
    < .85 => HapticFeedback.mediumImpact(),
    _ => HapticFeedback.heavyImpact(),
  });

  static void cue(Cue cue) {
    if (!prefs.value.sounds || !_nativeSounds || !_inFront) return;
    if (cue != Cue.launch && !_restLoaded && (_restDeferred || _restLoading != null)) {
      unawaited(() async {
        await loadRestSounds();
        if (_restLoaded && prefs.value.sounds && _nativeSounds && _inFront) {
          await _channel.invokeMethod<void>('play', cue.file).catchError((Object _) {});
        }
      }());
      return;
    }
    unawaited(_channel.invokeMethod<void>('play', cue.file).catchError((Object _) {}));
  }

  static Future<void> launch({Duration wait = const Duration(milliseconds: 250)}) async {
    final pending = _pendingLaunch = Object();
    final started = clock.now();
    Future<bool> settled(Completer<void>? done) async {
      if (done == null) return false;
      if (done.isCompleted) return true;
      final left = wait - clock.now().difference(started);
      if (left <= Duration.zero) return false;
      var inTime = true;
      await done.future.timeout(
        left,
        onTimeout: () {
          inTime = false;
        },
      );
      return inTime;
    }

    await settled(_prefsLoaded);
    if (!identical(pending, _pendingLaunch)) return;
    haptic(Haptic.launch);
    final ready = prefs.value.launchSound && await settled(_launchReady);
    if (!identical(pending, _pendingLaunch)) return;
    _pendingLaunch = null;
    if (ready && _launchLoaded && prefs.value.launchSound) cue(Cue.launch);
  }

  static void hush(Cue cue) {
    if (cue == Cue.launch) {
      _pendingLaunch = null;
      for (final timer in _beatsToCome.remove(Haptic.launch) ?? const <Timer>[]) {
        timer.cancel();
      }
    }
    if (!_nativeSounds && !_nativeHaptics) return;
    unawaited(_channel.invokeMethod<void>('stop', cue.file).catchError((Object _) {}));
  }

  static void _watchPending() {
    _lifecycle ??= AppLifecycleListener(onHide: _stopPending, onPause: _stopPending);
  }

  static void _stopPending() {
    _cancelTimedBeats();
    if (_nativeSounds) unawaited(_channel.invokeMethod<void>('stopPending').catchError((Object _) {}));
  }

  static bool get _inFront => switch (WidgetsBinding.instance.lifecycleState) {
    null || AppLifecycleState.resumed => true,
    _ => false,
  };

  static Future<void> _loadAllSounds() async {
    final launchOk = await _loadLaunchSound();
    if (launchOk && prefs.value.sounds) await _loadRestSounds();
  }

  static Future<bool> _loadLaunchSound() => _launchLoading ??= _readSounds(const [Cue.launch]).then<bool>(
    (ok) {
      if (!ok) _launchLoading = null;
      _launchSettled();
      return ok;
    },
    onError: (Object _) {
      _launchLoading = null;
      _launchSettled();
      return false;
    },
  );

  static Future<bool> _loadRestSounds() => _restLoading ??= _readSounds(_restCues).then<bool>(
    (ok) {
      if (ok) {
        _restLoaded = true;
      } else {
        _restLoading = null;
      }
      return ok;
    },
    onError: (Object _) {
      _restLoading = null;
      return false;
    },
  );

  @visibleForTesting
  static Future<Directory> Function()? debugCacheDir;

  static Future<Directory> _ensureSoundsDir() => _soundsDirFuture ??= () async {
    final base = await (debugCacheDir ?? getApplicationCacheDirectory)();
    final dir = Directory('${base.path}/sounds');
    await dir.create(recursive: true);
    return dir;
  }().catchError((Object error, StackTrace stack) {
    _soundsDirFuture = null;
    Error.throwWithStackTrace(error, stack);
  });

  static Future<bool> _readSounds(Iterable<Cue> batch) async {
    if (!_nativeSounds) return true;
    try {
      final dir = await _ensureSoundsDir();
      final files = <String, String>{};
      for (final cue in batch) {
        final known = soundDigests[cue];
        if (known != null) {
          final cached = File('${dir.path}/${cue.file}-$known.wav');
          if (await cached.exists()) {
            files[cue.file] = cached.path;
            continue;
          }
        }
        final data = await rootBundle.load('assets/sounds/${cue.file}.wav');
        final bytes = data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
        final file = File('${dir.path}/${cue.file}-${_digest(bytes)}.wav');
        if (!await file.exists()) {
          final part = File('${file.path}.part');
          await part.writeAsBytes(bytes, flush: true);
          await part.rename(file.path);
        }
        files[cue.file] = file.path;
      }
      await _channel.invokeMethod<void>('load', files);
      if (files.containsKey(Cue.launch.file)) {
        _launchLoaded = true;
        _launchSettled();
      }
      return true;
    } on FileSystemException {
      return false;
    }
  }

  static String _digest(Uint8List bytes) {
    var hash = 0x811c9dc5 ^ bytes.length;
    for (var i = 0; i < bytes.length; i += 61) {
      hash = ((hash ^ bytes[i]) * 0x01000193) & 0xffffffff;
    }
    return hash.toRadixString(16);
  }

  @visibleForTesting
  static String debugDigest(Uint8List bytes) => _digest(bytes);

  @visibleForTesting
  static void debugReset({bool native = false, bool fineMotor = true}) {
    prefs.value = const FeelPrefs();
    _fineMotor.value = fineMotor;
    _lastDetent = null;
    _nativeHaptics = native;
    _nativeSounds = native;
    _probeDone = native;
    _restDeferred = false;
    _launchLoading = native ? Future.value(true) : null;
    _restLoading = native ? Future.value(true) : null;
    _soundsDirFuture = null;
    debugCacheDir = null;
    _lastTexture = null;
    _finishedAt.clear();
    _pendingLaunch = null;
    _launchReady = native ? (Completer<void>()..complete()) : null;
    _launchLoaded = native;
    _restLoaded = native;
    _lifecycle?.dispose();
    _lifecycle = null;
    _prefsLoaded = null;
    _timedBeats = Platform.operatingSystem == 'ohos';
    _cancelTimedBeats();
  }
}
