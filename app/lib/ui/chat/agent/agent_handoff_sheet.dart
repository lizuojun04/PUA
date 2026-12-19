// 「换个 Agent 接着做」: pick another agent on this Host, see what this
// session hands over, then open a fresh chat there with it in the composer.
import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../feel/feel.dart';
import '../../../l10n/l10n.dart';
import '../../../state/agent_backend_state.dart';
import '../../../state/chat_state.dart';
import '../../../state/composer_insert.dart';
import '../../../state/connection_state.dart';
import '../../../state/agent_known_state.dart';
import '../../../state/mobile_runtime.dart';
import '../../common/segmented_pill.dart';
import '../turn_summary.dart';
import '../../common/app_sheet.dart';
import '../../common/sheet_title_bar.dart';
import '../../settings/settings_widgets.dart' show SettingsTile;
import 'agent_mark.dart';

Future<void> showAgentHandoffSheet(BuildContext context, {String? sessionId}) =>
    showAppSheet<void>(context, isScrollControlled: true, builder: (_) => _HandoffSheet(sessionId));

/// The first message for the next agent: what was asked, done, left and run.
String agentHandoffText(L10n l10n, AgentHandoff handoff, String source) {
  String clip(String text) => text.length <= 400 ? text.trim() : '${text.substring(0, 400).trim()}…';
  final lines = [l10n.agentHandoffLead(source)];
  void block(String title, Iterable<String> items) {
    if (items.isEmpty) return;
    lines
      ..add('')
      ..add(title)
      ..addAll(items.map((item) => '- $item'));
  }

  if (handoff.goal case final goal?) {
    lines
      ..add('')
      ..add('${l10n.agentHandoffGoal}${clip(goal)}');
  }
  final asked = handoff.userMessages;
  block(l10n.agentHandoffAsked, asked.skip(asked.length > 6 ? asked.length - 6 : 0).map(clip));
  block(l10n.agentHandoffDone, handoff.completed.map(clip));
  block(l10n.agentHandoffTodo, handoff.todo.map(clip));
  block(l10n.agentHandoffFiles, handoff.changedFiles.take(30));
  final checks = handoff.checks;
  block(
    l10n.agentHandoffChecks,
    checks
        .skip(checks.length > 8 ? checks.length - 8 : 0)
        .map((c) => c.exitCode == null ? clip(c.title) : '${clip(c.title)} (${l10n.agentHandoffExit(c.exitCode!)})'),
  );
  lines
    ..add('')
    ..add(l10n.agentHandoffAsk);
  return lines.join('\n');
}

String transcriptHandoff(L10n l10n, String source, Iterable<ChatItem> items) {
  final output = StringBuffer(l10n.agentHandoffLead(source));
  for (final item in items) {
    switch (item) {
      case UserChatItem():
        output.write('\n\n[user]\n${item.text}');
        for (final file in item.files) {
          output.write('\n[file] ${file.name ?? file.attachmentId ?? ""}');
        }
        for (final image in item.images) {
          output.write('\n[image] ${image.name ?? image.attachmentId}');
        }
      case AssistantChatItem():
        if (item.text.isNotEmpty) output.write('\n\n[$source]\n${item.text}');
      case ToolChatItem():
        output.write('\n\n[tool ${item.name} · ${item.status.name}]\n${item.arguments}\n${item.resultText}');
      case NoticeChatItem():
        output.write('\n\n[${item.kind}]\n${item.text}');
    }
  }
  return '$output\n\n${l10n.agentHandoffAsk}';
}

AgentHandoff chatSummary(List<ChatItem> items, {String? goal, List<TodoItem> todos = const []}) {
  final requests = items.whereType<UserChatItem>().map((m) => m.text).where((m) => m.isNotEmpty).toList();
  final replies = items.whereType<AssistantChatItem>().where((m) => m.text.isNotEmpty).map((m) => m.text);
  return AgentHandoff(
    goal: goal ?? requests.firstOrNull,
    userMessages: requests,
    completed: [
      for (final t in todos)
        if (t.status == 'completed') t.content,
      ...replies.toList().reversed.take(3).toList().reversed,
    ],
    todo: [
      for (final t in todos)
        if (t.status != 'completed') t.content,
    ],
    changedFiles: sessionChangesOf(items.whereType<ToolChatItem>()).map((change) => change.path).toList(),
  );
}

class _HandoffSheet extends ConsumerStatefulWidget {
  const _HandoffSheet(this.sessionId);
  final String? sessionId;

  @override
  ConsumerState<_HandoffSheet> createState() => _HandoffSheetState();
}

class _HandoffSheetState extends ConsumerState<_HandoffSheet> {
  AgentBackendInfo? _target;
  Future<String>? _text;

  bool _full = false;
  bool _starting = false;
  bool _failed = false;
  Future<String> _compose(String source) async {
    final l10n = context.l10n;
    if (widget.sessionId case final id?) {
      final provider = chatProvider(id);
      while (ref.read(provider).hasMoreHistory) {
        final before = ref.read(provider).items.firstOrNull?.key;
        await ref.read(provider.notifier).loadOlder();
        if (!mounted) return '';
        final after = ref.read(provider);
        if (after.hasMoreHistory && after.items.firstOrNull?.key == before) throw StateError('history-unavailable');
      }
      final chat = ref.read(provider);
      if (chat.loading || chat.items.isEmpty) throw StateError('history-unavailable');
      if (_full) return transcriptHandoff(l10n, source, chat.items);
      return agentHandoffText(
        l10n,
        chatSummary(chat.items, goal: chat.goal?.goal.objective, todos: chat.todos ?? const []),
        source,
      );
    }
    final view = ref.read(agentChatProvider);
    if (_full) return transcriptHandoff(l10n, source, view.items);
    if (view.session == null) return agentHandoffText(l10n, chatSummary(view.items), source);
    final h = await ref.read(agentChatProvider.notifier).handoff();
    return agentHandoffText(l10n, h, source);
  }

