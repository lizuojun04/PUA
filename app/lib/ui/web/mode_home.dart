import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../runtime/android_background_turns.dart';
import '../../state/sessions_state.dart';
import '../../state/ui_mode_state.dart';
import '../shell/home_shell.dart';
import '../theme/theme.dart';
import 'web_home.dart';
import 'web_target.dart';

class ModeHome extends ConsumerStatefulWidget {
  const ModeHome({super.key, this.native, this.web});

  @visibleForTesting
  final Widget? native;
  @visibleForTesting
  final Widget Function(DshWebTarget? initial)? web;

  @override
  ConsumerState<ModeHome> createState() => _ModeHomeState();
}

class _ModeHomeState extends ConsumerState<ModeHome> {
  UiMode? _shown;
  DshWebTarget? _handoff;

  @override
  Widget build(BuildContext context) {
    ref.watch(androidBackgroundTurnsProvider);
    final mode = ref.watch(uiModeProvider);
    if (!mode.loaded) {
      return const AppBackdrop(child: SizedBox.expand());
    }
    if (_shown == UiMode.native && mode.mode == UiMode.web) {
      final id = ref.read(currentSessionProvider);
      _handoff = id == null ? const DshWebTarget(newSession: true) : DshWebTarget(sessionId: id);
    }
    _shown = mode.mode;
    final Widget home = mode.web
        ? KeyedSubtree(
            key: const ValueKey(UiMode.web),
            child: widget.web?.call(_handoff) ?? WebHome(initial: _handoff),
          )
        : KeyedSubtree(key: const ValueKey(UiMode.native), child: widget.native ?? const HomeShell());
      return AnimatedSwitcher(
        duration: AppMotion.of(context, AppMotion.page),
        switchInCurve: AppMotion.enter,
        switchOutCurve: AppMotion.exit,
        child: home,
    );
  }
}
