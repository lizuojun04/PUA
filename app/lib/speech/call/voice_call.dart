// The controller knows nothing of widgets or of where messages go: a

import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../diagnostics/diagnostics_channel.dart';
import '../speech_audio.dart';
import '../speech_out.dart';
import '../voice_cloud.dart';
import 'turn_words.dart';

enum CallPhase {
  starting,

  listening,

  hearing,

  thinking,

  speaking,

  ended,
}

enum CallEnd { hungUp, permission, microphone, noRecognizer, background, failed }

class CallReply {
  const CallReply(this.text, {required this.done});

  final String text;

  final bool done;
}

abstract class CallConversation {
  Future<bool> send(String text);

  Stream<CallReply> get replies;

  Future<void> interrupt();

  bool get waiting;

  void dispose();
}

typedef CallChoices = ({bool bargeIn, bool speaker, String? spokenHint, CallPause pause});

@immutable
class CallTurn {
  const CallTurn(this.you, {this.her = '', this.cut = false});

  final String you;
  final String her;
  final bool cut;
}

class VoiceCallController extends ChangeNotifier {
  VoiceCallController({
    required this.audio,
    required this.conversation,
    required this.recognizer,
    required this.voice,
    required this.choices,
    this.permission,
    this.cutNote,
    this.verbatimInput,
    this.thinkingCue,
    this.keepInBackground,
    this.callTitle,
    this.confirmAfter = const Duration(milliseconds: 1600),
    this.cueAfter = const Duration(milliseconds: 1200),
  });

  final Duration confirmAfter;

  final Duration cueAfter;

  final String Function(String heard)? cutNote;

  final bool Function()? verbatimInput;

  final Future<void> Function()? thinkingCue;

  final Future<bool> Function()? keepInBackground;

  final String? callTitle;

  final SpeechAudio audio;
  final CallConversation conversation;

  final Future<VoiceCloud?> Function() recognizer;

  final SpeechOut Function() voice;

  final Future<CallChoices> Function() choices;
  bool _bargeIn = true;
  CallPause _pause = CallPause.normal;

  String? _spokenHint;

  final Future<bool> Function()? permission;

  bool get asking => _asking;
  bool _asking = false;

  CallPhase _phase = CallPhase.starting;
  CallEnd? _ended;
  bool _muted = false;
  bool _speaker = true;
  bool _backgroundWanted = false;
  bool _backgroundActive = false;
  bool? _nativeBackground;
  bool _inBackground = false;
  int _backgroundRequest = 0;
  int _syncedBackgroundRequest = -1;
  bool? _speakerPreference;
  int _speakerRequest = 0;
  Object? _speakerError;
  Completer<void>? _initialSpeaker;
  double _micLevel = 0;
  double _voiceLevel = 0;
  String _heard = '';
  String _reply = '';
  Object? _error;
  bool _hinted = false;

  bool _over = false;
  Timer? _overTimer;

  final _overFor = Stopwatch();

  String? _cutAt;

  String _live = '';

  String _said = '';
  bool _voiced = false;
  Timer? _cueTimer;
  bool _cued = false;

  VoiceCloud? _cloud;
  StreamSubscription<SpeechAudioEvent>? _audioSub;
  StreamSubscription<CallReply>? _replySub;
  SpeechOut? _out;
  StreamSubscription<SpeechOutEvent>? _outSub;
  bool _replyDone = true;
  int _turn = 0;
  int _recognizing = 0;

  int _hushed = 0;
  bool _disposed = false;

  final _turns = <CallTurn>[];

  List<CallTurn> get turns => List.unmodifiable(_turns);

  CallPhase get phase => _phase;
  CallEnd? get ended => _ended;
  bool get muted => _muted;
  bool get speaker => _speaker;
  bool get backgroundActive => _backgroundActive;
  double get micLevel => _micLevel;
  double get voiceLevel => _voiceLevel;

  String get heard => (_phase == CallPhase.hearing || _over) && _live.isNotEmpty ? _live : _heard;

  void live(String text) {
    if (_phase == CallPhase.ended) return;
    _live = text.trim();
    if (_over && _live.runes.length >= 4 && overWords(_live) == OverWords.speech) _cutIn();
    notifyListeners();
  }

