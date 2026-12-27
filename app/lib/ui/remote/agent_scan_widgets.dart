import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../desktop/platform.dart';
import '../../feel/feel.dart';
import '../../l10n/l10n.dart';
import '../../state/agent_backend_state.dart';
import '../common/app_sheet.dart';
import '../common/list_page_row.dart';
import '../common/sheet_title_bar.dart';
import '../features/feature_widgets.dart';
import '../providers/provider_widgets.dart' show FormFieldBlock, FormFieldLabel;
import '../shell/page_frame.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';

String truncateCliPath(String path, {int maxChars = 48}) {
  final trimmed = path.trim();
  if (trimmed.length <= maxChars || maxChars < 12) return trimmed;
  final sep = trimmed.contains('\\') ? '\\' : '/';
  final parts = trimmed.split(sep);
  if (parts.length >= 4) {
    final head = parts.take(2).join(sep);
    final tail = parts.length >= 3 ? parts.sublist(parts.length - 2).join(sep) : parts.last;
    final candidate = '$head$sep…$sep$tail';
    if (candidate.length <= maxChars) return candidate;
  }
  final keepTail = (maxChars * 0.58).round();
  final keepHead = maxChars - keepTail - 1;
  return '${trimmed.substring(0, keepHead)}…${trimmed.substring(trimmed.length - keepTail)}';
}

String? agentSourceLabel(L10n l10n, String? source) => switch (source?.trim().toLowerCase()) {
  null || '' || 'other' => null,
  'override' => l10n.agentScanSourceOverride,
  'env' => l10n.agentScanSourceEnv,
  'path' => 'PATH',
  'native' => l10n.agentScanSourceNative,
  'local-bin' => '~/.local/bin',
  'npm' => 'npm',
  'pnpm' => 'pnpm',
  'yarn' => 'yarn',
  'bun' => 'bun',
  'volta' => 'Volta',
  'fnm' => 'fnm',
  'nvm' => 'nvm',
  'mise' => 'mise',
  'asdf' => 'asdf',
  'scoop' => 'Scoop',
  'winget' => 'WinGet',
  'choco' => 'Chocolatey',
  'homebrew' => 'Homebrew',
  'cargo' => 'Cargo',
  'deno' => 'Deno',
  final other => other,
};

class AgentRescanAction extends ConsumerWidget {
  const AgentRescanAction({super.key, this.buttonKey});

  final Key? buttonKey;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final rescanning = ref.watch(agentBackendsScanProvider.select((s) => s.isRescanning));
    return GlassIconButton(
      key: buttonKey,
      icon: AppIcons.refresh,
      tooltip: rescanning ? l10n.agentScanRescanning : l10n.agentScanRescan,
      glyph: rescanning
          ? SizedBox.square(
              dimension: 18,
              child: CircularProgressIndicator(strokeWidth: 2, color: Theme.of(context).colorScheme.onSurfaceVariant),
            )
          : null,
      onPressed: rescanning
          ? null
          : () {
              Feel.tick();
              unawaited(ref.read(agentBackendsScanProvider.notifier).rescan());
            },
    );
  }
}

class AgentCliDetailsSection extends ConsumerWidget {
  const AgentCliDetailsSection({super.key, required this.backend, required this.allowOverride});

  final AgentBackendInfo backend;
  final bool allowOverride;

  void _copyPath(BuildContext context, String path) {
    Feel.tick();
    unawaited(Clipboard.setData(ClipboardData(text: path)));
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(context.l10n.commonCopied)));
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final colors = DshColors.of(context);
    final path = backend.executablePath;
    final source = agentSourceLabel(l10n, backend.source);
    final hasAny = path != null || allowOverride;
    if (!hasAny) return const SizedBox.shrink();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ListPageCard(
          title: l10n.agentScanCliGroup,
          children: [
            if (path != null)
              Tooltip(
                message: path,
                child: ListPageRow(
                  key: const ValueKey('agent-cli-path-row'),
                  icon: AppIcons.terminal,
                  title: l10n.agentScanExecutablePath,
                  subtitle: truncateCliPath(path),
                  subtitleMaxLines: 2,
                  meta: source,
                  trailing: Icon(AppIcons.copy, size: 16, color: colors.textTertiary),
                  chevron: false,
                  onTap: () => _copyPath(context, path),
                ),
              ),
            if (allowOverride)
              ListPageRow(
                key: const ValueKey('agent-custom-cli-path-row'),
                icon: AppIcons.enterPath,
                title: l10n.agentScanCustomPath,
                subtitle: backend.overridePath != null
                    ? truncateCliPath(backend.overridePath!)
                    : l10n.agentScanAutoDetect,
                onTap: () => unawaited(showCustomCliPathSheet(context, ref, backend)),
              ),
          ],
        ),
        if (backend.offPath) FeatureNote(l10n.agentScanOffPathHint),
      ],
    );
  }
}

