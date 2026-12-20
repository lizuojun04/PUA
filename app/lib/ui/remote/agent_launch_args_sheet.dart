import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';

import '../../l10n/l10n.dart';
import '../common/app_sheet.dart';
import '../common/sheet_title_bar.dart';
import '../theme/theme.dart';

Future<void> showAgentLaunchArgs(BuildContext context, DshClient client, AgentBackendInfo backend) async {
  await showAppSheet<void>(
    context,
    isScrollControlled: true,
    dismissal: SheetDismissal.button,
    builder: (_) => AgentLaunchArgsSheet(
      label: backend.label,
      request: (args) => client.agentLaunchArgs(backend.id, args: args),
    ),
  );
}

class AgentLaunchArgsSheet extends StatefulWidget {
  const AgentLaunchArgsSheet({super.key, required this.label, required this.request});
  final String label;
  final Future<String> Function(String?) request;

  @override
  State<AgentLaunchArgsSheet> createState() => _AgentLaunchArgsSheetState();
}

class _AgentLaunchArgsSheetState extends State<AgentLaunchArgsSheet> {
  final _controller = TextEditingController();
  bool _loaded = false;
  bool _busy = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _request();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _request() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final value = await widget.request(_loaded ? _controller.text : null);
      if (!mounted) return;
      if (_loaded) {
        Navigator.pop(context);
        return;
      }
      _controller.text = value;
      _loaded = true;
    } on DshException catch (e) {
      _error = e.message;
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom + 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SheetTitleBar('${widget.label} · ${l10n.agentLaunchArgs}'),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: SheetTitleBar.inset),
              child: Column(
                spacing: 12,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(l10n.agentLaunchArgsHint, style: Theme.of(context).textTheme.bodySmall),
                  TextField(
                    controller: _controller,
                    enabled: _loaded && !_busy,
                    minLines: 3,
                    maxLines: 9,
                    style: AppType.mono(size: 14, color: scheme.onSurface, height: 1.4),
                    autocorrect: false,
                    smartDashesType: SmartDashesType.disabled,
                    smartQuotesType: SmartQuotesType.disabled,
                    decoration: InputDecoration(errorText: _error, errorMaxLines: 4),
                  ),
                  if (_busy) const LinearProgressIndicator(),
                  FilledButton(
                    onPressed: _busy ? null : _request,
                    child: Text(_loaded || _busy ? l10n.commonSave : l10n.commonRetry),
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
