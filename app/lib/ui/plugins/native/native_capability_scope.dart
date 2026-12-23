import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../plugins/native/native_capabilities.dart';
import '../../../plugins/native/native_platform.dart';
import '../../chat/chat_header.dart' show ChatHeader;

class NativeCapabilityScope extends ConsumerWidget {
  const NativeCapabilityScope({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(nativeCapabilityDiscoveryProvider);
    if (ref.watch(nativeFeatureStateProvider).any({'audio', 'voice', 'overlay'}.contains)) {
      ref.watch(nativeCapabilityRuntimeProvider);
      final top = ChatHeader.heightOf(context);
      if (ref.read(nativeOverlayTopProvider) != top) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (context.mounted) ref.read(nativeOverlayTopProvider.notifier).set(top);
        });
      }
    }
    return child;
  }
}
