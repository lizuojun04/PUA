import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

final appForegroundProvider = Provider<Future<void> Function()>(
  (ref) => () async {
    try {
      await const MethodChannel('dsh/app').invokeMethod<void>('bringToFront');
    } catch (_) {
    }
  },
);
