import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/foundation.dart';

import '../../l10n/l10n.dart';
import '../../state/engine_error_text.dart';
import '../chat/run_info.dart';
import 'schedule_editor/schedule_draft.dart' show taskRuleText;

String? featureErrorReason(Object error) {
  debugPrint('Feature request failed: $error');
  return engineErrorReason(error);
}

String featureErrorText(String title, Object error) {
  final reason = featureErrorReason(error);
  return reason == null ? title : appL10n.featuresErrorReason(title, reason);
}

String scheduleRule(ScheduleTask task) => taskRuleText(task);

String formatWhen(DateTime at, {DateTime? now}) {
  final local = at.toLocal();
  final clock = DateTime.now();
  final today = now ?? clock;
  final hm = '${local.hour.toString().padLeft(2, '0')}:${local.minute.toString().padLeft(2, '0')}';
  final dayDiff = DateTime.utc(
    local.year,
    local.month,
    local.day,
  ).difference(DateTime.utc(today.year, today.month, today.day)).inDays;
  return switch (dayDiff) {
    0 => appL10n.featuresTodayTime(hm),
    1 => appL10n.featuresTomorrowTime(hm),
    -1 => appL10n.featuresYesterdayTime(hm),
    _ when local.year == today.year => '${appL10n.monthDay(local)} $hm',
    _ => '${appL10n.featuresYearDate(local.year, appL10n.monthDay(local))} $hm',
  };
}

String scheduleSummary(ScheduleTask task, {DateTime? now}) {
  final rule = scheduleRule(task);
  if (task.active) {
    final next = task.scheduledAt;
    return next == null ? rule : appL10n.featuresScheduleSummaryNext(rule, formatWhen(next, now: now));
  }
  final last = task.lastDeliveredAt;
  return last == null ? appL10n.featuresEnded : appL10n.featuresScheduleSummaryEnded(formatWhen(last, now: now));
}

String jobStatusLabel(String status) => switch (status) {
  'running' => appL10n.commonRunning,
  'stopping' => appL10n.commonStopping,
  'completed' => appL10n.commonCompleted,
  'killed' => appL10n.commonStopped,
  'failed' => appL10n.commonFailed,
  _ => status,
};

String jobSummary(JobInfo job, {DateTime? now}) {
  final clock = now ?? DateTime.now();
  final started = job.startedAt;
  final parts = <String>[jobStatusLabel(job.status)];
  if (started != null) {
    final end = job.finishedAt ?? clock;
    final span = formatSpan(end.difference(started));
    parts.add(job.live ? appL10n.featuresJobElapsed(span) : appL10n.featuresJobDuration(span));
  }
  if (job.progress case final p? when p.trim().isNotEmpty) parts.add(p.trim());
  return parts.join(' · ');
}

String permissionName(String value, [String? hostName]) => switch (value) {
  'read-only' => appL10n.featuresPermissionReadOnly,
  'workspace-write' => appL10n.featuresPermissionWorkspaceWrite,
  'danger-full-access' => appL10n.featuresPermissionFullAccess,
  'auto' => appL10n.featuresPermissionAutoReview,
  'custom' => appL10n.featuresPermissionCustom,
  _ => hostName == null || hostName.isEmpty ? value : hostName,
};

String? permissionHint(String value, [String? hostDescription]) => switch (value) {
  'read-only' => appL10n.featuresPermissionReadOnlyHint,
  'workspace-write' => appL10n.featuresPermissionWorkspaceWriteHint,
  'danger-full-access' => appL10n.featuresPermissionFullAccessHint,
  'auto' => appL10n.featuresPermissionAutoReviewHint,
  _ => hostDescription,
};

String agentPresetName(AgentPresetInfo preset) =>
    switch (preset.id) {
      'standard' => appL10n.featuresPresetStandard,
      'ptc' => appL10n.featuresPresetPtc,
      'minimal' => appL10n.featuresPresetMinimal,
      'cordis' => appL10n.featuresPresetCreator,
      _ => null,
    } ??
    (preset.name?.trim().isNotEmpty ?? false ? preset.name!.trim() : preset.id);

String? agentPresetDescription(AgentPresetInfo preset) =>
    switch (preset.id) {
      'standard' => appL10n.featuresPresetStandardDescription,
      'ptc' => appL10n.featuresPresetPtcDescription,
      'minimal' => appL10n.featuresPresetMinimalDescription,
      'cordis' => appL10n.featuresPresetCreatorDescription,
      _ => null,
    } ??
    preset.description;
