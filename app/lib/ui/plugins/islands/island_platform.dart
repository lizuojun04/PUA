import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

@immutable
class IslandDevice {
  const IslandDevice({required this.totalMem, this.availMem = 0, this.lowRam = false, this.webView});

  static const unknown = IslandDevice(totalMem: 0);

  final int totalMem;
  final int availMem;

  final bool lowRam;

  final String? webView;

  static IslandDevice fromJson(Object? json) {
    if (json is! Map) return unknown;
    int n(Object? v) => v is int ? v : 0;
    return IslandDevice(
      totalMem: n(json['totalMem']),
      availMem: n(json['availMem']),
      lowRam: json['lowRam'] == true,
      webView: json['webView'] is String ? json['webView'] as String : null,
    );
  }
}

@immutable
sealed class IslandPlatformEvent {
  const IslandPlatformEvent();
}

final class IslandRendererGone extends IslandPlatformEvent {
  const IslandRendererGone({required this.webViewId, required this.crashed});
  final int webViewId;
  final bool crashed;
}

final class IslandTrimMemory extends IslandPlatformEvent {
  const IslandTrimMemory(this.level);
  final int level;

  bool get low => level >= 10;
}

abstract class IslandPlatform {
  static IslandPlatform instance = MethodChannelIslandPlatform();

  Future<IslandDevice> device();

  Future<bool> attach(int webViewId, {required bool dark, required int textZoom});

  Future<void> setDark(int webViewId, bool dark);
  Future<void> setTextZoom(int webViewId, int percent);

  Future<void> pause(int webViewId);
  Future<void> resume(int webViewId);

  Future<void> destroy(int webViewId);

  Future<int?> appPss();

  Stream<IslandPlatformEvent> get events;
}

class MethodChannelIslandPlatform extends IslandPlatform {
  MethodChannelIslandPlatform([MethodChannel? channel, String? operatingSystem])
    : _channel = channel ?? const MethodChannel('dsh/islands'),
      _ohos = (operatingSystem ?? (kIsWeb ? 'web' : Platform.operatingSystem)) == 'ohos';

  final MethodChannel _channel;

  final bool _ohos;

  bool get _hasPlatformSide =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS || _ohos);

  final _events = StreamController<IslandPlatformEvent>.broadcast();
  bool _listening = false;

  void _listen() {
    if (_listening) return;
    _listening = true;
    _channel.setMethodCallHandler(_onCall);
  }

  Future<dynamic> _onCall(MethodCall call) async {
    final args = call.arguments;
    switch (call.method) {
      case 'rendererGone':
        if (args is Map && args['id'] is int) {
          _events.add(IslandRendererGone(webViewId: args['id'] as int, crashed: args['crashed'] == true));
        }
      case 'trimMemory':
        if (args is Map && args['level'] is int) _events.add(IslandTrimMemory(args['level'] as int));
    }
    return null;
  }

  Future<T?> _call<T>(Future<T?> Function() invoke) async {
    if (!_hasPlatformSide) return null;
    _listen();
    try {
      return await invoke();
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  @override
  Future<IslandDevice> device() async =>
      IslandDevice.fromJson(await _call<Object>(() => _channel.invokeMethod<Object>('device')));

  @override
  Future<bool> attach(int webViewId, {required bool dark, required int textZoom}) async =>
      await _call<bool>(
        () => _channel.invokeMethod<bool>('attach', {'id': webViewId, 'dark': dark, 'textZoom': textZoom}),
      ) ??
      false;

  @override
  Future<void> setDark(int webViewId, bool dark) =>
      _call<void>(() => _channel.invokeMethod<void>('setDark', {'id': webViewId, 'dark': dark}));

  @override
  Future<void> setTextZoom(int webViewId, int percent) =>
      _call<void>(() => _channel.invokeMethod<void>('setTextZoom', {'id': webViewId, 'zoom': percent}));

  @override
  Future<void> pause(int webViewId) => _call<void>(() => _channel.invokeMethod<void>('pause', {'id': webViewId}));

  @override
  Future<void> resume(int webViewId) => _call<void>(() => _channel.invokeMethod<void>('resume', {'id': webViewId}));

  @override
  Future<void> destroy(int webViewId) => _call<void>(() => _channel.invokeMethod<void>('destroy', {'id': webViewId}));

  @override
  Future<int?> appPss() => _call<int>(() => _channel.invokeMethod<int>('appPss'));

  @override
  Stream<IslandPlatformEvent> get events {
    if (_hasPlatformSide) _listen();
    return _events.stream;
  }
}
