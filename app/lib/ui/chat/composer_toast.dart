import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../common/brief_notice.dart';

const composerToastGap = 8.0;

const composerToastActionDuration = Duration(seconds: 4);

typedef ComposerToast = void Function(String message, {String? actionLabel, VoidCallback? onAction});

void showComposerToast(
  BuildContext context,
  String message, {
  required double composerHeight,
  double safeMinimum = 8,
  double gap = composerToastGap,
  String? actionLabel,
  VoidCallback? onAction,
}) {
  final bottom = MediaQuery.paddingOf(context).bottom;
  final content = composerHeight - math.max(bottom, safeMinimum);
  final margin = EdgeInsets.fromLTRB(16, 0, 16, math.max(0.0, content) + safeMinimum + gap);
  ScaffoldMessenger.maybeOf(context)
    ?..removeCurrentSnackBar()
    ..showSnackBar(
      actionLabel == null
          ? briefNoticeBar(message, margin: margin)
          : SnackBar(
              content: Text(message),
              duration: composerToastActionDuration,
              persist: false,
              action: SnackBarAction(label: actionLabel, onPressed: onAction ?? () {}),
              margin: margin,
            ),
    );
}
