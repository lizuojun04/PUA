import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

bool snackBarOnTop(WidgetTester tester, String text) {
  final result = HitTestResult();
  tester.binding.hitTestInView(result, tester.getCenter(find.text(text)), tester.view.viewId);
  final bar = tester.renderObject(find.byType(SnackBar));
  final first = result.path.map((entry) => entry.target).whereType<RenderObject>().firstOrNull;
  for (RenderObject? node = first; node != null; node = node.parent) {
    if (identical(node, bar)) return true;
  }
  return false;
}
