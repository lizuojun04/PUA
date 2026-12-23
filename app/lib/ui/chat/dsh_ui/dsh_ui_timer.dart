import 'dart:async';
import 'dart:math' as math;

import 'package:clock/clock.dart';
import 'package:flutter/material.dart';

import '../../../feel/feel.dart';
import '../../../l10n/l10n.dart';
import '../../../notify/timer_alarms.dart';
import '../../common/pressable.dart';
import '../../theme/app_icons.dart';
import '../../theme/theme.dart';
import 'dsh_ui_model.dart';
import 'dsh_ui_scope.dart';
import 'dsh_ui_style.dart';
import 'dsh_ui_widgets.dart' show DshUiCard, dshUiCardMemoryKey;

const _takeOver = Duration(seconds: 2);

final class _Clock {
  final String alarmId = timerAlarmId();
  Duration banked = Duration.zero;
  DateTime? startedAt;
  bool finished = false;

  bool watched = false;

  TimerAlarm? alarm;

  TimerAlarm? set;

  int owners = 0;

  bool get running => startedAt != null;

  Duration elapsed(DateTime now) => banked + (startedAt == null ? Duration.zero : now.difference(startedAt!));

  void sync() {
    final want = running && !watched ? alarm : null;
    if (want == set) return;
    set = want;
    if (want == null) {
      unawaited(timerAlarms.cancel(alarmId));
      return;
    }
    unawaited(
      timerAlarms.schedule(want).then((done) {
        if (!done && set == want) set = null;
      }),
    );
  }
}

final _clocks = <String, _Clock>{};

_Clock _remembered(String key, _Clock current) {
  final hit = _clocks.remove(key) ?? current;
  _clocks[key] = hit;
  while (_clocks.length > 64) {
    final old = _clocks.keys.where((k) => _clocks[k]!.owners == 0 && !identical(_clocks[k], hit)).firstOrNull;
    if (old == null) break;
    final gone = _clocks.remove(old)!;
    if (!_clocks.containsValue(gone)) {
      gone
        ..alarm = null
        ..sync();
    }
  }
  return hit;
}

@visibleForTesting
void resetDshUiTimers() => _clocks.clear();

String _two(int n) => n.toString().padLeft(2, '0');

String dshUiClockText(Duration d) {
  final s = d.inSeconds.abs();
  final h = s ~/ 3600;
  return h > 0 ? '$h:${_two(s ~/ 60 % 60)}:${_two(s % 60)}' : '${_two(s ~/ 60)}:${_two(s % 60)}';
}

({int days, Duration rest}) dshUiCalendarSpan(DateTime from, DateTime to, {Duration Function(DateTime)? offset}) {
  final zone = offset ?? (DateTime t) => t.toLocal().timeZoneOffset;
  DateTime wall(DateTime t) => t.toUtc().add(zone(t));
  final a = wall(from), b = wall(to);
  var days = DateTime.utc(b.year, b.month, b.day).difference(DateTime.utc(a.year, a.month, a.day)).inDays;
  DateTime after(int whole) {
    if (whole == 0) return from;
    final at = DateTime.utc(a.year, a.month, a.day + whole, a.hour, a.minute, a.second, a.millisecond, a.microsecond);
    return at.subtract(zone(at.subtract(zone(at))));
  }

  var mark = after(days);
  if (mark.isAfter(to)) mark = after(--days);
  return (days: days, rest: to.difference(mark));
}

String _length(L10n l10n, int seconds) => [
  if (seconds >= 3600) l10n.viewTimerAlarmHours(seconds ~/ 3600),
  if (seconds ~/ 60 % 60 > 0) l10n.viewTimerAlarmMinutes(seconds ~/ 60 % 60),
  if (seconds % 60 > 0) l10n.viewTimerAlarmSeconds(seconds % 60),
].join(' ');

class DshUiTimerView extends StatefulWidget {
  const DshUiTimerView({super.key, required this.node});

  final DshUiTimer node;

  @override
  State<DshUiTimerView> createState() => _DshUiTimerViewState();
}

