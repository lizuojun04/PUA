import 'package:dsh_app/desktop/platform.dart';
import 'package:dsh_app/ui/chat/render/markdown_body.dart';
import 'package:dsh_app/ui/chat/render/mermaid_preview.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mermaid_flutter/mermaid_flutter.dart';

import '../chat/support/harness.dart';

void main() {
  setUpAll(loadTestFonts);
  setUp(() => debugDesktop = true);
  tearDown(() => debugDesktop = false);

  testWidgets('a Mermaid fence opens the local preview and returns to the message', (tester) async {
    await tester.pumpWidget(
      testApp(const Scaffold(body: MarkdownBody(text: '```mermaid\nflowchart TD\n A --> B\n```'))),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('预览'));
    await tester.pumpAndSettle();
    expect(find.byType(MermaidDiagram), findsOneWidget);
    await tester.tap(find.byTooltip('返回'));
    await tester.pumpAndSettle();
    expect(find.byType(MarkdownBody), findsOneWidget);
  });

  for (final source in [
    'flowchart LR\n A[会话] --> B{AgentHub}\n B --> C[Codex]\n B --> D[DSH]',
    'sequenceDiagram\n Client->>Host: preview\n Host-->>Client: events',
    'classDiagram\n Agent <|-- Codex',
  ]) {
    testWidgets('desktop draws ${source.split('\n').first} without a WebView', (tester) async {
      await tester.pumpWidget(testApp(MermaidPreviewPage(source: source)));
      await tester.pumpAndSettle();
      expect(find.byType(MermaidDiagram), findsOneWidget);
      final canvas = find.descendant(of: find.byType(MermaidDiagram), matching: find.byType(CustomPaint));
      expect(tester.getSize(canvas.first).width, greaterThan(20));
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('invalid source keeps the chart page usable', (tester) async {
    await tester.pumpWidget(testApp(const MermaidPreviewPage(source: 'invalid syntax')));
    await tester.pumpAndSettle();
    expect(find.text('图表语法有误'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
