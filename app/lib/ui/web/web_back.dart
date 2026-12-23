import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

enum WebBackOutcome {
  page,

  history,

  leave,

  dropped,
}

abstract final class WebBack {
  static const script = "window.__dshAppBack ? window.__dshAppBack() : 'none'";

  static const answerTimeout = Duration(seconds: 2);

  static bool tookStep(Object? answer) {
    var value = answer;
    if (value is String && value.length >= 2 && value.startsWith('"')) {
      try {
        value = jsonDecode(value);
      } on FormatException {
        return false;
      }
    }
    return value is String && steps.contains(value);
  }

  @visibleForTesting
  static const steps = {'layer', 'popup', 'drawer', 'panel', 'page', 'chat'};
}

class WebBackDispatcher {
  WebBackDispatcher({
    required this.askPage,
    required this.canGoBack,
    required this.goBack,
    required this.leave,
    this.isActive,
    this.answerTimeout = WebBack.answerTimeout,
  });

  final Future<Object?>? Function() askPage;
  final Future<bool> Function() canGoBack;
  final Future<void> Function() goBack;
  final Future<void> Function() leave;

  final bool Function()? isActive;

  final Duration answerTimeout;

  Future<void> _last = Future<void>.value();

  Future<WebBackOutcome> press() {
    final done = _last.then((_) => _step());
    _last = done.then<void>((_) {}, onError: (_) {});
    return done;
  }

  Future<WebBackOutcome> _step() async {
    if (!(isActive?.call() ?? true)) return WebBackOutcome.dropped;
    final asked = askPage();
    if (asked != null) {
      Object? answer;
      try {
        answer = await asked.timeout(answerTimeout);
      } catch (_) {
      }
      if (WebBack.tookStep(answer)) return WebBackOutcome.page;
      if (!(isActive?.call() ?? true)) return WebBackOutcome.dropped;
    }
    var history = false;
    try {
      history = await canGoBack();
    } catch (_) {}
    if (!(isActive?.call() ?? true)) return WebBackOutcome.dropped;
    if (history) {
      await goBack();
      return WebBackOutcome.history;
    }
    await leave();
    return WebBackOutcome.leave;
  }
}