class _DshUiTimerViewState extends State<DshUiTimerView> {
  static const _minTick = Duration(milliseconds: 50);

  static const _maxVisibleTick = Duration(milliseconds: 100);

  static const _minSweepDelta = 0.5 / (math.pi * 140);

  _Clock _clock = _Clock();

  Timer? _uiTimer;

  Timer? _second;

  final _sweep = ValueNotifier<double>(0);

  String _shown = '';

  late final AppLifecycleListener _lifecycle;
  final _scrollPositions = <ScrollPosition>[];
  bool _offscreen = false;
  bool _visibilityCheckQueued = false;

  @override
  void initState() {
    super.initState();
    _clock.owners++;
    _lifecycle = AppLifecycleListener(onStateChange: _onLifecycle);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    ModalRoute.isCurrentOf(context);
    _attachScrollListeners();
    final shown = _clock;
    if (dshUiCardMemoryKey(context) case final key?) _clock = _remembered('$key/${widget.node.path}', _clock);
    if (!identical(shown, _clock)) {
      _clock.owners++;
      if (--shown.owners == 0) {
        shown
          ..alarm = null
          ..sync();
      }
    }
    final now = clock.now();
    _settle(now, quietly: true);
    _watch(now);
    _sync(now, forceSweep: true);
    _schedule();
    _compose();
  }

  @override
  void didUpdateWidget(DshUiTimerView old) {
    super.didUpdateWidget(old);
    if (old.node.seconds != widget.node.seconds && !_clock.running) {
      _clock
        ..banked = Duration.zero
        ..finished = false;
    }
    _sync(clock.now(), forceSweep: true);
    _schedule();
    _compose();
  }

  @override
  void dispose() {
    _detachScrollListeners();
    _clock.watched = false;
    if (--_clock.owners == 0 && !_clocks.containsValue(_clock)) _clock.alarm = null;
    _clock.sync();
    _lifecycle.dispose();
    _uiTimer?.cancel();
    _second?.cancel();
    _sweep.dispose();
    super.dispose();
  }

  void _attachScrollListeners() {
    _detachScrollListeners();
    for (var scroll = Scrollable.maybeOf(context); scroll != null; scroll = Scrollable.maybeOf(scroll.context)) {
      final position = scroll.position;
      position.addListener(_onScroll);
      _scrollPositions.add(position);
    }
  }

  void _detachScrollListeners() {
    for (final position in _scrollPositions) {
      position.removeListener(_onScroll);
    }
    _scrollPositions.clear();
  }

  void _onScroll() {
    if (!mounted || widget.node.mode == DshUiTimerMode.until || !_clock.running) return;
    _queueVisibilityCheck();
  }

