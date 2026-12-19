import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../desktop/platform.dart';
import '../../l10n/l10n.dart';
import '../../state/agent_backend_state.dart';
import '../../state/hosts_state.dart';
import '../common/app_dialog.dart';
import '../theme/app_icons.dart';
import 'workspace_switcher.dart';
import 'workspaces_page.dart';

Future<void> pickAgentFolder(BuildContext context, WidgetRef ref) async {
  final host = ref.read(activeHostProvider);
  if (!isDesktop || !host.isThisComputer) {
    return showWorkspaceSheet(
      context,
      onManage: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const WorkspacesPage())),
    );
  }
  final path = await showAppDialog<String>(
    context: context,
    builder: (_) => _DirectoryDialog(initial: ref.read(agentNewChatCwdProvider)),
  );
  if (path != null && context.mounted && ref.read(activeHostProvider) == host) {
    ref.read(desktopFolderProvider.notifier).select(path.isEmpty ? null : path);
  }
}

class _DirectoryDialog extends StatefulWidget {
  const _DirectoryDialog({this.initial});
  final String? initial;
  @override
  State<_DirectoryDialog> createState() => _DirectoryDialogState();
}

class _DirectoryDialogState extends State<_DirectoryDialog> {
  late final _text = TextEditingController(text: widget.initial);
  bool _invalid = false;
  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _browse() async {
    try {
      final path = await FilePicker.getDirectoryPath(
        dialogTitle: context.l10n.desktopPickFolder,
        initialDirectory: widget.initial,
      );
      if (mounted && path != null) {
        _text.text = path;
        setState(() => _invalid = false);
      }
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
    }
  }

  Future<void> _confirm() async {
    final text = _text.text;
    final home = Platform.environment['HOME'];
    final path = home != null && (text == '~' || text.startsWith('~/')) ? home + text.substring(1) : text;
    final folder = Directory(path);
    final valid = folder.isAbsolute && await folder.exists();
    if (!mounted || text != _text.text) return;
    if (valid) {
      Navigator.of(context).pop(path);
    } else {
      setState(() => _invalid = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return AlertDialog(
      title: Text(l.desktopPickFolder),
      content: SizedBox(
        width: 460,
        child: TextField(
          key: const ValueKey('agent-folder-path'),
          controller: _text,
          autofocus: true,
          onChanged: (_) {
            if (_invalid) setState(() => _invalid = false);
          },
          onSubmitted: (_) => _confirm(),
          decoration: InputDecoration(
            hintText: Platform.environment['HOME'],
            errorText: _invalid ? l.remoteWorkspaceErrInvalidPath : null,
            suffixIcon: IconButton(
              onPressed: _browse,
              icon: const Icon(AppIcons.folder),
              tooltip: l.remoteDirectoryPickerTitle,
            ),
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, ''), child: Text(l.desktopDefaultFolder)),
        TextButton(onPressed: () => Navigator.pop(context), child: Text(l.commonCancel)),
        FilledButton(onPressed: _confirm, child: Text(l.commonConfirm)),
      ],
    );
  }
}
