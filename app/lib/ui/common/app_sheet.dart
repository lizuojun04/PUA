// SPDX-FileCopyrightText: 2026 CikeSeven
// SPDX-License-Identifier: MIT

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show LogicalKeyboardKey;

import '../../desktop/platform.dart';
import '../../feel/feel.dart';
import '../../l10n/l10n.dart';
import '../shell/adaptive/adaptive_layout.dart' show WindowClass;
import '../theme/glass.dart';
import '../theme/motion.dart';
import '../theme/semantic_colors.dart';
import '../theme/shapes.dart';
import '../theme/sheet_recede.dart';
import '../theme/surfaces.dart';
import '../theme/theme_style.dart';
import 'sheet_title_bar.dart';
import 'sheet_dismissal.dart';

export 'sheet_title_bar.dart' show SheetIconButton;
export 'sheet_dismissal.dart' show SheetDismissal, SheetDismissScope, SheetDragHolds;

const double kSheetGutter = SheetTitleBar.inset;

TextStyle? groupTitleStyle(BuildContext context) =>
    Theme.of(context).textTheme.labelLarge?.copyWith(color: DshColors.of(context).textTertiary);

class _InAppSheet extends InheritedWidget {
  const _InAppSheet({required super.child});

  static bool of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<_InAppSheet>() != null;

  @override
  bool updateShouldNotify(_InAppSheet oldWidget) => false;
}

Future<T?> showAppSheet<T>(
  BuildContext context, {
  required WidgetBuilder builder,
  double? heightFactor,
  bool isScrollControlled = false,
  bool glass = true,
  SheetDismissal? dismissal,
  void Function(ModalRoute<Object?> route, Route<dynamic>? nextRoute)? onRouteChanged,
}) {
  final policy = dismissal ?? (heightFactor == null ? SheetDismissal.drag : SheetDismissal.button);
  final draggable = policy == SheetDismissal.drag;
  final holds = draggable ? SheetDragHolds() : null;
  Widget scoped(Widget child) => SheetDismissScope(
    dismissal: policy,
    holds: holds,
    child: _InAppSheet(child: child),
  );
  WidgetBuilder sized(WidgetBuilder inner) => heightFactor == null
      ? (context) => scoped(Builder(builder: inner))
      : (context) => scoped(
          SizedBox(
            height: MediaQuery.sizeOf(context).height * heightFactor,
            width: double.infinity,
            child: Builder(builder: inner),
          ),
        );

  final short = MediaQuery.sizeOf(context).height < WindowClass.compactHeight;
  final localizations = MaterialLocalizations.of(context);
  if (isDesktop) {
    final navigator = Navigator.of(context, rootNavigator: true);
    final route = _DeskSheetRoute<T>(
      onRouteChanged: onRouteChanged,
      capturedThemes: InheritedTheme.capture(from: context, to: navigator.context),
      barrierLabel: localizations.scrimLabel,
      barrierColor: Theme.of(context).bottomSheetTheme.modalBarrierColor ?? Colors.black38,
      dismissible: draggable,
      tall: heightFactor,
      glass: glass,
      builder: (context) => scoped(Builder(builder: builder)),
    );
    onRouteChanged?.call(route, null);
    return navigator.push(route).whenComplete(() => onRouteChanged?.call(route, null));
  }
  final navigator = Navigator.of(context);
  final route = _AppSheetRoute<T>(
    onRouteChanged: onRouteChanged,
    capturedThemes: InheritedTheme.capture(from: context, to: navigator.context),
    barrierLabel: localizations.scrimLabel,
    barrierOnTapHint: localizations.scrimOnTapHint(localizations.bottomSheetLabel),
    modalBarrierColor: Theme.of(context).bottomSheetTheme.modalBarrierColor,
    useSafeArea: true,
    isScrollControlled: isScrollControlled || heightFactor != null,
    scrollControlDisabledMaxHeightRatio: short ? 1 : 9 / 16,
    showDragHandle: false,
    enableDrag: draggable,
    isDismissible: draggable,
    backgroundColor: glass ? Colors.transparent : null,
    elevation: 0,
    sheetAnimationStyle: AppMotion.reduced(context)
        ? AnimationStyle.noAnimation
        : const AnimationStyle(
            duration: AppMotion.sheetIn,
            reverseDuration: AppMotion.sheetOut,
            curve: AppMotion.sheetRise,
            reverseCurve: AppMotion.sheetFall,
          ),
    builder: sized((context) {
      final content = Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (draggable) SheetDragHandle(onDismiss: () => Navigator.of(context).maybePop()),
          Flexible(child: builder(context)),
        ],
      );
      Widget surface([Animation<double>? held]) => glass
          ? SlidingGlass(
              motion: ModalRoute.of(context)!.animation!,
              held: held,
              tier: GlassTier.sheet,
              borderRadius: const BorderRadius.vertical(top: Radius.circular(AppShape.xl)),
              child: Material(type: MaterialType.transparency, child: content),
            )
          : content;
      return SheetRecedeSheet(
        child: holds == null ? surface() : _HeldSheetDrag(holds: holds, builder: surface),
      );
    }),
  );
  onRouteChanged?.call(route, null);
  return navigator.push(route).whenComplete(() => onRouteChanged?.call(route, null));
}

