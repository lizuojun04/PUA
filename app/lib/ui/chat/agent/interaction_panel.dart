import 'dart:async';
import 'dart:convert';

import 'package:dsh_client/dsh_client.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import 'panel_voice.dart';

import '../../theme/app_icons.dart';
import '../render/markdown_body.dart';

class InteractionPanel extends StatefulWidget {
  const InteractionPanel({super.key, required this.session});
  final AgentPanelSession session;

  @override
  State<InteractionPanel> createState() => _InteractionPanelState();
}

class _InteractionPanelState extends State<InteractionPanel> {
  Map? _schema;
  Object? _error;
  bool _busy = true;
  final _values = <String, dynamic>{};
  GlobalKey<FormState> _form = GlobalKey();

  @override
  void initState() {
    super.initState();
    unawaited(_request());
  }

  @override
  void dispose() {
    unawaited(widget.session.close());
    super.dispose();
  }

  Future<void> _request([Map? action]) async {
    if (action != null) {
      if (_busy || !_form.currentState!.validate()) return;
      if (action['confirm'] case final String question) {
        final ok = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            content: Text(question),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: Text(MaterialLocalizations.of(context).cancelButtonLabel),
              ),
              FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(action['label'] as String)),
            ],
          ),
        );
        if (!mounted || ok != true) return;
      }
      setState(() => _busy = true);
    }
    try {
      final result = await widget.session.request(
        action: action?['id'] as String?,
        values: action == null ? null : _values,
      );
      if (!mounted) return;
      if (result['closed'] == true) {
        Navigator.pop(context, result['notice'] as String?);
        return;
      }
      final schema = result['schema'] as Map;
      _values.clear();
      for (final c in (schema['components'] as List).cast<Map>()) {
        if (c['id'] case final String id) _values[id] = c['value'];
      }
      setState(() {
        _form = GlobalKey();
        _schema = schema;
        _busy = false;
      });
    } catch (error) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = error;
        });
      }
    }
  }

  Widget _component(Map c) {
    final label = c['label'] as String;
    final id = c['id'] as String?;
    if (id != null) {
      switch (c['type']) {
        case 'toggle':
          return SwitchListTile(
            title: Text(label),
            value: _values[id] as bool,
            onChanged: (v) => setState(() => _values[id] = v),
          );
        case 'select':
          return DropdownButtonFormField<String>(
            isExpanded: true,
            decoration: InputDecoration(labelText: label),
            initialValue: _values[id] as String,
            items: [for (final v in (c['options'] as List).cast<String>()) DropdownMenuItem(value: v, child: Text(v))],
            onChanged: (v) => _values[id] = v,
          );
        case 'input':
          return TextFormField(
            initialValue: _values[id] as String,
            obscureText: c['secret'] == true,
            maxLines: c['secret'] == true ? 1 : null,
            decoration: InputDecoration(labelText: label),
            validator: (v) => c['required'] == true && (v == null || v.trim().isEmpty) ? '$label *' : null,
            onChanged: (v) => _values[id] = v,
          );
      }
    }
    final text = c['text'] as String? ?? '';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (label.isNotEmpty) Text(label, style: Theme.of(context).textTheme.titleMedium),
        switch (c['type']) {
          'markdown' => MarkdownBody(text: text),
          'file' => OutlinedButton(
            onPressed: () async {
              try {
                await FilePicker.saveFile(
                  fileName: 'resource.bin',
                  bytes: base64Decode(text),
                  mimeType: c['mime'] as String,
                );
              } catch (error) {
                if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(error.toString())));
              }
            },
            child: Text('Save file · ${c['mime']}'),
          ),
          'image' => Image.memory(
            base64Decode(text),
            fit: BoxFit.contain,
            errorBuilder: (_, _, _) => const Icon(AppIcons.imageBroken),
          ),
          'diff' => SelectableText(text, style: const TextStyle(fontFamily: 'monospace')),
          'progress' => LinearProgressIndicator(value: (c['value'] as num).toDouble()),
          'table' => SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: DataTable(
              columns: [for (final col in (c['columns'] as List).cast<String>()) DataColumn(label: Text(col))],
              rows: [
                for (final row in (c['rows'] as List).cast<List>())
                  DataRow(cells: [for (final v in row.cast<String>()) DataCell(SelectableText(v))]),
              ],
            ),
          ),
          _ => SelectableText(text),
        },
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final schema = _schema;
    return Scaffold(
      appBar: AppBar(title: Text(schema?['title'] as String? ?? '')),
      body: SafeArea(
        child: _error != null
            ? Center(child: SelectableText(_error.toString()))
            : schema == null
            ? const Center(child: CircularProgressIndicator())
            : Form(
                key: _form,
                child: AbsorbPointer(
                  absorbing: _busy,
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(20),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (final c in (schema['components'] as List).cast<Map>())
                          Padding(padding: const EdgeInsets.only(bottom: 16), child: _component(c)),
                        if (schema['voice'] == true) PanelVoice(session: widget.session),
                        if (_busy) const LinearProgressIndicator(),
                        Wrap(
                          spacing: 12,
                          runSpacing: 8,
                          children: [
                            for (final a in (schema['actions'] as List).cast<Map>())
                              FilledButton.tonal(
                                onPressed: _busy || a['disabled'] == true ? null : () => _request(a),
                                child: Text(a['label'] as String),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
      ),
    );
  }
}