  String get reply => _reply;

  String get caption => _voiced || _out != null ? _said : _reply;

  bool get cueStill => _phase == CallPhase.thinking && _out == null;

  Object? get error => _error;

  Future<void> refreshRecognizer() async {
    if (_phase == CallPhase.ended) return;
    final mine = ++_refreshing;
    if (_cloud == null) return;
    final next = await recognizer();
    if (next != null && mine == _refreshing && _phase != CallPhase.ended) _cloud = next;
  }

  int _refreshing = 0;

  Future<void> start() async {
    unawaited(const DiagnosticsChannel().recordVoiceStage('call_started'));
    _replySub = conversation.replies.listen(_onReply);
    _audioSub = audio.events.listen(_onAudio);
    final chosen = await choices();
    if (_disposed || _phase == CallPhase.ended) return;
    if (keepInBackground case final askBg? when _backgroundRequest == 0) {
      final keep = await askBg();
      if (_disposed || _phase == CallPhase.ended) return;
      if (_backgroundRequest == 0) _backgroundWanted = keep;
    }
    _bargeIn = chosen.bargeIn;
    _pause = chosen.pause;
    if (!audio.requiresSpeakerAck) _speaker = chosen.speaker;
    _spokenHint = chosen.spokenHint;
    notifyListeners();
    VoiceCloud? cloud;
    int mine;
    do {
      mine = ++_refreshing;
      cloud = await recognizer();
      if (_disposed || _phase == CallPhase.ended) return;
    } while (mine != _refreshing);
    if (cloud == null) {
      _end(CallEnd.noRecognizer);
      return;
    }
    _cloud = cloud;
    final ask = permission;
    if (ask != null) {
      _asking = true;
      final granted = await ask().catchError((Object _) => false);
      _asking = false;
      if (_disposed || _phase == CallPhase.ended) return;
      if (!granted) {
        _end(CallEnd.permission);
        return;
      }
    }
    unawaited(const DiagnosticsChannel().recordVoiceStage('preparing'));
    _nativeBackground = null;
    final startBgRequest = _backgroundRequest;
    final startedBackground = _backgroundWanted;
    final started = audio.requiresSpeakerAck
        ? await audio.startCallMuted(
            bargeIn: _bargeIn,
            pause: _pause,
            muted: _muted,
            background: startedBackground,
            title: callTitle,
          )
        : await audio.startCall(bargeIn: _bargeIn, pause: _pause, background: startedBackground, title: callTitle);
    if (_disposed || _phase == CallPhase.ended) {
      if (started == CallStart.ok && !audio.requiresSpeakerAck) unawaited(audio.stopCall());
      return;
    }
    switch (started) {
      case CallStart.ok:
        _syncedBackgroundRequest = startBgRequest;
        _backgroundActive = startedBackground && (_nativeBackground ?? true);
        _reconcileBackground();
        unawaited(const DiagnosticsChannel().recordVoiceStage('capture_started'));
        if (audio.requiresSpeakerAck) {
          final ready = _initialSpeaker = Completer<void>();
          unawaited(_setSpeakerChecked(_speakerPreference ?? chosen.speaker));
          await ready.future;
          return;
        } else {
          _speaker = await audio.speaker(_speaker);
          if (_disposed || _phase == CallPhase.ended) return;
        }
        _reconcileBackground();
        _set(CallPhase.listening);
      case CallStart.permission:
        _end(CallEnd.permission);
      case CallStart.microphone || CallStart.unavailable:
        _end(CallEnd.microphone);
    }
  }