Future<void> showCustomCliPathSheet(BuildContext context, WidgetRef ref, AgentBackendInfo backend) async {
  await showAppSheet<void>(
    context,
    dismissal: SheetDismissal.button,
    isScrollControlled: true,
    builder: (_) => _CustomCliPathSheet(backend: backend),
  );
}

class _CustomCliPathSheet extends ConsumerStatefulWidget {
  const _CustomCliPathSheet({required this.backend});

  final AgentBackendInfo backend;

  @override
  ConsumerState<_CustomCliPathSheet> createState() => _CustomCliPathSheetState();
}

class _CustomCliPathSheetState extends ConsumerState<_CustomCliPathSheet> {
  late final TextEditingController _controller = TextEditingController(text: widget.backend.overridePath ?? '');
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _browse() async {
    try {
      final picked = await FilePicker.pickFile();
      final path = picked?.path;
      if (path != null && path.isNotEmpty && mounted) {
        _controller.text = path;
        setState(() => _error = null);
      }
    } catch (_) {}
  }

  Future<void> _submit(String? path) async {
    setState(() {
      _saving = true;
      _error = null;
    });
    final trimmed = path?.trim();
    final clear = trimmed == null || trimmed.isEmpty;
    final failure = await ref
        .read(agentBackendsScanProvider.notifier)
        .setBackendPath(widget.backend.id, clear ? null : trimmed);
    if (!mounted) return;
    if (failure != null) {
      setState(() {
        _saving = false;
        _error = failure.isEmpty ? context.l10n.agentBackendDetectFailed : failure;
      });
      return;
    }
    Feel.finished();
    final l10n = context.l10n;
    final messenger = ScaffoldMessenger.maybeOf(context);
    Navigator.of(context).pop();
    messenger?.showSnackBar(SnackBar(content: Text(clear ? l10n.agentScanPathReset : l10n.agentScanPathSaved)));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final colors = DshColors.of(context);
    final hasOverride = widget.backend.overridePath != null && widget.backend.overridePath!.isNotEmpty;

    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SheetTitleBar(l10n.agentScanCustomPath),
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.symmetric(horizontal: SheetTitleBar.inset),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    FormFieldBlock(
                      label: l10n.agentScanExecutablePath,
                      helper: l10n.agentScanCustomPathHint,
                      child: TextField(
                        key: const ValueKey('custom-cli-path-input'),
                        controller: _controller,
                        enabled: !_saving,
                        style: AppType.mono(size: 14, color: scheme.onSurface, height: 1.4),
                        autocorrect: false,
                        smartDashesType: SmartDashesType.disabled,
                        smartQuotesType: SmartQuotesType.disabled,
                        decoration: InputDecoration(
                          hintText: widget.backend.executablePath ?? widget.backend.id,
                          suffixIcon: isDesktop
                              ? IconButton(
                                  key: const ValueKey('custom-cli-path-browse'),
                                  tooltip: l10n.agentScanBrowseFile,
                                  icon: const Icon(AppIcons.folderOpen, size: 18),
                                  onPressed: _saving ? null : () => unawaited(_browse()),
                                )
                              : null,
                        ),
                        onChanged: (_) => setState(() => _error = null),
                        onSubmitted: (_) {
                          if (!_saving) unawaited(_submit(_controller.text));
                        },
                      ),
                    ),
                    if (_error case final error?)
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: FormFieldLabel.indent),
                        child: Semantics(
                          liveRegion: true,
                          child: Text(error, style: theme.textTheme.bodySmall?.copyWith(color: colors.danger)),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(SheetTitleBar.inset, 12, SheetTitleBar.inset, 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 8,
                children: [
                  FilledButton(
                    key: const ValueKey('custom-cli-path-save'),
                    onPressed: _saving ? null : () => unawaited(_submit(_controller.text)),
                    child: Text(_saving ? l10n.agentScanRescanning : l10n.agentScanSaveAndCheck),
                  ),
                  if (hasOverride)
                    TextButton(
                      key: const ValueKey('custom-cli-path-reset'),
                      onPressed: _saving ? null : () => unawaited(_submit(null)),
                      child: Text(l10n.agentScanResetAuto),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
