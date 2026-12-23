import 'package:flutter/material.dart';

import '../../desktop/platform.dart';

const kBriefNoticeDuration = Duration(milliseconds: 1000);

const kBriefNoticeMaxDuration = Duration(milliseconds: 2000);

Duration briefNoticeDuration(String text) {
  var units = 0;
  for (final rune in text.runes) {
    units += rune >= 0x2E80 ? 2 : 1;
  }
  final ms = (700 + units * 30).clamp(kBriefNoticeDuration.inMilliseconds, kBriefNoticeMaxDuration.inMilliseconds);
  return Duration(milliseconds: ms);
}

SnackBar briefNoticeBar(String text, {EdgeInsetsGeometry? margin}) => SnackBar(
  content: Builder(
    builder: (context) => GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => ScaffoldMessenger.of(context).removeCurrentSnackBar(reason: SnackBarClosedReason.dismiss),
      child: Padding(
        padding: isDesktop ? EdgeInsets.zero : const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        child: Text(text),
      ),
    ),
  ),
  padding: EdgeInsets.zero,
  duration: briefNoticeDuration(text),
  margin: margin,
);

extension BriefNotice on ScaffoldMessengerState {
  void showBriefNotice(String text) {
    removeCurrentSnackBar();
    showSnackBar(briefNoticeBar(text));
  }

  ScaffoldFeatureController<SnackBar, SnackBarClosedReason> showUndoNotice(
    String text, {
    required String undoLabel,
    required VoidCallback onUndo,
    required Duration window,
  }) {
    clearSnackBars();
    removeCurrentSnackBar();
    return showSnackBar(
      SnackBar(
        content: Text(text),
        duration: window,
        persist: false,
        action: SnackBarAction(label: undoLabel, onPressed: onUndo),
      ),
    );
  }
}

void showBriefNotice(BuildContext context, String text) => ScaffoldMessenger.maybeOf(context)?.showBriefNotice(text);
