import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../state/connection_state.dart';
import '../../state/hosts_state.dart';
import '../common/app_sheet.dart';
import '../common/sheet_title_bar.dart';
import '../remote/host_status.dart';
import '../remote/host_switcher.dart';
import '../remote/remote_screen.dart';
import '../settings/settings_screen.dart';
import '../settings/settings_widgets.dart';
import '../shell/brand_mark.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';

class WebMarkButton extends StatelessWidget {
  const WebMarkButton({super.key, required this.size, required this.tooltip, required this.label, required this.onTap});

  final double size;

  final String tooltip;

  final String label;

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final mark = size * 0.5 / BrandMark.aspect;
    return Semantics(
      button: true,
      label: label,
      child: Tooltip(
        message: tooltip,
        child: SizedBox.square(
          dimension: size,
          child: GlassSurface(
            tier: GlassTier.chrome,
            circle: true,
            grouped: true,
            onTap: onTap,
            child: Center(
              child: Transform.translate(
                offset: BrandMark.opticalShift(mark),
                child: BrandMark(size: mark, color: scheme.onSurface),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class WebHandleButton extends StatelessWidget {
  const WebHandleButton({super.key, required this.size, required this.onNative});

  final double size;

  final Future<void> Function() onNative;

  static String get tooltip => appL10n.webNativeFeatures;

  @override
  Widget build(BuildContext context) {
    final tooltip = context.l10n.webNativeFeatures;
    return WebMarkButton(
      size: size,
      tooltip: tooltip,
      label: tooltip,
      onTap: () => unawaited(showWebHandleSheet(context, onNative: onNative)),
    );
  }
}

Future<void> showWebHandleSheet(BuildContext context, {required Future<void> Function() onNative}) =>
    showAppSheet<void>(context, builder: (_) => _HandleSheet(onNative: onNative));

class _HandleSheet extends ConsumerWidget {
  const _HandleSheet({required this.onNative});

  final Future<void> Function() onNative;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final host = ref.watch(activeHostProvider);
    final name = ref.watch(hostNameProvider(host)) ?? context.l10n.commonRemoteHost;
    final navigator = Navigator.of(context);
    void push(Widget page) => unawaited(navigator.push(MaterialPageRoute<void>(builder: (_) => page)));
    return SafeArea(
      top: false,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SheetTitleBar('DSH'),
          SheetGroup(
            margin: const EdgeInsets.fromLTRB(SheetTitleBar.inset, 0, SheetTitleBar.inset, 12),
            children: [
              SettingsTile(
                key: const ValueKey('web-handle-native'),
                icon: AppIcons.swap,
                tinted: false,
                title: context.l10n.webSwitchToNative,
                chevron: false,
                onTap: () {
                  navigator.pop();
                  unawaited(onNative());
                },
              ),
              SettingsTile(
                key: const ValueKey('web-handle-settings'),
                icon: AppIcons.settings,
                tinted: false,
                title: context.l10n.webAppSettings,
                onTap: () {
                  navigator.pop();
                  push(const SettingsScreen());
                },
              ),
              SettingsTile(
                key: const ValueKey('web-handle-host'),
                icon: hostKindIcon(host.kind),
                tinted: false,
                title: context.l10n.webSwitchHost,
                value: Text(name),
                onTap: () {
                  navigator.pop();
                  unawaited(showHostSheet(navigator.context, onManage: () => push(const RemoteScreen())));
                },
              ),
            ],
          ),
        ],
      ),
    );
  }
}
