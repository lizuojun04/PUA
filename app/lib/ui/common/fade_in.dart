import 'package:flutter/widgets.dart';

import '../theme/motion.dart';

class FadeSlideIn extends StatefulWidget {
  const FadeSlideIn({
    super.key,
    required this.child,
    this.index = 0,
    this.delay = Duration.zero,
    this.duration = AppMotion.standard,
    this.offset = AppMotion.rise,
  });

  final Widget child;

  final int index;

  final Duration delay;
  final Duration duration;

  final double offset;

  static const _fluidRise = 2.5;

  static const _window = Duration(milliseconds: 400);

  static final Expando<DateTime> _firstSeen = Expando('FadeSlideIn.firstSeen');

  @override
  State<FadeSlideIn> createState() => _FadeSlideInState();
}

class _FadeSlideInState extends State<FadeSlideIn> with SingleTickerProviderStateMixin {
  AnimationController? _controller;
  Animation<double>? _curve;

  Animation<double>? _rise;
  bool _decided = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_decided) return;
    _decided = true;
    if (!_shouldAnimate()) return;
    final fluid = AppMotion.fluid(context);
    final lead = widget.delay + AppMotion.stagger * widget.index;
    final total = lead + (fluid ? AppMotion.riseCurve.duration : widget.duration);
    final controller = AnimationController(vsync: this, duration: total);
    final start = total.inMicroseconds == 0 ? 0.0 : lead.inMicroseconds / total.inMicroseconds;
    _controller = controller;
    _curve = CurvedAnimation(
      parent: controller,
      curve: Interval(
        start,
        fluid ? (lead + widget.duration).inMicroseconds / total.inMicroseconds : 1,
        curve: AppMotion.enter,
      ),
    );
    if (fluid) {
      _rise = CurvedAnimation(
        parent: controller,
        curve: Interval(start, 1, curve: AppMotion.riseCurve),
      );
    }
    controller.forward();
  }

  bool _shouldAnimate() {
    if (AppMotion.reduced(context)) return false;
    if (widget.index >= AppMotion.staggerLimit) return false;
    final scrollable = Scrollable.maybeOf(context);
    if (scrollable == null) return true;
    final now = DateTime.now();
    final first = FadeSlideIn._firstSeen[scrollable];
    if (first == null) {
      FadeSlideIn._firstSeen[scrollable] = now;
      return true;
    }
    return now.difference(first) <= FadeSlideIn._window;
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final curve = _curve;
    if (curve == null) return widget.child;
    final rise = _rise;
    return AnimatedBuilder(
      animation: rise ?? curve,
      builder: (context, child) => Transform.translate(
        offset: rise == null
            ? Offset(0, widget.offset * (1 - curve.value))
            : Offset(0, widget.offset * FadeSlideIn._fluidRise * (1 - rise.value)),
        child: Opacity(opacity: curve.value, alwaysIncludeSemantics: true, child: child),
      ),
      child: widget.child,
    );
  }
}

class FadeInList extends StatelessWidget {
  const FadeInList({
    super.key,
    required this.children,
    this.delay = Duration.zero,
    this.crossAxisAlignment = CrossAxisAlignment.stretch,
    this.spacing = 0,
  });

  final List<Widget> children;
  final Duration delay;
  final CrossAxisAlignment crossAxisAlignment;
  final double spacing;

  static List<Widget> wrap(List<Widget> children, {Duration delay = Duration.zero}) => [
    for (final (i, child) in children.indexed) FadeSlideIn(index: i, delay: delay, child: child),
  ];

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: crossAxisAlignment,
      spacing: spacing,
      children: wrap(children, delay: delay),
    );
  }
}
