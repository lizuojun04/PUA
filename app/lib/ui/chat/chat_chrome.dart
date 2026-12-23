// SPDX-FileCopyrightText: 2026 CikeSeven
// SPDX-License-Identifier: MIT

import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart' show SchedulerBinding, SchedulerPhase;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../desktop/platform.dart';
import '../../state/settings_state.dart';
import '../common/progressive_blur.dart';
import '../common/ui_trace.dart';
import '../pets/pet_perch.dart';
import '../shell/adaptive/adaptive_layout.dart' show WindowClass;
import '../theme/theme.dart';
import 'chat_header.dart';

class ChatViewport extends InheritedWidget {
  const ChatViewport({super.key, required this.narrow, required this.composerOpens, required super.child});

  final bool narrow;
  final bool composerOpens;

  static ({bool narrow, bool composerOpens}) of(BuildContext context) {
    final inherited = context.dependOnInheritedWidgetOfExactType<ChatViewport>();
    if (inherited != null) return (narrow: inherited.narrow, composerOpens: inherited.composerOpens);
    final size = MediaQuery.sizeOf(context);
    final narrow = size.width < WindowClass.mediumMin;
    return (narrow: narrow, composerOpens: narrow && size.height >= WindowClass.compactHeight);
  }

  @override
  bool updateShouldNotify(ChatViewport oldWidget) =>
      oldWidget.narrow != narrow || oldWidget.composerOpens != composerOpens;
}

class ChatChrome extends StatelessWidget {
  const ChatChrome({
    super.key,
    required this.edges,
    required this.veiled,
    required this.aside,
    required this.body,
    this.pluginOverlay = const SizedBox.shrink(),
    required this.header,
    required this.palette,
    required this.composer,
  });

  final ChatScrollEdges edges;

  final bool veiled;

  final bool aside;

  final Widget body;

  final Widget pluginOverlay;

  final Widget header;

  final Widget palette;

  final List<Widget> composer;

  static bool typingOf(BuildContext context) =>
      MediaQuery.viewInsetsOf(context).bottom > 0 && MediaQuery.sizeOf(context).height < WindowClass.compactHeight;

  static double headerHeightOf(BuildContext context, {required bool typing}) => typing
      ? MediaQuery.paddingOf(context).top + AppSpace.sm
      : isDesktop
      ? AppSpace.sm
      : ChatHeader.heightOf(context);

