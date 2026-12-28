import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dsh_app/desktop/platform.dart';
import 'package:dsh_app/state/artifact_files.dart';
import 'package:dsh_app/state/chat_state.dart';
import 'package:dsh_app/state/connection_state.dart';
import 'package:dsh_app/state/sessions_state.dart';
import 'package:dsh_app/ui/chat/artifact_preview.dart' show ImageViewerPage;
import 'package:dsh_app/ui/chat/render/code_block.dart';
import 'package:dsh_app/ui/chat/render/markdown_blocks.dart';
import 'package:dsh_app/ui/chat/render/markdown_body.dart';
import 'package:dsh_app/ui/chat/render/markdown_image.dart';
import 'package:dsh_app/ui/chat/render/markdown_math.dart';
import 'package:dsh_app/ui/chat/render/motion_preview.dart';
import 'package:dsh_app/ui/chat/render/picture_companion.dart';
import 'package:dsh_app/ui/common/streaming_cursor.dart';
import 'package:dsh_app/ui/share/share_content.dart';
import 'package:dsh_app/ui/share/share_gallery.dart';
import 'package:dsh_app/ui/theme/app_icons.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart' show SystemChannels;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:val_latex_flutter/val_latex_flutter.dart' show Math;

import 'support/harness.dart';
import 'support/markdown_samples.dart';

String _paintedText(WidgetTester tester) => [
  for (final text in tester.widgetList<RichText>(find.byWidgetPredicate((w) => w is RichText))) text.text.toPlainText(),
].join('\n');

class _FakeReader implements WorkspaceImageReader {
  _FakeReader({this.image, this.error});

  final LoadedImage? image;
  final Object? error;
  final calls = <(String, String)>[];

  @override
  Future<LoadedImage> read(String sessionId, String path) async {
    calls.add((sessionId, path));
    if (error != null) throw error!;
    return image!;
  }
}

List<Override> _imageOverrides(_FakeReader reader, {String session = 's1'}) => [
  workspaceImageReaderProvider.overrideWithValue(CachedImageReader(reader)),
  activeConnectionProvider.overrideWithValue(AsyncData<HostConnection?>(fakeConnection)),
  currentSessionProvider.overrideWith(() => FixedSession(session)),
  sessionsProvider.overrideWith(FakeSessions.new),
  chatProvider.overrideWith2((id) => FakeChatController(id, const ChatState(loading: false))),
];

Widget _reply(String text, {bool streaming = false, double width = 358}) => Material(
  type: MaterialType.transparency,
  child: Align(
    alignment: Alignment.topLeft,
    child: SizedBox(
      width: width,
      child: SingleChildScrollView(
        child: MarkdownBody(text: text, streaming: streaming, selectable: false),
      ),
    ),
  ),
);