  void _onAudio(SpeechAudioEvent event) {
    if (_phase == CallPhase.ended) return;
    switch (event) {
      case MicLevel(:final value):
        _micLevel = value;
        notifyListeners();
      case SpeechStart(:final over):
        _live = '';
        final out = _out;
        if ((over || _phase == CallPhase.speaking) && out != null) {
          _over = true;
          if (!out.canDuck) {
            _cutIn();
            return;
          }
          out.duck(true);
          _overTimer?.cancel();
          _overFor
            ..reset()
            ..start();
          _overTimer = Timer(confirmAfter + _pause.longer, _cutIn);
          return;
        }
        _set(CallPhase.hearing);
      case Utterance(:final wav, :final duration):
        unawaited(const DiagnosticsChannel().recordVoiceStage('utterance_ready'));
        _overTimer?.cancel();
        if (_live.isNotEmpty) _heard = _live;
        _live = '';
        unawaited(_recognize(wav, duration));
      case CallError(:final reason):
        _end(reason == 'background' ? CallEnd.background : CallEnd.failed);
      case CallBackgroundEvent(:final active):
        _nativeBackground = active;
        _backgroundActive = _backgroundWanted && active;
        if (_inBackground && !_backgroundActive && !_asking) {
          _end(CallEnd.background);
          return;
        }
        notifyListeners();
      case CallActionEvent(:final action, :final muted):
        switch (action) {
          case 'hangUp':
            hangUp();
          case 'mute' when muted != null:
            if (muted != _muted) {
              _muted = muted;
              _micLevel = 0;
              if (muted && _phase == CallPhase.hearing) _set(CallPhase.listening);
              notifyListeners();
            }
          case 'toggleMute':
            setMuted(!_muted);
        }
      case PlayEvent() || PlayLevel():
        break;
    }
  }

  Future<void> _recognize(Uint8List wav, Duration duration) async {
    final cloud = _cloud;
    if (cloud == null || _muted) return;
    final over = _over || _cutAt != null;
    if (duration < const Duration(milliseconds: 350)) {
      if (_over) {
        _carryOn();
      } else if (_phase == CallPhase.hearing) {
        _set(CallPhase.listening);
      }
      return;
    }
    final mine = ++_recognizing;
    _error = null;
    if (!_over) _set(CallPhase.thinking);
    String text;
    try {
      unawaited(const DiagnosticsChannel().recordVoiceStage('recognizing', backend: 'cloud'));
      text = await cloud.transcribe(wav);
      unawaited(const DiagnosticsChannel().recordVoiceStage('recognized', backend: 'cloud'));
    } catch (error) {
      unawaited(const DiagnosticsChannel().recordVoiceStage('failed', backend: 'cloud'));
      if (_phase == CallPhase.ended || mine != _recognizing) return;
      if (_over) {
        _carryOn();
        return;
      }
      _error = error;
      _set(CallPhase.listening);
      return;
    }
    if (_phase == CallPhase.ended || mine != _recognizing) return;
    final taken = over ? overWords(text) : OverWords.speech;
    if (taken == OverWords.backchannel && _over) {
      _carryOn();
      return;
    }
    if (_over) _cutIn();
    if (taken != OverWords.speech || text.trim().isEmpty) {
      _set(_out == null ? CallPhase.listening : CallPhase.speaking);
      return;
    }
    _heard = text.trim();
    _turns.add(CallTurn(_heard));
    _reply = '';
    _said = '';
    _voiced = false;
    _turn++;
    final hushed = mine == _hushed;
    _replyDone = hushed;
    final hint = _spokenHint;
    final cut = _cutAt;
    _cutAt = null;
    final note = cut == null ? null : cutNote?.call(cut.length > 30 ? '…${cut.substring(cut.length - 30)}' : cut);
    final message = [if (!_hinted && hint != null) hint, ?note, _heard].join('\n');
    _hinted = true;
    _cued = false;
    _cueTimer?.cancel();
    if (hushed) {
      if (!_disposed) notifyListeners();
    } else {
      _cueTimer = Timer(cueAfter, _cue);
      _set(CallPhase.thinking);
    }
    final sent = await conversation.send(verbatimInput?.call() == true ? _heard : message);
    if (_phase == CallPhase.ended) return;
    if (!sent) {
      _replyDone = true;
      _error = const CallSendFailed();
      _set(CallPhase.listening);
    }
  }

