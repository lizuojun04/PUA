import 'dart:async';
import 'dart:io' show Platform;
import 'dart:math';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../state/hosts_state.dart';
import 'notify_channel.dart';

typedef TimerAlarm = ({
  String id,
  DateTime at,
  String title,
  String text,

  String publicText,

  String channel,

  String? sessionId,
  String? host,
});

final _run = Random().nextInt(1 << 32).toRadixString(36);
var _count = 0;

String timerAlarmId() => '$_run-${_count++}';

String? timerAlarmHost(BuildContext context) =>
    context.findAncestorWidgetOfExactType<UncontrolledProviderScope>()?.container.read(activeHostProvider).encode();

TimerAlarms timerAlarms = TimerAlarms();

class TimerAlarms {
  TimerAlarms({MethodChannel channel = const MethodChannel('dsh/notify'), bool? android})
    : _channel = channel,
      _notify = NotifyChannel(methods: channel),
      _android = android ?? Platform.isAndroid;

  static const _askedKey = 'timer_alarm_asked';

  final MethodChannel _channel;
  final NotifyChannel _notify;
  final bool _android;

  Future<bool>? _asking;

  Future<bool> schedule(TimerAlarm alarm) => _call('scheduleTimer', {
    'id': alarm.id,
    'atMs': alarm.at.millisecondsSinceEpoch,
    'title': alarm.title,
    'text': alarm.text,
    'publicText': alarm.publicText,
    'channelName': alarm.channel,
    'sessionId': ?alarm.sessionId,
    'host': ?alarm.host,
  });

  Future<void> cancel(String id) => _call('cancelTimer', {'id': id});

  Future<bool> askOnce({required bool Function() current, required bool Function() explain}) {
    final previous = _asking;
    final turn = previous == null ? _ask(current, explain) : previous.then((_) => _ask(current, explain));
    _asking = turn.catchError((Object _) => false);
    return turn;
  }

  Future<bool> _ask(bool Function() current, bool Function() explain) async {
    final status = await _notify.status();
    if (!status.native) return false;
    if (status.enabled) return true;
    final prefs = await SharedPreferences.getInstance();
    if ((prefs.getBool(_askedKey) ?? false) || !current()) return false;
    if (_android) {
      if (explain()) await prefs.setBool(_askedKey, true);
      return false;
    }
    final allowed = await _notify.requestPermission();
    await prefs.setBool(_askedKey, true);
    return allowed;
  }

  Future<bool> openSettings() => _notify.openSettings();

  Future<bool> _call(String method, Map<String, Object?> args) async {
    try {
      await _channel.invokeMethod<void>(method, args);
      return true;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }
}
