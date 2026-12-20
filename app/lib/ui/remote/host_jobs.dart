import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../state/agent_backend_state.dart';
import '../../state/connection_state.dart';
import '../../state/hosts_state.dart';
import '../common/app_dialog.dart';
import '../providers/provider_widgets.dart' show FormFieldBlock;
import '../theme/app_icons.dart';

/// Bind the job form to the displayed host so a switch never runs a command on a different machine.
Future<void> showHostJobs(BuildContext context, WidgetRef ref) {
  final host = ref.read(activeHostProvider);
  return showAppDialog<void>(context: context, builder: (_) => _Jobs(host, ref.read(agentNewChatCwdProvider)));
}

class _Jobs extends ConsumerStatefulWidget {
  const _Jobs(this.host, this.cwd);
  final HostRef host;
  final String? cwd;

  @override
  ConsumerState<_Jobs> createState() => _JobsState();
}

class _JobsState extends ConsumerState<_Jobs> {
  final command = TextEditingController();
  final name = TextEditingController();
  late final folder = TextEditingController(text: widget.cwd ?? '~');
  Timer? timer;
  List<Map>? jobs;
  bool loading = false, busy = false, slurm = false;
  String? selected, error, log, actionError;

  @override
  void initState() {
    super.initState();
    unawaited(refresh());
    timer = Timer.periodic(const Duration(seconds: 3), (_) => refresh());
  }

  @override
  void dispose() {
    timer?.cancel();
    command.dispose();
    folder.dispose();
    name.dispose();
    super.dispose();
  }

  Future<Object?> call(String action, [Map<String, Object?> args = const {}]) async {
    final client = ref.read(remoteConnectionProvider(widget.host)).value?.client;
    if (client == null) throw StateError(appL10n.commonConnectionFailed);
    final channel = client.openAgentChannel();
    try {
      final result = await channel.request('job', {'action': action, ...args});
      return (result as Map)['value'];
    } finally {
      await channel.dispose();
    }
  }

  Future<void> refresh() async {
    if (loading || busy) return;
    loading = true;
    final id = selected;
    try {
      if (id == null) {
        final rows = await call('list') as List;
        if (mounted) {
          setState(() {
            jobs = rows.cast<Map>();
            error = null;
          });
        }
      } else {
        final result = await call('logs', {'jobId': id}) as Map;
        if (mounted && selected == id) {
          setState(() {
            log = result['text'] as String;
            error = null;
          });
        }
      }
    } catch (e) {
      if (mounted && selected == id) setState(() => error = e.toString());
    } finally {
      loading = false;
      if (mounted && id != selected) unawaited(refresh());
    }
  }

  Future<void> change([Map? job]) async {
    if (busy) return;
    if (job != null) {
      final ok = await showAppDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: Text(c.l10n.puaCancelJob),
          content: Text(job['name'] as String),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c), child: Text(c.l10n.commonCancel)),
            FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(c.l10n.puaStop)),
          ],
        ),
      );
      if (ok != true || !mounted) return;
    }
    setState(() {
      busy = true;
      actionError = null;
      error = null;
    });
    try {
      if (job == null) {
        await call('run', {
          'name': name.text.trim(),
          'cwd': folder.text.trim(),
          'argv': slurm ? [command.text.trim()] : ['/bin/sh', '-c', command.text],
          if (slurm) 'slurm': true,
        });
        if (!mounted) return;
        name.clear();
        command.clear();
      } else {
        await call('stop', {'jobId': job['id']});
      }
    } catch (e) {
      if (mounted) setState(() => actionError = e.toString());
      return;
    } finally {
      if (mounted) setState(() => busy = false);
    }
    if (mounted) await refresh();
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    String state(Map job) =>
        job['schedulerState'] as String? ??
        switch (job['state']) {
          'running' => l.puaJobRunning,
          'cancelled' => l.puaJobStopped,
          'completed' => l.puaJobCompleted,
          'failed' => l.puaJobFailed,
          'interrupted' => l.puaJobInterrupted,
          _ => job['state'] as String,
        };
    final host = ref.watch(hostNameProvider(widget.host)) ?? widget.host.id;
    final connected = ref.watch(remoteConnectionProvider(widget.host)).value != null;
    return Dialog(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 580, maxWidth: 680),
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  if (selected != null)
                    BackButton(
                      onPressed: () {
                        setState(() {
                          selected = null;
                          log = null;
                        });
                        unawaited(refresh());
                      },
                    ),
                  Expanded(
                    child: Text(
                      '${selected == null ? l.puaJobs : l.puaLogs} · $host',
                      style: Theme.of(context).textTheme.titleMedium,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  IconButton(onPressed: refresh, tooltip: l.commonRetry, icon: const Icon(AppIcons.refresh)),
                  IconButton(
                    onPressed: () => Navigator.pop(context),
                    tooltip: l.commonClose,
                    icon: const Icon(AppIcons.close),
                  ),
                ],
              ),
              if (actionError != null) Text(actionError!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
              if (error != null)
                Text(
                  error!,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              if (selected != null)
                Expanded(
                  child: SingleChildScrollView(
                    reverse: true,
                    child: SelectableText(log ?? '', style: const TextStyle(fontFamily: 'monospace')),
                  ),
                )
              else
                Expanded(
                  child: ListView(
                    children: [
                      const SizedBox(height: 8),
                      FormFieldBlock(
                        label: l.puaJobName,
                        child: TextField(controller: name, textInputAction: TextInputAction.next),
                      ),
                      FormFieldBlock(
                        label: l.puaFolder,
                        child: TextField(controller: folder, textInputAction: TextInputAction.next, autocorrect: false),
                      ),
                      SwitchListTile.adaptive(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Slurm · sbatch'),
                        value: slurm,
                        onChanged: busy
                            ? null
                            : (value) => setState(() {
                                slurm = value;
                                command.clear();
                              }),
                      ),
                      FormFieldBlock(
                        label: slurm ? l.puaSlurmScript : l.puaCommand,
                        child: TextField(
                          controller: command,
                          minLines: 1,
                          maxLines: slurm ? 1 : 4,
                          autocorrect: false,
                          onChanged: (_) => setState(() {}),
                        ),
                      ),
                      Align(
                        alignment: Alignment.centerRight,
                        child: FilledButton.icon(
                          onPressed: busy || !connected || command.text.trim().isEmpty ? null : () => change(),
                          icon: const Icon(AppIcons.play, size: 16),
                          label: Text(l.puaRun),
                        ),
                      ),
                      const Divider(height: 32),
                      if (jobs == null && error == null) const LinearProgressIndicator(),
                      if (jobs?.isEmpty == true) Text(l.puaNoJobs),
                      for (final job in jobs ?? const <Map>[])
                        ListTile(
                          contentPadding: EdgeInsets.zero,
                          title: Text('${job['name']} · ${state(job)}', maxLines: 1, overflow: TextOverflow.ellipsis),
                          subtitle: Text("${job['id']} · ${job['cwd']}", maxLines: 2, overflow: TextOverflow.ellipsis),
                          onTap: () {
                            setState(() => selected = job['id'] as String);
                            unawaited(refresh());
                          },
                          trailing: job['state'] == 'running'
                              ? IconButton(
                                  onPressed: busy ? null : () => change(job),
                                  icon: const Icon(AppIcons.stop),
                                  tooltip: l.puaStop,
                                )
                              : const Icon(AppIcons.disclosure),
                        ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
