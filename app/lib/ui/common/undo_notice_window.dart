import 'dart:async';

import 'package:flutter/material.dart';

final _windows = Expando<_UndoWindow>('archive and plugin undo window');

class _UndoWindow {
  int intent = 0;
  UndoNoticeLease? current;
}

class UndoNoticeIntent {
  UndoNoticeIntent._(this._window, this._serial);
  final _UndoWindow _window;
  final int _serial;
  int? _claimedSerial;
  bool get isCurrent => _window.intent == (_claimedSerial ?? _serial);

  UndoNoticeLease? claim({
    required Object identity,
    required bool Function() canUndo,
    required bool Function() cancel,
    required bool Function() commit,
    required Future<void> windowClosed,
  }) {
    final current = _window.current;
    if (current != null && identical(current.identity, identity) && current.canUndo() && canUndo()) return current;
    if (!isCurrent || !canUndo()) {
      if (canUndo()) cancel();
      return null;
    }
    final old = _window.current;
    final lease = UndoNoticeLease._(this, identity, canUndo, cancel, commit, windowClosed);
    _claimedSerial = ++_window.intent;
    _window.current = lease;
    if (old != null && old.canUndo()) lease.replacedPrevious = old.shown ? old.commit() : old.cancel();
    if (!isCurrent || !identical(_window.current, lease) || !canUndo()) {
      if (canUndo()) cancel();
      if (identical(_window.current, lease)) _window.current = null;
      return null;
    }
    unawaited(windowClosed.then((_) => lease._closed()));
    return lease;
  }
}

class UndoNoticeLease {
  UndoNoticeLease._(this.intent, this.identity, this.canUndo, this.cancel, this.commit, this.windowClosed);
  final UndoNoticeIntent intent;
  final Object identity;
  final bool Function() canUndo;
  final bool Function() cancel;
  final bool Function() commit;
  final Future<void> windowClosed;

  bool replacedPrevious = false;
  VoidCallback? _closeNotice;
  bool get isCurrent => identical(intent._window.current, this);

  bool get shown => _closeNotice != null;

  void attach(ScaffoldMessengerState messenger, ScaffoldFeatureController<SnackBar, SnackBarClosedReason> notice) {
    var open = true;
    unawaited(
      notice.closed.then((_) {
        open = false;
      }),
    );
    _closeNotice = () {
      if (open && messenger.mounted) notice.close();
    };
  }

  void _closed() {
    if (!isCurrent) return;
    _closeNotice?.call();
    intent._window.current = null;
  }
}

UndoNoticeIntent reserveUndoNotice(ScaffoldMessengerState messenger) {
  final window = _windows[messenger] ??= _UndoWindow();
  return UndoNoticeIntent._(window, window.intent);
}

Future<void> publishAfterUndoNotice(
  ScaffoldMessengerState messenger,
  bool Function() owned,
  VoidCallback publish,
) async {
  while (owned()) {
    final window = _windows[messenger];
    final lease = window?.current;
    if (lease == null) {
      publish();
      return;
    }
    await lease.windowClosed;
    if (identical(window?.current, lease)) lease._closed();
  }
}
