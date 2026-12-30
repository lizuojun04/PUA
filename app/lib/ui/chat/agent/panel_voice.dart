import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../speech/speech_audio.dart';
import '../../../state/voice_state.dart';
import '../../../voice/streaming_pcm.dart';
import '../../../voice/voice_bridge.dart';

Uint8List voicePcm24k(Uint8List frame) {
  final src = ByteData.sublistView(frame);
  final out = ByteData(frame.length * 3 ~/ 2);
  for (var i = 0, j = 0; i < frame.length; i += 4, j += 6) {
    final a = src.getInt16(i, Endian.little);
    final b = src.getInt16(i + 2, Endian.little);
    final c = i + 4 < frame.length ? src.getInt16(i + 4, Endian.little) : b;
    out.setInt16(j, a, Endian.little);
    out.setInt16(j + 2, (a + 2 * b) ~/ 3, Endian.little);
    out.setInt16(j + 4, (2 * b + c) ~/ 3, Endian.little);
  }
  return out.buffer.asUint8List();
}

class PanelVoice extends ConsumerStatefulWidget {
  const PanelVoice({super.key, required this.session});
  final AgentPanelSession session;
  @override
  ConsumerState<PanelVoice> createState() => _PanelVoiceState();
}

class _PanelVoiceState extends ConsumerState<PanelVoice> {
  final _buffer = BytesBuilder(copy: false);
  final _id = 'panel-${DateTime.now().microsecondsSinceEpoch}';
  late final AppLifecycleListener _lifecycle;
  Process? _input, _output;
  SpeechAudio? _audio;
  StreamingPcmCapture? _capture;
  StreamSubscription<List<int>>? _frames;
  StreamSubscription<SpeechAudioEvent>? _events;
  bool _started = false, _ready = false, _stopped = false;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onHide: _stop);
  }

  void _stop([String? reason, bool pop = true]) {
    if (_stopped || !_started) return;
    _stopped = true;
    unawaited(widget.session.close());
    unawaited(_frames?.cancel());
    unawaited(_events?.cancel());
    unawaited(_capture?.dispose());
    unawaited(_audio?.stopCall());
    unawaited(_audio?.stop());
    _input?.kill();
    _output?.kill();
    _buffer.clear();
    if (pop && mounted && ModalRoute.of(context)?.isCurrent == true) Navigator.pop(context, reason);
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _stop(null, false);
    super.dispose();
  }

  Future<void> _linux() async {
    const format = ['--rate', '24000', '--channels', '1', '--format', 's16', '-'];
    final output = await Process.start('pw-cat', ['--playback', ...format]);
    if (_stopped) {
      output.kill();
      return;
    }
    _output = output;
    unawaited(output.stdin.done.catchError((Object _) => _stop('Audio output unavailable')));
    unawaited(output.exitCode.then((_) => _stop('Audio output stopped')));
    final input = await Process.start('pw-cat', ['--record', ...format]);
    if (_stopped) {
      input.kill();
      return;
    }
    _input = input;
    _frames = input.stdout.listen(
      _buffer.add,
      onError: (Object _) => _stop('Microphone unavailable'),
      onDone: () => _stop('Microphone stopped'),
    );
  }

  Future<void> _android() async {
    final audio = ref.read(speechAudioProvider);
    if (await audio.startCall(bargeIn: true) != CallStart.ok) throw StateError('Microphone unavailable');
    if (_stopped) return audio.stopCall();
    _audio = audio;
    _events = audio.events.listen((e) {
      if (e is CallError || (e is PlayEvent && e.id == _id && e.phase == PlayPhase.error)) _stop('Audio interrupted');
    });
    if (!await audio.open(_id, call: true)) throw StateError('Playback unavailable');
    if (_stopped) return audio.stop();
    final capture = _capture = StreamingPcmCapture();
    _frames = capture.frames.listen(
      (b) => _buffer.add(voicePcm24k(b)),
      onError: (Object _) => _stop('Microphone unavailable'),
    );
    await capture.start(StreamingPcmSource.call);
  }

  Future<void> _run() async {
    setState(() => _started = true);
    try {
      if (Platform.isAndroid && await ref.read(voiceBridgeProvider).requestPermission() != VoicePermission.granted) {
        return _stop('Microphone permission denied');
      }
      while (!_stopped) {
        final frame = await widget.session
            .audio(base64Encode(_buffer.takeBytes()))
            .timeout(const Duration(seconds: 10));
        if (_stopped) return;
        if (frame['ended'] case final String message) return _stop(message);
        if (frame['ready'] == true && !_ready) {
          await (Platform.isAndroid ? _android() : _linux());
          if (_stopped) return;
          setState(() => _ready = true);
        }
        for (final chunk in (frame['output'] as List).cast<String>()) {
          if (_stopped) return;
          final bytes = base64Decode(chunk);
          if (_audio case final audio?) {
            if (await audio.write(_id, bytes) < 0) return _stop('Playback unavailable');
          } else {
            _output!.stdin.add(bytes);
          }
        }
        await Future<void>.delayed(Duration(milliseconds: _ready ? 60 : 150));
      }
    } catch (error) {
      _stop(error.toString());
    }
  }

  @override
  Widget build(BuildContext context) => FilledButton(
    onPressed: _started ? _stop : _run,
    child: Text(_started ? (_ready ? 'Microphone on · Stop' : 'Connecting · Cancel') : 'Start microphone'),
  );
}
