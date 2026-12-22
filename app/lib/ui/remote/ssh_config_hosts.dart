import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../remote/ssh/open_ssh_transport.dart';
import '../common/option_grid.dart';
import '../settings/settings_widgets.dart';
import '../theme/app_icons.dart';

final sshAliasesProvider = FutureProvider.autoDispose<List<String>>((ref) async {
  final home = Platform.environment['HOME'];
  if (home == null) return [];
  return OpenSshTransport.aliases(home);
});

class SshConfigHosts extends ConsumerWidget {
  const SshConfigHosts({super.key, required this.host, required this.onSelected});

  final TextEditingController? host;
  final ValueChanged<String>? onSelected;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final aliases = ref.watch(sshAliasesProvider).value;
    if (aliases == null || aliases.isEmpty) return const SizedBox.shrink();
    final colors = Theme.of(context).colorScheme;
    Widget choices(String? selected) => OptionGrid(
      children: [
        for (final alias in aliases)
          TextButton.icon(
            icon: Icon(alias == selected ? AppIcons.done : AppIcons.sshHost, size: 16),
            label: Text(alias, maxLines: 1, overflow: TextOverflow.ellipsis),
            style: TextButton.styleFrom(
              foregroundColor: alias == selected ? colors.primary : colors.onSurface,
              backgroundColor: alias == selected
                  ? colors.primary.withValues(alpha: .16)
                  : colors.onSurface.withValues(alpha: .06),
            ),
            onPressed: onSelected == null ? null : () => onSelected!(alias),
          ),
      ],
    );
    return SettingsSection(
      title: context.l10n.puaSshConfigHosts,
      children: [
        ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 176),
          child: SingleChildScrollView(
            primary: false,
            padding: const EdgeInsets.all(16),
            child: Align(
              alignment: AlignmentDirectional.centerStart,
              child: host == null
                  ? choices(null)
                  : ValueListenableBuilder(
                      valueListenable: host!,
                      builder: (_, value, _) => choices(value.text.trim()),
                    ),
            ),
          ),
        ),
      ],
    );
  }
}
