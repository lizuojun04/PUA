import 'dart:async';

import 'package:flutter/foundation.dart' show immutable;
import 'package:flutter/services.dart' show TextEditingValue, TextSelection;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../l10n/l10n.dart';
import 'phone_skill_use.dart';

String get composerInsertedText => appL10n.stateComposerInserted;

@immutable
class ComposerInsert {
  const ComposerInsert({required this.token, required this.sessionId, this.skill}) : phoneSkill = null;

  const ComposerInsert.skill(String name, {required this.sessionId}) : token = '/$name', skill = name, phoneSkill = null;

  ComposerInsert.phoneRoute(PreparedPhoneSkill prepared)
      : token = '', sessionId = prepared.origin.sessionId, skill = null, phoneSkill = prepared;

  final PreparedPhoneSkill? phoneSkill;

  final String token;

  final String? sessionId;

  final String? skill;

  @override
  bool operator ==(Object other) =>
      other is ComposerInsert && other.token == token && other.sessionId == sessionId && other.skill == skill && identical(other.phoneSkill, phoneSkill);

  @override
  int get hashCode => Object.hash(token, sessionId, skill, phoneSkill);

  @override
  String toString() => 'ComposerInsert($token → ${sessionId ?? 'new'})';
}

class ComposerInsertController extends Notifier<ComposerInsert?> {
  PreparedPhoneSkill? _awaitingConsumer;
  @override
  ComposerInsert? build() {
    ref.onDispose(() {
      final pending = _awaitingConsumer;
      _awaitingConsumer = null;
      if (pending != null) unawaited(pending.discard());
    });
    return null;
  }

  void request(ComposerInsert insert) {
    final old = _awaitingConsumer;
    if (old != null && !identical(old, insert.phoneSkill)) unawaited(old.discard());
    _awaitingConsumer = insert.phoneSkill;
    state = insert;
  }

  ComposerInsert? take() {
    final insert = state;
    _awaitingConsumer = null;
    state = null;
    return insert;
  }
}

final composerInsertProvider = NotifierProvider<ComposerInsertController, ComposerInsert?>(
  ComposerInsertController.new,
);

TextEditingValue insertComposerToken(TextEditingValue value, String token) {
  final text = value.text;
  final existing = _wordIndex(text, token);
  if (existing != null) {
    var end = existing + token.length;
    if (end < text.length && _isSpace(text, end)) end++;
    return TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: end),
    );
  }
  final selection = value.selection;
  final at = selection.isValid ? selection.end.clamp(0, text.length) : text.length;
  final before = at > 0 && !_isSpace(text, at - 1) ? ' ' : '';
  final spaceAfter = at < text.length && _isSpace(text, at);
  final insert = '$before$token${spaceAfter ? '' : ' '}';
  return TextEditingValue(
    text: text.replaceRange(at, at, insert),
    selection: TextSelection.collapsed(offset: at + insert.length + (spaceAfter ? 1 : 0)),
  );
}

final _space = RegExp(r'\s');

bool _isSpace(String text, int index) => _space.hasMatch(text[index]);

int? _wordIndex(String text, String token) {
  if (token.isEmpty) return null;
  var from = 0;
  while (true) {
    final i = text.indexOf(token, from);
    if (i < 0) return null;
    final end = i + token.length;
    final startsWord = i == 0 || _isSpace(text, i - 1);
    final endsWord = end == text.length || _isSpace(text, end);
    if (startsWord && endsWord) return i;
    from = i + 1;
  }
}