  @override
  Widget build(BuildContext context) {
    return CustomMultiChildLayout(
      delegate: ChatLayout(edges.veilHeight, desktop: isDesktop && !aside),
      children: [
        LayoutId(id: _Slot.body, child: RepaintBoundary(child: body)),
        LayoutId(id: _Slot.pluginOverlay, child: pluginOverlay),
        LayoutId(
          id: _Slot.veilBlur,
          child: IgnorePointer(
            child: !veiled
                ? const SizedBox.shrink()
                : ValueListenableBuilder<double>(
                    valueListenable: edges.bottomScrolled,
                    builder: (context, t, _) {
                      if (t <= 0) return const SizedBox.shrink();
                      final currentFeather = lerpDouble(ChatLayout.bottomRestFeather, ChatLayout.bottomFeather, t)!;
                      final blurHeight = currentFeather + ChatLayout.bottomBlurOverlap;
                      return Align(
                        alignment: Alignment.bottomCenter,
                        child: ProgressiveBlur(
                          key: const ValueKey('chat-bottom-progressive-blur'),
                          direction: AxisDirection.down,
                          height: blurHeight,
                          maxSigma: 8,
                          intensity: t,
                          occludedEdge: t >= 0.999 ? ChatLayout.bottomBlurOverlap - 1.0 : 0.0,
                        ),
                      );
                    },
                  ),
          ),
        ),
        LayoutId(
          id: _Slot.veil,
          child: !veiled
              ? const SizedBox.shrink()
              : BackdropVeil(
                  solidHeight: edges.veilHeight,
                  featherListenable: BackdropVeil.lerpFeather(
                    edges.bottomScrolled,
                    ChatLayout.bottomRestFeather,
                    ChatLayout.bottomFeather,
                  ),
                ),
        ),
        LayoutId(
          id: _Slot.header,
          child: _HeaderAside(aside: aside, child: header),
        ),
        LayoutId(
          id: _Slot.palette,
          child: Center(
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: AppSpace.chatDockWidth),
              child: palette,
            ),
          ),
        ),
        LayoutId(
          id: _Slot.composer,
          child: SafeArea(
            top: false,
            minimum: const EdgeInsets.only(bottom: 8),
            child: Padding(
              padding: EdgeInsets.fromLTRB(AppSpace.chatInset, 0, AppSpace.chatInset, 8),
              child: Center(
                child: ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: AppSpace.chatDockWidth),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: composer,
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class ChatScrollEdges {
  final veilHeight = ValueNotifier<double>(0);

  final _top = _EdgeFraction();
  final _bottom = _EdgeFraction();

  ValueNotifier<double> get scrolledUnder => _top.value;

  ValueNotifier<double> get bottomScrolled => _bottom.value;

  void reportTop(ScrollMetrics metrics) {
    if (metrics.axis != Axis.vertical) return;
    final past = metrics.axisDirection == AxisDirection.up ? metrics.extentAfter : metrics.extentBefore;
    _top.report((past / 24).clamp(0.0, 1.0));
  }

  void reportBottom(ScrollMetrics metrics) {
    if (metrics.axis != Axis.vertical) return;
    final past = metrics.axisDirection == AxisDirection.up ? metrics.extentBefore : metrics.extentAfter;
    _bottom.report((past / 24).clamp(0.0, 1.0));
  }

  void resetTop() => _top.reset();

  void resetBottom() => _bottom.reset();

  void dispose() {
    veilHeight.dispose();
    _top.dispose();
    _bottom.dispose();
  }
}

class _EdgeFraction {
  final value = ValueNotifier<double>(0);
  bool _scheduled = false;
  double? _pending;
  bool _disposed = false;

  void report(double next) {
    if ((value.value - next).abs() < 0.005 && _pending == null) return;
    if (SchedulerBinding.instance.schedulerPhase == SchedulerPhase.persistentCallbacks) {
      _pending = next;
      if (!_scheduled) {
        _scheduled = true;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          _scheduled = false;
          final pending = _pending;
          _pending = null;
          if (!_disposed && pending != null && (value.value - pending).abs() >= 0.005) {
            value.value = pending;
          }
        });
      }
    } else {
      _pending = null;
      if ((value.value - next).abs() >= 0.005) value.value = next;
    }
  }

  void reset() {
    _pending = null;
    if (value.value != 0) value.value = 0;
  }

  void dispose() {
    _disposed = true;
    value.dispose();
  }
}

class PaletteSwitcher extends StatelessWidget {
  const PaletteSwitcher({super.key, required this.active, required this.child});

  final bool active;

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return PetCover(
      active: active,
      child: AnimatedSwitcher(
        duration: AppMotion.of(context, AppMotion.quick),
        switchInCurve: AppMotion.enter,
        switchOutCurve: AppMotion.exit,
        transitionBuilder: (child, animation) => FadeTransition(
          opacity: animation,
          child: ScaleTransition(
            alignment: Alignment.bottomCenter,
            scale: Tween(begin: 0.96, end: 1.0).animate(animation),
            child: child,
          ),
        ),
        child: child,
      ),
    );
  }
}

class DockAside extends StatefulWidget {
  const DockAside({super.key, required this.aside, required this.child});

  final bool aside;
  final Widget child;

  @override
  State<DockAside> createState() => _DockAsideState();
}

class _DockAsideState extends State<DockAside> with SingleTickerProviderStateMixin {
  late final AnimationController _shown = AnimationController(vsync: this, value: widget.aside ? 0 : 1);
  late final Animation<double> _height = CurvedAnimation(parent: _shown, curve: AppMotion.std);

  @override
  void didUpdateWidget(DockAside oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.aside == oldWidget.aside) return;
    _shown.duration = AppMotion.of(context, AppMotion.standard);
    if (widget.aside) {
      _shown.reverse();
    } else {
      _shown.forward();
    }
  }

  @override
  void dispose() {
    _shown.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _height,
    child: widget.child,
    builder: (context, child) {
      final t = _height.value;
      return IgnorePointer(
        ignoring: widget.aside,
        child: ExcludeSemantics(
          excluding: t == 0,
          child: TickerMode(
            enabled: t > 0,
            child: Align(
              alignment: Alignment.bottomCenter,
              heightFactor: t,
              child: Opacity(opacity: ((t - 0.4) / 0.6).clamp(0.0, 1.0), child: child),
            ),
          ),
        ),
      );
    },
  );
}

class _HeaderAside extends StatelessWidget {
  const _HeaderAside({required this.aside, required this.child});

