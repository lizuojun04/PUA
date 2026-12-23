import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../clipboard/binary_text.dart';
import 'attachments.dart';

class ChatDraft {
  const ChatDraft({this.text = '', this.attachments = const [], required this.updatedAt});

  final String text;
  final List<DraftAttachment> attachments;
  final DateTime updatedAt;
}

class DraftState {
  const DraftState({this.drafts = const {}, this.loaded = false});

  final Map<String, ChatDraft> drafts;

  final bool loaded;
}

class DraftStore extends Notifier<DraftState> {
  static const preferenceKey = 'chat_drafts_v1';
  static const limit = 30;

  Timer? _write;
  final _forgotten = <String>{};
  Future<void>? _restored;
  Set<String>? _editedBeforeRestore = {};

  @override
  DraftState build() {
    ref.onDispose(() => _write?.cancel());
    _restored = _restore();
    return const DraftState();
  }

  Future<void> _restore() async {
    final restored = <String, ChatDraft>{};
    var readable = false;
    try {
      final prefs = await SharedPreferences.getInstance();
      readable = true;
      final raw = prefs.getString(preferenceKey);
      if (raw != null) {
        for (final MapEntry(:key, :value) in (jsonDecode(raw) as Map).entries) {
          var text = value['t'] as String;
          if (looksLikeBytes(text)) text = typedBeforeBytes(text);
          if (text.isEmpty) continue;
          restored[key as String] = ChatDraft(
            text: text,
            updatedAt: DateTime.fromMillisecondsSinceEpoch(value['at'] as int),
          );
        }
      }
    } catch (_) {
    }
    if (!ref.mounted) return;
    if (readable) {
      _editedBeforeRestore?.forEach(restored.remove);
      _editedBeforeRestore = null;
    } else {
      _restored = null;
    }
    state = DraftState(
      drafts: _latest({...restored, ...state.drafts}..removeWhere((key, _) => _forgotten.contains(key))),
      loaded: true,
    );
  }

  Map<String, ChatDraft> _latest(Map<String, ChatDraft> drafts) {
    final entries = drafts.entries.toList()..sort((a, b) => b.value.updatedAt.compareTo(a.value.updatedAt));
    return Map.unmodifiable(Map.fromEntries(entries.take(limit)));
  }

  void save(String key, String text, List<DraftAttachment> attachments) {
    if (_forgotten.contains(key)) return;
    final current = state.drafts[key];
    if ((current?.text ?? '') == text && listEquals(current?.attachments ?? const [], attachments)) {
      return;
    }
    _editedBeforeRestore?.add(key);
    final next = {...state.drafts};
    if (text.isEmpty && attachments.isEmpty) {
      next.remove(key);
    } else {
      next[key] = ChatDraft(text: text, attachments: List.unmodifiable(attachments), updatedAt: DateTime.now());
    }
    state = DraftState(drafts: _latest(next), loaded: state.loaded);
    _write?.cancel();
    _write = Timer(const Duration(milliseconds: 400), () => unawaited(flush()));
  }

  void clear(String key) => save(key, '', const []);

  void forget(String key) {
    _forgotten.add(key);
    state = DraftState(drafts: Map.unmodifiable({...state.drafts}..remove(key)), loaded: state.loaded);
    _write?.cancel();
    _write = Timer(const Duration(milliseconds: 400), () => unawaited(flush()));
  }

  Future<void> flush() async {
    _write?.cancel();
    _write = null;
    await _restored;
    if (_restored == null) {
      if (!ref.mounted) return;
      state = DraftState(drafts: state.drafts, loaded: false);
      _restored = _restore();
    }
    await _restored;
    if (!ref.mounted || _editedBeforeRestore != null) return;
    final json = jsonEncode({
      for (final MapEntry(:key, :value) in state.drafts.entries)
        if (value.text.isNotEmpty) key: {'t': value.text, 'at': value.updatedAt.millisecondsSinceEpoch},
    });
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(preferenceKey, json);
    } catch (_) {}
  }
}

final draftStoreProvider = NotifierProvider<DraftStore, DraftState>(DraftStore.new);