class _AppSheetRoute<T> extends ModalBottomSheetRoute<T> {
  _AppSheetRoute({
    required super.builder,
    required super.isScrollControlled,
    super.capturedThemes,
    super.barrierLabel,
    super.barrierOnTapHint,
    super.modalBarrierColor,
    super.useSafeArea,
    super.scrollControlDisabledMaxHeightRatio,
    super.showDragHandle,
    super.enableDrag,
    super.isDismissible,
    super.backgroundColor,
    super.elevation,
    super.sheetAnimationStyle,
    this.onRouteChanged,
  });
  final void Function(ModalRoute<Object?> route, Route<dynamic>? nextRoute)? onRouteChanged;

  @override
  void didChangeNext(Route<dynamic>? nextRoute) {
    super.didChangeNext(nextRoute);
    onRouteChanged?.call(this, nextRoute);
  }
}

class _DeskSheetRoute<T> extends PopupRoute<T> {
  _DeskSheetRoute({
    required this.builder,
    required this.capturedThemes,
    required this.dismissible,
    required this.glass,
    required this.barrierColor,
    this.tall,
    this.barrierLabel,
    this.onRouteChanged,
  });

  final WidgetBuilder builder;
  final CapturedThemes capturedThemes;
  final bool dismissible;
  final bool glass;

  final double? tall;
  final void Function(ModalRoute<Object?> route, Route<dynamic>? nextRoute)? onRouteChanged;

  static const _width = 560.0;
  static const _tallWidth = 640.0;
  static const _margin = 28.0;

  @override
  final String? barrierLabel;

  @override
  final Color barrierColor;

  @override
  bool get barrierDismissible => dismissible;

  @override
  Duration get transitionDuration => AppMotion.standard;

  @override
  Duration get reverseTransitionDuration => AppMotion.quick;

  @override
  void didChangeNext(Route<dynamic>? nextRoute) {
    super.didChangeNext(nextRoute);
    onRouteChanged?.call(this, nextRoute);
  }

  @override
  Widget buildModalBarrier() => Stack(
    children: [
      Positioned(
        top: 0,
        left: 0,
        right: 0,
        height: desktopTitleBar,
        child: IgnorePointer(
          child: FadeTransition(
            opacity: CurvedAnimation(parent: animation!, curve: barrierCurve),
            child: ColoredBox(color: barrierColor),
          ),
        ),
      ),
      Padding(
        padding: const EdgeInsets.only(top: desktopTitleBar),
        child: super.buildModalBarrier(),
      ),
    ],
  );

