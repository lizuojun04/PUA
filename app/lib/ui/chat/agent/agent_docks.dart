import 'dart:async';
import 'dart:math' as math;

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../feel/feel.dart';
import '../../../l10n/l10n.dart';
import '../../../state/agent_backend_state.dart';
import '../../common/app_dialog.dart';
import '../../common/app_sheet.dart';
import '../../common/expand_reveal.dart';
import '../../common/overscroll_forwarder.dart';
import '../../common/sheet_title_bar.dart';
import '../../common/smooth_size.dart';
import '../../common/status_chip.dart' show AnimatedStatusDot;
import '../../common/status_dot.dart';
import '../../features/feature_format.dart' show formatWhen;
import '../../providers/provider_widgets.dart' show FormSmallButton;
import '../../settings/settings_widgets.dart' show settingsTitleStyle;
import '../../theme/app_icons.dart';
import '../../theme/theme.dart';
import '../dock/dock_pill.dart';
import '../dock/dock_stack.dart';
import '../dock/goal_bar.dart' show goalHeadline;
import '../dock/goal_sheet.dart' show showGoalEditor, confirmClearGoal;
import '../dock/todo_bar.dart';
import '../render/ansi_text.dart' show AnsiText;
import '../run_info.dart' show formatClock, formatSpan;
import '../usage_sheet.dart' show formatPercent, formatTokens;
import '../widgets/live_clock.dart';
import 'agent_usage_sheet.dart';

String _taskName(AgentTask task) {
  final description = goalHeadline(task.description);
  return description.isNotEmpty ? description : task.command ?? task.kind;
}

class AgentDocks extends ConsumerWidget {
  const AgentDocks({super.key, required this.view, required this.strip});

  final AgentChatView view;

  final Widget strip;

  static const limitWarning = 0.8;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final transcript = view.transcript;
    final since = view.turns.lastOrNull?.start;
    final tasks = [
      for (final task in transcript.tasks)
        if (task.background && (task.live || (since != null && !(task.ended?.isBefore(since) ?? true)))) task,
    ];
    AgentRateWindow? limit;
    for (final window in transcript.rateLimits) {
      if (window.utilization >= limitWarning && window.utilization > (limit?.utilization ?? 0)) limit = window;
    }
    final goal = transcript.goal;
    final todos = TodoDockSummary.of([
      for (final todo in transcript.activeTodos) TodoItem(todo.content, todo.status),
    ], running: view.running);
    return DockStack(
      cards: [
        DockSlot(
          key: const ValueKey('todo'),
          child: todos == null ? null : TodoBar(key: ValueKey(view.session?.key), summary: todos),
        ),
        DockSlot(
          key: const ValueKey('agent-goal'),
          child: goal == null ? null : _GoalStrip(goal: goal, controls: view.capabilities.goalActions),
        ),
        DockSlot(
          key: const ValueKey('agent-tasks'),
          child: tasks.isEmpty ? null : _TasksStrip(tasks: tasks),
        ),
        DockSlot(
          key: const ValueKey('agent-compaction'),
          child: transcript.compacting == null ? null : const _CompactingStrip(),
        ),
        DockSlot(
          key: const ValueKey('agent-limit'),
          child: limit == null ? null : _LimitStrip(window: limit),
        ),
        strip,
      ],
    );
  }
}

class AgentQueuedSlot extends ConsumerWidget {
  const AgentQueuedSlot({super.key, required this.view});

  final AgentChatView view;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final queued = view.transcript.queued;
    return _QueuedSlot(
      child: queued.isEmpty
          ? null
          : _QueuedList(
              items: queued,
              owner: view.capabilities.queueOwner,
              onResend: (item) {
                Feel.tick();
                unawaited(ref.read(agentChatProvider.notifier).send(item.text, steer: item.placement == 'steer'));
              },
            ),
    );
  }
}

class _Fade extends StatelessWidget {
  const _Fade({required this.id, required this.child});

  final String id;
  final Widget child;

  @override
  Widget build(BuildContext context) => AnimatedSwitcher(
    duration: AppMotion.of(context, AppMotion.quick),
    layoutBuilder: (current, previous) => Stack(alignment: Alignment.centerLeft, children: [...previous, ?current]),
    child: KeyedSubtree(key: ValueKey(id), child: child),
  );
}

