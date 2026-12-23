import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../plugins/native/native_state.dart';
import 'composer_capsules.dart';
import 'composer_strip.dart';
import 'native_capability_scope.dart';

class NativeComposerBar extends ConsumerStatefulWidget {
  const NativeComposerBar({
    super.key,
    required this.sessionId,
    required this.visible,
    this.leading,
    this.strip = true,
  });

  final String? sessionId;

  final bool visible;

  final Widget? leading;

  final bool strip;

  @override
  ConsumerState<NativeComposerBar> createState() => _NativeComposerBarState();
}

class _NativeComposerBarState extends ConsumerState<NativeComposerBar> {
  @override
  void didUpdateWidget(NativeComposerBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!oldWidget.visible && widget.visible) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) rereadNativeContributions(ref);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(nativePluginsSyncProvider, (_, _) {});
    return NativeCapabilityScope(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (widget.strip) ComposerStripSlot(sessionId: widget.sessionId, visible: widget.visible),
          ComposerCapsuleBar(sessionId: widget.sessionId, visible: widget.visible, leading: widget.leading),
        ],
      ),
    );
  }
}
