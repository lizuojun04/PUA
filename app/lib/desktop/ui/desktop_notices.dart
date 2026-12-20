import 'dart:async';
import 'dart:collection';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../ui/theme/app_icons.dart';
import 'desktop_layout_state.dart';
import 'desktop_title_bar.dart';

/// The same messenger covers nested navigators, dialogs and the desktop
/// title bar. Mobile keeps Flutter's standard scaffold placement.
class DesktopNotices extends ScaffoldMessenger {
  DesktopNotices({super.key, required Widget child})
    : super(
        child: Stack(fit: StackFit.expand, children: [child, const _Slot()]),
      );

  @override
  ScaffoldMessengerState createState() => _Messenger();
}

class _Notice implements ScaffoldFeatureController<SnackBar, SnackBarClosedReason> {
  _Notice(this.bar, this.close);

  final SnackBar bar;
  final result = Completer<SnackBarClosedReason>();
  @override
  final VoidCallback close;
  @override
  Future<SnackBarClosedReason> get closed => result.future;
  @override
  StateSetter? get setState => null;
}

class _Messenger extends ScaffoldMessengerState {
  final current = ValueNotifier<_Notice?>(null);
  final _queue = Queue<_Notice>();
  Timer? _timer;

  @override
  ScaffoldFeatureController<SnackBar, SnackBarClosedReason> showSnackBar(
    SnackBar snackBar, {
    AnimationStyle? snackBarAnimationStyle,
  }) {
    late final _Notice notice;
    notice = _Notice(snackBar, () {
      if (current.value == notice) {
        hideCurrentSnackBar();
      } else if (_queue.remove(notice)) {
        notice.result.complete(SnackBarClosedReason.hide);
      }
    });
    _queue.add(notice);
    if (current.value == null) _next();
    return notice;
  }

  void _next() {
    _timer?.cancel();
    final notice = current.value = _queue.isEmpty ? null : _queue.removeFirst();
    if (notice == null) return;
    if (!notice.bar.persist) {
      _timer = Timer(notice.bar.duration, () => removeCurrentSnackBar(reason: SnackBarClosedReason.timeout));
    }
    notice.bar.onVisible?.call();
  }

  @override
  void removeCurrentSnackBar({SnackBarClosedReason reason = SnackBarClosedReason.remove}) {
    current.value?.result.complete(reason);
    _next();
  }

  @override
  void hideCurrentSnackBar({SnackBarClosedReason reason = SnackBarClosedReason.hide}) =>
      removeCurrentSnackBar(reason: reason);

  @override
  void clearSnackBars() {
    for (final notice in _queue) {
      notice.result.complete(SnackBarClosedReason.remove);
    }
    _queue.clear();
    hideCurrentSnackBar();
  }

  @override
  void dispose() {
    clearSnackBars();
    current.dispose();
    super.dispose();
  }
}

class _Slot extends StatelessWidget {
  const _Slot();

  @override
  Widget build(BuildContext context) {
    final messenger = ScaffoldMessenger.of(context) as _Messenger;
    return ValueListenableBuilder(
      valueListenable: messenger.current,
      builder: (_, notice, _) {
        if (notice == null) return const SizedBox.shrink();
        return Consumer(
          builder: (context, ref, _) {
            final layout = ref.watch(desktopLayoutProvider);
            final edge = layout.folded ? DesktopLayout.foldedWidth : layout.sidebarWidth;
            return CustomSingleChildLayout(
              delegate: _Placement(edge),
              child: _Bubble(key: ObjectKey(notice), bar: notice.bar),
            );
          },
        );
      },
    );
  }
}

class _Placement extends SingleChildLayoutDelegate {
  _Placement(this.edge);
  final double edge;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) =>
      BoxConstraints(maxWidth: math.min(460, constraints.maxWidth - 24), maxHeight: constraints.maxHeight * .5);

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    final left = math.min(edge + 12, size.width - childSize.width - 12);
    final searchLeft = (size.width - DesktopTitleBar.searchWidth(size.width)) / 2;
    const height = DesktopTitleBar.height;
    if (left + childSize.width + 12 <= searchLeft && childSize.height <= height) {
      return Offset(left, (height - childSize.height) / 2);
    }
    return Offset(left, height + 6);
  }

  @override
  bool shouldRelayout(_Placement oldDelegate) => edge != oldDelegate.edge;
}

class _Bubble extends StatelessWidget {
  const _Bubble({super.key, required this.bar});
  final SnackBar bar;

  @override
  Widget build(BuildContext context) {
    // A custom floating card already supplies its own surface and actions.
    if (bar.backgroundColor == Colors.transparent) return bar.content;
    final messenger = ScaffoldMessenger.of(context);
    final theme = Theme.of(context), colors = theme.colorScheme;
    final action = bar.action;
    void dismiss() => messenger.removeCurrentSnackBar(reason: SnackBarClosedReason.dismiss);
    return Semantics(
      liveRegion: true,
      child: Material(
        key: const ValueKey('desktop-notice'),
        color: colors.surfaceContainerHigh,
        shape: RoundedRectangleBorder(
          side: BorderSide(color: colors.primary.withValues(alpha: .24)),
          borderRadius: BorderRadius.circular(16),
        ),
        elevation: 4,
        shadowColor: Colors.black38,
        child: Padding(
          padding: const EdgeInsets.only(left: 10, right: 2, top: 2, bottom: 2),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(AppIcons.info, size: 16, color: colors.primary),
              const SizedBox(width: 8),
              Flexible(
                child: SingleChildScrollView(
                  child: DefaultTextStyle(
                    style: theme.textTheme.bodyMedium!.copyWith(color: colors.onSurface),
                    child: bar.content,
                  ),
                ),
              ),
              if (action != null)
                TextButton(
                  onPressed: () {
                    messenger.hideCurrentSnackBar(reason: SnackBarClosedReason.action);
                    action.onPressed();
                  },
                  child: Text(action.label),
                ),
              const SizedBox(width: 4),
              IconButton(
                onPressed: dismiss,
                icon: Icon(AppIcons.close, size: 14, semanticLabel: context.l10n.commonClose),
                color: colors.onSurfaceVariant,
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints.tightFor(width: 28, height: 28),
                style: IconButton.styleFrom(tapTargetSize: MaterialTapTargetSize.shrinkWrap),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