  final bool aside;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final duration = AppMotion.of(context, AppMotion.standard);
    return Stack(
      clipBehavior: Clip.none,
      children: [
        Positioned(
          left: 0,
          right: 0,
          top: 0,
          child: IgnorePointer(
            child: AnimatedOpacity(
              opacity: aside ? 1 : 0,
              duration: duration,
              curve: AppMotion.std,
              child: TopFade(height: MediaQuery.paddingOf(context).top + 12),
            ),
          ),
        ),
        IgnorePointer(
          ignoring: aside,
          child: ExcludeSemantics(
            excluding: aside,
            child: AnimatedSlide(
              offset: aside ? const Offset(0, -0.2) : Offset.zero,
              duration: duration,
              curve: AppMotion.std,
              child: AnimatedOpacity(opacity: aside ? 0 : 1, duration: duration, curve: AppMotion.std, child: child),
            ),
          ),
        ),
      ],
    );
  }
}

enum _Slot { body, pluginOverlay, veilBlur, veil, header, palette, composer }

class ChatLayout extends MultiChildLayoutDelegate {
  ChatLayout(this.veilHeight, {this.desktop = false});

  static const overlap = 12.0;

  static const bottomRestFeather = 20.0;
  static const bottomFeather = 44.0;
  static const bottomBlurOverlap = 6.0;
  static const bottomBlurHeight = bottomFeather + bottomBlurOverlap;

  static const _side = 12.0;
  static const _gap = 6.0;

  final ValueNotifier<double> veilHeight;

  final bool desktop;

  @override
  void performLayout(Size size) {
    final width = size.width;
    final along = BoxConstraints(minWidth: width, maxWidth: width);
    final composer = layoutChild(_Slot.composer, along);
    final top = size.height - composer.height;
    positionChild(_Slot.composer, Offset(0, top));
    final bodyOverlap = math.min(overlap, composer.height);
    final solid = math.max(0.0, composer.height - bodyOverlap);
    veilHeight.value = solid;

    final header = layoutChild(_Slot.header, along);
    positionChild(_Slot.header, Offset.zero);
    final bodyTop = desktop ? header.height : 0.0;
    final bodyHeight = math.max(0.0, top + bodyOverlap - bodyTop);
    layoutChild(_Slot.body, BoxConstraints.tight(Size(width, bodyHeight)));
    positionChild(_Slot.body, Offset(0, bodyTop));
    final blurOffset = math.max(0.0, solid - bottomBlurOverlap);
    layoutChild(_Slot.veilBlur, BoxConstraints.tight(Size(width, bottomBlurHeight)));
    positionChild(_Slot.veilBlur, Offset(0, size.height - blurOffset - bottomBlurHeight));
    layoutChild(_Slot.veil, BoxConstraints.tight(size));
    positionChild(_Slot.veil, Offset.zero);
    layoutChild(_Slot.pluginOverlay, BoxConstraints.tight(Size(width, math.max(0, top - header.height))));
    positionChild(_Slot.pluginOverlay, Offset(0, header.height));

    final paletteWidth = math.max(0.0, width - 2 * _side);
    final palette = layoutChild(_Slot.palette, BoxConstraints(minWidth: paletteWidth, maxWidth: paletteWidth));
    positionChild(_Slot.palette, Offset(_side, top - _gap - palette.height));
    if (uiTraceEnabled) {
      uiTrace('chat', 'slots', {
        'width': size.width,
        'height': size.height,
        'composerHeight': composer.height,
        'composerTop': top,
        'bodyHeight': bodyHeight,
        'paletteHeight': palette.height,
      });
    }
  }

  @override
  bool shouldRelayout(ChatLayout oldDelegate) => oldDelegate.veilHeight != veilHeight || oldDelegate.desktop != desktop;
}

class ChatTextScale extends ConsumerWidget {
  const ChatTextScale({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final factor = ref.watch(settingsProvider.select((s) => s.chatTextScale));
    if (factor == 1.0) return child;
    final media = MediaQuery.of(context);
    return MediaQuery(
      data: media.copyWith(textScaler: _ChatScaler(media.textScaler, factor)),
      child: child,
    );
  }
}

class _ChatScaler extends TextScaler {
  const _ChatScaler(this.base, this.factor);
  final TextScaler base;
  final double factor;

  @override
  double scale(double fontSize) => base.scale(fontSize) * factor;

  @override
  double get textScaleFactor => scale(1);

  @override
  bool operator ==(Object other) => other is _ChatScaler && other.base == base && other.factor == factor;

  @override
  int get hashCode => Object.hash(base, factor);
}