Future<void> editAgentGoal(BuildContext context, WidgetRef ref, {String argument = ''}) async {
  final controller = ref.read(agentChatProvider.notifier);
  final view = ref.read(agentChatProvider);
  final current = view.transcript.goal;
  final caps = view.capabilities;
  final actions = caps.goalActions;
  final l10n = context.l10n;
  final labels = {
    'set': l10n.chatEditGoal,
    'replace': l10n.agentGoalReplace,
    'next': l10n.agentGoalNext,
    'pause': l10n.agentGoalPause,
    'resume': l10n.commonContinue,
    'clear': l10n.commonClear,
    'cancel': l10n.agentGoalCancel,
    'get': l10n.agentGoalRefresh,
  };
  final edit = current != null && actions.contains('replace') ? 'replace' : 'set';
  String? action;
  String? objective;
  if (argument.isEmpty) {
    final choices = actions
        .where(
          (a) => switch (a) {
            'clear' || 'cancel' || 'replace' => current != null,
            'pause' => current?.phase == 'active',
            'resume' => current?.phase == 'paused' || current?.phase == 'blocked',
            _ => true,
          },
        )
        .toList();
    if (choices.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(l10n.agentGoalUnavailable)));
      return;
    }
    action = choices.length == 1
        ? choices.first
        : await showAppSheet<String>(
            context,
            builder: (ctx) => SafeArea(
              top: false,
              child: ListView(
                shrinkWrap: true,
                children: [
                  for (final choice in choices)
                    ListTile(title: Text(labels[choice] ?? choice), onTap: () => Navigator.pop(ctx, choice)),
                ],
              ),
            ),
          );
  } else if (argument == 'edit') {
    action = edit;
  } else if (labels.containsKey(argument)) {
    action = argument;
  } else {
    final match = RegExp(r'^(replace|next)\s+([\s\S]+)$').firstMatch(argument);
    action = match?.group(1) ?? 'set';
    objective = match?.group(2) ?? argument;
  }
  bool currentSession() => context.mounted && ref.read(agentChatProvider).session?.key == view.session?.key;
  if (action == null || !context.mounted || !currentSession()) return;
  if (!actions.contains(action)) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(l10n.agentGoalUnavailable)));
    return;
  }
  if (action == 'clear' || action == 'cancel') {
    if (!await confirmClearGoal(context, current?.objective ?? '') || !currentSession()) return;
  }
  if (!{'set', 'next', 'replace'}.contains(action)) {
    await controller.goalAction(action);
    return;
  }
  if (!context.mounted) return;
  int? tokenBudget;
  final fresh = action == 'next' || current?.phase == 'complete';
  objective ??= await showGoalEditor(
    context,
    initial: fresh ? '' : current?.objective ?? '',
    budget: caps.goalBudget && action == 'set',
    initialBudget: fresh ? null : current?.tokenBudget,
    onBudget: (value) => tokenBudget = value,
  );
  if (objective != null && currentSession()) {
    await controller.setGoal(objective, action: action, tokenBudget: tokenBudget);
  }
}

class _GoalStrip extends ConsumerStatefulWidget {
  const _GoalStrip({required this.goal, required this.controls});

  final AgentGoal goal;

  final List<String> controls;

  @override
  ConsumerState<_GoalStrip> createState() => _GoalStripState();
}

class _GoalStripState extends ConsumerState<_GoalStrip> {
  var _open = false;

  void _toggle() {
    Feel.tick();
    setState(() => _open = !_open);
  }

