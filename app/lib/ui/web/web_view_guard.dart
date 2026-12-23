import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../plugins/islands/island_platform.dart';

class WebViewGuard {
  WebViewGuard({required this.onGone});

  final void Function(bool crashed) onGone;

  int? _id;
  bool _paused = false;
  bool _disposed = false;
  StreamSubscription<IslandPlatformEvent>? _events;

  IslandPlatform get _platform => IslandPlatform.instance;

  static int? identifierOf(WebViewController controller) {
    try {
      final Object? id = (controller.platform as dynamic).webViewIdentifier;
      return id is int ? id : null;
    } catch (_) {
      return null;
    }
  }

  Future<void> attach(WebViewController controller, {required bool dark, required int textZoom}) async {
    final id = _id = identifierOf(controller);
    if (id == null) return;
    _events ??= _platform.events.listen((event) {
      if (event is IslandRendererGone) onGone(event.crashed);
    });
    await _platform.attach(id, dark: dark, textZoom: textZoom);
    if (_paused && !_disposed && _id == id) await _platform.pause(id);
  }

  Future<void> setDark(bool dark) async {
    if (_id case final id?) await _platform.setDark(id, dark);
  }

  Future<void> setTextZoom(int percent) async {
    if (_id case final id?) await _platform.setTextZoom(id, percent);
  }

  Future<void> pause() async {
    if (_disposed || _paused) return;
    _paused = true;
    if (_id case final id?) await _platform.pause(id);
  }

  Future<void> resume() async {
    if (_disposed || !_paused) return;
    _paused = false;
    if (_id case final id?) await _platform.resume(id);
  }

  Future<void> destroy() async {
    final id = _id;
    _id = null;
    if (id != null) await _platform.destroy(id);
  }

  static void release(WebViewController? controller) {
    final id = controller == null ? null : identifierOf(controller);
    if (id != null) WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(IslandPlatform.instance.destroy(id)));
  }

  void dispose() {
    _disposed = true;
    unawaited(_events?.cancel());
    _events = null;
  }
}