void main() {
  setUpAll(loadTestFonts);

  testWidgets('highlight renders in prose and preserves code, html and footnote bodies', (tester) async {
    await tester.pumpWidget(
      testApp(
        _reply(r'''==高亮== `==literal==` <dfn>定义</dfn>[^1]

[^1]: 内容'''),
      ),
    );
    await tester.pumpAndSettle();
    final text = _paintedText(tester);
    expect(text, contains('高亮'));
    expect(text, isNot(contains('==高亮==')));
    expect(text, contains('==literal=='));
    expect(text, contains('定义'));
    expect(text, contains('内容'));
    expect(text, isNot(contains('<dfn>')));
  });

  testWidgets('web and workspace references keep the full destination separate from their blue title', (tester) async {
    await tester.pumpWidget(
      testApp(
        MarkdownImageScope(
          sessionId: 's',
          baseDir: '/src',
          child: _reply('[Guide](https://example.org/page?q=1#ref) [Run](file:///src/lib/main.dart#L3-L5)'),
        ),
        brightness: Brightness.dark,
      ),
    );
    await tester.pumpAndSettle();
    final spans = <String, TextStyle?>{};
    for (final text in tester.widgetList<RichText>(find.byWidgetPredicate((w) => w is RichText))) {
      text.text.visitChildren((s) {
        if (s is TextSpan && s.text != null) spans[s.text!] = s.style;
        return true;
      });
    }
    for (final title in ['Guide', 'Run']) {
      expect(spans[title]?.decoration, TextDecoration.underline);
      expect(spans[title]?.color, const Color(0xff52bdff));
    }
    for (final dest in [' (https://example.org/page?q=1#ref)', ' (lib/main.dart:3-5)']) {
      expect(spans[dest]?.color, const Color(0xff8ca6b8));
      expect(spans[dest]?.decoration, TextDecoration.none);
    }
  });

  testWidgets('inline, display and fenced maths open the same zoom and source preview', (tester) async {
    final copied = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') copied.add((call.arguments as Map)['text'] as String);
      return null;
    });
    usePhoneView(tester);
    await tester.pumpWidget(
      testApp(
        _reply(r'''Inline $x^2$.

$$
a+b=c
$$

```math
\frac{a}{b}
```
'''),
      ),
    );
    await tester.pumpAndSettle();
    final formulas = find.byType(MathFormula);
    expect(formulas, findsNWidgets(3));
    for (var i = 0; i < 3; i++) {
      final tex = tester.widget<MathFormula>(formulas.at(i)).tex;
      await tester.tap(formulas.at(i));
      await tester.pumpAndSettle();
      final viewer = tester.widget<InteractiveViewer>(find.byType(InteractiveViewer));
      await tester.tap(find.byIcon(AppIcons.add));
      await tester.pump();
      expect(viewer.transformationController!.value.getMaxScaleOnAxis(), greaterThan(1));
      await tester.tap(find.byIcon(AppIcons.fullscreen));
      await tester.pump();
      expect(viewer.transformationController!.value.getMaxScaleOnAxis(), 1);
      await tester.tap(find.byIcon(AppIcons.code));
      await tester.pumpAndSettle();
      expect(find.text(tex), findsOneWidget);
      await tester.tap(find.byIcon(AppIcons.copy));
      await tester.pumpAndSettle();
      expect(copied.last, tex);
      await tester.tap(find.byIcon(AppIcons.close));
      await tester.pumpAndSettle();
      expect(find.byType(Dialog), findsNothing);
    }
  });

  testWidgets('a column divider resizes one rich column and allows horizontal overflow', (tester) async {
    debugDesktop = true;
    addTearDown(() => debugDesktop = false);
    await tester.pumpWidget(testApp(_reply('|Title|Count|\n|---|---:|\n|[link](https://a.io)|`10`|', width: 220)));
    await tester.pumpAndSettle();
    final grid = tester.renderObject<RenderTable>(find.byType(Table));
    final cells = grid.row(0).toList();
    final first = cells.first.size.width;
    final last = cells.last.size.width;
    final at = grid.localToGlobal(Offset(first, grid.size.height * .75));
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: at);
    await mouse.moveTo(at);
    await tester.pump();
    expect(RendererBinding.instance.mouseTracker.debugDeviceActiveCursor(1), SystemMouseCursors.resizeColumn);
    await mouse.down(at);
    await mouse.moveBy(const Offset(115, 0));
    await tester.pump();
    await mouse.up();
    await tester.pumpAndSettle();
    expect(cells.first.size.width, closeTo(first + 115, 1));
    expect(cells.last.size.width, last);
    expect(grid.size.width, greaterThan(220));
    expect(_paintedText(tester), contains('link'));

    final scrollable = Scrollable.of(tester.element(find.byType(Table)), axis: Axis.horizontal);
    await tester.pump(const Duration(seconds: 2));
    final rect = tester.getRect(find.byWidget(scrollable.widget));
    final thumb = Offset(rect.left + 30, rect.bottom - 4);
    await mouse.moveTo(thumb);
    await mouse.down(thumb);
    expect(find.byType(RawScrollbar), findsOneWidget);
    await mouse.moveBy(const Offset(15, 0));
    await tester.pump();
    await mouse.moveBy(const Offset(50, 0));
    await tester.pump();
    await mouse.up();
    await tester.pumpAndSettle();
    expect(scrollable.position.pixels, greaterThan(0));
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

  group('maths', () {
    testWidgets('formulas render as maths, not source', (tester) async {
      await tester.pumpWidget(testApp(_reply(mathReply)));
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(find.byType(MathFormula), findsNWidgets(8));
      expect(find.byType(Math), findsNWidgets(8));
      expect(find.byType(MathSource), findsNothing);
      final text = _paintedText(tester);
      expect(text, isNot(contains(r'\frac')));
      expect(text, isNot(contains(r'$E')));
      expect(text, isNot(contains(r'\begin')));
      expect(text, contains(r'$5 and $10'));
      expect(text, contains(r'$HOME'));
    });

    testWidgets('a formula that does not parse shows its source, muted', (tester) async {
      await tester.pumpWidget(testApp(_reply(r'坏公式 $\frac{a}{$ 之后')));
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(find.byType(MathSource), findsOneWidget);
      final source = tester.widget<Text>(find.descendant(of: find.byType(MathSource), matching: find.byType(Text)));
      expect(source.textSpan!.toPlainText(), r'\frac{a}{');
      final context = tester.element(find.byType(MathSource));
      expect(source.style?.color, isNot(Theme.of(context).colorScheme.error));
      expect(source.style?.fontFamily, 'JetBrainsMono');
    });

    testWidgets('a display formula wider than the column scrolls instead of overflowing', (tester) async {
      final wide = '\$\$${List.generate(40, (i) => 'a_{$i}').join(' + ')}\$\$';
      await tester.pumpWidget(testApp(_reply(wide, width: 300)));
      await tester.pump();
      expect(tester.takeException(), isNull);
      final scroll = find.descendant(of: find.byType(MathFormula), matching: find.byType(SingleChildScrollView));
      expect(scroll, findsOneWidget);
      expect(tester.getSize(scroll).width, lessThanOrEqualTo(300));
    });

    testWidgets('formulas and images inside table cells lay out', (tester) async {
      for (final table in [
        '| 公式 | 说明 |\n|---|---|\n| \$\$x^2\$\$ | 块 |\n| \$y\$ | 行内 |',
        '| 图 | 说明 |\n|---|---|\n| ![](https://example.com/a.png) | 网图 |',
      ]) {
        await tester.pumpWidget(testApp(_reply(table)));
        await tester.pump();
        expect(tester.takeException(), isNull, reason: table);
        expect(find.byType(Table), findsOneWidget);
      }
    });

    testWidgets('cell formulas keep their TeX, columns and block placement', (tester) async {
      await tester.pumpWidget(
        testApp(
          _reply(r"""
| value | test |
|---|---|
| $|x|$ | before $$|x|$$ after |
| $\|x\|$ | $$P(A|B)$$ |
"""),
        ),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);
      final table = tester.widget<Table>(find.byType(Table));
      expect(table.children.every((row) => row.children.length == 2), isTrue);
      final math = find.byType(MathFormula);
      expect(tester.widgetList<MathFormula>(math).map((w) => (w.display, w.tex)), [
        (false, '|x|'),
        (true, '|x|'),
        (false, r'\|x\|'),
        (true, 'P(A|B)'),
      ]);
      final cell = find.byWidget(table.children[1].children[1]);
      final text = find.descendant(of: cell, matching: find.byType(RichText));
      final y = tester.getCenter(math.at(1)).dy;
      double textY(String word) {
        final paragraph = tester
            .renderObjectList<RenderParagraph>(text)
            .firstWhere((p) => p.text.toPlainText().contains(word));
        final offset = paragraph.text.toPlainText().indexOf(word);
        final box = paragraph.getBoxesForSelection(TextSelection(baseOffset: offset, extentOffset: offset + 1)).first;
        return paragraph.localToGlobal(box.toRect().center).dy;
      }

      expect(textY('before'), lessThan(y));
      expect(textY('after'), greaterThan(y));
    });

    testWidgets('wide inline and display formulas fit in table cells', (tester) async {
      final expr = List.generate(20, (i) => 'a_{$i}').join(' + ');
      await tester.pumpWidget(testApp(_reply('| A | B |\n|---|---|\n| \$$expr\$ | \$\$$expr\$\$ |')));
      await tester.pump();
      expect(tester.takeException(), isNull);
      final formulas = find.byType(MathFormula);
      expect(formulas, findsNWidgets(2));
      for (var i = 0; i < 2; i++) {
        final math = find.descendant(of: formulas.at(i), matching: find.byType(Math));
        final box = tester.renderObject<RenderBox>(math);
        final actual = MatrixUtils.transformRect(box.getTransformTo(null), box.paintBounds);
        final bounds = tester.getRect(formulas.at(i)).inflate(0.01);
        expect(bounds.contains(actual.topLeft) && bounds.contains(actual.bottomRight), isTrue);
      }
    });

    testWidgets('a display formula still streaming shows its source until it closes', (tester) async {
      await tester.pumpWidget(testApp(_reply('矩阵：\n\n\$\$\n\\begin{pmatrix} a & b', streaming: true)));
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(find.byType(Math), findsNothing);
      expect(find.byType(MathSource), findsOneWidget);
      expect(find.descendant(of: find.byType(MathSource), matching: find.byType(StreamingCursor)), findsOneWidget);

      await tester.pumpWidget(
        testApp(_reply('矩阵：\n\n\$\$\n\\begin{pmatrix} a & b \\\\ c & d \\end{pmatrix}\n\$\$', streaming: true)),
      );
      await tester.pump();
      expect(find.byType(MathSource), findsNothing);
      expect(find.byType(Math), findsOneWidget);
      expect(find.byType(StreamingCursor), findsOneWidget);
    });

    testWidgets('maths inside code stays literal', (tester) async {
      await tester.pumpWidget(testApp(_reply('行内 `\$x\$`\n\n```tex\n\$\$\\frac{a}{b}\$\$\n```')));
      await tester.pump();
      expect(find.byType(Math), findsNothing);
      expect(tester.widget<CodeBlock>(find.byType(CodeBlock)).code, contains(r'$$\frac{a}{b}$$'));
    });

    testWidgets('inline maths follows the chat text scale', (tester) async {
      Future<double> heightAt(double scale) async {
        await tester.pumpWidget(
          testApp(
            MediaQuery(
              data: const MediaQueryData(size: Size(800, 600)).copyWith(textScaler: TextScaler.linear(scale)),
              child: _reply(r'分式 $\frac{a}{b}$ 也是'),
            ),
          ),
        );
        await tester.pump();
        return tester.getRect(find.byType(Math)).height;
      }

      final normal = await heightAt(1);
      final large = await heightAt(1.3);
      expect(large / normal, closeTo(1.3, 0.05));
    });
  });

  group('image paths', () {
    test('sources are classified', () {
      expect(imageSourceOf('test-image.jpg'), isA<WorkspaceImageSource>());
      expect((imageSourceOf('out/my%20chart.png') as WorkspaceImageSource).path, 'out/my chart.png');
      expect((imageSourceOf('<out/a b.png>') as WorkspaceImageSource).path, 'out/a b.png');
      expect((imageSourceOf('file:///root/workspace/x.png') as WorkspaceImageSource).path, '/root/workspace/x.png');
      expect((imageSourceOf('/root/workspace/x.png#top') as WorkspaceImageSource).path, '/root/workspace/x.png');
      expect(imageSourceOf('https://example.com/a.png'), isA<WebImageSource>());
      expect(imageSourceOf('HTTP://example.com/a.png'), isA<WebImageSource>());
      expect(imageSourceOf('data:image/png;base64,AAAA'), isA<DataImageSource>());
      expect(imageSourceOf('javascript:alert(1)'), isA<UnsupportedImageSource>());
      expect(imageSourceOf('intent://x#Intent;end'), isA<UnsupportedImageSource>());
      expect(imageSourceOf(r'C:\out\a.png'), isA<WorkspaceImageSource>());
    });

    test('relative paths resolve against the folder, the session, or the local workspace', () {
      expect(workspaceImagePath('test-image.jpg', cwd: '/root/workspace/proj'), '/root/workspace/proj/test-image.jpg');
      expect(workspaceImagePath('./img/../a.png', cwd: '/w'), '/w/a.png');
      expect(workspaceImagePath('a.png', baseDir: '/w/docs', cwd: '/w'), '/w/docs/a.png');
      expect(workspaceImagePath('a.png', local: true), '/root/workspace/a.png');
      expect(workspaceImagePath('a.png'), 'a.png');
      expect(workspaceImagePath('/root/workspace/x.png', cwd: '/elsewhere'), '/root/workspace/x.png');
    });

    test('display names', () {
      expect(imageDisplayName('out/test-image.jpg'), 'test-image.jpg');
      expect(imageDisplayName('https://example.com/img/cat.png?size=2'), 'cat.png');
      expect(imageDisplayName('data:image/png;base64,AAAA'), '图片');
    });
  });

  group('workspace images', () {
    testWidgets('Markdown and share images reuse the same viewer download for PNG and SVG', (tester) async {
      const png = 'https://example.org/image.png';
      const svg = 'https://example.org/image.svg';
      final requests = <String>[];
      await tester.pumpWidget(
        testApp(
          const Scaffold(
            body: SingleChildScrollView(
              child: Column(
                children: [
                  MarkdownImage(url: png),
                  MarkdownImage(url: svg),
                  ShareGallery(images: [ShareUrlImage(png), ShareUrlImage(svg)], width: 300),
                ],
              ),
            ),
          ),
          overrides: [
            ..._imageOverrides(_FakeReader()),
            pictureDownloadProvider.overrideWith((ref, url) async {
              requests.add(url);
              return url == png
                  ? tinyPng
                  : utf8.encode('<svg xmlns="http://www.w3.org/2000/svg" width="12" height="12"><circle r="6"/></svg>');
            }),
          ],
        ),
      );
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 350));
      expect(requests, unorderedEquals([png, svg]));
      expect(find.byWidgetPredicate((w) => w is Image && w.image is NetworkImage), findsNothing);
      expect(find.byIcon(AppIcons.imageBroken), findsNothing);
    });

    testWidgets('a relative image is read through the workspace reader, once', (tester) async {
      final provider = MemoryImage(tinyPng);
      final reader = _FakeReader(image: RasterImage(provider));
      final overrides = _imageOverrides(reader);
      await tester.pumpWidget(testApp(_reply('图：\n\n![测试图](test-image.jpg)'), overrides: overrides));
      expect(reader.calls, [('s1', '/root/workspace/test-image.jpg')]);
      final context = tester.element(find.byType(MarkdownImage));
      final inline = inlineImageProvider(provider, MediaQuery.devicePixelRatioOf(context), null);
      await tester.runAsync(() => precacheImage(inline, context));
      await tester.pump();
      await tester.pump();
      expect(tester.takeException(), isNull);
      final image = find.descendant(of: find.byType(MarkdownImage), matching: find.byType(Image));
      expect(image, findsOneWidget);
      expect(find.byIcon(AppIcons.imageBroken), findsNothing);
      expect(tester.getSize(image).width, lessThanOrEqualTo(358));

      await tester.pumpWidget(testApp(const SizedBox(), overrides: overrides));
      await tester.pumpWidget(testApp(_reply('图：\n\n![测试图](test-image.jpg)'), overrides: overrides));
      expect(reader.calls, hasLength(1));
    });

    for (final width in [330.0, 960.0]) {
      testWidgets('linked original keeps its punctuation and compares embedded bytes at $width', (tester) async {
        const local = 'file:///work/mdcat-preview.png';
        const web = 'https://example.com/screenshots/side-by-side.png';
        const text = '* **预览图**（本地原图：[mdcat-preview.png]($local)）：\n  ![mdcat 预览图]($web)';
        for (final variant in ['same', 'different', 'offline']) {
          final reader = _FakeReader(image: RasterImage(MemoryImage(tinyPng)));
          await tester.pumpWidget(
            testApp(
              _reply(text, width: width),
              overrides: [
                ..._imageOverrides(reader),
                pictureDownloadProvider(web).overrideWith((ref) async {
                  if (variant == 'offline') throw Exception('offline');
                  return variant == 'same' ? tinyPng : Uint8List.fromList([...tinyPng, 0]);
                }),
              ],
            ),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          final shown = tester.widgetList<MarkdownImage>(find.byType(MarkdownImage)).toList();
          expect(shown.map((m) => m.url), [local, if (variant == 'different') web]);
          expect(shown.first.companion, web);
          expect(_paintedText(tester), contains('mdcat-preview.png)）：'));
          expect(reader.calls, [('s1', '/work/mdcat-preview.png')]);
          await tester.pumpWidget(const SizedBox());
        }
      });
    }

    testWidgets('a missing local original uses the embedded image, with access errors if both fail', (tester) async {
      const web = 'https://example.com/preview';
      for (final offline in [false, true]) {
        final reader = _FakeReader(error: const ArtifactError('workspace-file/outside-workspace'));
        await tester.pumpWidget(
          testApp(
            _reply('[source](file:///work/out.png)：\n![preview]($web)'),
            overrides: [
              ..._imageOverrides(reader),
              pictureDownloadProvider(web).overrideWith((ref) async {
                if (offline) throw Exception('offline');
                return tinyPng;
              }),
            ],
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.textContaining('无权读取图片'), offline ? findsOneWidget : findsNothing);
        expect(find.byType(Image), offline ? findsNothing : findsOneWidget);
        await tester.pumpWidget(const SizedBox());
      }
    });

    testWidgets('a GIF has a static PNG cover and opens the animated original only on tap', (tester) async {
      final gif = File('test/wallpaper/fixtures/two_frames.gif').readAsBytesSync();
      await tester.pumpWidget(
        testApp(
          _reply('![gif](https://example.com/roll.GIF?raw=1)'),
          overrides: [..._imageOverrides(_FakeReader()), pictureDownloadProvider.overrideWith((ref, url) async => gif)],
        ),
      );
      for (
        var n = 0;
        n < 60 && (find.byType(Image).evaluate().isEmpty || tester.getSize(find.byType(MotionPreview)).width < 1);
        n++
      ) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
        await tester.pump();
      }
      expect(find.text('GIF'), findsOneWidget);
      final cover = tester.widget<Image>(find.descendant(of: find.byType(MotionPreview), matching: find.byType(Image)));
      expect((cover.image as MemoryImage).bytes.take(4), [137, 80, 78, 71]);
      await tester.tap(find.byType(MotionPreview));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(tester.widget<ImageViewerPage>(find.byType(ImageViewerPage)).image, MemoryImage(gif));
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('a video link and image syntax both show covers while code is literal', (tester) async {
      await tester.pumpWidget(
        testApp(
          _reply('[video](film.mp4)\n\n![clip](clip.WEBM)\n\n`[text](skip.avi)`'),
          overrides: _imageOverrides(_FakeReader()),
        ),
      );
      await tester.pump();
      final covers = tester.widgetList<MotionPreview>(find.byType(MotionPreview));
      expect(covers.map((w) => w.clip.path.split('/').last), ['film.mp4', 'clip.WEBM']);
      expect(covers.every((w) => !w.clip.gif && !w.clip.web), isTrue);
    });

    testWidgets('multiple originals match their own previews and never cross paragraph boundaries', (tester) async {
      final reader = _FakeReader(image: RasterImage(MemoryImage(tinyPng)));
      const a = 'https://example.com/a';
      const b = 'https://example.com/b';
      await tester.pumpWidget(
        testApp(
          _reply('[a](a.png)：\n![A]($a)\n[b](b.png)：\n![B]($b)\n\n[c](c.png)\n第二行说明。'),
          overrides: [..._imageOverrides(reader), pictureDownloadProvider.overrideWith((ref, url) async => tinyPng)],
        ),
      );
      await tester.pumpAndSettle();
      final images = tester.widgetList<MarkdownImage>(find.byType(MarkdownImage));
      expect(images.map((m) => m.companion), [a, b, null]);
      expect(images.map((m) => m.url), ['a.png', 'b.png', 'c.png']);
      expect(_paintedText(tester), contains('第二行说明。'));
    });

    testWidgets('ordinary picture previews follow prose, keep code literal and stay separate across items', (
      tester,
    ) async {
      final reader = _FakeReader(image: RasterImage(MemoryImage(tinyPng)));
      await tester.pumpWidget(
        testApp(
          _reply('* 本地（[图](file:///a.png)）：说明。\n* 第二张 [图](file:///b.png)。\n\n`[example](c.png)`'),
          overrides: _imageOverrides(reader),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(_paintedText(tester), contains('图 (/a.png)）：说明。'));
      expect(reader.calls, [('s1', '/a.png'), ('s1', '/b.png')]);
      expect(_paintedText(tester), contains('[example](c.png)'));
    });

    testWidgets('image links keep captions, respect workspace paths and do not duplicate linked images', (
      tester,
    ) async {
      final reader = _FakeReader(image: RasterImage(MemoryImage(tinyPng)));
      await tester.pumpWidget(
        testApp(
          MarkdownImageScope(
            sessionId: 's9',
            baseDir: '/work',
            child: _reply(
              '[Chart](file:///work/chart%201.PNG)\n\n[![Thumb](small.png)](large.png)\n\n'
              '[Doc](out.md) [Text](out.png.txt)\n\n| Chart |\n|---|\n| [Table](plot.jpeg) |',
            ),
          ),
          overrides: _imageOverrides(reader),
        ),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(
        reader.calls,
        unorderedEquals([('s9', '/work/chart 1.PNG'), ('s9', '/work/small.png'), ('s9', '/work/plot.jpeg')]),
      );
      expect(find.byType(MarkdownImage), findsNWidgets(3));
    });

    testWidgets('a previewed Markdown file resolves images from its own folder', (tester) async {
      final reader = _FakeReader(image: RasterImage(MemoryImage(tinyPng)));
      await tester.pumpWidget(
        testApp(
          MarkdownImageScope(
            sessionId: 's9',
            baseDir: '/root/workspace/docs',
            child: _reply('![](img/a.png) ![](/abs/b.png)'),
          ),
          overrides: _imageOverrides(reader),
        ),
      );
      expect(reader.calls, unorderedEquals([('s9', '/root/workspace/docs/img/a.png'), ('s9', '/abs/b.png')]));
    });

    testWidgets('an image that cannot be read shows its name and why, and retries on tap', (tester) async {
      final reader = _FakeReader(error: const ArtifactError('missing'));
      await tester.pumpWidget(testApp(_reply('![](out/test-image.jpg)'), overrides: _imageOverrides(reader)));
      await tester.pump();
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(find.text('test-image.jpg'), findsOneWidget);
      expect(find.text('找不到图片 · 轻点重试'), findsOneWidget);
      expect(find.byIcon(AppIcons.imageBroken), findsOneWidget);
      await tester.tap(find.text('test-image.jpg'));
      await tester.pump();
      expect(reader.calls, hasLength(2));
    });

    testWidgets('a data: image draws without the workspace', (tester) async {
      final reader = _FakeReader(error: StateError('unused'));
      final url = Uri.dataFromBytes(Uint8List.fromList(tinyPng), mimeType: 'image/png').toString();
      await tester.pumpWidget(testApp(_reply('![]($url)'), overrides: _imageOverrides(reader)));
      await tester.pump();
      expect(reader.calls, isEmpty);
      expect(find.descendant(of: find.byType(MarkdownImage), matching: find.byType(Image)), findsOneWidget);
    });
  });

  group('the rest of a reply', () {
    testWidgets('a task item: its box takes the bullet\'s place, its text stays on the column', (tester) async {
      await tester.pumpWidget(testApp(_reply('- 普通一项\n- [ ] 待办一项\n  - [x] 子任务\n- 又一项')));
      await tester.pump();
      double left(String label) => tester
          .renderObjectList<RenderParagraph>(find.byType(RichText))
          .firstWhere((p) => p.text.toPlainText().trim() == label)
          .localToGlobal(Offset.zero)
          .dx;
      final margin = tester.getTopLeft(find.byType(MarkdownBody)).dx;
      final column = left('普通一项');
      final gutter = column - margin;
      expect(left('待办一项'), moreOrLessEquals(column, epsilon: 0.5));
      final box = tester.getRect(find.byIcon(AppIcons.checkboxOff));
      expect(box.right + TaskBox.gap, moreOrLessEquals(column, epsilon: 0.5));
      expect(box.left, greaterThanOrEqualTo(margin - 0.5));
      expect(left('子任务'), moreOrLessEquals(column + gutter, epsilon: 0.5));
    });

    testWidgets('GitHub alerts are tinted callouts with Chinese titles', (tester) async {
      await tester.pumpWidget(testApp(_reply(quotesReply)));
      await tester.pump();
      final text = _paintedText(tester);
      for (final title in ['注意', '提示', '重要', '警告', '小心']) {
        expect(text, contains(title));
      }
      expect(text, isNot(contains('[!NOTE]')));
      expect(text, isNot(contains('Note')));
    });

    testWidgets('HTML bits render, never as raw tags', (tester) async {
      await tester.pumpWidget(testApp(_reply(miscReply)));
      await tester.pump();
      expect(tester.takeException(), isNull);
      final text = _paintedText(tester);
      for (final tag in ['<sup>', '<sub>', '<kbd>', '<u>', '<mark>', '<br>', '<details>', '<summary>']) {
        expect(text, isNot(contains(tag)), reason: tag);
      }
      expect(text, contains('状态: 运行中'));
    });

    testWidgets('details start closed and open on tap', (tester) async {
      await tester.pumpWidget(testApp(_reply(miscReply)));
      await tester.pump();
      expect(find.byType(MarkdownDisclosure), findsOneWidget);
      expect(_paintedText(tester), isNot(contains('折叠起来的内容')));
      await tester.tap(find.text('展开细节'));
      await tester.pumpAndSettle();
      expect(_paintedText(tester), contains('折叠起来的内容'));
    });

    testWidgets('long URLs and words wrap instead of overflowing', (tester) async {
      await tester.pumpWidget(testApp(_reply(miscReply, width: 300)));
      await tester.pump();
      expect(tester.takeException(), isNull);
    });

    testWidgets('a wide table scrolls sideways, also at the largest text size', (tester) async {
      for (final scale in [1.0, 1.3]) {
        await tester.pumpWidget(
          testApp(
            MediaQuery(
              data: const MediaQueryData(size: Size(390, 844)).copyWith(textScaler: TextScaler.linear(scale)),
              child: _reply(tableReply),
            ),
          ),
        );
        await tester.pump();
        expect(tester.takeException(), isNull);
        final table = find.byType(Table);
        expect(table, findsOneWidget);
        expect(
          find.ancestor(
            of: table,
            matching: find.byWidgetPredicate((w) => w is SingleChildScrollView && w.scrollDirection == Axis.horizontal),
          ),
          findsOneWidget,
        );
        expect(_paintedText(tester), isNot(contains('**默认**')));
      }
    });

    testWidgets('one-digit lists keep the 1.375 em column', (tester) async {
      await tester.pumpWidget(testApp(_reply('1. 甲\n2. 乙\n\n- 圆点项')));
      await tester.pump();
      final start = tester.getTopLeft(find.byType(MarkdownBody)).dx;
      final body = AppType.chatBody(tester.element(find.byType(MarkdownBody))).fontSize!;
      for (final text in ['甲', '乙', '圆点项']) {
        expect(tester.getTopLeft(find.text(text, findRichText: true)).dx - start, closeTo(body * listGutterEm, 0.01));
      }
    });

    for (final count in [12, 101]) {
      testWidgets('numbers up to $count show whole and every item keeps one text column', (tester) async {
        final items = List.generate(count, (i) => '${i + 1}. 第 ${i + 1} 项').join('\n');
        await tester.pumpWidget(testApp(_reply('$items\n\n- 圆点项', width: 358)));
        await tester.pump();
        expect(tester.takeException(), isNull);
        final listItems = find.byType(ListItem);
        final left = tester.getTopLeft(find.byType(MarkdownBody)).dx;
        double? column;
        for (final element in listItems.evaluate()) {
          final geometry = element.renderObject! as ListItemGeometry;
          final box = element.renderObject! as RenderBox;
          final origin = box.localToGlobal(Offset.zero).dx;
          final marker = geometry.markerRect;
          if (marker != null) {
            expect(marker.left, greaterThanOrEqualTo(0));
            expect(origin + marker.left, greaterThanOrEqualTo(left));
            expect(marker.right, lessThanOrEqualTo(geometry.textStart));
          }
          if (marker == null) {
            expect(geometry.textStart, closeTo(AppType.chatBody(element).fontSize! * listGutterEm, 0.01));
            continue;
          }
          column ??= origin + geometry.textStart;
          expect(origin + geometry.textStart, closeTo(column, 0.5));
        }
        final last = listItems.evaluate().firstWhere((e) => (e.widget as ListItem).marker == '$count.');
        final rect = (last.renderObject! as ListItemGeometry).markerRect!;
        final painter = TextPainter(
          text: TextSpan(text: '$count.', style: AppType.tabular(AppType.chatBody(last))),
          textDirection: TextDirection.ltr,
        )..layout();
        expect(rect.width, closeTo(painter.width, 0.5));
        painter.dispose();
      });
    }

    testWidgets('a list reaching 10 widens only itself; lists above stay put', (tester) async {
      double textX(String text) => tester
          .getTopLeft(
            find.byWidgetPredicate(
              (w) => w is RichText && w.text.toPlainText().replaceAll('\uFFFC', '').trim() == text,
            ),
          )
          .dx;
      String reply(int count) =>
          '1. 上面的列表\n2. 已经读过\n\n- 圆点项\n\n${List.generate(count, (i) => '${i + 1}. 第 ${i + 1} 项').join('\n')}';
      await tester.pumpWidget(testApp(_reply(reply(9), streaming: true)));
      await tester.pump();
      final above = textX('上面的列表');
      final bullet = textX('圆点项');
      final nine = textX('第 9 项');
      expect(nine, above);

      await tester.pumpWidget(testApp(_reply(reply(10), streaming: true)));
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(textX('上面的列表'), above);
      expect(textX('已经读过'), above);
      expect(textX('圆点项'), bullet);
      final widened = textX('第 10 项');
      expect(widened, greaterThan(nine));
      for (var i = 1; i <= 9; i++) {
        expect(textX('第 $i 项'), widened, reason: '第 $i 项');
      }
    });

    testWidgets('a nested list measures its own numbers', (tester) async {
      final nested = List.generate(10, (i) => '   ${i + 1}. 子项 ${i + 1}').join('\n');
      await tester.pumpWidget(testApp(_reply('1. 父项\n$nested\n2. 父项二')));
      await tester.pump();
      expect(tester.takeException(), isNull);
      final start = tester.getTopLeft(find.byType(MarkdownBody)).dx;
      final body = AppType.chatBody(tester.element(find.byType(MarkdownBody))).fontSize!;
      Finder starting(String text) =>
          find.byWidgetPredicate((w) => w is RichText && w.text.toPlainText().startsWith(text)).last;
      final parent = tester.getTopLeft(starting('父项二')).dx;
      expect(parent - start, closeTo(body * listGutterEm, 0.01));
      final one = tester.getTopLeft(find.text('子项 1', findRichText: true)).dx;
      final ten = tester.getTopLeft(find.text('子项 10', findRichText: true)).dx;
      expect(ten, closeTo(one, 0.5));
      expect(one - parent, greaterThan(body * listGutterEm));
    });

    testWidgets('a nested list reaching 10 while streaming widens all its items at once', (tester) async {
      String reply(int count) => '1. 父项\n${List.generate(count, (i) => '   ${i + 1}. 子项 ${i + 1}').join('\n')}';
      double textX(String text) => tester
          .getTopLeft(
            find.byWidgetPredicate(
              (w) => w is RichText && w.text.toPlainText().replaceAll('\uFFFC', '').trim() == text,
            ),
          )
          .dx;
      await tester.pumpWidget(testApp(_reply(reply(9), streaming: true)));
      await tester.pump();
      final parent = textX('父项');
      final narrow = textX('子项 1');
      await tester.pumpWidget(testApp(_reply(reply(10), streaming: true)));
      await tester.pump();
      expect(textX('父项'), parent);
      final wide = textX('子项 10');
      expect(wide, greaterThan(narrow));
      for (var i = 1; i <= 9; i++) {
        expect(textX('子项 $i'), closeTo(wide, 0.5), reason: '子项 $i');
      }
    });

    testWidgets('a nested list hangs its markers under the parent text', (tester) async {
      await tester.pumpWidget(testApp(_reply('- 父项\n  - 子项')));
      await tester.pump();
      final start = tester.getTopLeft(find.byType(MarkdownBody)).dx;
      Finder starting(String text) =>
          find.byWidgetPredicate((w) => w is RichText && w.text.toPlainText().startsWith(text)).last;
      final parent = tester.getTopLeft(starting('父项')).dx;
      final child = tester.getTopLeft(starting('子项')).dx;
      expect(child - parent, closeTo(parent - start, 0.5));
    });

    testWidgets('code blocks: wrap toggle, diff rows, Mermaid label', (tester) async {
      await tester.pumpWidget(testApp(Material(child: _reply(codeReply))));
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(find.text('Mermaid 图表'), findsOneWidget);
      expect(find.text('预览'), findsOneWidget);
      final rows = tester.widgetList<Container>(
        find.descendant(of: find.byType(CodeBlock).at(1), matching: find.byType(Container)),
      );
      expect(rows.where((c) => c.color != null), hasLength(3));
      final first = find.byType(CodeBlock).first;
      Finder sideways() => find.descendant(
        of: first,
        matching: find.byWidgetPredicate((w) => w is SingleChildScrollView && w.scrollDirection == Axis.horizontal),
      );
      expect(sideways(), findsOneWidget);
      await tester.tap(find.descendant(of: first, matching: find.byTooltip('自动换行')));
      await tester.pump();
      expect(sideways(), findsNothing);
    });

    testWidgets('dsh-ui blocks still render as cards', (tester) async {
      await tester.pumpWidget(
        testApp(
          _reply(
            '看这里：\n\n```dsh-ui\n{"type":"stack","title":"选一个方案","children":[\n'
            ' {"type":"options","id":"plan","options":[{"label":"方案 A"},{"label":"方案 B"}]}]}\n```',
          ),
        ),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(find.byType(CodeBlock), findsNothing);
      expect(find.text('选一个方案', findRichText: true), findsOneWidget);
    });
  });

  group('streaming', () {
    testWidgets('half-written markup never shows its markers', (tester) async {
      for (final (text, hidden) in [
        ('这是 **重点', '**'),
        ('运行 `npm ins', '`'),
        ('前文\n\n| 模型 | 价格 |', '|'),
        ('见[文档](https://exa', 'https://exa'),
      ]) {
        await tester.pumpWidget(testApp(_reply(text, streaming: true)));
        await tester.pump();
        expect(tester.takeException(), isNull, reason: text);
        expect(_paintedText(tester), isNot(contains(hidden)), reason: text);
        expect(find.byType(StreamingCursor), findsOneWidget, reason: text);
      }
    });

    testWidgets('the cursor rides after a closed fence and inside a table row', (tester) async {
      await tester.pumpWidget(testApp(_reply('```dart\nprint(1);\n```', streaming: true)));
      await tester.pump();
      expect(find.byType(StreamingCursor), findsOneWidget);
      expect(_paintedText(tester), isNot(contains('```')));

      await tester.pumpWidget(testApp(_reply('| a | b |\n|---|---|\n| 1 | 2 |', streaming: true)));
      await tester.pump();
      expect(find.byType(StreamingCursor), findsOneWidget);
      final table = tester.widget<Table>(find.byType(Table));
      expect(table.children.first.children, hasLength(2));
    });
  });

  testWidgets('a 3000-line reply lays out in reasonable time', (tester) async {
    final lines = <String>[];
    for (var i = 0; i < 300; i++) {
      lines
        ..add('## 第 $i 节')
        ..add('正文第 $i 段，含 **粗体**、`code`、公式 \$x_$i^2\$ 和价格 \$5 与 \$10。')
        ..add('')
        ..add('- 列表项 $i')
        ..add('- 另一项')
        ..add('')
        ..add('```dart')
        ..add('final v$i = $i;')
        ..add('```');
      while (lines.length % 10 != 0) {
        lines.add('');
      }
    }
    final text = lines.join('\n');
    expect(text.split('\n').length, greaterThanOrEqualTo(3000));
    final prepare = Stopwatch()..start();
    MarkdownBody.prepareSource(text, streaming: true);
    prepare.stop();
    final build = Stopwatch()..start();
    await tester.pumpWidget(testApp(_reply(text, streaming: true)));
    build.stop();
    final append = Stopwatch()..start();
    await tester.pumpWidget(testApp(_reply('$text\n\n追加的一句', streaming: true)));
    append.stop();
    final next = Stopwatch()..start();
    await tester.pumpWidget(testApp(_reply('$text\n\n追加的一句话', streaming: true)));
    next.stop();
    // ignore: avoid_print
    print(
      '3000-line reply: prepare ${prepare.elapsedMilliseconds} ms, '
      'first build+layout ${build.elapsedMilliseconds} ms, '
      'token appends ${append.elapsedMilliseconds} / ${next.elapsedMilliseconds} ms (debug, test engine)',
    );
    expect(tester.takeException(), isNull);
    expect(prepare.elapsedMilliseconds, lessThan(200));
  });
}
