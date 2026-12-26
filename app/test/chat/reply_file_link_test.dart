import 'package:dsh_app/desktop/platform.dart';
import 'package:dsh_app/ui/chat/render/markdown_blocks.dart';
import 'package:dsh_app/ui/chat/render/markdown_body.dart';
import 'package:dsh_app/ui/chat/render/markdown_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gpt_markdown/gpt_markdown.dart';

import 'support/harness.dart';

void main() {
  setUpAll(loadTestFonts);
  testWidgets('file label and path share the original link target on workspace changes', (tester) async {
    const url = 'file:///work/app/lib/demo.dart#L4-L8';
    const source = '[lib/demo.dart]($url)';
    for (final root in ['/work/app', '/work']) {
      await tester.pumpWidget(
        testApp(
          Material(
            child: MarkdownImageScope(
              sessionId: 'demo',
              baseDir: root,
              child: const MarkdownBody(text: source, replyTypography: true, selectable: false),
            ),
          ),
          brightness: Brightness.dark,
        ),
      );
      await tester.pump();
      final markdown = find.byType(GptMarkdown);
      final config = tester.widget<GptMarkdown>(markdown);
      bool tapped = false;
      final link = config.inlineLinkBuilder!(
        LinkBuildDetails(
          context: tester.element(markdown),
          config: GptMarkdownConfig(),
          style: const TextStyle(),
          url: url,
          label: 'demo.dart',
          linkStyle: const LinkStyle(),
          onTap: () => tapped = true,
        ),
      ) as LinkTextSpan;
      expect(link.url, url);
      final path = root == '/work' ? 'app/lib/demo.dart' : 'lib/demo.dart';
      expect(link.toPlainText(), 'demo.dart ($path:4-8)');
      expect(link.children!.first.style!.color, const Color(0xff52bdff));
      expect(link.children!.first.style!.decoration, TextDecoration.underline);
      expect(link.children!.last.style!.color, const Color(0xff8ca6b8));
      expect(link.children!.last.style!.decoration, TextDecoration.none);
      link.onTap!();
      expect(tapped, isTrue);
    }
  });

  for (final desktop in [true, false]) {
    testWidgets('reply links, indents and original destinations on ${desktop ? "desktop" : "mobile"}', (tester) async {
      debugDesktop = desktop;
      addTearDown(() => debugDesktop = false);
      const file = 'file:///home/me/PUA/runtime/agents/network.js#L33-L56';
      const source =
          '''1. **Network settings**
   - **Host** [network.js]($file) A long sentence about proxy configuration that wraps across several lines on a phone.
   - [network.js](/home/me/PUA/runtime/tui/network.js#L12)
2. **Preview**
   - [效果图](.harness-tmp/shot%201.png) and [docs](https://example.com/docs)
   - `[code](lib/raw.js#L9)`''';
      for (final live in [true, false]) {
        await tester.pumpWidget(
          testApp(
            Material(
              child: Align(
                alignment: Alignment.topLeft,
                child: SizedBox(
                  width: desktop ? 670 : 300,
                  child: SingleChildScrollView(
                    child: MarkdownImageScope(
                      sessionId: 'demo',
                      baseDir: '/home/me/PUA',
                      child: MarkdownBody(text: source, replyTypography: true, selectable: false, streaming: live),
                    ),
                  ),
                ),
              ),
            ),
            brightness: Brightness.dark,
          ),
        );
        await tester.pump();
        expect(tester.takeException(), isNull);
        final texts = tester
            .widgetList<RichText>(find.byWidgetPredicate((w) => w is RichText))
            .map((w) => w.text.toPlainText())
            .join('\n');
        expect(texts, contains('network.js (runtime/agents/network.js:33-56)'));
        expect(texts, contains('network.js (runtime/tui/network.js:12)'));
        expect(texts, contains('效果图 (.harness-tmp/shot 1.png)'));
        expect(texts, isNot(contains('file:///')));
        expect(texts, contains('docs (https://example.com/docs)'));
        final host = find
            .byWidgetPredicate((w) => w is RichText && w.text.toPlainText().contains('runtime/agents/'))
            .last;
        final paragraph = tester.renderObject<RenderParagraph>(host);
        final boxes = paragraph.getBoxesForSelection(
          TextSelection(baseOffset: 0, extentOffset: paragraph.text.toPlainText().length),
        );
        final starts = <double, double>{};
        for (final box in boxes) {
          starts.update(box.top, (x) => x < box.left ? x : box.left, ifAbsent: () => box.left);
        }
        expect(starts.length, greaterThan(1));
        expect(tester.getTopLeft(host).dx, greaterThan(tester.getTopLeft(find.byType(ListItem).first).dx));
        expect(starts.values.first, closeTo(starts.values.last, 0.5));
        final link = tester.widgetList<GptMarkdown>(find.byType(GptMarkdown)).first;
        expect(link.data, contains(file));
      }
    });
  }
}
