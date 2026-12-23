import 'dart:convert';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';

import '../../../l10n/l10n.dart';
import '../../theme/app_icons.dart';
import '../../theme/theme.dart';
import '../render/code_block.dart';
import 'dsh_ui_dialect_card.dart';
import 'dsh_ui_model.dart';
import 'dsh_ui_partial.dart';
import 'dsh_ui_reply.dart';
import 'dsh_ui_scope.dart';
import 'dsh_ui_skeleton.dart';
import 'dsh_ui_widgets.dart';
import '../../common/smooth_size.dart';

class DshUiBlock extends StatefulWidget {
  const DshUiBlock({super.key, required this.source, this.streaming = false, this.closed = true});

  final String source;

  final bool streaming;

  final bool closed;

  @override
  State<DshUiBlock> createState() => _DshUiBlockState();
}

class _DshUiBlockState extends State<DshUiBlock> {
  bool _sawStreaming = false;
  DshUiSkeleton? _skeleton;

  int _partialSignature = -1;
  DshUiView? _partialView;
  bool _partialLive = false;
  List<DshUiGhostPart>? _tailParts;
  Widget? _tail;
  Widget? _partialCard;
  DshUiView? _cardView;
  Widget? _cardTail;

  bool _shownPartial = false;

  String _scanned = '';
  DshUiPartial? _scan;

  bool _hasScan = false;

  DshUiPartial? _readPartial(String source) {
    final previous = _scanned;
    _scanned = source;
    if (_hasScan && source.length >= previous.length && source.startsWith(previous)) {
      if (!_brackets.hasMatch(source.substring(previous.length))) return _scan;
    }
    _hasScan = true;
    return _scan = readDshUiPartial(source);
  }

  Widget? _streamingCard(String source) {
    final partial = _readPartial(source);
    if (partial == null) return _partialCard;
    if (partial.signature != _partialSignature) {
      _partialSignature = partial.signature;
      if (_parsePartial(partial) case DshUiParsed(:final view) when view.dialect == null) {
        _partialLive = view.live != null;
        _partialView = view.live == null
            ? view
            : DshUiView(
                root: view.root,
                title: view.title,
                issues: view.issues,
                bytes: view.bytes,
                version: view.version,
              );
      }
    }
    final view = _partialView;
    if (view == null) return null;
    final parts = partial.finished
        ? const <DshUiGhostPart>[]
        : partial.tailStart < 0
        ? const [DshUiGhostPart(DshUiGhost.text)]
        : guessDshUiShape(source.substring(partial.tailStart)).parts;
    if (!listEquals(parts, _tailParts)) {
      _tailParts = parts;
      _tail = parts.isEmpty ? null : DshUiGhostParts(key: const ValueKey('tail'), parts: parts);
    }
    if (_partialCard == null || !identical(_cardView, view) || !identical(_cardTail, _tail)) {
      _cardView = view;
      _cardTail = _tail;
      _partialCard = DshUiCard(
        key: const ValueKey('card'),
        view: view,
        animate: true,
        appear: true,
        liveLook: _partialLive,
        trailing: _tail,
      );
    }
    _shownPartial = true;
    return _partialCard;
  }

  bool _resending = false;
  bool _resent = false;

  Future<void> _resend(DshUiSend send, String text) async {
    if (_resending || _resent) return;
    setState(() => _resending = true);
    var ok = false;
    try {
      ok = await send(text);
    } catch (_) {
      ok = false;
    }
    if (!mounted) return;
    setState(() {
      _resending = false;
      _resent = ok;
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final source = widget.source;
    final Widget child;
    final String key;
    final streamed = !widget.closed && widget.streaming ? _streamingCard(source) : null;
    if (streamed != null) {
      _sawStreaming = true;
      key = 'view';
      child = streamed;
    } else if (!widget.closed && widget.streaming) {
      _sawStreaming = true;
      key = 'skeleton';
      final shape = guessDshUiShape(source);
      final previous = _skeleton;
      child = previous != null && previous.shape.title == shape.title && listEquals(previous.shape.parts, shape.parts)
          ? previous
          : DshUiSkeleton(shape: shape);
    } else if (!widget.closed) {
      key = 'interrupted';
      child = DshUiFallback(source: source, message: l10n.viewUiIncomplete);
    } else {
      switch (parseDshUi(source)) {
        case DshUiParsed(:final view) when view.dialect != null:
          key = 'view';
          child = DshUiDialectCard(key: ValueKey(source), view: view, animate: _sawStreaming);
        case DshUiParsed(:final view):
          key = 'view';
          final scope = DshUiScope.maybeOf(context);
          child = DshUiCard(
            key: _shownPartial ? const ValueKey('card') : ValueKey(source),
            view: view,
            animate: _sawStreaming && !(_shownPartial && view.live != null),
            appear: _shownPartial,
            memoryKey: scope == null ? null : '${scope.sessionId}/${scope.messageId}/$source',
          );
        case DshUiInvalid(dialect: _?):
          key = 'invalid';
          child = DshUiFallback(source: source, message: l10n.viewUiDialectInvalid);
        case DshUiInvalid(:final resendText):
          key = 'invalid';
          final scope = DshUiScope.maybeOf(context);
          final send = scope?.onAskResend;
          final canSend = send != null && scope!.state.canAnswer && !_resent;
          child = DshUiFallback(
            source: source,
            message: l10n.viewUiInvalid,
            busy: _resending,
            onResend: canSend ? () => _resend(send, resendText) : null,
          );
      }
    }
    final duration = AppMotion.of(context, AppMotion.standard);
    _skeleton = child is DshUiSkeleton ? child : null;
    return SmoothSize(
      duration: duration,
      curve: AppMotion.std,
      alignment: Alignment.topCenter,
      child: AnimatedSwitcher(
        duration: duration,
        switchInCurve: AppMotion.enter,
        switchOutCurve: AppMotion.exit,
        layoutBuilder: (current, previous) => Stack(alignment: Alignment.topCenter, children: [...previous, ?current]),
        child: KeyedSubtree(key: ValueKey(key), child: child),
      ),
    );
  }
}

final _brackets = RegExp(r'[{}\[\]]');

DshUiParse? _parsePartial(DshUiPartial partial) {
  try {
    return parseDshUiUncached(jsonEncode(partial.json));
  } on Object {
    return null;
  }
}

class DshUiFallback extends StatelessWidget {
  const DshUiFallback({super.key, required this.source, required this.message, this.onResend, this.busy = false});

  final String source;
  final String message;

  final VoidCallback? onResend;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final dsh = DshColors.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: 32,
          child: Row(
            children: [
              Icon(AppIcons.info, size: 16, color: dsh.textTertiary),
              const SizedBox(width: 8),
              Expanded(
                child: Text(message, style: theme.textTheme.bodySmall?.copyWith(color: dsh.textTertiary)),
              ),
              if (onResend != null || busy)
                TextButton(
                  onPressed: busy ? null : onResend,
                  style: TextButton.styleFrom(
                    minimumSize: const Size(0, 32),
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    shape: const StadiumBorder(),
                  ),
                  child: busy
                      ? SizedBox.square(
                          dimension: 14,
                          child: CircularProgressIndicator(strokeWidth: 2, color: theme.colorScheme.primary),
                        )
                      : Text(l10n.viewUiResend),
                ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        CodeBlock(code: source.trim(), language: 'json'),
      ],
    );
  }
}

String? dshUiReplyChip(String text) => parseDshUiReply(text)?.chipLabel;