  void _tell(Future<void> Function(AgentChatController controller) action) {
    Feel.tick();
    unawaited(action(ref.read(agentChatProvider.notifier)));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dsh = DshColors.of(context);
    final goal = widget.goal;
    final (icon, iconColor, state, stateColor) = switch (goal.phase) {
      'blocked' => (AppIcons.error, dsh.warning, l10n.chatGoalBlocked, dsh.warning),
      'paused' => (AppIcons.paused, dsh.textTertiary, l10n.commonPaused, dsh.textTertiary),
      'complete' => (AppIcons.completed, dsh.success, l10n.commonCompleted, dsh.success),
      _ => (AppIcons.goal, scheme.onSurfaceVariant, null, null),
    };
    final reason = goal.phase == 'blocked' ? goal.blocked?.trim() ?? '' : '';
    final line = goalHeadline(reason.isNotEmpty ? reason : goal.objective);
    final budget = goal.tokenBudget;
    final used = goal.tokensUsed ?? 0;
    final meta = [
      if (budget != null && budget > 0) l10n.agentControlGoalBudget(formatTokens(used), formatTokens(budget)),
      if (goal.seconds case final seconds? when seconds > 0) formatSpan(Duration(seconds: seconds)),
    ];
    final small = theme.textTheme.bodySmall!.copyWith(height: 1.45);
    final objective = goalHeadline(goal.objective);
    return GlassSurface(
      tier: GlassTier.chrome,
      borderRadius: DockMetrics.shape,
      grouped: true,
      child: Material(
        type: MaterialType.transparency,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Semantics(
              button: true,
              expanded: _open,
              label: state == null ? l10n.chatGoalSemantics(objective) : l10n.chatGoalStateSemantics(objective, state),
              onTapHint: _open ? l10n.commonCollapse : l10n.commonDetails,
              excludeSemantics: true,
              child: InkWell(
                onTap: _toggle,
                customBorder: const RoundedSuperellipseBorder(borderRadius: DockMetrics.shape),
                child: DockRow(
                  leading: DockGlyph.icon(icon, color: iconColor),
                  content: _Fade(
                    id: '$line\u0000$state',
                    child: Row(
                      children: [
                        Text(l10n.chatGoal, style: DockText.title(context)),
                        const SizedBox(width: 6),
                        Flexible(
                          child: Text(
                            line,
                            maxLines: 1,
                            softWrap: false,
                            overflow: TextOverflow.ellipsis,
                            style: DockText.detail(context, color: goal.phase == 'paused' ? dsh.textTertiary : null),
                          ),
                        ),
                      ],
                    ),
                  ),
                  accessory: state != null
                      ? Text(state, style: DockText.title(context, color: stateColor))
                      : budget != null && budget > 0
                      ? DockProgressLine(fraction: used / budget)
                      : null,
                  trailing: DockGlyph(
                    child: AnimatedRotation(
                      turns: _open ? 0.5 : 0,
                      duration: AppMotion.of(context, AppMotion.standard),
                      curve: AppMotion.std,
                      child: Icon(AppIcons.collapse, size: DockGlyph.iconSize, color: dsh.textTertiary),
                    ),
                  ),
                ),
              ),
            ),
            ExpandReveal(
              open: _open,
              duration: AppMotion.standard,
              curve: AppMotion.std,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(
                  DockMetrics.textStart,
                  0,
                  DockMetrics.textStart,
                  DockMetrics.edge + 4,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      goal.objective.trim(),
                      maxLines: 8,
                      overflow: TextOverflow.ellipsis,
                      style: small.copyWith(color: scheme.onSurface),
                    ),
                    if (reason.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Text(reason, style: small.copyWith(color: dsh.warning)),
                    ],
                    if (meta.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Text(meta.join(' · '), style: AppType.tabular(small.copyWith(color: dsh.textTertiary))),
                    ],
                    if (widget.controls.isNotEmpty)
                      Transform.translate(
                        offset: const Offset(-8, 0),
                        child: Wrap(
                          children: [
                            if (widget.controls.contains('set') || widget.controls.contains('replace'))
                              FormSmallButton(
                                label: l10n.commonEdit,
                                onPressed: () => unawaited(editAgentGoal(context, ref, argument: 'edit')),
                              ),
                            if (widget.controls.contains('resume') &&
                                (goal.phase == 'paused' || goal.phase == 'blocked'))
                              FormSmallButton(label: l10n.commonContinue, onPressed: () => _tell((c) => c.resumeGoal()))
                            else if (widget.controls.contains('pause') && goal.phase == 'active')
                              FormSmallButton(label: l10n.agentGoalPause, onPressed: () => _tell((c) => c.pauseGoal())),
                            if (widget.controls.contains('clear'))
                              FormSmallButton(
                                label: l10n.commonClear,
                                onPressed: () => unawaited(editAgentGoal(context, ref, argument: 'clear')),
                              ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _TasksStrip extends StatelessWidget {
  const _TasksStrip({required this.tasks});

  final List<AgentTask> tasks;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final live = [
      for (final task in tasks)
        if (task.live) task,
    ];
    final tone = live.isNotEmpty
        ? StatusTone.busy
        : tasks.any((t) => t.status == 'failed')
        ? StatusTone.error
        : StatusTone.ok;
    final title = live.isNotEmpty
        ? l10n.agentControlTasksRunning(live.length)
        : l10n.agentControlTasksEnded(tasks.length);
    final detail = _taskName(live.firstOrNull ?? tasks.last);
    void open() =>
        unawaited(showAppSheet<void>(context, isScrollControlled: true, builder: (_) => const AgentTasksBody()));
    return Semantics(
      button: true,
      label: '$title${l10n.viewListSeparator}$detail',
      onTap: open,
      excludeSemantics: true,
      child: GlassSurface(
        tier: GlassTier.chrome,
        borderRadius: DockMetrics.shape,
        grouped: true,
        onTap: open,
        child: DockRow(
          leading: DockGlyph(child: AnimatedStatusDot(tone: tone)),
          content: _Fade(
            id: '$title\u0000$detail',
            child: Text.rich(
              TextSpan(
                children: [
                  TextSpan(text: title, style: DockText.title(context)),
                  TextSpan(text: ' · $detail', style: DockText.detail(context)),
                ],
              ),
              maxLines: 1,
              softWrap: false,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          trailing: DockGlyph.icon(AppIcons.more, color: DshColors.of(context).textTertiary),
        ),
      ),
    );
  }
}

class _CompactingStrip extends StatelessWidget {
  const _CompactingStrip();

  @override
  Widget build(BuildContext context) => Semantics(
    liveRegion: true,
    child: GlassSurface(
      tier: GlassTier.chrome,
      borderRadius: DockMetrics.shape,
      grouped: true,
      child: DockRow(
        leading: const DockGlyph(child: StatusDot(tone: StatusTone.busy)),
        content: Text(
          context.l10n.agentControlCompacting,
          maxLines: 1,
          softWrap: false,
          overflow: TextOverflow.ellipsis,
          style: DockText.title(context),
        ),
      ),
    ),
  );
}

class _LimitStrip extends StatelessWidget {
  const _LimitStrip({required this.window});

  final AgentRateWindow window;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final dsh = DshColors.of(context);
    final name = agentRateWindowLabel(l10n, window.name);
    final title = window.utilization >= 1
        ? l10n.agentControlLimitReached(name)
        : l10n.agentControlLimitUsed(name, formatPercent(window.utilization));
    final reset = switch (window.resetsAt) {
      final at? => l10n.agentControlLimitResets(formatWhen(at)),
      null => null,
    };
    void open() => unawaited(showAgentUsageSheet(context));
    return Semantics(
      button: true,
      label: [title, ?reset].join(l10n.viewListSeparator),
      onTap: open,
      excludeSemantics: true,
      child: GlassSurface(
        tier: GlassTier.chrome,
        borderRadius: DockMetrics.shape,
        grouped: true,
        onTap: open,
        child: DockRow(
          leading: DockGlyph.icon(AppIcons.warning, color: dsh.warning),
          content: _Fade(
            id: '$title\u0000$reset',
            child: Text.rich(
              TextSpan(
                children: [
                  TextSpan(text: title, style: DockText.title(context)),
                  if (reset != null) TextSpan(text: ' · $reset', style: DockText.detail(context)),
                ],
              ),
              maxLines: 1,
              softWrap: false,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          trailing: DockGlyph.icon(AppIcons.disclosure, color: dsh.textTertiary),
        ),
      ),
    );
  }
}

class _QueuedSlot extends StatefulWidget {
  const _QueuedSlot({this.child});

  final Widget? child;

  @override
  State<_QueuedSlot> createState() => _QueuedSlotState();
}

class _QueuedSlotState extends State<_QueuedSlot> {
  Widget? _last;

  @override
  Widget build(BuildContext context) {
    final child = widget.child;
    if (child != null) _last = child;
    final last = _last;
    if (last == null) return const SizedBox(width: double.infinity);
    return ExpandReveal(
      open: child != null,
      duration: AppMotion.standard,
      curve: AppMotion.std,
      child: Padding(
        padding: const EdgeInsets.only(bottom: DockMetrics.gap),
        child: SmoothSize(
          duration: AppMotion.of(context, AppMotion.standard),
          curve: AppMotion.std,
          alignment: Alignment.bottomCenter,
          child: last,
        ),
      ),
    );
  }
}

class _QueuedList extends StatelessWidget {
  const _QueuedList({required this.items, required this.onResend, this.owner});

  final String? owner;

  final List<AgentQueued> items;
  final ValueChanged<AgentQueued> onResend;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.end,
    children: [
      for (final (index, item) in items.indexed) ...[
        if (index > 0) const SizedBox(height: 6),
        _QueuedRow(
          key: ValueKey(item.id),
          item: item,
          owner: owner,
          onResend: item.dropped ? () => onResend(item) : null,
        ),
      ],
    ],
  );
}

class _QueuedRow extends StatelessWidget {
  const _QueuedRow({super.key, required this.item, this.onResend, this.owner});

  final String? owner;

  final AgentQueued item;
  final VoidCallback? onResend;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final surfaces = DshSurfaces.of(context);
    final themeStyle = DshThemeStyle.of(context);
    final muted = DshColors.of(context).textTertiary;
    final (icon, label) = item.dropped
        ? (AppIcons.error, l10n.agentControlQueuedDropped)
        : item.placement == 'steer'
        ? (AppIcons.steer, l10n.chatSteerNextStep)
        : (
            AppIcons.queued,
            switch (owner) {
              'host' => 'PUA Host · ${l10n.chatQueuedAfterTurn}',
              'adapter' => 'PUA Adapter · ${l10n.chatQueuedAfterTurn}',
              _ => l10n.chatQueuedAfterTurn,
            },
          );
    final onResend = this.onResend;
    return FractionallySizedBox(
      widthFactor: 0.82,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Opacity(
            opacity: 0.72,
            child: DecoratedBox(
              decoration: ShapeDecoration(
                color: surfaces.userBubble,
                shape: themeStyle.pack == null ? AppShape.bubble : themeStyle.bubbleShape(),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
                child: Text(
                  item.text,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: AppType.chatBody(context, scale: 0.92, color: surfaces.onUserBubble),
                ),
              ),
            ),
          ),
          Padding(
            padding: EdgeInsets.only(top: onResend == null ? 4 : 0, right: onResend == null ? 8 : 0),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 12, color: muted),
                const SizedBox(width: 4),
                Flexible(
                  child: Text(label, style: theme.textTheme.labelSmall?.copyWith(color: muted)),
                ),
                if (onResend != null)
                  TextButton(
                    onPressed: onResend,
                    style: TextButton.styleFrom(
                      minimumSize: const Size(0, 32),
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      tapTargetSize: MaterialTapTargetSize.padded,
                      visualDensity: VisualDensity.compact,
                      textStyle: theme.textTheme.labelSmall?.copyWith(fontWeight: FontWeight.w600),
                    ),
                    child: Text(l10n.agentControlResend),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class AgentTasksBody extends ConsumerWidget {
  const AgentTasksBody({super.key, this.sheet = true});
  final bool sheet;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final view = ref.watch(agentChatProvider);
    final tasks = [
      for (final task in view.transcript.tasks)
        if (task.background) task,
    ];
    final ordered = [...tasks.where((t) => t.live), ...tasks.where((t) => !t.live).toList().reversed];
    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: const EdgeInsets.only(bottom: 20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (sheet) SheetTitleBar(context.l10n.agentControlTasks),
            for (final (index, task) in ordered.indexed) ...[
              if (index > 0) const SizedBox(height: 12),
              _TaskCard(key: ValueKey(task.id), task: task, canStop: view.capabilities.tasks),
            ],
          ],
        ),
      ),
    );
  }
}

class _TaskCard extends ConsumerStatefulWidget {
  const _TaskCard({super.key, required this.task, required this.canStop});

  final AgentTask task;
  final bool canStop;

  @override
  ConsumerState<_TaskCard> createState() => _TaskCardState();
}

class _TaskCardState extends ConsumerState<_TaskCard> {
  Future<String?>? _fetched;
  var _stopping = false;

  @override
  void initState() {
    super.initState();
    if (widget.task.output.isEmpty) _fetched = ref.read(agentChatProvider.notifier).taskOutput(widget.task.id);
  }

  Future<void> _stop() async {
    final l10n = context.l10n;
    final ok = await showAppDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(l10n.featuresJobStopTitle),
        content: Text(_taskName(widget.task), maxLines: 4, overflow: TextOverflow.ellipsis),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialog, false), child: Text(l10n.commonCancel)),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: DshColors.of(dialog).danger,
              foregroundColor: DshColors.of(dialog).onDanger,
            ),
            onPressed: () => Navigator.pop(dialog, true),
            child: Text(l10n.commonStop),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    Feel.tick();
    setState(() => _stopping = true);
    await ref.read(agentChatProvider.notifier).stopTask(widget.task.id);
    if (mounted) setState(() => _stopping = false);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final dsh = DshColors.of(context);
    final task = widget.task;
    final name = _taskName(task);
    final named = goalHeadline(task.description).isNotEmpty;
    final small = theme.textTheme.bodySmall!;
    final (tone, status) = switch (task.status) {
      'running' => (StatusTone.busy, l10n.commonRunning),
      'pending' => (StatusTone.idle, l10n.agentControlTaskPending),
      'failed' => (StatusTone.error, l10n.commonFailed),
      'stopped' => (StatusTone.idle, l10n.commonStopped),
      _ => (StatusTone.ok, l10n.commonCompleted),
    };
    final statusStyle = AppType.tabular(small.copyWith(color: task.status == 'failed' ? dsh.danger : dsh.textTertiary));
    final started = task.started;
    final ended = task.ended;
    final Widget statusLine = task.live && started != null
        ? LiveElapsed(
            since: started,
            builder: (context, elapsed) =>
                Text('$status · ${formatClock(elapsed ?? Duration.zero)}', style: statusStyle),
          )
        : Text(
            [
              status,
              if (started != null && ended != null) l10n.featuresJobDuration(formatSpan(ended.difference(started))),
            ].join(' · '),
            style: statusStyle,
          );
    final command = named ? task.command : null;
    Widget well(String text, {bool loading = false}) => _OutputWell(
      command: command,
      text: text,
      note: loading || task.live ? l10n.featuresJobOutputWaiting : l10n.featuresJobOutputEmpty,
    );
    return SheetGroup(
      margin: const EdgeInsets.symmetric(horizontal: SheetTitleBar.inset),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 12, 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  AnimatedStatusDot(tone: tone),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          name,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: named
                              ? settingsTitleStyle(context)?.copyWith(color: theme.colorScheme.onSurface)
                              : AppType.monoLabel(color: theme.colorScheme.onSurface).copyWith(fontSize: 13),
                        ),
                        const SizedBox(height: 2),
                        statusLine,
                      ],
                    ),
                  ),
                  if (task.live && widget.canStop)
                    TextButton(onPressed: _stopping ? null : () => unawaited(_stop()), child: Text(l10n.commonStop)),
                ],
              ),
              if (task.error?.trim() case final error? when error.isNotEmpty) ...[
                const SizedBox(height: 6),
                Text(error, style: small.copyWith(color: dsh.danger)),
              ],
              if (task.progress?.trim() case final progress? when progress.isNotEmpty) ...[
                const SizedBox(height: 6),
                Text(progress, style: small.copyWith(color: theme.colorScheme.onSurfaceVariant)),
              ],
              const SizedBox(height: 10),
              if (task.output.isNotEmpty || _fetched == null)
                well(task.output)
              else
                FutureBuilder<String?>(
                  future: _fetched,
                  builder: (context, snapshot) => well(
                    task.output.isNotEmpty ? task.output : snapshot.data ?? '',
                    loading: snapshot.connectionState != ConnectionState.done,
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class _OutputWell extends StatelessWidget {
  const _OutputWell({required this.text, required this.note, this.command});

  final String text;
  final String note;
  final String? command;

  static const _maxLines = 80;
  static const _maxHeight = 220.0;

  static String _tail(String text) {
    final lines = text.trimRight().split('\n');
    return [
      for (final line in lines.skip(math.max(0, lines.length - _maxLines)))
        line.substring(line.lastIndexOf('\r', math.max(0, line.length - 2)) + 1).replaceAll('\r', ''),
    ].join('\n');
  }

  @override
  Widget build(BuildContext context) {
    final dsh = DshColors.of(context);
    final wallpaper = DshSurfaces.maybeOf(context)?.hasWallpaper ?? false;
    final mono = AppType.monoSmall(color: dsh.codeWellFg);
    return DecoratedBox(
      decoration: ShapeDecoration(
        color: wallpaper ? dsh.codeWellBg.withValues(alpha: 0.72) : dsh.codeWellBg,
        shape: RoundedSuperellipseBorder(
          borderRadius: AppShape.radiusMd,
          side: BorderSide(color: dsh.codeWellBorder, width: 0.5),
        ),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: _maxHeight),
        child: OverscrollForwarder(
          child: SingleChildScrollView(
            reverse: true,
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (command case final command?)
                  Text.rich(
                    TextSpan(
                      children: [
                        TextSpan(
                          text: r'$ ',
                          style: TextStyle(color: dsh.lineNumberFg),
                        ),
                        TextSpan(text: command),
                      ],
                    ),
                    style: mono,
                  ),
                if (text.trim().isNotEmpty)
                  AnsiText(text: _tail(text), style: mono)
                else
                  Text(note, style: mono.copyWith(color: dsh.textTertiary)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
