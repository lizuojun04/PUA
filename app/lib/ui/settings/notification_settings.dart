import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../state/hosts_state.dart';
import '../../state/live_activity_state.dart';
import '../../state/notify_state.dart';
import '../common/list_page_row.dart';
import '../phone/phone_widgets.dart';
import '../shell/page_frame.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';
import 'settings_widgets.dart';

mixin _RefreshOnResume<T extends ConsumerStatefulWidget> on ConsumerState<T> {
  AppLifecycleListener? _lifecycle;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      onResume: () {
        ref.invalidate(notifySystemStatusProvider);
        ref.invalidate(liveSystemStatusProvider);
        unawaited(ref.read(notifyChannelProvider).refreshLive(ref.read(livePushProvider)));
      },
    );
  }

  @override
  void dispose() {
    _lifecycle?.dispose();
    super.dispose();
  }
}

class NotificationSettingsTile extends ConsumerStatefulWidget {
  const NotificationSettingsTile({super.key, this.tint = 3});

  final int tint;

  @override
  ConsumerState<NotificationSettingsTile> createState() => _NotificationSettingsTileState();
}

class _NotificationSettingsTileState extends ConsumerState<NotificationSettingsTile>
    with _RefreshOnResume<NotificationSettingsTile> {
  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final colors = DshColors.of(context);
    final prefs = ref.watch(notifyPrefsProvider);
    final system = ref.watch(notifySystemStatusProvider).value ?? const NotifySystemStatus();
    final Widget value;
    if (!prefs.enabled) {
      value = Text(l10n.pluginsTurnedOff, style: TextStyle(color: colors.textTertiary));
    } else if (!system.allOpen) {
      value = Text(
        system.enabled ? l10n.pluginsNotificationsPartlyBlocked : l10n.pluginsNotificationsBlocked,
        style: TextStyle(color: colors.warning),
      );
    } else {
      value = Text(l10n.pluginsTurnedOn);
    }
    return SettingsTile(
      icon: AppIcons.notificationsOn,
      tint: widget.tint,
      spot: SettingsIndex.entry(SettingsPageId.notifications),
      value: value,
      onTap: () =>
          Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const NotificationSettingsPage())),
    );
  }
}

class NotificationSettingsPage extends ConsumerStatefulWidget {
  const NotificationSettingsPage({super.key});

  @override
  ConsumerState<NotificationSettingsPage> createState() => _NotificationSettingsPageState();
}

