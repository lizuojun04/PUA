import 'dart:math' as math;

import 'package:dsh_client/dsh_client.dart';

import '../../l10n/l10n.dart';
import '../features/schedule_editor/schedule_draft.dart';
import '../features/schedule_editor/time_zones.dart';

String _two(int v) => v.toString().padLeft(2, '0');

String scheduleStamp(DateTime at, DateTime now) {
  final local = at.toLocal();
  final today = now.toLocal();
  final clock = '${_two(local.hour)}:${_two(local.minute)}';
  final days = DateTime.utc(
    local.year,
    local.month,
    local.day,
  ).difference(DateTime.utc(today.year, today.month, today.day)).inDays;
  return switch (days) {
    0 => appL10n.viewScheduleToday(clock),
    1 => appL10n.viewScheduleTomorrow(clock),
    -1 => appL10n.viewScheduleYesterday(clock),
    > 1 && < 7 => appL10n.viewScheduleWeekday(appL10n.viewScheduleWeekdayName(local.weekday.toString()), clock),
    _ when local.year == today.year => appL10n.viewScheduleDate(appL10n.monthDay(local), clock),
    _ => appL10n.viewScheduleYearDate(local.year.toString(), appL10n.monthDay(local), clock),
  };
}

Duration untilNextDay(DateTime now) {
  final local = now.toLocal();
  final midnight = DateTime(local.year, local.month, local.day + 1);
  return midnight.difference(local);
}

const _dayMs = 86400000;
const _units = [3600, 60, 1];

int _unitFor(double seconds) => _units.firstWhere((unit) => seconds >= unit, orElse: () => _units.last);

int _calendarDays(DateTime from, DateTime to) {
  final a = from.toLocal();
  final b = to.toLocal();
  final days = DateTime.utc(b.year, b.month, b.day).difference(DateTime.utc(a.year, a.month, a.day)).inDays;
  return math.max(1, days);
}

String scheduleRelative(DateTime at, DateTime now) {
  final ms = at.difference(now).inMilliseconds;
  if (ms == 0) return appL10n.viewScheduleDue;
  final abs = ms.abs();
  if (abs >= _dayMs) {
    final days = ms > 0 ? _calendarDays(now, at) : _calendarDays(at, now);
    return ms > 0 ? appL10n.viewScheduleDaysAhead(days) : appL10n.viewScheduleDaysOverdue(days);
  }
  final seconds = abs / 1000;
  final unit = _unitFor(seconds);
  final value = math.max(1, ms > 0 ? (seconds / unit).ceil() : (seconds / unit).floor());
  return switch (unit) {
    3600 => ms > 0 ? appL10n.viewScheduleHoursAhead(value) : appL10n.viewScheduleHoursOverdue(value),
    60 => ms > 0 ? appL10n.viewScheduleMinutesAhead(value) : appL10n.viewScheduleMinutesOverdue(value),
    1 => ms > 0 ? appL10n.viewScheduleSecondsAhead(value) : appL10n.viewScheduleSecondsOverdue(value),
    _ => throw StateError('Unknown time unit'),
  };
}

Duration scheduleRelativeChangesIn(DateTime at, DateTime now) {
  final ms = at.difference(now).inMilliseconds;
  if (ms == 0) return const Duration(milliseconds: 1);
  final abs = ms.abs();
  if (abs >= _dayMs) {
    var wait = untilNextDay(now).inMilliseconds;
    if (ms > 0) wait = math.min(wait, abs - _dayMs + 1);
    return Duration(milliseconds: math.max(1, wait));
  }
  final unit = _unitFor(abs / 1000) * 1000;
  final int wait;
  if (ms > 0) {
    final k = (abs / unit).ceil();
    final boundary = k > 1 ? (k - 1) * unit : (unit > 1000 ? unit - 1 : 0);
    wait = abs - boundary;
  } else {
    final shown = math.max(1, abs ~/ unit);
    wait = (shown + 1) * unit - abs;
  }
  return Duration(milliseconds: math.max(1, wait));
}

List<DateTime> scheduleNextRuns(ScheduleTask task, {required String deviceZone, int count = 3}) {
  final first = task.scheduledAt;
  if (first == null) return const [];
  if (!task.recurring || isCustomRule(task) || count <= 1) return [first];
  final draft = ScheduleDraft.fromTask(task, deviceZone: deviceZone, now: first);
  return [first, ...draft.nextRuns(first, count: count - 1, anchor: task.kind == 'every' ? first : null)];
}

String scheduleRuleLine(ScheduleTask task, {String? deviceZone, DateTime? at}) {
  final rule = taskRuleText(task);
  final zone = task.timeZone;
  if (zone == null || deviceZone == null || zone == deviceZone) return rule;
  final offset = zoneOffset(zone, at: at);
  if (offset == null || offset == zoneOffset(deviceZone, at: at)) return rule;
  return appL10n.viewScheduleZone(rule, zoneCity(zone), formatUtcOffset(offset));
}

String headerScheduleLabel(List<ScheduleTask> tasks, DateTime now) {
  final next = tasks.firstOrNull?.scheduledAt;
  if (tasks.length == 1) {
    final title = tasks.single.title;
    final name = title.isEmpty ? appL10n.viewScheduleUntitled : title;
    return next == null
        ? appL10n.viewScheduleSingleLabel(name)
        : appL10n.viewScheduleSingleNextLabel(name, scheduleStamp(next, now));
  }
  return next == null
      ? appL10n.viewScheduleCountLabel(tasks.length)
      : appL10n.viewScheduleCountNextLabel(tasks.length, scheduleStamp(next, now));
}
