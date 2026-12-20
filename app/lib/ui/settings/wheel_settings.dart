import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../state/settings_state.dart';
import '../common/app_dialog.dart';
import '../theme/app_icons.dart';

Future<void> showWheelSettings(BuildContext context) =>
    showAppDialog<void>(context: context, builder: (_) => const _WheelSettings());

class _WheelSettings extends ConsumerWidget {
  const _WheelSettings();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n, theme = Theme.of(context);
    final (speed, duration) = ref.watch(settingsProvider.select((s) => (s.wheelSpeed, s.wheelDuration)));
    final settings = ref.read(settingsProvider.notifier);
    final reduced = MediaQuery.disableAnimationsOf(context);
    final instant = duration == 0 || reduced;

    return Dialog(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 480),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(24, 16, 24, 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Icon(AppIcons.wheelSpeed, color: theme.colorScheme.primary, size: 20),
                  const SizedBox(width: 10),
                  Expanded(child: Text(l10n.wheelSpeed, style: theme.textTheme.titleMedium)),
                  IconButton(
                    tooltip: l10n.commonClose,
                    icon: const Icon(AppIcons.close, size: 18),
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
              Row(
                children: [
                  Expanded(
                    child: Slider(
                      value: speed.toDouble(),
                      min: AppSettings.wheelSpeeds.first.toDouble(),
                      max: AppSettings.wheelSpeeds.last.toDouble(),
                      divisions: AppSettings.wheelSpeeds.length - 1,
                      semanticFormatterCallback: (v) => '${v / 100}×',
                      onChanged: (v) => settings.setWheelSpeed(v.round()),
                    ),
                  ),
                  SizedBox(width: 56, child: Text('${speed / 100}×', textAlign: TextAlign.end)),
                ],
              ),
              Wrap(
                spacing: 8,
                children: [
                  for (final percent in [100, 150, 200, 300, 400])
                    ChoiceChip(
                      label: Text('${percent / 100}×'),
                      selected: speed == percent,
                      showCheckmark: false,
                      onSelected: (_) => settings.setWheelSpeed(percent),
                    ),
                ],
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(child: Text(l10n.wheelDuration, style: theme.textTheme.titleSmall)),
                  Text(instant ? l10n.wheelInstant : '$duration ms'),
                ],
              ),
              if (reduced)
                Text(l10n.wheelReduced, style: theme.textTheme.bodySmall)
              else
                Slider(
                  value: duration.toDouble(),
                  max: AppSettings.wheelDurations.last.toDouble(),
                  divisions: AppSettings.wheelDurations.length - 1,
                  semanticFormatterCallback: (v) => v == 0 ? l10n.wheelInstant : '${v.round()} ms',
                  onChanged: (v) => settings.setWheelDuration(v.round()),
                ),
              const SizedBox(height: 12),
              _Preview(speed: speed, duration: instant ? 0 : duration),
              const SizedBox(height: 16),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  TextButton(
                    onPressed: () {
                      unawaited(settings.setWheelSpeed(AppSettings.defaultWheelSpeed));
                      unawaited(settings.setWheelDuration(AppSettings.defaultWheelDuration));
                    },
                    child: Text(l10n.wheelDefaults),
                  ),
                  FilledButton(onPressed: () => Navigator.pop(context), child: Text(l10n.commonDone)),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Preview extends StatefulWidget {
  const _Preview({required this.speed, required this.duration});
  final int speed;
  final int duration;

  @override
  State<_Preview> createState() => _PreviewState();
}

class _PreviewState extends State<_Preview> {
  final _scroll = ScrollController(initialScrollOffset: 36 * 500);
  Duration? _start, _last;
  int _intervals = 0;
  double? _ms;
  Timer? _publish;

  @override
  void didUpdateWidget(_Preview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.duration != oldWidget.duration || widget.speed != oldWidget.speed) {
      _publish?.cancel();
      _start = _last = _ms = null;
    }
  }

  @override
  void dispose() {
    _publish?.cancel();
    _scroll.dispose();
    super.dispose();
  }

  // Only count distinct Flutter frames that moved the list. This measures
  // application cadence, not the monitor refresh rate or compositor presents.
  bool _sample(ScrollUpdateNotification event) {
    final binding = SchedulerBinding.instance;
    if (widget.duration == 0 || binding.schedulerPhase != SchedulerPhase.transientCallbacks) return false;
    final now = binding.currentSystemFrameTimeStamp;
    if (now == _last) return false;
    _last = now;
    if (_start == null) {
      _start = now;
      _intervals = 0;
    } else {
      _intervals++;
    }
    _publish?.cancel();
    _publish = Timer(const Duration(milliseconds: 120), () {
      if (_intervals > 0) setState(() => _ms = (_last! - _start!).inMicroseconds / _intervals / 1000);
      _start = _last = null;
    });
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context), l10n = context.l10n;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          height: 144,
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: theme.colorScheme.surfaceContainerLow,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: theme.dividerColor),
          ),
          child: NotificationListener<ScrollUpdateNotification>(
            onNotification: _sample,
            child: ListView.builder(
              key: const ValueKey('wheel-preview'),
              controller: _scroll,
              itemExtent: 36,
              itemCount: 1000,
              itemBuilder: (_, i) => Row(
                children: [
                  const SizedBox(width: 14),
                  SizedBox(
                    width: 42,
                    child: Text(
                      '${i + 1}',
                      style: theme.textTheme.labelMedium?.copyWith(color: theme.colorScheme.primary),
                    ),
                  ),
                  Expanded(
                    child: Text(
                      l10n.wheelPreview,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyMedium,
                    ),
                  ),
                  const SizedBox(width: 16),
                ],
              ),
            ),
          ),
        ),
        if (widget.duration > 0) ...[
          const SizedBox(height: 8),
          Text(
            '${l10n.wheelCadence}   ${_ms == null ? "—" : "${_ms!.toStringAsFixed(2)} ms  ·  ≈ ${(1000 / _ms!).round()} fps"}',
            style: theme.textTheme.bodySmall,
          ),
        ],
      ],
    );
  }
}
