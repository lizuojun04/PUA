import 'package:dsh_app/desktop/platform.dart';
import 'package:dsh_app/ui/chat/render/markdown_blocks.dart';
import 'package:dsh_app/ui/chat/render/markdown_body.dart';
import 'package:dsh_app/ui/chat/widgets/question_card.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/harness.dart';

void main() {
  setUpAll(loadTestFonts);
  for (final desktop in [true, false]) {
    group(desktop ? 'desktop' : 'phone', () {
      setUp(() => debugDesktop = desktop);
      tearDown(() => debugDesktop = false);

      Future<void> show(
        WidgetTester tester,
        String text,
        double width, {
        bool streaming = false,
        bool reveal = false,
      }) async {
        await tester.pumpWidget(
          testApp(
            Material(
              child: Align(
                alignment: Alignment.topLeft,
                child: SizedBox(
                  width: width,
                  child: SingleChildScrollView(
                    child: MarkdownBody(
                      text: text,
                      replyTypography: true,
                      streaming: streaming,
                      reveal: reveal,
                      selectable: false,
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        if (reveal) await tester.pumpAndSettle();
        await tester.pump();
        await tester.pump();
      }

      testWidgets('one wrapped item spaces all siblings until the window grows', (tester) async {
        for (final ordered in [true, false]) {
          final text = [
            'First',
            'A long second entry that wraps across lines',
            'Third',
          ].indexed.map((entry) => "${ordered ? '${entry.$1 + 1}.' : '-'} ${entry.$2}").join('\n');
          for (final width in [680.0, 180.0, 680.0]) {
            await show(tester, text, width);
            final items = find.byType(ListItem);
            expect(items, findsNWidgets(3));
            for (final i in [0, 1, 2]) {
              final content = find.descendant(of: items.at(i), matching: find.byType(RichText)).first;
              final gap = tester.getSize(items.at(i)).height - tester.getSize(content).height;
              expect(gap, width < 300 && i < 2 ? greaterThan(10) : lessThan(2), reason: '$i at $width');
            }
          }
        }
      });
      testWidgets('a nested list separates all parents, children remain compact', (tester) async {
        await show(tester, '1. First\n2. Second\n   - One\n   - Two\n3. Third', 500, streaming: true);
        final items = find.byType(ListItem);
        expect(items, findsNWidgets(5));
        expect(tester.getSize(items.at(0)).height - tester.getSize(items.at(4)).height, greaterThan(10));
        expect(tester.getSize(items.at(2)).height, closeTo(tester.getSize(items.at(3)).height, 1));
      });
      testWidgets('revealed lists keep top level spacing separate from other lists', (tester) async {
        await show(tester, '1. A\n2. B\n\nSeparate\n\n1. First\n2. Second\n   - One\n3. Third', 500, reveal: true);
        final items = find.byType(ListItem);
        expect(items, findsNWidgets(6));
        expect(tester.getSize(items.at(2)).height - tester.getSize(items.at(0)).height, greaterThan(10));
        expect(tester.getSize(items.at(0)).height, closeTo(tester.getSize(items.at(5)).height, 1));
      });
      testWidgets('quote inset holds on all lines of a wrapped Chinese quote', (tester) async {
        await show(tester, '> **核心结论**：窗口变窄时，引用文本的每一行都应该保持相同的缩进。\n\n正文', 175);
        final quote = find.byWidgetPredicate((w) => w is RichText && w.text.toPlainText().startsWith('核心结论'));
        final body = find.text('正文', findRichText: true);
        final paragraph = tester.renderObject<RenderParagraph>(quote);
        final boxes = paragraph.getBoxesForSelection(
          TextSelection(baseOffset: 0, extentOffset: paragraph.text.toPlainText().length),
        );
        expect(boxes.last.top, greaterThan(boxes.first.top));
        expect(tester.getTopLeft(quote).dx, greaterThan(tester.getTopLeft(body).dx));
        expect(boxes.last.left, closeTo(boxes.first.left, 1));
      });
      testWidgets('tables keep only inner rules and no added gaps as cells wrap', (tester) async {
        const long = 'a long table cell that wraps onto the next line';
        double? compactHeight;
        for (final wrapped in [-1, 0, 1, 2, -1]) {
          final rows = List.generate(3, (i) => '|$i|${wrapped == i ? long : 'short'}|');
          await show(tester, ['|Key|Value|', '|---|---|', ...rows].join('\n'), 560);
          final grid = tester.renderObject<RenderTable>(find.byType(Table));
          final border = grid.border!;
          expect(border.horizontalInside.style, BorderStyle.solid);
          expect(border.horizontalInside.color, const Color(0xFF47667B));
          expect(border.verticalInside, border.horizontalInside);
          expect(border.bottom, BorderSide.none);
          expect(border.top, BorderSide.none);
          double height(int i) => grid.getRowBox(i + 1).height;
          compactHeight ??= height(0);
          for (var i = 0; i < 3; i++) {
            expect(height(i) - compactHeight, i == wrapped ? greaterThan(10) : closeTo(0, 1));
          }
        }
      });
      testWidgets('questions parse code and bold Chinese near punctuation', (tester) async {
        const request = UserQuestionRequest(
          eventId: 'q',
          sessionId: 's',
          questions: [UserQuestion(id: 'a', question: '公司**舞肌科技（Wuji）**的 `file`', options: [])],
        );
        await tester.pumpWidget(
          testApp(
            Scaffold(
              body: QuestionCard(request: request, onAnswer: (_, _) async {}),
            ),
          ),
        );
        await tester.pump();
        expect(find.byType(MarkdownBody), findsOneWidget);
        final text = tester.widgetList<RichText>(find.bySubtype<RichText>()).map((w) => w.text.toPlainText()).join();
        expect(text, contains('公司舞肌科技（Wuji）的 file'));
      });
    });
  }
}