  void _onReply(CallReply reply) {
    if (_phase == CallPhase.ended || _replyDone) return;
    final text = reply.text;
    if (text != _reply) {
      final extendsReply = text.startsWith(_reply);
      if (!extendsReply) {
        _stopVoice();
        _said = '';
        _voiced = false;
      }
      if (text.isNotEmpty) {
        if (_reply.isEmpty) unawaited(const DiagnosticsChannel().recordVoiceStage('reply_received'));
        final out = _out ??= _newVoice();
        out.add(extendsReply ? text.substring(_reply.length) : text);
      } else if (_phase == CallPhase.speaking) {
        _set(CallPhase.thinking);
      }
      _reply = text;
      if (_turns.isNotEmpty) _turns.last = CallTurn(_turns.last.you, her: text);
      notifyListeners();
    }
    if (reply.done) {
      _replyDone = true;
      final out = _out;
      if (out == null) {
        if (_phase == CallPhase.thinking) _set(CallPhase.listening);
      } else {
        out.finish();
      }
    }
  }

  void _cutIn() {
    _overTimer?.cancel();
    if (!_over) return;
    unawaited(const DiagnosticsChannel().recordVoiceStage('interrupted'));
    _over = false;
    final out = _out;
    if (out != null) {
      _cutAt = out.heard;
      if (_turns.isNotEmpty && _turns.last.her.isNotEmpty) {
        _turns.last = CallTurn(_turns.last.you, her: out.heard, cut: true);
      }
      _stopVoice();
    }
    if (!_replyDone) unawaited(conversation.interrupt());
    _replyDone = true;
    _set(CallPhase.hearing);
  }

  void _carryOn() {
    _overTimer?.cancel();
    _over = false;
    final out = _out;
    if (out == null) {
      if (_phase != CallPhase.thinking) _set(CallPhase.listening);
      return;
    }
    out.duck(false);
    _set(CallPhase.speaking);
  }

  void _cue() {
    if (_cued || !cueStill) return;
    _cued = true;
    unawaited(thinkingCue?.call());
  }

  SpeechOut _newVoice() {
    final out = voice();
    final turn = _turn;
    _outSub = out.events.listen((event) {
      if (!identical(_out, out) || _phase == CallPhase.ended) return;
      switch (event) {
        case SpeechOutStarted():
          if (_over) {
            if (!out.canDuck) {
              _cutIn();
              return;
            }
            out.duck(true);
          }
          _voiced = true;
          _cueTimer?.cancel();
          if (_phase == CallPhase.thinking || _phase == CallPhase.listening) _set(CallPhase.speaking);
        case SpeechOutLevel(:final value):
          _voiceLevel = value;
          _said = out.heard;
          notifyListeners();
        case SpeechOutDone():
          _said = out.heard;
          _clearVoice(out);
          if (_phase == CallPhase.speaking || (_phase == CallPhase.thinking && turn == _turn && _replyDone)) {
            _set(CallPhase.listening);
          }
        case SpeechOutFailed(:final error):
          _clearVoice(out);
          _voiced = false;
          _error = error;
          if (_phase == CallPhase.speaking || _phase == CallPhase.thinking) _set(CallPhase.listening);
      }
    });
    return out;
  }

  void _clearVoice(SpeechOut out) {
    if (!identical(_out, out)) return;
    _out = null;
    unawaited(_outSub?.cancel());
    _outSub = null;
    _voiceLevel = 0;
  }

  void _stopVoice() {
    final out = _out;
    if (out == null) return;
    _clearVoice(out);
    out.stop();
  }

  void setMuted(bool on) {
    if (_phase == CallPhase.ended) return;
    _muted = on;
    _micLevel = 0;
    unawaited(audio.mute(on));
    if (on && _phase == CallPhase.hearing) _set(CallPhase.listening);
    notifyListeners();
  }

  void setPause(CallPause pause) {
    if (_phase == CallPhase.ended || pause == _pause) return;
    _pause = pause;
    if (_overTimer?.isActive ?? false) {
      _overTimer!.cancel();
      final left = confirmAfter + pause.longer - _overFor.elapsed;
      _overTimer = Timer(left.isNegative ? Duration.zero : left, _cutIn);
    }
    unawaited(audio.callPause(pause));
  }

