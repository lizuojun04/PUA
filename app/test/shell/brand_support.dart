import 'dart:ui' as ui;

import 'package:dsh_app/ui/shell/brand_mark.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

Future<(double, double)> inkBand(WidgetTester tester, TextStyle style, TextScaler scaler, String char) async {
  const k = 8.0;
  final painter = TextPainter(
    text: TextSpan(
      text: char,
      style: style.copyWith(color: const Color(0xFF000000)),
    ),
    textDirection: TextDirection.ltr,
    textScaler: scaler,
  )..layout();
  final w = (painter.width * k).ceil();
  final h = (painter.height * k).ceil();
  final recorder = ui.PictureRecorder();
  painter.paint(Canvas(recorder)..scale(k), Offset.zero);
  painter.dispose();
  final picture = recorder.endRecording();
  final data = await tester.runAsync(() async {
    final image = await picture.toImage(w, h);
    final bytes = await image.toByteData();
    image.dispose();
    return bytes;
  });
  picture.dispose();
  final bytes = data!.buffer.asUint8List();
  bool inked(int y) {
    for (var x = 0; x < w; x++) {
      if (bytes[(y * w + x) * 4 + 3] >= 128) return true;
    }
    return false;
  }

  var top = 0;
  while (top < h && !inked(top)) {
    top++;
  }
  var bottom = h - 1;
  while (bottom > top && !inked(bottom)) {
    bottom--;
  }
  if (top >= h) throw StateError('no ink for $char');
  return (top / k, (bottom + 1) / k);
}

Future<Rect> expectBrandLockup(WidgetTester tester, Finder lockup) async {
  final label = tester.widget<BrandLockup>(lockup).label;
  final glyph = tester.getRect(find.descendant(of: lockup, matching: find.byType(BrandMark)));
  final wordFinder = find.descendant(of: lockup, matching: find.text(label));
  final word = tester.getRect(wordFinder);
  final paragraph = tester.renderObject<RenderParagraph>(wordFinder);
  final style = (paragraph.text as TextSpan).style!;
  final drawn = paragraph.textScaler.scale(style.fontSize!);
  final lowercase = label.contains(RegExp('[a-z]'));
  final (top, bottom) = await inkBand(tester, style, paragraph.textScaler, lowercase ? 'x' : 'H');
  final band = (word.top + top, word.top + bottom);
  final centre = glyph.top + BrandMark.visualCentre.dy * glyph.height;

  expect(
    centre,
    closeTo((band.$1 + band.$2) / 2, drawn * 0.03),
    reason: '「$label」: the glyph\'s visual centre on the ${lowercase ? 'x' : 'cap'}-height centre',
  );
  expect(glyph.height, closeTo(drawn * BrandLockup.glyphScale, 0.01), reason: '「$label」: glyph size');
  expect(glyph.width, closeTo(glyph.height * BrandMark.aspect, 0.01));
  expect(word.left - glyph.right, closeTo(drawn * BrandLockup.gapScale, 0.01), reason: '「$label」: gap');
  return word;
}
