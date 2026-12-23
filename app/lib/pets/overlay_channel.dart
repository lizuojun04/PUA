import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'pet_state.dart';

enum PetOverlayPermission {
  accessibility,

  granted,

  blocked,

  denied;

  static PetOverlayPermission fromName(Object? name) => values.asNameMap()[name is String ? name : null] ?? denied;

  bool get usable => this == accessibility || this == granted;
}

class PetOverlayStatus {
  const PetOverlayStatus({
    this.native = true,
    this.enabled = false,
    this.alwaysShow = false,
    this.permission = PetOverlayPermission.denied,
    this.snoozed = false,
    this.showing = false,
    this.interactive,
    this.sdk = 0,
    this.manufacturer = '',
    this.refused = false,
    this.ios = false,
    this.usable = false,
    this.keepingAlive = false,
    this.pipActive = false,
    this.phoneTaskActive = false,
    this.taskPaused = false,
    this.errorCode,
  });

  const PetOverlayStatus.unavailable() : this(native: false);

  factory PetOverlayStatus.fromMap(Map<Object?, Object?> m) => PetOverlayStatus(
    enabled: m['enabled'] == true,
    alwaysShow: m['alwaysShow'] == true,
    permission: PetOverlayPermission.fromName(m['permission']),
    snoozed: m['snoozed'] == true,
    showing: m['showing'] == true,
    interactive: m['interactive'] is bool ? m['interactive']! as bool : null,
    sdk: (m['sdk'] as num?)?.toInt() ?? 0,
    manufacturer: m['manufacturer'] is String ? m['manufacturer']! as String : '',
    ios: m['platform'] == 'ios',
    usable: m['usable'] == true,
    keepingAlive: m['keepingAlive'] == true,
    pipActive: m['active'] == true,
    phoneTaskActive: m['phoneTaskActive'] == true,
    taskPaused: m['paused'] == true || m['needsStopConfirmation'] == true,
    errorCode: m['errorCode'] is String ? m['errorCode']! as String : null,
  );

  final bool native;

  final bool enabled;

  final bool alwaysShow;
  final PetOverlayPermission permission;

  final bool snoozed;

  final bool showing;

  final bool? interactive;

  final int sdk;

  final String manufacturer;

  final bool refused;



  final bool ios;

  final bool usable;

  final bool keepingAlive;
  final bool pipActive;
  final bool phoneTaskActive;

  final bool taskPaused;

  final String? errorCode;

  PetOverlayStatus copyWith({bool? refused}) => PetOverlayStatus(
    native: native,
    enabled: enabled,
    alwaysShow: alwaysShow,
    permission: permission,
    snoozed: snoozed,
    showing: showing,
    interactive: interactive,
    sdk: sdk,
    manufacturer: manufacturer,
    refused: refused ?? this.refused,
    ios: ios,
    usable: usable,
    keepingAlive: keepingAlive,
    pipActive: pipActive,
    phoneTaskActive: phoneTaskActive,
    taskPaused: taskPaused,
    errorCode: errorCode,
  );

  bool get working => enabled && permission.usable;

  @override
  bool operator ==(Object other) =>
      other is PetOverlayStatus &&
      other.native == native &&
      other.enabled == enabled &&
      other.alwaysShow == alwaysShow &&
      other.permission == permission &&
      other.snoozed == snoozed &&
      other.showing == showing &&
      other.interactive == interactive &&
      other.sdk == sdk &&
      other.manufacturer == manufacturer &&
      other.refused == refused &&
      other.ios == ios &&
      other.usable == usable &&
      other.keepingAlive == keepingAlive &&
      other.pipActive == pipActive &&
      other.phoneTaskActive == phoneTaskActive &&
      other.taskPaused == taskPaused &&
      other.errorCode == errorCode;

  @override
  int get hashCode => Object.hashAll([
    native,
    enabled,
    alwaysShow,
    permission,
    snoozed,
    showing,
    interactive,
    sdk,
    manufacturer,
    refused,
    ios,
    usable,
    keepingAlive,
    pipActive,
    phoneTaskActive,
    taskPaused,
    errorCode,
  ]);

  @override
  String toString() =>
      'PetOverlayStatus(${native ? '' : 'no native, '}enabled: $enabled, always: $alwaysShow, ${permission.name}'
      '${snoozed ? ', snoozed' : ''}${showing ? ', showing' : ''}${refused ? ', refused' : ''})';
}

class PetOverlayChannel {
  PetOverlayChannel([this.channel = const MethodChannel('dsh/pet_overlay')]);

  final MethodChannel channel;
  final _statusEvents = StreamController<PetOverlayStatus>.broadcast();
  final _settings = StreamController<void>.broadcast();
  bool _listening = false;
  Future<Object?> Function(MethodCall)? _actions;
  Future<String?> Function(String text)? voiceFallback;

  void setActionHandler(Future<Object?> Function(MethodCall)? handler) {
    _actions = handler;
    _listen();
  }

  Future<void> push(PetState state) async {
    try {
      await channel.invokeMethod<void>('push', state.toMap());
    } on MissingPluginException catch (_) {} on PlatformException catch (_) {}
  }

  Future<void> reloadPack(String id) async {
    try {
      await channel.invokeMethod<void>('reloadPack', {'id': id});
    } on MissingPluginException catch (_) {} on PlatformException catch (_) {}
  }

