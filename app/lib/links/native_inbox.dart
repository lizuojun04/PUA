import 'dart:async';

import 'package:flutter/services.dart';

class NativeInbox<T> {
  NativeInbox(this.channel, {required this.method, required this.parse}) {
    _controller = StreamController<T>.broadcast(onListen: _flush);
    channel.setMethodCallHandler(_onCall);
    unawaited(_ready());
  }

  final MethodChannel channel;

  final String method;

  final T? Function(Object? raw) parse;
  late final StreamController<T> _controller;
  final _held = <T>[];
  bool _disposed = false;

  Stream<T> get stream => _controller.stream;

  Future<void> _ready() async {
    try {
      await channel.invokeMethod<bool>('ready');
    } on MissingPluginException catch (_) {} on PlatformException catch (_) {}
  }

  Future<Object?> _onCall(MethodCall call) async {
    if (call.method != method) throw MissingPluginException(call.method);
    final item = parse(call.arguments);
    if (item != null) add(item);
    return null;
  }

  void add(T item) {
    if (_disposed) return;
    if (_controller.hasListener) {
      _controller.add(item);
    } else {
      _held.add(item);
    }
  }

  void _flush() {
    final held = List.of(_held);
    _held.clear();
    held.forEach(_controller.add);
  }

  void dispose() {
    _disposed = true;
    channel.setMethodCallHandler(null);
    unawaited(_controller.close());
  }
}