  void _pick(AgentBackendInfo target, String source) {
    Feel.tick();
    setState(() {
      _target = target;
      _failed = false;
      _text = _compose(source);
    });
  }

  Future<void> _start(String text) async {
    Feel.tick();
    final navigator = Navigator.of(context);
    final target = _target!.id;
    final l10n = context.l10n;
    final connection = ref.read(activeConnectionProvider).value;
    final service = connection?.isLocal == true ? ref.read(mobileRuntimeProvider) : null;
    setState(() => _starting = true);
    try {
      if (service != null && _full && text.length > 32000) {
        final file = await service.request('handoff', {'text': text});
        text =
            '${l10n.agentHandoffLead(widget.sessionId == null ? ref.read(agentChatProvider).backendId : "DSH")}\n${file["path"]}\n${l10n.agentHandoffAsk}';
      }
      if (!mounted) return;
      if (target == 'dsh') {
        if (connection?.hasDsh == false) await service!.request('start');
        if (!mounted) return;
        ref.read(composerInsertProvider.notifier).request(ComposerInsert(token: text, sessionId: null));
        await ref.read(agentBackendChoiceProvider.notifier).select(null);
      } else {
        await continueInAgent(ref, target, text);
      }
      if (navigator.mounted && mounted) navigator.pop();
    } catch (_) {
      if (mounted) {
        setState(() {
          _starting = false;
          _failed = true;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final current = widget.sessionId == null ? ref.watch(agentChatProvider.select((v) => v.backendId)) : 'dsh';
    final connection = ref.watch(activeConnectionProvider).value;
    final native =
        connection?.hasDsh == true || (connection?.isLocal == true && ref.watch(mobileRuntimeProvider) != null);
    final backends = ref.watch(agentBackendsProvider).value?.backends ?? const <AgentBackendInfo>[];
    final source = backends.where((b) => b.id == current).firstOrNull?.label ?? current;
    final targets = [
      if (native && current != 'dsh')
        AgentBackendInfo(id: 'dsh', label: l10n.agentBackendDsh, acp: false, installed: true),
      for (final b in backends)
        if (b.id != current && b.installed && !b.stale && (!native || b.id != acpDshBackendId)) b,
    ];
    final hint = theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    final target = _target;

    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SheetTitleBar(target == null ? l10n.agentHandoffTitle : l10n.agentHandoffTo(target.label)),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
              child: SegmentedPill<bool>(
                selected: _full,
                segments: [PillSegment(false, l10n.handoffSummary), PillSegment(true, l10n.handoffTranscript)],
                onChanged: _starting
                    ? null
                    : (value) {
                        setState(() => _full = value);
                        if (target != null) _pick(target, source);
                      },
              ),
            ),
            if (_failed) Text(l10n.agentHandoffFailed),
            if (target == null) ...[
              Padding(
                padding: const EdgeInsets.fromLTRB(SheetTitleBar.inset + 4, 0, SheetTitleBar.inset + 4, 12),
                child: Text(targets.isEmpty ? l10n.agentHandoffNone : l10n.agentHandoffIntro, style: hint),
              ),
              if (targets.isNotEmpty)
                SheetGroup(
                  margin: const EdgeInsets.symmetric(horizontal: SheetTitleBar.inset),
                  children: [
                    for (final b in targets)
                      SettingsTile(
                        leading: b.id == "dsh" ? const AgentMark.dsh() : AgentMark(id: b.id, label: b.label),
                        title: b.label,
                        subtitle: b.signInMissing ? l10n.agentBackendNeedsLogin : b.version,
                        onTap: () => _pick(b, source),
                      ),
                  ],
                ),
            ] else
              FutureBuilder<String>(
                key: ValueKey(_text),
                future: _text,
                builder: (context, snapshot) {
                  if (snapshot.hasError) {
                    return Padding(
                      padding: const EdgeInsets.fromLTRB(SheetTitleBar.inset + 4, 0, SheetTitleBar.inset + 4, 8),
                      child: Text(l10n.agentHandoffFailed, style: hint),
                    );
                  }
                  final text = snapshot.data;
                  return Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(SheetTitleBar.inset + 4, 0, SheetTitleBar.inset + 4, 10),
                        child: Text(l10n.agentHandoffPreview, style: hint),
                      ),
                      Container(
                        margin: const EdgeInsets.symmetric(horizontal: SheetTitleBar.inset),
                        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.42),
                        decoration: BoxDecoration(
                          color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.6),
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: text == null
                            ? const SizedBox(
                                height: 96,
                                child: Center(child: CircularProgressIndicator.adaptive(strokeWidth: 2)),
                              )
                            : SingleChildScrollView(
                                padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
                                child: SelectableText(text, style: theme.textTheme.bodySmall?.copyWith(height: 1.5)),
                              ),
                      ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(SheetTitleBar.inset, 14, SheetTitleBar.inset, 0),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: [
                            TextButton(
                              onPressed: _starting ? null : () => setState(() => _target = null),
                              child: Text(l10n.agentHandoffBack),
                            ),
                            const SizedBox(width: 8),
                            FilledButton(
                              onPressed: _starting || text == null || text.isEmpty
                                  ? null
                                  : () => unawaited(_start(text)),
                              child: Text(l10n.agentHandoffStart(target.label)),
                            ),
                          ],
                        ),
                      ),
                    ],
                  );
                },
              ),
          ],
        ),
      ),
    );
  }
}
