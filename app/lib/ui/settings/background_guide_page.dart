import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../remote/remote_background.dart';
import '../../runtime/background_net.dart';
import '../../runtime/background_protection.dart';
import '../../runtime/runtime_state.dart';
import '../../state/android_features.dart';
import '../../state/app_info.dart';
import '../common/brief_notice.dart';
import '../shell/page_frame.dart';
import '../theme/theme.dart';
import 'settings_widgets.dart';
import '../common/row_marks.dart';
import '../common/smooth_size.dart';

class BackgroundGuidePage extends ConsumerWidget {
  const BackgroundGuidePage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) =>
      const _KeepRunningGuide();
}

class _KeepRunningGuide extends ConsumerStatefulWidget {
  const _KeepRunningGuide();

  @override
  ConsumerState<_KeepRunningGuide> createState() => _KeepRunningGuideState();
}

typedef _VendorSwitch = ({String name, String key, String path});

class _KeepRunningGuideState extends _ProtectionPageState<_KeepRunningGuide> {
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      onResume: () {
        ref.invalidate(batteryExemptProvider);
        if (ref.read(operatingSystemProvider) == 'android') ref.invalidate(backgroundProtectionProvider);
      },
    );
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  static Map<String, _VendorSwitch> get _switches => <String, _VendorSwitch>{
    'vivo': (name: 'vivo / iQOO', key: appL10n.pluginsAllowHighPower, path: appL10n.pluginsVivoBatteryPath('{app}')),
    'xiaomi': (
      name: appL10n.brandXiaomi,
      key: appL10n.pluginsXiaomiBatterySetting,
      path: appL10n.pluginsXiaomiBatteryPath('{app}'),
    ),
    'huawei': (
      name: appL10n.brandHuawei,
      key: appL10n.pluginsHuaweiBatterySetting,
      path: appL10n.pluginsHuaweiBatteryPath('{app}'),
    ),
    'honor': (
      name: appL10n.brandHonor,
      key: appL10n.pluginsHuaweiBatterySetting,
      path: appL10n.pluginsHuaweiBatteryPath('{app}'),
    ),
    'oppo': (
      name: appL10n.brandOppo,
      key: appL10n.pluginsOppoBatterySetting,
      path: appL10n.pluginsOppoBatteryPath('{app}'),
    ),
    'samsung': (
      name: appL10n.brandSamsung,
      key: appL10n.pluginsSamsungBatterySetting,
      path: appL10n.pluginsSamsungBatteryPath('{app}'),
    ),
  };

  static List<(Set<String>, String, List<String>)> get _vendors => [
    ({'vivo'}, appL10n.brandVivoOs, [appL10n.pluginsVivoBatteryPath('{app}'), appL10n.pluginsVivoBatteryStep]),
    (
      {'xiaomi'},
      appL10n.brandXiaomiOs,
      [appL10n.pluginsXiaomiBatteryFullPath('{app}'), appL10n.pluginsXiaomiAutostart],
    ),
    (
      {'huawei', 'honor'},
      appL10n.brandHuaweiOs,
      [appL10n.pluginsHuaweiBatteryPath('{app}'), appL10n.pluginsHuaweiBatteryStep],
    ),
    ({'oppo'}, appL10n.brandOppoOs, [appL10n.pluginsOppoBatteryPath('{app}'), appL10n.pluginsOppoBatteryStep]),
    (
      {'samsung'},
      appL10n.brandSamsungOs,
      [appL10n.pluginsSamsungBatteryPath('{app}'), appL10n.pluginsSamsungBatteryStep],
    ),
  ];

  Widget _androidProtectionSection(BackgroundProtection protection, {required bool readFailed}) {
    final l10n = context.l10n;
    final servicesOff = protection.error == 'android_background_location_services_disabled';
    final locationIssue = switch ((protection.locationEnabled, servicesOff, protection.locationAuthorization)) {
      (true, true, _) => l10n.backgroundProtectionLocationServicesOff,
      (true, false, 'notDetermined') => l10n.androidBackgroundProtectionNeedsLocation,
      (true, false, 'authorizedWhenInUse') => l10n.androidBackgroundProtectionNeedsAlways,
      _ => null,
    };
    final issues = [?locationIssue, if (protection.hasError && !servicesOff) l10n.backgroundProtectionUnavailable];
    final issue = issues.isEmpty ? null : issues.join(' · ');
    final canOpenSettings = !readFailed && locationIssue != null && !_updating;
    return SettingsSection(
      title: l10n.androidBackgroundProtectionTitle,
      footer: Text(l10n.backgroundProtectionDescription),
      children: [
        ..._audioAndLocationSwitches(protection, android: true),
        SettingsTile(
          key: const ValueKey('background-protection-status'),
          title: l10n.backgroundProtectionStatus,
          subtitle: readFailed ? l10n.backgroundProtectionUnavailable : _audioAndLocationStatus(protection, issue),
          chevron: canOpenSettings,
          onTap: canOpenSettings ? () => unawaited(_openProtectionSettings()) : null,
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final protection = ref.watch(operatingSystemProvider) == 'android'
        ? ref.watch(backgroundProtectionProvider)
        : const AsyncData<BackgroundProtection?>(null);
    final actual = protection.value;
    final exempt = ref.watch(batteryExemptProvider).value;
    final settings = ref.watch(backgroundSettingsProvider).value;
    final app = settings?.label ?? AppInfo.name;
    final vendor = settings?.vendor;
    final mine = _switches[vendor];
    String named(String text) => text.replaceAll('{app}', app);
    return AppPage.list(
      title: l10n.pluginsBackgroundTitle,
      subtitle: Text(l10n.pluginsBackgroundDescription),
      children: [
        if (mine != null)
          SettingsSection(
            title: mine.name,
            children: [
              SettingsTile(
                title: mine.key,
                subtitle: named(mine.path),
                chevron: true,
                onTap: () => unawaited(ref.read(runtimeBridgeProvider).openBackgroundSettings()),
              ),
            ],
          ),
        if (exempt != null)
          SettingsSection(
            title: l10n.pluginsSystem,
            children: [
              SettingsTile(
                title: l10n.pluginsSystemBatteryOptimization,
                value: Text(
                  exempt ? l10n.pluginsTurnedOff : l10n.pluginsNotTurnedOff,
                  style: TextStyle(color: exempt ? null : DshColors.of(context).warning),
                ),
                onTap: exempt
                    ? null
                    : () async {
                        await ref.read(runtimeBridgeProvider).requestBatteryExempt();
                        if (mounted) ref.invalidate(batteryExemptProvider);
                      },
              ),
            ],
          ),
        if (actual != null && actual.supported) _androidProtectionSection(actual, readFailed: protection.hasError),
        if (ref.watch(operatingSystemProvider) == 'android') const _RemoteBackgroundSection(location: true),
        SettingsSection(
          title: l10n.pluginsStayOnline,
          children: [
            _Step(index: 1, text: l10n.pluginsKeepEngineNotification),
            _Step(index: 2, text: l10n.pluginsLockInRecents(app)),
          ],
        ),
        SettingsSection(
          title: mine == null ? l10n.pluginsPhoneBrands : l10n.pluginsOtherBrands,
          children: [
            for (final (keys, label, steps) in _vendors)
              if (!keys.contains(vendor)) _VendorRow(vendor: label, steps: [for (final s in steps) named(s)]),
          ],
        ),
      ],
    );
  }
}

abstract class _ProtectionPageState<T extends ConsumerStatefulWidget> extends ConsumerState<T> {
  bool _updating = false;

  Future<void> _setProtection({bool? audioEnabled, bool? locationEnabled, bool? taskEnabled}) async {
    if (_updating) return;
    setState(() => _updating = true);
    var failed = false;
    try {
      final result = await ref
          .read(runtimeBridgeProvider)
          .setBackgroundProtection(
            audioEnabled: audioEnabled,
            locationEnabled: locationEnabled,
            taskEnabled: taskEnabled,
          );
      failed = result == null || !result.supported;
    } catch (_) {
      failed = true;
    }
    if (!mounted) return;
    try {
      final actual = await ref.refresh(backgroundProtectionProvider.future);
      failed =
          failed ||
          actual == null ||
          !actual.supported ||
          (audioEnabled != null && actual.audioEnabled != audioEnabled) ||
          (locationEnabled != null && actual.locationEnabled != locationEnabled) ||
          (taskEnabled != null && actual.taskEnabled != taskEnabled);
    } catch (_) {
      failed = true;
    }
    if (!mounted) return;
    setState(() => _updating = false);
    if (failed) showBriefNotice(context, context.l10n.backgroundProtectionUpdateFailed);
  }

  Future<void> _openProtectionSettings() async {
    final opened = await ref.read(runtimeBridgeProvider).openBackgroundProtectionSettings();
    if (!mounted) return;
    ref.invalidate(backgroundProtectionProvider);
    if (!opened) showBriefNotice(context, context.l10n.accessOpenFailed);
  }

  String _audioAndLocationStatus(BackgroundProtection protection, String? issue) {
    final l10n = context.l10n;
    final active = switch ((protection.audioActive, protection.locationActive)) {
      (true, true) => l10n.backgroundProtectionBothActive,
      (true, false) => l10n.backgroundProtectionAudioActive,
      (false, true) => l10n.backgroundProtectionLocationActive,
      _ => null,
    };
    if (issue != null) return active == null ? issue : '$active · $issue';
    return active ??
        (protection.audioEnabled || protection.locationEnabled
            ? l10n.backgroundProtectionReady
            : l10n.backgroundProtectionOff);
  }

  List<Widget> _audioAndLocationSwitches(BackgroundProtection protection, {bool android = false}) {
    final l10n = context.l10n;
    return [
      SettingsSwitchTile(
        key: const ValueKey('background-protection-audio'),
        title: l10n.backgroundProtectionAudio,
        subtitle: android ? l10n.androidBackgroundProtectionAudioHint : l10n.backgroundProtectionAudioHint,
        value: protection.audioEnabled,
        onChanged: _updating ? null : (value) => unawaited(_setProtection(audioEnabled: value)),
      ),
      SettingsSwitchTile(
        key: const ValueKey('background-protection-location'),
        title: l10n.backgroundProtectionLocation,
        subtitle: android ? l10n.androidBackgroundProtectionLocationHint : l10n.backgroundProtectionLocationHint,
        value: protection.locationEnabled,
        onChanged: _updating ? null : (value) => unawaited(_setProtection(locationEnabled: value)),
      ),
    ];
  }
}

class _RemoteBackgroundSection extends ConsumerWidget {
  const _RemoteBackgroundSection({this.location = false});

  final bool location;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final options = ref.watch(remoteBackgroundOptionsProvider).value;
    return SettingsSection(
      title: l10n.remoteBackgroundProtectionTitle,
      children: [
        SettingsSwitchTile(
          key: const ValueKey('remote-background-audio'),
          title: l10n.backgroundProtectionAudio,
          subtitle: l10n.remoteBackgroundAudioHint,
          value: options?.audio ?? false,
          onChanged: options == null
              ? null
              : (value) => _set(context, () => ref.read(remoteBackgroundOptionsProvider.notifier).setAudio(value)),
        ),
        if (location)
          SettingsSwitchTile(
            key: const ValueKey('remote-background-location'),
            title: l10n.backgroundProtectionLocation,
            subtitle: l10n.remoteBackgroundLocationHint,
            value: options?.location ?? false,
            onChanged: options == null
                ? null
                : (value) => _set(context, () async {
                    if (value && !await requestRemoteBackgroundLocation()) {
                      if (context.mounted) showBriefNotice(context, l10n.remoteBackgroundLocationPermission);
                      return;
                    }
                    if (context.mounted) await ref.read(remoteBackgroundOptionsProvider.notifier).setLocation(value);
                  }),
          ),
      ],
    );
  }

  Future<void> _set(BuildContext context, Future<void> Function() change) async {
    try {
      await change();
    } catch (_) {
      if (context.mounted) showBriefNotice(context, context.l10n.backgroundProtectionUpdateFailed);
    }
  }
}

class _Step extends StatelessWidget {
  const _Step({required this.index, required this.text});

  final int index;
  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: SettingsMetrics.rowHeight),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(SettingsMetrics.inset, 8, SettingsMetrics.inset, 8),
        child: Row(
          children: [
            SizedBox.square(
              dimension: SettingsMetrics.icon,
              child: Center(
                child: DecoratedBox(
                  decoration: ShapeDecoration(color: scheme.primaryContainer, shape: const CircleBorder()),
                  child: SizedBox.square(
                    dimension: 24,
                    child: Center(
                      child: Text(
                        '$index',
                        style: AppType.tabular(theme.textTheme.labelMedium!.copyWith(color: scheme.onPrimaryContainer)),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(width: SettingsMetrics.iconGap),
            Expanded(child: Text(text, style: settingsTitleStyle(context))),
          ],
        ),
      ),
    );
  }
}

class _VendorRow extends StatefulWidget {
  const _VendorRow({required this.vendor, required this.steps});

  final String vendor;
  final List<String> steps;

  @override
  State<_VendorRow> createState() => _VendorRowState();
}

class _VendorRowState extends State<_VendorRow> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final duration = AppMotion.of(context, AppMotion.standard);
    final steps = Padding(
      padding: const EdgeInsets.fromLTRB(SettingsMetrics.inset, 0, SettingsMetrics.inset, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final step in widget.steps)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(step, style: theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant)),
            ),
        ],
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          expanded: _open,
          child: InkWell(
            onTap: () => setState(() => _open = !_open),
            splashFactory: rowSplash(context),
            highlightColor: scheme.onSurface.withValues(alpha: 0.05),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: SettingsMetrics.rowHeight),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(SettingsMetrics.inset, 6, SettingsMetrics.inset, 6),
                child: Row(
                  children: [
                    Expanded(child: Text(widget.vendor, style: settingsTitleStyle(context))),
                    const SizedBox(width: 12),
                    RowExpandArrow(open: _open),
                  ],
                ),
              ),
            ),
          ),
        ),
        if (duration == Duration.zero)
          _open ? steps : const SizedBox.shrink()
        else
          SmoothSize(
            duration: duration,
            curve: AppMotion.collapseCurve,
            alignment: Alignment.topCenter,
            child: AnimatedOpacity(
              opacity: _open ? 1 : 0,
              duration: duration,
              child: _open ? steps : const SizedBox(width: double.infinity),
            ),
          ),
      ],
    );
  }
}
