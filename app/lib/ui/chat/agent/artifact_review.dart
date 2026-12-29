import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';

import '../../../l10n/l10n.dart';
import '../../theme/app_icons.dart';
import '../render/markdown_body.dart';

class ArtifactReviewPage extends StatefulWidget {
  const ArtifactReviewPage({super.key, required this.session});

  final AgentReviewSession session;

  @override
  State<ArtifactReviewPage> createState() => _ArtifactReviewPageState();
}

class _ArtifactReviewPageState extends State<ArtifactReviewPage> {
  late final StreamSubscription<void> _changes;
  List<AgentArtifact> _items = [];
  AgentArtifact? _item;
  String? _selected;
  Object? _error;
  int _epoch = 0;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _changes = widget.session.changes.listen((_) => _load());
    _load(number: widget.session.number);
  }

  @override
  void dispose() {
    _changes.cancel();
    super.dispose();
  }

  Future<void> _load({String? select, int? number}) async {
    final epoch = ++_epoch;
    setState(() {
      _loading = true;
      _error = null;
      _selected = select ?? _selected;
      _item = null;
    });
    try {
      final items = select == null ? await widget.session.list() : _items;
      if (!mounted || epoch != _epoch) return;
      _items = items;
      if (items.isEmpty) {
        _selected = null;
        return;
      }
      if (number != null && (number < 1 || number > items.length)) {
        _error = context.l10n.reviewMissing;
        return;
      }
      if (number != null) _selected = items[number - 1].id;
      if (!items.any((e) => e.id == _selected)) _selected = items.first.id;
      final item = await widget.session.read(_selected!);
      if (!mounted || epoch != _epoch) return;
      _item = item;
      _items = [for (final entry in items) entry.id == item.id ? item : entry];
    } catch (error) {
      if (mounted && epoch == _epoch) _error = error;
    } finally {
      if (mounted && epoch == _epoch) setState(() => _loading = false);
    }
  }

  String _status(AgentArtifact item) {
    final l = context.l10n;
    final state = switch (item.decision) {
      'approve' => l.reviewApproved,
      'reject' => l.reviewRejected,
      _ => item.requested ? l.reviewRequested : l.reviewAvailable,
    };
    return item.comments == 0 ? state : '$state · ${l.reviewComments} ${item.comments}';
  }

  Future<void> _review(AgentArtifact item, AgentReviewAction action, String label) async {
    final sent = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _SendReview(session: widget.session, item: item, action: action, label: label),
    );
    if (!mounted) return;
    if (sent == true) {
      Navigator.pop(context, true);
    } else if (sent == false) {
      _load();
    }
  }

  Widget _detail(AgentArtifact item) {
    final l = context.l10n;
    return Column(
      children: [
        Expanded(
          child: item.image != null
              ? InteractiveViewer(
                  key: ValueKey(item.id),
                  maxScale: 8,
                  child: Center(child: Image.memory(item.image!, fit: BoxFit.contain)),
                )
              : ListView(
                  key: ValueKey(item.id),
                  padding: const EdgeInsets.all(20),
                  children: [
                    MarkdownBody(text: item.text ?? item.summary ?? ''),
                    if (item.path != null) SelectableText('\n${l.reviewPath}\n${item.path}'),
                  ],
                ),
        ),
        const Divider(height: 1),
        Padding(
          padding: const EdgeInsets.all(12),
          child: Wrap(
            alignment: WrapAlignment.center,
            spacing: 8,
            children: [
              if (item.canDecide && item.decision == null) ...[
                FilledButton.icon(
                  icon: const Icon(AppIcons.selected),
                  label: Text(l.reviewApprove),
                  onPressed: () => _review(item, AgentReviewAction.approve, l.reviewApprove),
                ),
                OutlinedButton.icon(
                  icon: const Icon(AppIcons.close),
                  label: Text(l.reviewReject),
                  style: OutlinedButton.styleFrom(foregroundColor: Theme.of(context).colorScheme.error),
                  onPressed: () => _review(item, AgentReviewAction.reject, l.reviewReject),
                ),
              ],
              if (item.canComment)
                TextButton.icon(
                  icon: const Icon(AppIcons.feedback),
                  label: Text(l.reviewComment),
                  onPressed: () => _review(item, AgentReviewAction.comment, l.reviewComment),
                ),
            ],
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final wide = MediaQuery.sizeOf(context).width >= 760;
    final detail = _loading
        ? const Center(child: CircularProgressIndicator())
        : _error != null
        ? Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(20),
              child: Column(
                children: [
                  Text('$_error'),
                  TextButton(onPressed: _load, child: Text(l.commonRetry)),
                ],
              ),
            ),
          )
        : _item == null
        ? Center(child: Text(l.reviewEmpty))
        : _detail(_item!);
    return Scaffold(
      appBar: AppBar(
        title: Text(l.reviewTitle),
        actions: [
          IconButton(
            onPressed: _load,
            icon: const Icon(AppIcons.refresh),
            tooltip: MaterialLocalizations.of(context).refreshIndicatorSemanticLabel,
          ),
        ],
      ),
      body: SafeArea(
        child: Row(
          children: [
            if (wide && _items.isNotEmpty) ...[
              SizedBox(
                width: 260,
                child: ListView(
                  children: [
                    for (final item in _items)
                      ListTile(
                        selected: item.id == _selected,
                        title: Text(item.id),
                        subtitle: Text(_status(item)),
                        selectedTileColor: Theme.of(context).colorScheme.secondaryContainer,
                        onTap: () => _load(select: item.id),
                      ),
                  ],
                ),
              ),
              const VerticalDivider(width: 1),
            ],
            Expanded(
              child: Column(
                children: [
                  if (!wide && _items.isNotEmpty) ...[
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      child: DropdownButton<String>(
                        isExpanded: true,
                        value: _selected,
                        itemHeight: null,
                        underline: const SizedBox.shrink(),
                        items: [
                          for (final item in _items)
                            DropdownMenuItem(
                              value: item.id,
                              child: ListTile(
                                contentPadding: EdgeInsets.zero,
                                title: Text(item.id, overflow: TextOverflow.ellipsis),
                                subtitle: Text(_status(item)),
                              ),
                            ),
                        ],
                        onChanged: (id) => _load(select: id),
                      ),
                    ),
                    const Divider(height: 1),
                  ],
                  Expanded(child: detail),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SendReview extends StatefulWidget {
  const _SendReview({required this.session, required this.item, required this.action, required this.label});

  final AgentReviewSession session;
  final AgentArtifact item;
  final AgentReviewAction action;
  final String label;

  @override
  State<_SendReview> createState() => _SendReviewState();
}

class _SendReviewState extends State<_SendReview> {
  String _comment = '';
  bool _sending = false;
  Object? _error;

  Future<void> _send() async {
    setState(() => _sending = true);
    try {
      await widget.session.send(widget.item, widget.action, _comment);
      if (mounted) Navigator.pop(context, true);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error;
        _sending = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final commentOnly = widget.action == AgentReviewAction.comment;
    return PopScope(
      canPop: !_sending,
      child: AlertDialog(
        scrollable: true,
        title: Text(widget.label),
        content: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(widget.item.id, style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 8),
            Text(
              widget.action == AgentReviewAction.comment && widget.item.commentMessage
                  ? l.reviewMessageNotice
                  : l.reviewNotice,
            ),
            const SizedBox(height: 16),
            TextField(
              autofocus: commentOnly,
              minLines: 2,
              maxLines: 6,
              readOnly: _sending,
              decoration: InputDecoration(labelText: l.reviewNote, border: const OutlineInputBorder()),
              onChanged: (value) => setState(() => _comment = value.trim()),
            ),
            if (_error != null) Text('$_error', style: TextStyle(color: Theme.of(context).colorScheme.error)),
          ],
        ),
        actions: [
          TextButton(
            onPressed: _sending ? null : () => Navigator.pop(context, _error == null ? null : false),
            child: Text(l.commonCancel),
          ),
          FilledButton(
            onPressed: _sending || _error != null || (commentOnly && _comment.isEmpty) ? null : _send,
            child: Text(l.commonSend),
          ),
        ],
      ),
    );
  }
}