  Future<PetOverlayStatus> status() => _call('status');

  Future<PetOverlayStatus> permissionStatus() => _call('permissionStatus');

  Future<PetOverlayStatus> setEnabled(bool enabled) => _call('setEnabled', {'enabled': enabled});

  Future<PetOverlayStatus> setAlwaysShow(bool on) => _call('setAlwaysShow', {'on': on});

  Future<PetOverlayStatus> unsnooze() => _call('unsnooze');

  Future<bool> requestPermission() => _bool('requestPermission');

  Future<bool> openAppDetails() => _bool('openAppDetails');

  Future<PetOverlayStatus> iosStep(String method, [Map<String, Object?>? args]) async {
    try {
      final raw = await channel.invokeMethod<Object?>(method, args);
      if (raw is Map) return PetOverlayStatus.fromMap(raw);
    } on MissingPluginException {
      return const PetOverlayStatus.unavailable();
    } on PlatformException catch (_) {}
    return status();
  }

  Future<bool> startPictureInPicture() => _bool('startPictureInPicture');

  Stream<PetOverlayStatus> get statusChanges {
    _listen();
    return _statusEvents.stream;
  }

  Stream<void> get settingsRequests {
    _listen();
    return _settings.stream;
  }

  void _listen() {
    if (_listening) return;
    _listening = true;
    channel.setMethodCallHandler((call) async {
      switch (call.method) {
        case 'status':
          final args = call.arguments;
          if (args is Map) _statusEvents.add(PetOverlayStatus.fromMap(args));
        case 'voiceFallback':
          final args = call.arguments;
          if (args is! Map || args['text'] is! String || voiceFallback == null) return null;
          return {'text': await voiceFallback!(args['text'] as String)};
        case 'openSettings':
          _settings.add(null);
        default:
          return _actions?.call(call);
      }
      return null;
    });
  }

  Future<PetOverlayStatus> _call(String method, [Map<String, Object?>? args]) async {
    try {
      final raw = await channel.invokeMethod<Object?>(method, args);
      return raw is Map ? PetOverlayStatus.fromMap(raw) : const PetOverlayStatus.unavailable();
    } on MissingPluginException {
      return const PetOverlayStatus.unavailable();
    } on PlatformException {
      return const PetOverlayStatus.unavailable();
    }
  }

  Future<bool> _bool(String method) async {
    try {
      return await channel.invokeMethod<bool>(method) ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }
}

final petOverlayChannelProvider = Provider<PetOverlayChannel>((ref) => PetOverlayChannel());

final petOverlayProvider = NotifierProvider<PetOverlayController, PetOverlayStatus>(PetOverlayController.new);

class PetOverlayController extends Notifier<PetOverlayStatus> {
  StreamSubscription<PetOverlayStatus>? _changes;

  bool _asked = false;

  PetOverlayChannel get _channel => ref.read(petOverlayChannelProvider);

  @override
  PetOverlayStatus build() {
    _changes = _channel.statusChanges.listen(_set);
    ref.onDispose(() => _changes?.cancel());
    unawaited(_channel.status().then(_set));
    return const PetOverlayStatus();
  }

  void _set(PetOverlayStatus s, {bool? refused}) {
    if (!ref.mounted) return;
    state = s.copyWith(refused: s.permission.usable ? false : (refused ?? state.refused));
  }

  Future<PetOverlayStatus> refresh() async {
    final s = await _channel.permissionStatus();
    if (_asked) {
      _asked = false;
      if (s.native && s.enabled && !s.permission.usable) {
        _set(await _channel.setEnabled(false), refused: true);
        return state;
      }
    }
    _set(s);
    return state;
  }

  Future<void> turnOn() async {
    final s = await _channel.setEnabled(true);
    _set(s);
    if (!s.native || s.permission.usable) return;
    final checked = await _channel.permissionStatus();
    _set(checked);
    if (checked.permission.usable) return;
    _asked = checked.permission == PetOverlayPermission.blocked
        ? await _channel.openAppDetails()
        : await _channel.requestPermission();
    if (!_asked) _set(await _channel.setEnabled(false), refused: true);
  }

  Future<void> turnOff() async {
    _asked = false;
    _set(await _channel.setEnabled(false));
  }

  Future<void> setAlwaysShow(bool on) async => _set(await _channel.setAlwaysShow(on));

  Future<void> unsnooze() async => _set(await _channel.unsnooze());

  Future<bool> openPermission() async {
    _set(await _channel.setEnabled(true));
    _asked = await _channel.requestPermission();
    return _asked;
  }

  Future<bool> openAppDetails() => _channel.openAppDetails();

  Future<void> iosSetEnabled(bool on) async => _set(await _channel.iosStep('setEnabled', {'enabled': on}));

  Future<void> iosSetAlwaysShow(bool on) async => _set(await _channel.iosStep('setAlwaysShow', {'on': on}));

  Future<void> iosResume() async => _set(await _channel.iosStep('unsnooze'));

  Future<void> iosReviewPausedTask() async => _set(await _channel.iosStep('reviewPausedTask'));

  Future<void> iosStart() async {
    await _channel.startPictureInPicture();
    _set(await _channel.status());
  }
}
