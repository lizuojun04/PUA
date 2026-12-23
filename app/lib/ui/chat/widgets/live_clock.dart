import 'dart:async';

import 'package:flutter/widgets.dart';

DateTime Function() runClock = DateTime.now;

class LiveElapsed extends StatefulWidget {
  const LiveElapsed({super.key, required this.since, required this.builder, this.skew = Duration.zero});

  final DateTime? since;
  final Duration skew;
  final Widget Function(BuildContext context, Duration? elapsed) builder;

  static Duration elapsedSince(DateTime since, Duration skew) {
    final elapsed = runClock().subtract(skew).difference(since);
    return elapsed.isNegative ? Duration.zero : elapsed;
  }

  @override
  State<LiveElapsed> createState() => _LiveElapsedState();
}

class _LiveElapsedState extends State<LiveElapsed> with WidgetsBindingObserver {
  Timer? _timer;
  bool _tickerEnabled = true;
  bool get _foreground {
    final state = WidgetsBinding.instance.lifecycleState;
    return state == null || state == AppLifecycleState.resumed;
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _schedule();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _tickerEnabled = TickerMode.valuesOf(context).enabled;
    _schedule();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _schedule();
    if (_foreground && _tickerEnabled) setState(() {});
  }

  @override
  void didUpdateWidget(LiveElapsed oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.since != widget.since || oldWidget.skew != widget.skew) {
      _schedule();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    super.dispose();
  }

  void _schedule() {
    _timer?.cancel();
    _timer = null;
    final since = widget.since;
    if (since == null || !_tickerEnabled || !_foreground) return;
    final ms = LiveElapsed.elapsedSince(since, widget.skew).inMilliseconds;
    _timer = Timer(Duration(milliseconds: 1000 - ms % 1000 + 5), () {
      if (!mounted) return;
      setState(() {});
      _schedule();
    });
  }

  @override
  Widget build(BuildContext context) {
    final since = widget.since;
    return widget.builder(context, since == null ? null : LiveElapsed.elapsedSince(since, widget.skew));
  }
}