class _NotificationSettingsPageState extends ConsumerState<NotificationSettingsPage>
    with _RefreshOnResume<NotificationSettingsPage> {

  void _settingsFailed() => ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(
      content: Text(
        appL10n.pluginsNotificationSettingsFailed,
      ),
    ),
  );

  Future<void> _openSystem({String? channel}) async {
    final opened = await ref.read(notifyChannelProvider).openSettings(channel: channel);
    if (!mounted) return;
    if (!opened) _settingsFailed();
  }

  Future<void> _enableNotifications() async {
    await _openSystem();
  }

  Future<void> _toggleEnabled(bool value, NotifySystemStatus system) async {
    await ref.read(notifyPrefsProvider.notifier).setEnabled(value);
  }

  Future<void> _sendTestNotification() async {
    final channel = ref.read(notifyChannelProvider);
    if (!mounted) return;
    final sent = await channel.tryShow(
      NotifyPost(
        group: notifyGroup(HostRef.local, 'test'),
        key: 'test',
        attention: false,
        title: appL10n.pluginsTestNotificationTitle,
        text: appL10n.pluginsTestNotificationBody,
        fullText: appL10n.pluginsTestNotificationBody,
        publicText: appL10n.pluginsTestNotificationPublic,
        sessionId: 'test',
        host: HostRef.local,
        kind: 'test',
        reAlert: true,
      ),
      stillCurrent: () => mounted,
    );
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(sent ? appL10n.pluginsTestNotificationSent : appL10n.pluginsTestNotificationBlocked)),
    );
  }

  Widget? _systemNote(NotifySystemStatus system) {
    if (system.allOpen) return null;
    final String title;
    final String text;
    String? channel;
    VoidCallback? onOpen;
    if (!system.enabled) {
      title = appL10n.pluginsSystemNotificationsOff;
      text = appL10n.pluginsBackgroundNoAlerts;
      onOpen = () => unawaited(_enableNotifications());
    } else if (!system.attention) {
      title = appL10n.pluginsApprovalNotificationsOff;
      text = appL10n.pluginsBackgroundNoApprovalAlerts;
      channel = 'attention';
    } else if (!system.failed) {
      title = appL10n.pluginsFailedNotificationsOff;
      text = appL10n.pluginsBackgroundNoFailedAlerts;
      channel = 'failed';
    } else {
      title = appL10n.pluginsDoneNotificationsOff;
      text = appL10n.pluginsBackgroundNoDoneAlerts;
      channel = 'done';
    }
    return PhoneNote(
      tone: NoteTone.warn,
      icon: AppIcons.notificationsOff,
      title: title,
      text: text,
      margin: const EdgeInsets.fromLTRB(16, 0, 16, 24),
      action: TextButton.icon(
        style: TextButton.styleFrom(
          foregroundColor: DshColors.of(context).onWarningContainer,
          visualDensity: VisualDensity.compact,
          padding: const EdgeInsets.symmetric(horizontal: 0),
        ),
        iconAlignment: IconAlignment.end,
        icon: const Icon(AppIcons.forward, size: 16),
        onPressed: onOpen ?? () => unawaited(_openSystem(channel: channel)),
        label: Text(appL10n.pluginsTurnOn),
      ),
    );
  }

  Widget _liveNote(LiveSystemStatus live) {
    final String title;
    final String text;
    final VoidCallback onOpen;
    if (live.channelBlocked) {
      title = appL10n.liveChannelBlockedTitle;
      text = appL10n.liveChannelBlockedText;
      onOpen = () => unawaited(_openLive());
    } else if (live.focusNeedsEnable) {
      title = appL10n.liveFocusBlockedTitle;
      text = appL10n.liveFocusBlockedText;
      onOpen = () => unawaited(_openLive());
    } else {
      title = appL10n.liveBlockedTitle;
      text = switch (live.vendor) {
        'xiaomi' => appL10n.liveBlockedTextXiaomi,
        'oppo' => appL10n.liveBlockedTextOppo,
        'honor' => appL10n.liveBlockedTextHonor,
        'samsung' => appL10n.liveBlockedTextSamsung,
        _ => appL10n.liveBlockedText,
      };
      onOpen = () => unawaited(_openLive());
    }
    return PhoneNote(
      tone: NoteTone.warn,
      icon: AppIcons.notificationsOff,
      title: title,
      text: text,
      margin: const EdgeInsets.fromLTRB(16, 0, 16, 24),
      action: TextButton.icon(
        style: TextButton.styleFrom(
          foregroundColor: DshColors.of(context).onWarningContainer,
          visualDensity: VisualDensity.compact,
          padding: const EdgeInsets.symmetric(horizontal: 0),
        ),
        iconAlignment: IconAlignment.end,
        icon: const Icon(AppIcons.forward, size: 16),
        onPressed: onOpen,
        label: Text(appL10n.pluginsTurnOn),
      ),
    );
  }

  String? _liveDiagnostic(L10n l10n, LiveSystemStatus? live) {
    if (live == null || !live.native || live.readFailed) return null;
    final hasDetails =
        live.backend != 'none' || live.supported || live.channelBlocked || live.focusNeedsEnable || live.sdk != null;
    if (!hasDetails) return null;
    final backend = switch (live.backend) {
      'android16+xiaomi_focus' => l10n.liveDiagBackendBoth,
      'android16' => l10n.liveDiagBackendAndroid16,
      'xiaomi_focus' => l10n.liveDiagBackendFocus,
      _ => live.focusNeedsEnable
          ? l10n.liveDiagBackendFocus
          : live.canPromote
          ? l10n.liveDiagBackendAndroid16
          : l10n.liveDiagBackendNone,
    };
    final state = live.channelBlocked
        ? l10n.liveDiagChannelMuted
        : live.focusNeedsEnable
        ? l10n.liveDiagFocusOff
        : live.allowed
        ? l10n.liveDiagAllowed
        : live.supported
        ? l10n.liveDiagPermissionOff
        : null;
    return [backend, ?state, if (live.sdk != null) 'API ${live.sdk}'].join(' · ');
  }

  Future<void> _openLive() async {
    final opened = await ref.read(notifyChannelProvider).openLiveSettings();
    if (!mounted) return;
    if (!opened) _settingsFailed();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final prefs = ref.watch(notifyPrefsProvider);
    final notifier = ref.read(notifyPrefsProvider.notifier);
    final system = ref.watch(notifySystemStatusProvider).value ?? const NotifySystemStatus();
    final live = ref.watch(liveSystemStatusProvider).value;
    final liveSupported = (live == null || live.supported || live.focusNeedsEnable);
    final on = prefs.enabled;
    final note = on ? _systemNote(system) : null;
    final liveBlocked =
        on &&
        prefs.live &&
        live != null &&
        (liveSupported && (!live.allowed || live.channelBlocked || live.focusNeedsEnable));
    final liveDiag = _liveDiagnostic(l10n, live);

    return AppPage.list(
      title: l10n.pluginsNotifications,
      subtitle: Text(l10n.pluginsNotificationsDescription),
      children: [
        ?note,
        SettingsSection(
          children: [
            SettingsSwitchTile(
              spot: Spots.notifyEnabled,
              subtitle: l10n.pluginsNotificationsAndBanners,
              value: on,
              onChanged: (v) => unawaited(_toggleEnabled(v, system)),
            ),
          ],
        ),
        SettingsSection(
          title: l10n.pluginsAlerts,
          footer: Text(
            l10n.pluginsRemoteAlertsRequirement,
          ),
          children: [
            SettingsSwitchTile(
              spot: Spots.notifyDone,
              subtitle: l10n.pluginsReplyPreview,
              value: prefs.done,
              onChanged: on ? (v) => unawaited(notifier.setDone(v)) : null,
            ),
            SettingsSwitchTile(
              spot: Spots.notifyFailed,
              subtitle: l10n.pluginsErrorOrStoppedDescription,
              value: prefs.failed,
              onChanged: on ? (v) => unawaited(notifier.setFailed(v)) : null,
            ),
            SettingsSwitchTile(
              spot: Spots.notifyApproval,
              subtitle: l10n.pluginsApprovalDescription,
              value: prefs.approval,
              onChanged: on ? (v) => unawaited(notifier.setApproval(v)) : null,
            ),
            SettingsSwitchTile(
              spot: Spots.notifyQuestion,
              subtitle: l10n.pluginsQuestionsDescription,
              value: prefs.question,
              onChanged: on ? (v) => unawaited(notifier.setQuestion(v)) : null,
            ),
          ],
        ),
        if (liveBlocked) _liveNote(live),
        SettingsSection(
          title: l10n.liveSettingsTitle,
          footer: liveDiag == null
              ? Text(
                  l10n.liveSettingsFooter,
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(l10n.liveSettingsFooter),
                    const SizedBox(height: 4),
                    Text(liveDiag),
                  ],
                ),
          children: [
            SettingsSwitchTile(
              spot: Spots.notifyLive,
              title: null,
              subtitle: liveSupported
                  ? l10n.liveSettingsSubtitle
                  : l10n.liveUnsupported,
              value: prefs.live && liveSupported,
              onChanged: on && liveSupported ? (v) => unawaited(notifier.setLive(v)) : null,
            ),
          ],
        ),
        SettingsSection(
          title: l10n.pluginsSystemSettings,
          footer: Text(l10n.pluginsLockScreenPrivacy),
          children: [
            SettingsTile(
              spot: Spots.notifySystem,
              subtitle: l10n.pluginsEnableFloatingNotifications,
              onTap: () => unawaited(_openSystem()),
            ),
            ListPageRow(
              title: l10n.pluginsSendTestNotification,
              subtitle: l10n.pluginsSendTestNotificationSubtitle,
              chevron: false,
              trailing: TextButton(
                onPressed: on ? () => unawaited(_sendTestNotification()) : null,
                child: Text(l10n.pluginsSendTestAction),
              ),
              onTap: on ? () => unawaited(_sendTestNotification()) : null,
            ),
          ],
        ),
      ],
    );
  }
}
