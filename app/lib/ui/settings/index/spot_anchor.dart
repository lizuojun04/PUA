import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../theme/theme.dart';
import 'spots.dart';

class SpotKey extends ValueKey<String> {
  const SpotKey(super.value);
}

class SpotFocus extends StatefulWidget {
  const SpotFocus({super.key, required this.target, required this.child});

  final String target;
  final Widget child;

  static SpotFocusController? maybeOf(BuildContext context) =>
      context.getInheritedWidgetOfExactType<_SpotFocusScope>()?.controller;

  @override
  State<SpotFocus> createState() => _SpotFocusState();
}

class _SpotFocusState extends State<SpotFocus> {
  late final _controller = SpotFocusController(widget.target);

  @override
  Widget build(BuildContext context) => _SpotFocusScope(controller: _controller, child: widget.child);
}

class _SpotFocusScope extends InheritedWidget {
  const _SpotFocusScope({required this.controller, required super.child});

  final SpotFocusController controller;

  @override
  bool updateShouldNotify(_SpotFocusScope oldWidget) => controller != oldWidget.controller;
}

class SpotFocusController {
  SpotFocusController(this.target);

  final String target;
  _SpotAnchorState? _anchor;
  bool _done = false;

  bool get done => _done;

  BuildContext? get anchor => _anchor?.mounted == true ? _anchor!.context : null;

  void _attach(_SpotAnchorState state) => _anchor = state;

  void _detach(_SpotAnchorState state) {
    if (_anchor == state) _anchor = null;
  }

  Future<void> reveal() async {
    final state = _anchor;
    if (_done || state == null || !state.mounted) return;
    _done = true;
    final context = state.context;
    await Scrollable.ensureVisible(
      context,
      alignment: 1 / 3,
      duration: AppMotion.of(context, AppMotion.standard),
      curve: AppMotion.std,
    );
    if (state.mounted) state.flash();
  }

  void giveUp() => _done = true;
}

Future<void> seekSpot(BuildContext context, ScrollController controller) async {
  final focus = SpotFocus.maybeOf(context);
  if (focus == null || focus.done) return;
  var waits = 0;
  var steps = 0;
  while (!focus.done && context.mounted) {
    if (focus.anchor != null) return focus.reveal();
    if (controller.hasClients && steps < 40) {
      final position = controller.position;
      if (position.pixels < position.maxScrollExtent) {
        steps++;
        position.jumpTo(math.min(position.pixels + position.viewportDimension * 0.8, position.maxScrollExtent));
        await WidgetsBinding.instance.endOfFrame;
        continue;
      }
    }
    if (++waits > _seekWaits) break;
    await Future<void>.delayed(_seekWait);
  }
  if (focus.anchor != null) return focus.reveal();
  focus.giveUp();
}

const _seekWait = Duration(milliseconds: 50);
const _seekWaits = 60;

class SpotAnchor extends StatefulWidget {
  SpotAnchor({required this.spot, required this.child}) : super(key: SpotKey(spot.id));

  final SettingSpot spot;
  final Widget child;

  static const flashDuration = Duration(milliseconds: 1600);
  static const peak = 0.5;

  static const stillDuration = Duration(seconds: 1);

  @override
  State<SpotAnchor> createState() => _SpotAnchorState();
}

class _SpotAnchorState extends State<SpotAnchor> with SingleTickerProviderStateMixin {
  late final AnimationController _flash = AnimationController(vsync: this, duration: SpotAnchor.flashDuration);
  SpotFocusController? _focus;
  Timer? _still;
  bool _lit = false;

  static final _twice = TweenSequence<double>([
    for (var i = 0; i < 2; i++) ...[
      TweenSequenceItem(
        tween: Tween(begin: 0.0, end: SpotAnchor.peak).chain(CurveTween(curve: AppMotion.std)),
        weight: 1,
      ),
      TweenSequenceItem(
        tween: Tween(begin: SpotAnchor.peak, end: 0.0).chain(CurveTween(curve: AppMotion.std)),
        weight: 1,
      ),
    ],
  ]);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final focus = SpotFocus.maybeOf(context);
    if (focus == _focus) return;
    _focus?._detach(this);
    _focus = focus;
    if (focus != null && focus.target == widget.spot.id && !focus.done) {
      focus._attach(this);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !focus.done) unawaited(focus.reveal());
      });
    }
  }

  void flash() {
    if (AppMotion.reduced(context)) {
      setState(() => _lit = true);
      _still?.cancel();
      _still = Timer(SpotAnchor.stillDuration, () {
        if (mounted) setState(() => _lit = false);
      });
      return;
    }
    unawaited(_flash.forward(from: 0));
  }

  @override
  void dispose() {
    _focus?._detach(this);
    _still?.cancel();
    _flash.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.primaryContainer;
    return AnimatedBuilder(
      animation: _flash,
      builder: (context, child) {
        final alpha = _lit ? SpotAnchor.peak : (_flash.isAnimating ? _twice.evaluate(_flash) : 0.0);
        return DecoratedBox(
          decoration: BoxDecoration(color: alpha <= 0 ? null : color.withValues(alpha: alpha)),
          child: child,
        );
      },
      child: widget.child,
    );
  }
}

Widget anchorSpot(SettingSpot? spot, Widget child) => spot == null ? child : SpotAnchor(spot: spot, child: child);
