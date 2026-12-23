import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../runtime/runtime_state.dart';

enum PinRequest {
  asked,

  unsupported,

  failed,
}

class IconShortcutChannel {
  IconShortcutChannel({this.channel = const MethodChannel('dsh/picture_shortcut'), this.openPermissions});

  final MethodChannel channel;

  final Future<String?> Function()? openPermissions;

  final _pinned = StreamController<void>.broadcast();
  bool _listening = false;

  Stream<void> get pinned {
    if (!_listening) {
      _listening = true;
      channel.setMethodCallHandler((call) async {
        if (call.method == 'pinned') _pinned.add(null);
      });
    }
    return _pinned.stream;
  }

  Future<PinRequest> pin(String label, Uint8List png) async {
    try {
      final raw = await channel.invokeMapMethod<String, Object?>('pin', {'label': label, 'png': png});
      if (raw?['supported'] == false) return PinRequest.unsupported;
      return raw?['requested'] == true ? PinRequest.asked : PinRequest.failed;
    } on MissingPluginException {
      return PinRequest.unsupported;
    } on PlatformException {
      return PinRequest.failed;
    }
  }

  Future<bool> openAppSettings() async => await openPermissions?.call() != null;
}

final iconShortcutChannelProvider = Provider<IconShortcutChannel>(
  (ref) => IconShortcutChannel(openPermissions: () => ref.read(runtimeBridgeProvider).openVendorSettings('popup')),
);
