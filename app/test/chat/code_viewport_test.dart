import 'package:dsh_app/desktop/platform.dart';
import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/ui/chat/diff_page.dart';
import 'package:dsh_app/ui/chat/render/code_block.dart';
import 'package:dsh_app/ui/chat/render/diff_view.dart';
import 'package:dsh_app/ui/chat/turn_summary.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/harness.dart';

Finder horizontal() =>
    find.byWidgetPredicate((w) => w is SingleChildScrollView && w.scrollDirection == Axis.horizontal);

Future<void> show(WidgetTester tester, Widget block, {double width = 320}) async {
  await tester.pumpWidget(
    testApp(
      Scaffold(
        body: SingleChildScrollView(
          child: SizedBox(width: width, child: block),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(loadTestFonts);
  setUp(() => debugDesktop = true);
  tearDown(() => debugDesktop = false);
  final long = '很长的一行 ${'abcdefgh' * 22}';
  final code = 'first\n$long\n\nlast';
  testWidgets('source preview keeps the gutter fixed and numbers only real lines after wrapping or resizing', (
    tester,
  ) async {
    final source = CodeBlock(code: code, language: 'dart', workspace: true, showLineNumbers: true, firstLineNumber: 98);
    await show(tester, source);
    final gutter = find.text('98\n99\n100\n101');
    final left = tester.getTopLeft(gutter);
    final scroller = tester.widget<SingleChildScrollView>(horizontal()).controller!;
    expect(scroller.position.maxScrollExtent, greaterThan(0));
    scroller.jumpTo(scroller.position.maxScrollExtent);
    await tester.pump();
    expect(tester.getTopLeft(gutter), left);
    await tester.tap(find.byTooltip(appL10n.chatWrapLines));
    await tester.pumpAndSettle();
    expect(horizontal(), findsNothing);
    int checkAlignment() {
      final numbers = find.byWidgetPredicate((w) => w is Text && (w.data?.startsWith('98\n') ?? false));
      final labels = tester.widget<Text>(numbers).data!;
      expect(labels.split('\n').where((s) => s.isNotEmpty), ['98', '99', '100', '101']);
      double lastRow(Finder finder) {
        final paragraph = tester.renderObject<RenderParagraph>(
          find.descendant(of: finder, matching: find.byType(RichText)),
        );
        final length = paragraph.text.toPlainText().length;
        final box = paragraph.getBoxesForSelection(TextSelection(baseOffset: length - 1, extentOffset: length)).last;
        return paragraph.localToGlobal(Offset(box.left, box.top)).dy;
      }

      final text = find.byWidgetPredicate((w) => w is Text && w.textSpan?.toPlainText() == code);
      expect(lastRow(numbers), closeTo(lastRow(text), 1));
      return labels.split('\n').length;
    }

    final narrow = checkAlignment();
    expect(narrow, greaterThan(4));
    await show(tester, source, width: 640);
    expect(checkAlignment(), lessThan(narrow));
    await tester.tap(find.byTooltip(appL10n.chatUnwrapLines));
    await tester.pumpAndSettle();
    expect(horizontal(), findsOneWidget);
    expect(gutter, findsOneWidget);
  });

  testWidgets('desktop source scrolls with Shift+wheel or thumb drag and copies the original after wrap', (
    tester,
  ) async {
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') copied = (call.arguments as Map)['text'] as String?;
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
    await show(tester, CodeBlock(code: code, language: 'bash'), width: 500);
    expect(find.text(appL10n.chatWrapLines), findsOneWidget);
    final controller = tester.widget<SingleChildScrollView>(horizontal()).controller!;
    final thumb = find.byWidgetPredicate(
      (w) => w is Scrollbar && w.controller == controller && w.thumbVisibility == true && w.interactive == true,
    );
    expect(thumb, findsOneWidget);
    final rect = tester.getRect(thumb);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendEventToBinding(
      PointerScrollEvent(kind: PointerDeviceKind.mouse, position: rect.center, scrollDelta: const Offset(0, 120)),
    );
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.pumpAndSettle();
    expect(controller.offset, greaterThan(0));
    controller.jumpTo(0);
    await tester.pumpAndSettle();
    await tester.dragFrom(rect.bottomLeft + const Offset(12, -4), const Offset(250, 0), kind: PointerDeviceKind.mouse);
    await tester.pumpAndSettle();
    expect(controller.offset, greaterThan(0));
    await tester.tap(find.byTooltip(appL10n.chatWrapLines));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip(appL10n.commonCopy));
    await tester.pumpAndSettle();
    expect(copied, code);
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('full-screen diffs can reach the end of a wide Chinese line', (tester) async {
    final text = '对照源文件' * 50;
    final file = FileChange(
      path: 'test.dart',
      created: true,
      added: 1,
      removed: 0,
      edits: 1,
      lines: [DiffLine(DiffLineKind.add, '+$text')],
    );
    await tester.pumpWidget(testApp(Scaffold(body: FileDiffPane(file: file, wrap: false))));
    await tester.pumpAndSettle();
    final controller = tester.widget<SingleChildScrollView>(horizontal()).controller!;
    controller.jumpTo(controller.position.maxScrollExtent);
    await tester.pump();
    final paragraph = tester.renderObject<RenderParagraph>(
      find.descendant(of: find.textContaining(text), matching: find.byType(RichText)),
    );
    final length = paragraph.text.toPlainText().length;
    final last = paragraph.getBoxesForSelection(TextSelection(baseOffset: length - 1, extentOffset: length)).last;
    expect(
      paragraph.localToGlobal(Offset(last.right, last.top)).dx,
      lessThanOrEqualTo(tester.getRect(horizontal()).right),
    );
  });

  testWidgets('embedded read, write, diff and fenced patches toggle without horizontal overflow on a phone', (
    tester,
  ) async {
    debugDesktop = false;
    Widget section(Widget body, Widget toggle) => Column(children: [toggle, body]);
    for (final block in [
      CodeBlock(code: code, sectionBuilder: section, dense: true, showLineNumbers: true, maxHeight: 110),
      CodeBlock(code: code, sectionBuilder: section),
      DiffView(diffText: '+$long', sectionBuilder: section, maxHeight: 100),
      CodeBlock(code: '+$long', language: 'patch', replyActions: true),
    ]) {
      await show(tester, block, width: 260);
      expect(horizontal(), findsOneWidget);
      await tester.tap(find.byTooltip(appL10n.chatWrapLines));
      await tester.pumpAndSettle();
      expect(horizontal(), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.tap(find.byTooltip(appL10n.chatUnwrapLines));
      await tester.pumpAndSettle();
      expect(horizontal(), findsOneWidget);
    }
  });
}