  @override
  Widget buildPage(BuildContext context, Animation<double> animation, Animation<double> secondaryAnimation) {
    final window = MediaQuery.sizeOf(context);
    final room = window.height - desktopTitleBar - 2 * _margin;
    final radius = BorderRadius.circular(AppShape.xl);
    final content = Padding(
      padding: EdgeInsets.only(top: dismissible ? 10 : 0),
      child: Builder(builder: builder),
    );
    final surface = glass
        ? SlidingGlass(
            motion: animation,
            tier: GlassTier.sheet,
            borderRadius: radius,
            child: Material(type: MaterialType.transparency, child: content),
          )
        : Material(
            color: Theme.of(context).dialogTheme.backgroundColor,
            borderRadius: radius,
            clipBehavior: Clip.antiAlias,
            child: content,
          );
    return capturedThemes.wrap(
      CallbackShortcuts(
        bindings: {const SingleActivator(LogicalKeyboardKey.escape): () => unawaited(navigator?.maybePop())},
        child: FocusScope(
          autofocus: true,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(_margin, desktopTitleBar + _margin, _margin, _margin),
            child: Center(
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: tall == null ? _width : _tallWidth,
                  maxHeight: tall == null ? room : math.min(room, math.max(window.height * tall!, 420)),
                ),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: radius,
                    boxShadow: const [BoxShadow(color: Color(0x33000000), blurRadius: 56, offset: Offset(0, 20))],
                  ),
                  child: tall == null ? surface : SizedBox.expand(child: surface),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    if (AppMotion.reduced(context)) return FadeTransition(opacity: animation, child: child);
    final eased = CurvedAnimation(parent: animation, curve: AppMotion.enter, reverseCurve: AppMotion.exit);
    return FadeTransition(
      opacity: CurvedAnimation(parent: animation, curve: const Interval(0, 0.6), reverseCurve: Curves.easeIn),
      child: AnimatedBuilder(
        animation: eased,
        builder: (context, child) => Transform.translate(
          offset: Offset(0, 12 * (1 - eased.value)),
          child: Transform.scale(scale: 0.98 + 0.02 * eased.value, child: child),
        ),
        child: child,
      ),
    );
  }
}

class _HeldSheetDrag extends StatefulWidget {
  const _HeldSheetDrag({required this.holds, required this.builder});

  final SheetDragHolds holds;

  final Widget Function(Animation<double> offset) builder;

  @override
  State<_HeldSheetDrag> createState() => _HeldSheetDragState();
}

class _HeldSheetDragState extends State<_HeldSheetDrag> with SingleTickerProviderStateMixin {
  static const _flingVelocity = 700.0;
  static const _closeFraction = 0.5;

  late final AnimationController _offset = AnimationController.unbounded(vsync: this);
  double _dragged = 0;

  bool _closes = false;

  Animation<double>? _route;
  double _was = 0;
  int _fingers = 0;
  bool _following = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context)?.animation;
    if (route == _route) return;
    _route?.removeListener(_onRoute);
    _route = route?..addListener(_onRoute);
  }

  @override
  void dispose() {
    _route?.removeListener(_onRoute);
    _offset.dispose();
    super.dispose();
  }

  void _onRoute() {
    if (widget.holds.held) return;
    final route = _route!;
    final value = route.value;
    if (!_following &&
        _fingers > 0 &&
        (route.isCompleted || (value < _was && route.status != AnimationStatus.reverse))) {
      _following = true;
    }
    _was = value;
    if (_following) _cross(value < 1 - _closeFraction);
  }

  void _cross(bool closes) {
    if (closes == _closes) return;
    _closes = closes;
    closes ? Feel.threshold() : Feel.tick();
  }

  void _fingerDown() {
    if (_fingers++ == 0) _following = _route?.isCompleted ?? false;
  }

  void _fingerUp() {
    if (--_fingers > 0) return;
    _following = false;
    _closes = false;
  }

  void _update(DragUpdateDetails details) {
    if (_offset.isAnimating) {
      _offset.stop();
      _dragged = _offset.value;
    }
    _dragged += details.delta.dy;
    _offset.value = math.max(0, _dragged);
    _cross(_dragged > (context.size?.height ?? double.infinity) * _closeFraction);
  }

  void _settle([double velocity = 0]) {
    _dragged = 0;
    _closes = false;
    if (AppMotion.reduced(context) || _offset.value == 0) {
      _offset.value = 0;
      return;
    }
    final height = context.size?.height ?? MediaQuery.sizeOf(context).height;
    unawaited(_offset.animateWith(AppMotion.settle(AppMotion.sheetSpring, _offset.value, 0, velocity, extent: height)));
  }

