import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../state/agent_backend_state.dart';
import '../state/connection_state.dart';
import '../state/host_projection.dart';
import '../state/hosts_state.dart';
import 'ui/desktop_layout_state.dart';
import 'window.dart';

String? notificationAlias(HostRef host, HostsState hosts) {
  if (host.isThisComputer) return '';
  if (host.kind == HostKind.computer) return '@${host.id}';
  if (host.kind == HostKind.ssh) {
    final row = hosts.sshById(host.id);
    if (row?.auth == SshAuthMethod.openSsh) return row?.host;
  }
  return null;
}

HostRef? notificationHost(String alias, HostsState hosts) {
  if (alias.isEmpty) return HostRef.thisComputer;
  if (alias.startsWith('@')) return HostRef.computer(alias.substring(1));
  final row = hosts.ssh.where((h) => h.auth == SshAuthMethod.openSsh && h.host == alias).firstOrNull;
  return row == null ? null : HostRef.ssh(row.id);
}

final desktopNotificationsProvider = Provider.autoDispose<void>((ref) {
  final place = ref.watch(thisHostPlaceProvider);
  if (!Platform.isLinux || place == null) return;
  WebSocket? socket;
  Timer? retry;
  var focused = WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;

  void report() {
    if (!ref.mounted || socket == null) return;
    final alias = notificationAlias(ref.read(activeHostProvider), ref.read(hostsProvider));
    final chat = ref.read(desktopSectionProvider) == DesktopSection.chat;
    socket!.add(
      jsonEncode({
        'id': 1,
        'op': 'notifications',
        'action': 'client',
        'focused': focused,
        'alias': alias,
        'key': chat ? ref.read(agentChatProvider).conversationKey : null,
      }),
    );
  }

  ProviderSubscription<AsyncValue<AgentHostUpdate>>? pending;
  var activation = 0;
  void open(String alias, String key) {
    final host = notificationHost(alias, ref.read(hostsProvider));
    if (host == null) return;
    final current = ++activation;
    bool selected() => ref.mounted && activation == current && ref.read(activeHostProvider) == host;
    pending?.close();
    ref.read(activeHostProvider.notifier).select(host);
    ref.read(desktopSectionProvider.notifier).show(DesktopSection.chat);
    unawaited(DesktopWindow.instance.bringForward());
    var scheduled = false;
    pending = ref.listen(hostProjectionProvider, (_, next) {
      if (scheduled || next.isLoading || !selected()) return;
      scheduled = true;
      final session = next.value?.live.where((s) => s.key == key).firstOrNull;
      scheduleMicrotask(() async {
        if (!selected()) return;
        pending?.close();
        if (session == null) return;
        await ref.read(agentBackendChoiceProvider.notifier).select(session.backendId);
        if (!selected()) return;
        await ref
            .read(agentChatProvider.notifier)
            .resume(AgentSessionSummary(id: session.sessionId, title: session.title ?? '', cwd: session.cwd));
      });
    }, fireImmediately: true);
  }

  Future<void> connect() async {
    try {
      final host = await place();
      if (!ref.mounted) return;
      final ws = await WebSocket.connect(
        'ws://127.0.0.1:${host.port}/pua/client',
        headers: {HttpHeaders.authorizationHeader: 'Bearer ${host.token}'},
      );
      if (!ref.mounted) return await ws.close();
      socket = ws;
      report();
      await for (final text in ws) {
        final frame = jsonDecode(text as String);
        if (ref.mounted && frame['op'] == 'notification-open') open(frame['host'] as String, frame['key'] as String);
      }
    } on IOException {
      return;
    } finally {
      socket = null;
      if (ref.mounted) retry = Timer(const Duration(seconds: 2), connect);
    }
  }

  final lifecycle = AppLifecycleListener(
    onStateChange: (state) {
      focused = state == AppLifecycleState.resumed;
      report();
    },
  );
  ref.listen(activeHostProvider, (_, _) => report());
  ref.listen(desktopSectionProvider, (_, _) => report());
  ref.listen(agentChatProvider.select((v) => v.conversationKey), (_, _) => report());
  ref.onDispose(() {
    lifecycle.dispose();
    retry?.cancel();
    unawaited(socket?.close());
  });
  unawaited(connect());
});