  void _reconcileBackground() {
    if (_backgroundRequest == _syncedBackgroundRequest) return;
    final desired = _backgroundWanted;
    final request = _syncedBackgroundRequest = _backgroundRequest;
    unawaited(
      audio.callBackground(desired, title: callTitle).then((accepted) {
        if (_disposed || _phase == CallPhase.ended || request != _backgroundRequest) return;
        _backgroundActive = desired && (_nativeBackground ?? accepted);
        if (_inBackground && !_backgroundActive && !_asking) {
          _end(CallEnd.background);
          return;
        }
        notifyListeners();
      }),
    );
  }

  Future<void> setBackground(bool on) async {
    if (_phase == CallPhase.ended) return;
    final request = ++_backgroundRequest;
    _backgroundWanted = on;
    _nativeBackground = null;
    if (_phase == CallPhase.starting) return;
    _syncedBackgroundRequest = request;
    final accepted = await audio.callBackground(on, title: callTitle);
    if (_disposed || _phase == CallPhase.ended || request != _backgroundRequest) return;
    _backgroundActive = on && (_nativeBackground ?? accepted);
    if (_inBackground && !_backgroundActive && !_asking) {
      _end(CallEnd.background);
      return;
    }
    notifyListeners();
  }

  Future<void> setSpeaker(bool on) async {
    if (_phase == CallPhase.ended) return;
    if (audio.requiresSpeakerAck) {
      _speakerPreference = on;
      return _setSpeakerChecked(on);
    }
    _speaker = await audio.speaker(on);
    notifyListeners();
  }

  Future<void> _setSpeakerChecked(bool on) async {
    final request = ++_speakerRequest;
    try {
      final accepted = await audio.speaker(on);
      if (_disposed || _phase == CallPhase.ended || request != _speakerRequest) return;
      _speaker = accepted;
      if (identical(_error, _speakerError)) _error = null;
      _speakerError = null;
      final ready = _initialSpeaker;
      if (ready != null) {
        _initialSpeaker = null;
        _reconcileBackground();
        _set(CallPhase.listening);
        ready.complete();
        return;
      }
    } catch (error) {
      if (_disposed || _phase == CallPhase.ended || request != _speakerRequest) return;
      _error = _speakerError = error;
      if (_initialSpeaker != null) {
        _end(CallEnd.failed);
        return;
      }
    }
    notifyListeners();
  }

  void skip() {
    if (_phase != CallPhase.speaking && _phase != CallPhase.thinking) return;
    if (_phase == CallPhase.thinking) _hushed = _recognizing;
    _cueTimer?.cancel();
    _stopVoice();
    _voiced = false;
    _replyDone = true;
    _set(CallPhase.listening);
  }

  void hangUp() => _end(CallEnd.hungUp);

  void backgrounded() {
    if (_asking) return;
    _inBackground = true;
    if (!_backgroundActive) _end(CallEnd.background);
  }

  void resumed() {
    _inBackground = false;
  }

  void _end(CallEnd why) {
    if (_phase == CallPhase.ended) return;
    if (audio.requiresSpeakerAck) _speakerRequest++;
    _backgroundRequest++;
    _backgroundActive = false;
    _nativeBackground = null;
    unawaited(const DiagnosticsChannel().recordVoiceStage('call_ended', code: why.index));
    _ended = why;
    _overTimer?.cancel();
    _cueTimer?.cancel();
    _stopVoice();
    unawaited(audio.stopCall());
    unawaited(_replySub?.cancel());
    unawaited(_audioSub?.cancel());
    _set(CallPhase.ended);
    final ready = _initialSpeaker;
    _initialSpeaker = null;
    ready?.complete();
  }

  void _set(CallPhase phase) {
    if (_phase != phase && phase == CallPhase.listening) {
      unawaited(const DiagnosticsChannel().recordVoiceStage('listening'));
    }
    _phase = phase;
    if (!_disposed) notifyListeners();
  }

  @override
  void notifyListeners() {
    if (!_disposed) super.notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _end(CallEnd.hungUp);
    conversation.dispose();
    super.dispose();
  }
}

class CallSendFailed implements Exception {
  const CallSendFailed();
}
