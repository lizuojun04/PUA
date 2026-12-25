import 'package:dsh_app/state/artifacts.dart';
import 'package:dsh_app/ui/chat/artifact_preview.dart';
import 'package:dsh_app/ui/chat/preview/desktop_document.dart';
import 'package:dsh_app/ui/chat/render/markdown_image.dart';
import 'package:dsh_app/ui/theme/app_icons.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../chat/support/harness.dart';
import '../files/support/files_harness.dart';
import '../media/support.dart' show FakeMediaReader, drawPicture;
import 'support.dart';

void main() {
  setUpAll(loadTestFonts);

  Future<FakeMediaReader> mount(WidgetTester tester, String html, {double width = 900}) async {
    useDesktop(tester, Size(width, 900));
    final ws = MemoryWorkspace()..write('实验/index.html', html);
    final reader = FakeMediaReader({'图 1.png': (await tester.runAsync(() => drawPicture(120, 90)))!});
    await tester.pumpWidget(
      filesApp(
        const Scaffold(
          body: DesktopDocument(
            sessionId: 's1',
            artifact: Artifact(path: '/root/work/实验/index.html', origin: ArtifactOrigin.linked, turn: 0),
            svg: false,
          ),
        ),
        ws,
        overrides: [workspaceImageReaderProvider.overrideWithValue(CachedImageReader(reader))],
      ),
    );
    await pumpFrames(tester, 10);
    return reader;
  }

  testWidgets('HTML styles wrap adjacent navigation links and stack image grids in a narrow pane', (tester) async {
    final reader = await mount(tester, '''
      <style>
        nav{display:flex;flex-wrap:wrap;gap:8px}
        nav a{padding:6px 10px} a:hover{text-decoration:underline}
        article{display:grid;grid-template-columns:32% 1fr;gap:20px}
      </style>
      <nav><a href="#first">First section</a><a href="#next">Next section</a><a href="#last">Last section</a></nav>
      <article id="first"><aside><img src="开局图/图%201.png?rev=2"></aside><div>Scene description</div></article>
      <script>bad()</script><dialog>closed dialog</dialog>
    ''');
    expect(reader.reads, ['/root/work/实验/开局图/图 1.png']);
    expect(find.textContaining('bad()', findRichText: true), findsNothing);
    expect(find.textContaining('closed dialog', findRichText: true), findsNothing);
    Rect text(String s) => tester.getRect(find.text(s, findRichText: true));
    expect(text('First section').right, lessThan(text('Next section').left));
    expect(tester.getRect(find.byType(MarkdownImage)).right, lessThan(text('Scene description').left));
    tester.view.physicalSize = const Size(240, 900);
    await pumpFrames(tester, 3);
    expect(text('Last section').top, greaterThan(text('First section').bottom));
    expect(tester.getRect(find.byType(MarkdownImage)).bottom, lessThan(text('Scene description').top));
    expect(tester.takeException(), isNull);
  });

  testWidgets('relative video links and video sources open the workspace player without losing the page', (
    tester,
  ) async {
    final reader = await mount(tester, '''
      <a href="回放/scene%201.mp4?download=1" target="_blank">100002</a>
      <video controls poster="图%201.png"><source src="回放/2.webm"></video>
      <video src="3.mp4"></video>
      <img src="https://example.invalid/no-network.png" alt="unavailable">
    ''');
    expect(reader.reads, ['/root/work/实验/图 1.png']);
    expect(find.byType(ArtifactPreviewPage), findsNothing);
    for (final (control, path) in [
      (find.text('▶ 100002', findRichText: true), '回放/scene 1.mp4'),
      (find.byIcon(AppIcons.playVideo).first, '回放/2.webm'),
      (find.byIcon(AppIcons.playVideo).last, '3.mp4'),
    ]) {
      await tester.tap(control);
      await pumpFrames(tester, 10);
      final page = tester.widget<ArtifactPreviewPage>(find.byType(ArtifactPreviewPage));
      expect(page.artifact.path, '/root/work/实验/$path');
      expect(page.sessionId, 's1');
      expect(page.embedded, isTrue);
      await tester.tap(find.byType(CloseButton));
      await pumpFrames(tester, 15);
      expect(find.byType(ArtifactPreviewPage), findsNothing);
      expect(find.byType(DesktopDocument), findsOneWidget);
    }
    expect(tester.takeException(), isNull);
  });
}