  void _queueVisibilityCheck() {
    if (_visibilityCheckQueued) return;
    _visibilityCheckQueued = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _visibilityCheckQueued = false;
      if (!mounted) return;
      _onVisibilityChanged();
    });
  }

  void _onVisibilityChanged() {
    if (widget.node.mode == DshUiTimerMode.until || !_clock.running) return;
    final now = clock.now();
    _watch(now);
    if (_settle(now, quietly: !_clock.watched)) {
      _uiTimer?.cancel();
      _uiTimer = null;
      setState(() => _sync(now, forceSweep: true));
      return;
    }
    final inSight = _inSight();
    if (inSight == !_offscreen) return;
    _offscreen = !inSight;
    if (inSight) {
      final before = _shown;
      _sync(now, forceSweep: true);
      if (_shown != before) setState(() {});
    }
    _schedule();
  }

  void _schedule() {
    _uiTimer?.cancel();
    _uiTimer = null;
    final running = widget.node.mode != DshUiTimerMode.until && _clock.running;
    if (running) {
      final state = WidgetsBinding.instance.lifecycleState;
      final background = state != null && state != AppLifecycleState.resumed;
      final box = context.findRenderObject();
      if (background) {
        _offscreen = true;
      } else if (box is RenderBox && box.hasSize) {
        _offscreen = !_inSight();
      } else {
        _offscreen = false;
        _queueVisibilityCheck();
      }
      final now = clock.now();
      if (_offscreen) {
        if (_clock.watched) {
          _clock
            ..watched = false
            ..sync();
        }
        if (widget.node.mode == DshUiTimerMode.down) {
          final left = Duration(seconds: widget.node.seconds) - _clock.elapsed(now);
          _uiTimer = Timer(left <= Duration.zero ? Duration.zero : left, _tick);
        }
      } else {
        final step = _visibleStep();
        _uiTimer = Timer(step, _tick);
      }
    }
    _second?.cancel();
    _second = null;
    if (widget.node.mode == DshUiTimerMode.until) {
      final left = widget.node.until!.difference(clock.now()).inMilliseconds;
      final wait = left >= 0 ? left % 1000 : 1000 - (-left % 1000);
      _second = Timer(Duration(milliseconds: wait + 1), () {
        if (!mounted) return;
        setState(() => _sync(clock.now(), forceSweep: true));
        _schedule();
      });
    }
  }

  Duration _visibleStep() {
    if (widget.node.mode == DshUiTimerMode.up) return _minTick;
    final arcMs = (widget.node.seconds * 1000 * _minSweepDelta).round();
    final clamped = arcMs.clamp(_minTick.inMilliseconds, _maxVisibleTick.inMilliseconds);
    return Duration(milliseconds: clamped);
  }

  bool _settle(DateTime now, {required bool quietly}) {
    final node = widget.node;
    if (node.mode != DshUiTimerMode.down || !_clock.running) return false;
    if (_clock.elapsed(now).inSeconds < node.seconds) return false;
    _clock
      ..banked = Duration(seconds: node.seconds)
      ..startedAt = null
      ..finished = true
      ..watched = false
      ..set = null;
    if (!quietly) Feel.moment(Haptic.success);
    return true;
  }

  void _watch(DateTime now) {
    final node = widget.node;
    if (node.mode != DshUiTimerMode.down || !_clock.running) return;
    final left = Duration(seconds: node.seconds) - _clock.elapsed(now);
    if (left <= Duration.zero) {
      if (_clock.watched && !_inSight()) _clock.watched = false;
      return;
    }
    final watched = left <= _takeOver && _inSight();
    if (watched == _clock.watched) return;
    _clock
      ..watched = watched
      ..sync();
  }

  bool _inSight() {
    final state = WidgetsBinding.instance.lifecycleState;
    if (state != null && state != AppLifecycleState.resumed) return false;
    if (!(ModalRoute.isCurrentOf(context) ?? true)) return false;
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return false;
    Rect onScreen(RenderBox b) => MatrixUtils.transformRect(b.getTransformTo(null), Offset.zero & b.size);
    final whole = onScreen(box);
    final view = View.of(context);
    var seen = whole.intersect(Offset.zero & view.physicalSize / view.devicePixelRatio);
    for (var scroll = Scrollable.maybeOf(context); scroll != null; scroll = Scrollable.maybeOf(scroll.context)) {
      if (scroll.context.findRenderObject() case final RenderBox viewport when viewport.hasSize) {
        seen = seen.intersect(onScreen(viewport));
      }
    }
    return !seen.isEmpty && seen.width * seen.height * 2 >= whole.width * whole.height;
  }

  void _onLifecycle(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) _clock.watched = false;
    _clock.sync();
    if (!mounted) return;
    if (state == AppLifecycleState.resumed) {
      final now = clock.now();
      _settle(now, quietly: !_clock.watched);
      final before = _shown;
      _sync(now, forceSweep: true);
      if (_shown != before) setState(() {});
    }
    _schedule();
  }

  void _compose() {
    final node = widget.node;
    if (node.mode != DshUiTimerMode.down || !_clock.running) {
      _clock.sync();
      return;
    }
    final l10n = context.l10n;
    final scope = context.getInheritedWidgetOfExactType<DshUiScope>();
    _clock
      ..alarm = (
        id: _clock.alarmId,
        at: _clock.startedAt!.add(Duration(seconds: node.seconds) - _clock.banked),
        title: node.label ?? context.findAncestorWidgetOfExactType<DshUiCard>()?.view.title ?? l10n.viewUiTimerDone,
        text: l10n.viewTimerAlarmText(_length(l10n, node.seconds)),
        publicText: l10n.viewUiTimerDone,
        channel: l10n.viewTimerAlarmChannel,
        sessionId: scope?.sessionId,
        host: scope == null ? null : timerAlarmHost(context),
      )
      ..sync();
  }

  bool _explainAlarms() {
    final messenger = mounted ? ScaffoldMessenger.maybeOf(context) : null;
    if (messenger == null) return false;
    final l10n = context.l10n;
    messenger.showSnackBar(
      SnackBar(
        content: Text(l10n.viewTimerAlarmOff),
        duration: const Duration(seconds: 6),
        persist: false,
        action: SnackBarAction(
          label: l10n.viewTimerAlarmSettings,
          onPressed: () => unawaited(timerAlarms.openSettings()),
        ),
      ),
    );
    return true;
  }

  Future<void> _askForAlarms() async {
    final on = await timerAlarms.askOnce(current: () => mounted, explain: _explainAlarms);
    if (on && mounted) _clock.sync();
  }

  void _tick() {
    _uiTimer = null;
    if (!mounted) return;
    final now = clock.now();
    _watch(now);
    if (_settle(now, quietly: !_clock.watched)) {
      setState(() => _sync(now, forceSweep: true));
      return;
    }
    final before = _shown;
    _sync(now);
    if (_shown != before) setState(() {});
    _schedule();
  }

  void _sync(DateTime now, {bool forceSweep = false}) {
    final node = widget.node;
    switch (node.mode) {
      case DshUiTimerMode.down:
        final elapsed = _clock.elapsed(now);
        final total = node.seconds * 1000;
        final left = Duration(milliseconds: math.max(0, total - elapsed.inMilliseconds));
        _shown = dshUiClockText(Duration(seconds: (left.inMilliseconds / 1000).ceil()));
        final next = total == 0 ? 0.0 : (1 - left.inMilliseconds / total).clamp(0.0, 1.0);
        if (forceSweep || next == 0 || next == 1 || (next - _sweep.value).abs() >= _minSweepDelta) {
          _sweep.value = next;
        }
      case DshUiTimerMode.up:
        final elapsed = _clock.elapsed(now);
        _shown = '${dshUiClockText(elapsed)}.${elapsed.inMilliseconds % 1000 ~/ 100}';
        final next = (elapsed.inMilliseconds % 60000) / 60000;
        if (forceSweep || next < _sweep.value || (next - _sweep.value).abs() >= _minSweepDelta) {
          _sweep.value = next;
        }
      case DshUiTimerMode.until:
        final left = _left(now);
        _shown = '${left.passed ? '-' : ''}${left.days} ${dshUiClockText(left.rest)}';
    }
  }

  ({bool passed, int days, Duration rest}) _left(DateTime now) {
    final until = widget.node.until!;
    final passed = until.isBefore(now);
    final span = passed ? dshUiCalendarSpan(until, now) : dshUiCalendarSpan(now, until);
    return (passed: passed, days: span.days, rest: span.rest);
  }

  void _toggle() {
    final now = clock.now();
    Feel.tap();
    setState(() {
      if (_clock.running) {
        _clock
          ..banked = _clock.elapsed(now)
          ..startedAt = null
          ..watched = false;
      } else {
        if (_clock.finished) {
          _clock
            ..banked = Duration.zero
            ..finished = false;
        }
        _clock.startedAt = now;
      }
      _sync(now, forceSweep: true);
    });
    _schedule();
    _compose();
    if (_clock.running && widget.node.mode == DshUiTimerMode.down) unawaited(_askForAlarms());
  }

  void _reset() {
    Feel.tap();
    setState(() {
      _clock
        ..banked = Duration.zero
        ..startedAt = null
        ..finished = false
        ..watched = false;
      _sync(clock.now(), forceSweep: true);
    });
    _schedule();
    _compose();
  }

  @override
  Widget build(BuildContext context) {
    final node = widget.node;
    return node.mode == DshUiTimerMode.until ? _until(context) : _dial(context);
  }

  Widget _dial(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final dsh = DshColors.of(context);
    final l10n = context.l10n;
    final node = widget.node;
    final running = _clock.running;
    final finished = _clock.finished;
    final status = finished
        ? l10n.viewUiTimerDone
        : running
        ? null
        : (_clock.banked > Duration.zero ? l10n.viewUiTimerPaused : null);
    final accent = finished ? dsh.success : colors.primary;
    return Semantics(
      container: true,
      label: [?node.label, _shown, ?status].join(', '),
      child: Column(
        children: [
          if (node.label case final label?) ...[
            Text(label, style: theme.textTheme.labelLarge?.copyWith(color: colors.onSurfaceVariant)),
            const SizedBox(height: 12),
          ],
          SizedBox.square(
            dimension: 148,
            child: Stack(
              alignment: Alignment.center,
              children: [
                Positioned.fill(
                  child: RepaintBoundary(
                    child: CustomPaint(
                      painter: _Ring(
                        sweep: _sweep,
                        track: context.dshUiWell,
                        color: accent,
                        lap: node.mode == DshUiTimerMode.up,
                      ),
                    ),
                  ),
                ),
                Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    ExcludeSemantics(
                      child: Text(
                        _shown,
                        maxLines: 1,
                        style: AppType.tabular(
                          AppType.display(size: _shown.length > 7 ? 26 : 32, color: colors.onSurface),
                        ),
                      ),
                    ),
                    AnimatedSwitcher(
                      duration: AppMotion.of(context, AppMotion.quick),
                      child: Text(
                        status ?? '',
                        key: ValueKey(status),
                        style: theme.textTheme.labelSmall?.copyWith(color: finished ? dsh.success : dsh.textTertiary),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              _RoundAction(
                icon: AppIcons.restart,
                label: l10n.viewUiTimerReset,
                onTap: _clock.banked > Duration.zero || running ? _reset : null,
              ),
              const SizedBox(width: 16),
              _MainAction(
                icon: running ? AppIcons.pause : AppIcons.play,
                label: running
                    ? l10n.viewUiTimerPause
                    : (_clock.banked > Duration.zero && !finished ? l10n.viewUiTimerResume : l10n.viewUiTimerStart),
                onTap: _toggle,
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _until(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final dsh = DshColors.of(context);
    final l10n = context.l10n;
    final node = widget.node;
    final until = node.until!;
    final (:passed, :days, rest: span) = _left(clock.now());
    final rest = dshUiClockText(span);
    final local = until.toLocal();
    final when = '${local.year}-${_two(local.month)}-${_two(local.day)} ${_two(local.hour)}:${_two(local.minute)}'; // l10n:keep date
    final title = node.label ?? (passed ? l10n.viewUiTimerSinceTitle : l10n.viewUiTimerLeftTitle);
    final unit = l10n.viewUiTimerDays(days);
    final base = DefaultTextStyle.of(context).style;
    final titleStyle = base.merge(theme.textTheme.labelLarge?.copyWith(color: colors.onSurfaceVariant));
    final whenStyle = base.merge(AppType.tabular(theme.textTheme.labelSmall!.copyWith(color: dsh.textTertiary)));
    final number = base.merge(
      AppType.tabular(AppType.display(size: 40, color: passed ? colors.onSurfaceVariant : colors.onSurface)),
    );
    final unitStyle = base.merge(theme.textTheme.titleSmall?.copyWith(color: colors.onSurfaceVariant));
    final restStyle = base.merge(AppType.tabular(theme.textTheme.titleLarge!.copyWith(color: colors.onSurfaceVariant)));
    final scaler = MediaQuery.textScalerOf(context);
    final direction = Directionality.of(context);
    double wide(String text, TextStyle style) {
      final painter = TextPainter(
        text: TextSpan(text: text, style: style),
        textDirection: direction,
        textScaler: scaler,
        maxLines: 1,
      )..layout();
      final width = painter.width;
      painter.dispose();
      return width;
    }

    Widget fit(Widget child) =>
        FittedBox(fit: BoxFit.scaleDown, alignment: AlignmentDirectional.centerStart, child: child);
    final daysLine = [Text('$days', style: number), const SizedBox(width: 4), Text(unit, style: unitStyle)];
    return Semantics(
      container: true,
      label: [?node.label, passed ? l10n.viewUiTimerSince(days, rest) : l10n.viewUiTimerLeft(days, rest)].join(', '),
      child: ExcludeSemantics(
        child: Container(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
          decoration: ShapeDecoration(color: context.dshUiWell, shape: Squircle.border(DshUiMetrics.wellRadius)),
          child: LayoutBuilder(
            builder: (context, box) {
              final headed = wide(title, titleStyle) + 8 + wide(when, whenStyle) <= box.maxWidth;
              final inline =
                  wide('$days', number) + 4 + wide(unit, unitStyle) + 12 + wide(rest, restStyle) <= box.maxWidth;
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (headed)
                    Row(
                      children: [
                        Expanded(child: Text(title, style: titleStyle)),
                        const SizedBox(width: 8),
                        Text(when, style: whenStyle),
                      ],
                    )
                  else ...[
                    Text(title, style: titleStyle),
                    const SizedBox(height: 2),
                    fit(Text(when, style: whenStyle)),
                  ],
                  const SizedBox(height: 8),
                  if (inline)
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.baseline,
                      textBaseline: TextBaseline.alphabetic,
                      children: [
                        ...daysLine,
                        const SizedBox(width: 12),
                        Text(rest, style: restStyle),
                      ],
                    )
                  else ...[
                    fit(
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.baseline,
                        textBaseline: TextBaseline.alphabetic,
                        children: daysLine,
                      ),
                    ),
                    fit(Text(rest, style: restStyle)),
                  ],
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

class _Ring extends CustomPainter {
  _Ring({required this.sweep, required this.track, required this.color, required this.lap}) : super(repaint: sweep);

  final ValueNotifier<double> sweep;
  final Color track;
  final Color color;
  final bool lap;

  @override
  void paint(Canvas canvas, Size size) {
    const stroke = 8.0;
    final rect = Rect.fromCircle(center: size.center(Offset.zero), radius: size.shortestSide / 2 - stroke / 2);
    canvas.drawArc(
      rect,
      0,
      math.pi * 2,
      false,
      Paint()
        ..color = track
        ..style = PaintingStyle.stroke
        ..strokeWidth = stroke,
    );
    final t = sweep.value;
    if (t <= 0) return;
    canvas.drawArc(
      rect,
      -math.pi / 2,
      math.pi * 2 * t,
      false,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = stroke
        ..strokeCap = StrokeCap.round,
    );
  }

  @override
  bool shouldRepaint(_Ring old) => old.track != track || old.color != color || old.lap != lap || old.sweep != sweep;
}

class _MainAction extends StatelessWidget {
  const _MainAction({required this.icon, required this.label, required this.onTap});

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Pressable(
      onTap: onTap,
      haptic: false,
      semanticLabel: label,
      child: AnimatedContainer(
        duration: AppMotion.of(context, AppMotion.quick),
        height: 44,
        padding: const EdgeInsets.symmetric(horizontal: 22),
        decoration: ShapeDecoration(color: colors.primary, shape: const StadiumBorder()),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 16, color: colors.onPrimary),
            const SizedBox(width: 8),
            Text(label, style: Theme.of(context).textTheme.labelLarge?.copyWith(color: colors.onPrimary)),
          ],
        ),
      ),
    );
  }
}

class _RoundAction extends StatelessWidget {
  const _RoundAction({required this.icon, required this.label, required this.onTap});

  final IconData icon;
  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final on = onTap != null;
    return Pressable(
      enabled: on,
      onTap: onTap,
      haptic: false,
      semanticLabel: label,
      child: Container(
        width: 44,
        height: 44,
        decoration: ShapeDecoration(color: context.dshUiWell, shape: const CircleBorder()),
        child: Icon(icon, size: 18, color: on ? colors.onSurface : colors.onSurface.withValues(alpha: 0.28)),
      ),
    );
  }
}
