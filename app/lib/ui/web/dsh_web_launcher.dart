import 'package:dsh_remote/dsh_remote.dart' show RemoteHostSession, RemoteTunnelCarrier;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../state/android_features.dart';
import '../../state/connection_state.dart';
import '../../state/hosts_state.dart';
import '../../state/plugins_state.dart' show installedPluginsProvider;
import '../../state/read_list_identity.dart';
import '../../state/remote_web_state.dart';
import '../../state/settings_state.dart';
import '../../state/ui_mode_state.dart';
import '../remote/remote_web/remote_web_page.dart';
import 'local_web_screen.dart';
import 'web_target.dart';
import 'web_view_page.dart';

sealed class DshWebAccess {
  const DshWebAccess();
}

final class LocalDshWeb extends DshWebAccess {
  const LocalDshWeb();
}

final class SshDshWeb extends DshWebAccess {
  const SshDshWeb(this.url, this.hostName);
  final Uri url;
  final String hostName;
}

final class RelayDshWeb extends DshWebAccess {
  const RelayDshWeb(this.carrier, this.session);
  final RemoteTunnelCarrier carrier;
  final RemoteHostSession session;
}

final class NoDshWeb extends DshWebAccess {
  const NoDshWeb(this.reason);
  final String reason;
}

final dshWebAccessProvider = Provider.autoDispose<DshWebAccess>((ref) {
  final host = ref.watch(activeHostProvider);
  switch (host.kind) {
    case HostKind.local:
      return const LocalDshWeb();
    case HostKind.computer:
      return NoDshWeb(appL10n.webConnectHostFirst(ref.watch(hostNameProvider(host)) ?? appL10n.commonRemoteHost));
    case HostKind.relay:
      final os = ref.watch(operatingSystemProvider);
      if (os != 'android' && os != 'ios') return NoDshWeb(appL10n.webRelayUnavailable);
      ref.watch(remoteWebSessionProvider);
      ref.watch(hostLinkStatusProvider(host));
      final connection = ref.watch(readListLiveConnectionProvider);
      if (liveDshWebSession(connection) case final session?) {
        return RelayDshWeb(connection!.client.carrier as RemoteTunnelCarrier, session);
      }
      if (isLiveTunnel(connection)) return NoDshWeb(appL10n.remoteWebHostNotReady);
      return NoDshWeb(appL10n.webConnectHostFirst(ref.watch(hostNameProvider(host)) ?? appL10n.commonRemoteHost));
    case HostKind.ssh:
      return NoDshWeb(appL10n.puaNativeOnly);
  }
});

class DshWebOpenScope extends InheritedWidget {
  const DshWebOpenScope({super.key, required this.onOpen, required super.child});

  final void Function(DshWebTarget target) onOpen;

  static DshWebOpenScope? maybeOf(BuildContext context) => context.getInheritedWidgetOfExactType<DshWebOpenScope>();

  @override
  bool updateShouldNotify(DshWebOpenScope oldWidget) => false;
}

void openDshWeb(BuildContext context, WidgetRef ref, {DshWebTarget target = const DshWebTarget()}) {
  if (DshWebOpenScope.maybeOf(context) case final scope?) {
    scope.onOpen(target);
    return;
  }
  if (target.pluginItem.isNotEmpty) target = target.withPluginNames(ref.read(installedPluginsProvider).value);
  if (ref.read(uiModeProvider).web) {
    ref.read(webOpenProvider.notifier).request(target);
    return;
  }
  final Widget page;
  switch (ref.read(dshWebAccessProvider)) {
    case LocalDshWeb():
      page = LocalWebScreen(target: target);
    case SshDshWeb(:final url, :final hostName):
      page = WebViewPage(
        url: url,
        title: context.l10n.webTitle,
        subtitle: hostName,
        externalDisabledReason: context.l10n.webSshAppOnly,
        reloadAfterBackground: const Duration(seconds: 60),
        dshWeb: true,
        phoneLayout: ref.read(settingsProvider).webPhoneLayout,
        openTarget: target,
      );
    case RelayDshWeb(:final carrier, :final session):
      if (_relayWebRoute?.isActive ?? false) return;
      final route = MaterialPageRoute<void>(
        builder: (_) => RemoteWebPage(carrier: carrier, session: session),
      );
      _relayWebRoute = route;
      Navigator.of(context).push(route);
      return;
    case NoDshWeb(:final reason):
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(reason)));
      return;
  }
  Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));
}

Route<void>? _relayWebRoute;
