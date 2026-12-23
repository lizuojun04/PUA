import 'dart:io';

import 'package:dsh_app/desktop/ui/workspace_panel.dart';
import 'package:dsh_app/state/artifact_files.dart';
import 'package:dsh_app/ui/chat/render/markdown_body.dart';
import 'package:flutter/gestures.dart';
import 'package:dsh_app/desktop/ui/workspace_tree.dart';
import 'package:dsh_app/state/artifacts.dart';
import 'package:dsh_app/state/session_hub.dart';
import 'package:dsh_app/ui/chat/agent_chat_list.dart';
import 'package:dsh_app/ui/chat/artifact_preview.dart';
import 'package:dsh_app/ui/chat/render/code_block.dart';
import 'package:dsh_app/ui/chat/widgets/image_gallery.dart';
import 'package:dsh_app/ui/chat/widgets/message_actions.dart';
import 'package:dsh_app/ui/session/workspace_files.dart';
import 'package:dsh_app/ui/theme/app_icons.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderTable;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../chat/support/harness.dart';
import '../chat/support/sample_chat.dart';
import '../files/support/files_harness.dart';
import 'support.dart';

void main() {
  setUpAll(loadTestFonts);
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<void> mount(
    WidgetTester tester,
    MemoryWorkspace ws, {
    double width = 840,
    Brightness brightness = Brightness.light,
    _PdfChannel? pdf,
  }) async {
    useDesktop(tester, const Size(1500, 860));
    await tester.pumpWidget(
      filesApp(
        Scaffold(
          body: DesktopWorkspaceHost(
            available: true,
            child: Row(
              children: [
                Expanded(
                  child: Builder(
                    builder: (context) => TextButton(
                      onPressed: () => openPreview(
                        context,
                        const ArtifactPreviewPage(
                          sessionId: 's1',
                          artifact: Artifact(path: 'README.md', origin: ArtifactOrigin.linked, turn: 0),
                        ),
                      ),
                      child: const Text('from chat'),
                    ),
                  ),
                ),
                SizedBox(
                  width: width,
                  child: const WorkspaceFilesTab(sessionId: 's1', agent: true),
                ),
              ],
            ),
          ),
        ),
        ws,
        brightness: brightness,
        overrides: [
          agentSessionIdProvider.overrideWithValue('s1'),
          if (pdf != null) ...[
            filesChannelProvider.overrideWithValue(pdf),
            artifactFilesProvider.overrideWithValue(_PdfFiles()),
          ],
          sessionArtifactsProvider.overrideWith((ref, id) => []),
        ],
      ),
    );
    await pumpFrames(tester, 8);
  }

  testWidgets('fullscreen keeps the tree and arrow keys browse files in the current folder', (tester) async {
    await mount(tester, sampleWorkspace());
    await tester.tap(find.text('from chat'));
    await pumpFrames(tester, 6);
    await tester.tap(find.byIcon(AppIcons.fullscreen));
    await pumpFrames(tester, 6);
    await tester.tap(find.byIcon(AppIcons.sidebar));
    await pumpFrames(tester, 3);
    await tester.tap(find.text('lib'));
    await pumpFrames(tester, 5);
    await tester.tap(find.text('login_page.dart'));
    await pumpFrames(tester, 5);
    String current() => tester.widget<ArtifactPreviewPage>(find.byType(ArtifactPreviewPage)).artifact.name;
    expect(find.byType(WorkspaceTree), findsOneWidget);
    expect(current(), 'login_page.dart');
    for (final key in [LogicalKeyboardKey.arrowRight, LogicalKeyboardKey.arrowRight, LogicalKeyboardKey.arrowLeft]) {
      await tester.sendKeyEvent(key);
      await pumpFrames(tester, 4);
      expect(current(), key == LogicalKeyboardKey.arrowRight ? 'main.dart' : 'login_page.dart');
      expect(find.byType(WorkspaceTree), findsOneWidget);
    }
    expect(find.text('main.dart'), findsOneWidget);
    await tester.tap(find.descendant(of: find.byType(WorkspaceTree), matching: find.byType(TextField)));
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await pumpFrames(tester, 3);
    expect(current(), 'login_page.dart');
  });

  testWidgets('file tab hover uses the dark surface in dark mode', (tester) async {
    await mount(tester, sampleWorkspace(), brightness: Brightness.dark);
    await tester.tap(find.text('from chat'));
    await pumpFrames(tester, 6);
    final tab = find.byTooltip('README.md');
    final decoration = Theme.of(tester.element(tab)).tooltipTheme.decoration! as BoxDecoration;
    expect(decoration.color!.computeLuminance(), lessThan(.3));
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer();
    await mouse.moveTo(tester.getCenter(tab));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.byWidgetPredicate((w) => w is DecoratedBox && w.decoration == decoration), findsOneWidget);
    await mouse.removePointer();
    await tester.pumpAndSettle();
  });

  testWidgets('desktop image zoom supports buttons, wheel and reset', (tester) async {
    await tester.pumpWidget(
      testApp(
        const Scaffold(
          body: ZoomableImage(controls: true, child: ColoredBox(color: Colors.blue)),
        ),
      ),
    );
    await tester.tap(find.byIcon(AppIcons.decrement));
    await tester.pump();
    expect(find.text('75%'), findsOneWidget);
    await tester.tap(find.byIcon(AppIcons.increment));
    await tester.pump();
    expect(find.text('100%'), findsOneWidget);
    await tester.sendEventToBinding(
      PointerScrollEvent(position: tester.getCenter(find.byType(ZoomableImage)), scrollDelta: const Offset(0, -120)),
    );
    await tester.pump();
    expect(find.text('125%'), findsOneWidget);
    await tester.tap(find.text('125%'));
    await tester.pump();
    expect(find.text('100%'), findsOneWidget);
  });

  testWidgets('tree, chat links, nested files, tabs and full width keep a single renderer', (tester) async {
    final ws = sampleWorkspace();
    await mount(tester, ws);
    await tester.tap(find.text('from chat'));
    await pumpFrames(tester, 6);
    expect(find.byType(WorkspaceTree), findsOneWidget);
    expect(find.textContaining('登录演示', findRichText: true), findsWidgets);
    expect(find.text('from chat'), findsOneWidget);
    await tester.tap(find.text('lib'));
    await pumpFrames(tester, 5);
    await tester.tap(find.text('main.dart'));
    await pumpFrames(tester, 5);
    final code = tester.widget<CodeBlock>(find.byType(CodeBlock));
    expect(code.workspace, isTrue);
    expect(code.language, 'dart');
    await tester.tap(find.byIcon(AppIcons.fullscreen));
    await pumpFrames(tester, 8);
    expect(find.text('from chat'), findsNothing);
    expect(tester.getSize(find.byType(CodeBlock)).width, 1500 - 96);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await pumpFrames(tester, 8);
    expect(find.text('from chat'), findsOneWidget);
    expect(ws.calls.where((c) => c == 'read lib/main.dart'), hasLength(1));
    await tester.tap(find.text('from chat'));
    await pumpFrames(tester, 5);
    expect(ws.calls.where((c) => c == 'read README.md'), hasLength(1));
    await tester.tap(find.byIcon(AppIcons.sidebar));
    await pumpFrames(tester, 3);
    expect(find.byType(WorkspaceTree), findsNothing);
    await tester.tap(find.text('main.dart'));
    await pumpFrames(tester, 3);
    expect(find.byType(WorkspaceTree), findsNothing);
    expect(tester.widget<CodeBlock>(find.byType(CodeBlock)).language, 'dart');
    await tester.tap(find.byIcon(AppIcons.close).last);
    await pumpFrames(tester, 4);
    expect(find.textContaining('登录演示', findRichText: true), findsWidgets);
    await tester.tap(find.byIcon(AppIcons.close).last);
    await pumpFrames(tester, 4);
    expect(find.byType(WorkspaceTree), findsOneWidget);
  });

  testWidgets('a Markdown file column can shrink independently inside the workspace panel', (tester) async {
    await mount(
      tester,
      sampleWorkspace()..write('README.md', '| Experiment | Run |\n| --- | --- |\n| Some long title | 3 |'),
    );
    await tester.tap(find.text('from chat'));
    await pumpFrames(tester, 6);
    final grid = tester.renderObject<RenderTable>(find.byType(Table));
    final cells = grid.row(0).toList();
    final width = cells.first.size.width;
    final other = cells.last.size.width;
    final edge = grid.localToGlobal(Offset(width, 12));
    await tester.dragFrom(edge, const Offset(-40, 0), kind: PointerDeviceKind.mouse);
    await pumpFrames(tester, 4);
    expect(cells.first.size.width, closeTo(width - 40, 1));
    expect(cells.last.size.width, other);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Markdown has the same inset in the panel and full screen', (tester) async {
    await mount(tester, sampleWorkspace(), width: 520);
    await tester.tap(find.text('from chat'));
    await pumpFrames(tester, 6);
    void check(double left) {
      final rect = tester.getRect(find.byType(MarkdownBody));
      expect(rect.left, left + 48);
      expect(rect.right, 1500 - 48);
    }

    check(980);
    await tester.tap(find.byIcon(AppIcons.fullscreen));
    await pumpFrames(tester, 6);
    check(0);
  });

  testWidgets('PDF wheel scrolls without zoom, buttons scale and the bottom scrollbar pans', (tester) async {
    final pdf = _PdfChannel();
    await mount(tester, sampleWorkspace()..write('tide.pdf', 'fixture'), width: 520, pdf: pdf);
    await tester.tap(find.text('tide.pdf'));
    await pumpFrames(tester, 10);
    final page = find.byWidgetPredicate((w) => w is Image && w.semanticLabel == '第 1 页');
    expect(page, findsOneWidget);
    expect(pdf.widths, contains(1024));
    await tester.tap(find.byIcon(AppIcons.fullscreen));
    await pumpFrames(tester, 8);
    expect(pdf.widths, contains(1600));
    expect(find.byType(InteractiveViewer), findsNothing);
    final before = tester.getRect(page);
    await tester.sendEventToBinding(
      PointerScrollEvent(position: const Offset(700, 320), scrollDelta: const Offset(0, 120)),
    );
    await pumpFrames(tester, 6);
    final after = tester.getRect(page);
    expect(after.top, lessThan(before.top));
    expect(after.width, before.width);
    await tester.tap(find.byTooltip('放大'));
    await pumpFrames(tester, 8);
    expect(tester.getSize(page).width, closeTo(before.width * 1.25, 1));
    expect(pdf.widths, contains(2400));
    final bar = find.byWidgetPredicate((w) => w is Scrollbar && w.thumbVisibility == true);
    final bounds = tester.getRect(bar);
    final left = tester.getTopLeft(page).dx;
    final mouse = await tester.startGesture(Offset(bounds.center.dx, bounds.bottom - 6), kind: PointerDeviceKind.mouse);
    await tester.pump();
    await mouse.moveBy(const Offset(50, 0));
    await tester.pump();
    await mouse.moveBy(const Offset(60, 0));
    await mouse.up();
    await pumpFrames(tester, 5);
    expect(tester.getTopLeft(page).dx, lessThan(left));
    await tester.tap(find.byTooltip('缩小'));
    await pumpFrames(tester, 5);
    expect(find.text('100%'), findsOneWidget);
    expect(bar, findsNothing);
    await tester.tap(find.byTooltip('缩小'));
    await pumpFrames(tester, 5);
    expect(tester.getSize(page).width, closeTo(before.width * .75, 1));
    await tester.tap(find.text('75%'));
    await pumpFrames(tester, 5);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await pumpFrames(tester, 5);
    expect(tester.getSize(page).width, 520 - 24);
  });

  testWidgets('narrow pane switches between preview and tree, including static HTML and patch', (tester) async {
    final ws = sampleWorkspace()
      ..write('a.html', '<h1>Local title</h1><script>bad()</script>')
      ..write('b.patch', '@@ -1 +1 @@\n-old\n+new');
    await mount(tester, ws, width: 350);
    await tester.tap(find.text('a.html'));
    await pumpFrames(tester, 12);
    expect(find.byType(WorkspaceTree), findsNothing);
    expect(find.textContaining('Local title', findRichText: true), findsWidgets);
    expect(find.textContaining('bad()', findRichText: true), findsNothing);
    await tester.tap(find.byKey(const ValueKey('preview-source')));
    await pumpFrames(tester, 5);
    expect(tester.widget<CodeBlock>(find.byType(CodeBlock)).language, 'xml');
    await tester.tap(find.byIcon(AppIcons.sidebar));
    await pumpFrames(tester, 5);
    await tester.tap(find.text('b.patch'));
    await pumpFrames(tester, 5);
    expect(tester.widget<CodeBlock>(find.byType(CodeBlock)).language, 'diff');
    expect(find.text('from chat'), findsOneWidget);
  });

  testWidgets('Fork enabled on a steered turn does not reveal intermediate toolbars', (tester) async {
    useDesktop(tester, const Size(1024, 900));
    final now = DateTime(2026);
    for (final running in [true, false]) {
      await tester.pumpWidget(
        testApp(
          Scaffold(
            body: AgentChatList(
              items: [
                user(1, 'ask'),
                assistant(2, 'plan'),
                assistant(3, 'progress'),
                user(4, 'steer'),
                assistant(5, 'answer'),
              ],
              turns: [
                TurnTrace(
                  turn: 1,
                  startSeq: 0,
                  start: now,
                  spans: const [],
                  end: running ? null : now,
                  endSeq: running ? null : 6,
                ),
              ],
              running: running,
              onFork: (_) {},
            ),
          ),
        ),
      );
      await pumpFrames(tester, 10);
      expect(find.byType(ReplyActionRow), findsNWidgets(running ? 0 : 1));
    }
  });
}

class _PdfFiles extends ArtifactFiles {
  _PdfFiles() : super(connection: null, channel: const FilesChannel());
  @override
  bool get isLocal => true;
  @override
  Future<File> materialize(
    String sessionId,
    Artifact artifact, {
    void Function(double?)? onProgress,
    int maxBytes = maxRemoteArtifactBytes,
    bool asked = false,
  }) async => File(artifact.path);
}

class _PdfChannel extends FilesChannel {
  final widths = <int>[];
  @override
  Future<List<({int width, int height})>> pdfInfo(String hostPath) async => List.filled(2, (width: 600, height: 795));
  @override
  Future<Uint8List> pdfPage(String hostPath, int page, int width) async {
    widths.add(width);
    return tinyPng;
  }

  @override
  Future<void> pdfClose() async {}
}