  void _end(DragEndDetails details) {
    final height = context.size?.height ?? double.infinity;
    final velocity = details.primaryVelocity ?? 0;
    final closing = velocity > _flingVelocity || _dragged > height * _closeFraction;
    _settle(velocity);
    if (closing) unawaited(Navigator.of(context).maybePop());
  }

  @override
  Widget build(BuildContext context) => Listener(
    onPointerDown: (_) => _fingerDown(),
    onPointerUp: (_) => _fingerUp(),
    onPointerCancel: (_) => _fingerUp(),
    child: RawGestureDetector(
      gestures: {
        _HeldDragRecognizer: GestureRecognizerFactoryWithHandlers<_HeldDragRecognizer>(
          () => _HeldDragRecognizer(holds: widget.holds, debugOwner: this),
          (recognizer) => recognizer
            ..holds = widget.holds
            ..onlyAcceptDragOnThreshold = true
            ..onUpdate = _update
            ..onEnd = _end
            ..onCancel = _settle,
        ),
      },
      child: AnimatedBuilder(
        animation: _offset,
        builder: (context, child) => Transform.translate(offset: Offset(0, _offset.value), child: child),
        child: widget.builder(_offset),
      ),
    ),
  );
}

class _HeldDragRecognizer extends VerticalDragGestureRecognizer {
  _HeldDragRecognizer({required this.holds, super.debugOwner});

  SheetDragHolds holds;

  @override
  bool isPointerAllowed(PointerEvent event) => holds.held && super.isPointerAllowed(event);
}

class SheetDragHandle extends StatelessWidget {
  const SheetDragHandle({super.key, this.onDismiss});

  final VoidCallback? onDismiss;

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.onSurfaceVariant.withValues(alpha: 0.35);
    final mark = Padding(
      padding: const EdgeInsets.only(top: 10, bottom: 12),
      child: Container(
        width: 36,
        height: 4,
        decoration: ShapeDecoration(color: color, shape: const StadiumBorder()),
      ),
    );
    if (onDismiss == null) return mark;
    return Semantics(
      button: true,
      label: context.l10n.commonClose,
      onTap: onDismiss,
      onDismiss: onDismiss,
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onDismiss,
        child: SizedBox(
          width: double.infinity,
          height: 48,
          child: Center(child: mark),
        ),
      ),
    );
  }
}

class SheetHeader extends StatelessWidget {
  const SheetHeader(this.title, {super.key, this.actions = const [], this.maxLines = 1});

  final String title;
  final List<Widget> actions;

  final int? maxLines;
  static const buttonSize = SheetTitleBar.keySize;

  @override
  Widget build(BuildContext context) => SheetTitleBar(title, actions: actions, maxLines: maxLines);
}

class SheetGroup extends StatelessWidget {
  const SheetGroup({super.key, required this.children, this.title, this.margin});

  final List<Widget> children;

  final String? title;

  final EdgeInsets? margin;

  @override
  Widget build(BuildContext context) {
    final horizontal = _InAppSheet.of(context) ? kSheetGutter : 16.0;
    final themeStyle = DshThemeStyle.of(context);
    final radius = themeStyle.pack == null ? AppShape.radiusLg : themeStyle.scaledBorderRadius(AppShape.lg);
    final shape = themeStyle.pack == null
        ? const RoundedSuperellipseBorder(borderRadius: AppShape.radiusLg)
        : themeStyle.shapeFor(radius);
    return Padding(
      padding: margin ?? EdgeInsets.symmetric(horizontal: horizontal, vertical: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (title case final label?)
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
              child: Semantics(header: true, child: Text(label, style: groupTitleStyle(context))),
            ),
          GlassSurface(
            tier: GlassTier.card,
            borderRadius: radius,
            child: Material(
              type: MaterialType.transparency,
              clipBehavior: Clip.antiAlias,
              shape: shape,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final (index, child) in children.indexed) ...[if (index > 0) const SizedBox(height: 2), child],
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
