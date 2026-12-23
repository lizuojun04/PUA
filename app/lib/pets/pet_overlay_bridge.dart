import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../state/android_features.dart';
import '../state/live_activity_state.dart';
import '../state/notify_state.dart';
import '../ui/common/app_dialog.dart';
import 'overlay_channel.dart';
import 'pet_overlay_actions.dart';
import 'pet_signals.dart';
import 'pet_state.dart';
import 'pet_voice_dialog.dart';

/// Where states go: the overlay's channel (`dsh/pet_overlay`).
final petOverlayPushProvider = Provider<Future<void> Function(PetState state)>(
  (ref) => ref.watch(petOverlayChannelProvider).push,
);

final petOverlayBridgeProvider = Provider<void>((ref) {
  ref.watch(petOverlayActionBridgeProvider);
  ref.watch(liveActivityBridgeProvider);
  final os = ref.read(operatingSystemProvider);
  if (os == 'ios' || os == 'android') {
    ref.read(notifyChannelProvider).onLiveStop((host, session) async {
      final fallback = ref.read(petStateProvider).target;
      final resolvedHost = host ?? fallback?.host.encode();
      final resolvedSession = session ?? fallback?.sessionId;
      if (resolvedHost == null || resolvedSession == null || resolvedSession.isEmpty) return false;
      return await ref
              .read(petOverlayActionsProvider)
              .handle(MethodCall('stop', {'host': resolvedHost, 'sessionId': resolvedSession})) ==
          true;
    });
  }
  ref.listen<PetState>(petStateProvider, (previous, next) {
    if (previous == next) return;
    final push = ref.read(petOverlayPushProvider);
    unawaited(() async {
      try {
        await push(next);
      } catch (_) {}
    }());
  }, fireImmediately: true);
});

class PetOverlayBridge extends ConsumerStatefulWidget {
  const PetOverlayBridge({super.key});
  @override
  ConsumerState<PetOverlayBridge> createState() => _PetOverlayBridgeState();
}

class _PetOverlayBridgeState extends ConsumerState<PetOverlayBridge> {
  late final PetOverlayChannel _channel;
  bool _voiceOpen = false;

  @override
  void initState() {
    super.initState();
    _channel = ref.read(petOverlayChannelProvider);
    _channel.voiceFallback = (text) async {
      if (!mounted || _voiceOpen) return text;
      _voiceOpen = true;
      try {
        return await showAppDialog<String>(
              context: context,
              barrierDismissible: false,
              builder: (_) => PetVoiceDialog(text: text),
            ) ??
            text;
      } finally {
        _voiceOpen = false;
      }
    };
  }

  @override
  void dispose() {
    _channel.voiceFallback = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<void>(petOverlayBridgeProvider, (_, _) {});
    return const SizedBox.shrink();
  }
}
