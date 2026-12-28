import 'package:dsh_app/desktop/platform.dart';
import 'package:dsh_app/plugins/client_plugins.dart';
import 'package:dsh_app/ui/chat/dsh_ui/dsh_ui_app_block.dart';
import 'package:dsh_app/ui/chat/dsh_ui/dsh_ui_app_session.dart';
import 'package:dsh_app/ui/chat/render/code_block.dart';
import 'package:dsh_app/ui/chat/render/code_viewport.dart';
import 'package:dsh_app/ui/chat/render/html_block.dart';
import 'package:dsh_app/ui/chat/render/markdown_body.dart';
import 'package:dsh_app/ui/chat/render/markdown_fence.dart';
import 'package:dsh_app/ui/chat/render/markdown_image.dart';
import 'package:dsh_app/ui/chat/render/markdown_math.dart';
import 'package:dsh_app/ui/chat/render/mermaid_preview.dart';
import 'package:dsh_app/ui/theme/app_icons.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/harness.dart';

Widget _page(
  String text,
  Map<String, String> fences, {
  Map<String, Map<String, String>> renderers = const {},
  bool streaming = false,
}) => testApp(
  Scaffold(
    body: SingleChildScrollView(
      child: MarkdownBody(text: text, streaming: streaming),
    ),
  ),
  overrides: [clientPluginsProvider.overrideWithValue(ClientPlugins(fences: fences, renderers: renderers))],
);

List<String> _clipboard(WidgetTester tester) {
  final copied = <String>[];
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
    if (call.method == 'Clipboard.setData') copied.add((call.arguments as Map)['text'] as String);
    return null;
  });
  return copied;
}

void main() {
  setUpAll(loadTestFonts);

  test('one pass preserves whitespace, blank lines, dollar escapes and literal fields', () {
    expect(
      expandFence(' a.*\$1.*.*4.*5.*6.*7.*8.*9 \n\n', {
        'header': 'start',
        'line': r'[$0][$1][$2][$3][$9][$$][$x]',
        'split': '.*',
        'footer': 'end',
      }),
      'start\n'
      r'[ a.*$1.*.*4.*5.*6.*7.*8.*9 ][ a][$1][][9 ][$][$x]'
      '\n'
      r'[][][][][][$][$x]'
      '\nend',
    );
  });

  testWidgets('TSV keeps literal cells, header, horizontal scrolling and source copy', (tester) async {
    debugDesktop = defaultTargetPlatform == TargetPlatform.linux;
    addTearDown(() => debugDesktop = false);
    usePhoneView(tester);
    final copied = _clipboard(tester);

    const source =
        'Name\tDescription\tValue\n**literal** | <b>text</b>\t![image](https://example.org/chart.png)\t42\n短行\t';
    await tester.pumpWidget(_page('```TSV extra\n$source\n```', {'tsv': 'table'}));
    await tester.pumpAndSettle();
    final table = tester.widget<Table>(find.byType(Table));
    expect(table.children, hasLength(3));
    expect(table.children.every((row) => row.children.length == 3), isTrue);
    expect(table.children.first.decoration, isNotNull);
    expect(table.children[1].decoration, isNull);
    expect(find.text('**literal** | <b>text</b>', findRichText: true), findsOneWidget);
    expect(find.text('![image](https://example.org/chart.png)', findRichText: true), findsOneWidget);
    expect(find.byType(MarkdownImage), findsNothing);
    expect(find.byType(CodeWrapButton), findsNothing);
    final scroller = Scrollable.of(tester.element(find.byType(Table)), axis: Axis.horizontal);
    expect(scroller.position.maxScrollExtent, greaterThan(0));
    await tester.tap(find.byTooltip('复制'));
    await tester.pumpAndSettle();
    expect(copied.single, source);
  }, variant: const TargetPlatformVariant({TargetPlatform.android, TargetPlatform.linux}));

  testWidgets('aliases use the existing Mermaid, display math and code renderers', (tester) async {
    await tester.pumpWidget(
      _page('```chart\ngraph LR\n A --> B\n```\n\n```equation\na^2\n```\n\n```py3 title\nprint(42)\n```', {
        'chart': 'mermaid',
        'equation': 'math',
        'py3': 'code:python',
        'python': 'table',
      }),
    );
    await tester.pumpAndSettle();
    expect(find.byTooltip('预览'), findsOneWidget);
    final formula = tester.widget<MathFormula>(find.byType(MathFormula));
    expect(formula.display, isTrue);
    expect(formula.tex, 'a^2');
    final python = tester.widget<CodeBlock>(find.byType(CodeBlock).last);
    expect(python.language, 'python');
    expect(python.code, 'print(42)');
    expect(find.byType(Table), findsNothing);
  });

  testWidgets('explicit code cannot launch previews or route to app fences', (tester) async {
    debugDshAppWebView = true;
    addTearDown(() => debugDshAppWebView = null);
    await tester.pumpWidget(
      _page('```web\n<html>literal</html>\n```\n\n```app\nsource\n```\n\n```mermaid\nsource\n```', {
        'web': 'code:html',
        'app': 'code:dsh-app',
        'mermaid': 'code',
      }),
    );
    await tester.pumpAndSettle();
    expect(tester.widgetList<CodeBlock>(find.byType(CodeBlock)).map((b) => b.language), ['html', 'dsh-app', 'mermaid']);
    expect(find.byType(HtmlFenceBlock), findsNothing);
    expect(find.byType(DshUiAppBlock), findsNothing);
    expect(find.byTooltip('预览'), findsNothing);
    expect(find.byTooltip('复制'), findsNWidgets(3));
  });

  testWidgets('partial table and formula fences stay copyable until closed', (tester) async {
    for (final renderer in ['table', 'math']) {
      const source = 'x\ty';
      final fences = {'partial': renderer};
      await tester.pumpWidget(_page('```partial\n$source', fences, streaming: true));
      await tester.pump();
      expect(tester.widget<CodeBlock>(find.byType(CodeBlock)).code, source);
      expect(find.byType(MathFormula), findsNothing);
      expect(find.byType(Table), findsNothing);
      await tester.pumpWidget(_page('```partial\n$source\n```', fences, streaming: true));
      await tester.pump();
      expect(find.byType(renderer == 'table' ? Table : MathFormula), findsOneWidget);
    }
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a cached closed fence follows plugin activation and removal', (tester) async {
    var plugins = const ClientPlugins();
    await tester.pumpWidget(
      testApp(
        const Scaffold(body: MarkdownBody(text: '```table\nA\tB\n1\t2\n```', reveal: true)),
        overrides: [clientPluginsProvider.overrideWith((_) => plugins)],
      ),
    );
    await tester.pumpAndSettle();
    final container = ProviderScope.containerOf(tester.element(find.byType(MarkdownBody)), listen: false);
    expect(find.byType(Table), findsNothing);
    plugins = const ClientPlugins(fences: {'table': 'table'});
    container.invalidate(clientPluginsProvider);
    await tester.pumpAndSettle();
    expect(find.byType(Table), findsOneWidget);
    plugins = const ClientPlugins();
    container.invalidate(clientPluginsProvider);
    await tester.pumpAndSettle();
    expect(find.byType(Table), findsNothing);
    expect(find.byType(CodeWrapButton), findsOneWidget);
  });

  testWidgets('a named rule makes metric rows into a table but copies the log', (tester) async {
    final copied = _clipboard(tester);
    const log = 'speed=4\ncost=9';
    final plugin = ClientPlugin.parse({
      'apiVersion': 1,
      'id': 'measure',
      'name': 'Measure',
      'markdown': {
        'fences': {'benchlog': 'render:bench'},
        'renderers': {
          'bench': {'target': 'table', 'header': 'Metric\tValue', 'split': '=', 'line': '\$1\t\$2', 'footer': 'End'},
        },
      },
    })!;
    await tester.pumpWidget(_page('~~~benchlog\n$log\n~~~', plugin.fences, renderers: plugin.renderers));
    await tester.pumpAndSettle();
    final table = tester.widget<Table>(find.byType(Table));
    expect(table.children, hasLength(4));
    expect(table.children.first.children, hasLength(2));
    for (final text in ['Metric', 'Value', 'speed', '4', 'cost', '9', 'End']) {
      expect(find.text(text, findRichText: true), findsOneWidget);
    }
    await tester.tap(find.byTooltip('复制'));
    await tester.pumpAndSettle();
    expect(copied.single, log);
  });

  testWidgets('a cached rule refreshes its template and highlighter, keeping the input for copy', (tester) async {
    final copied = _clipboard(tester);
    var rule = {'target': 'code', 'line': r'raw: $0'};
    await tester.pumpWidget(
      testApp(
        const Scaffold(body: MarkdownBody(text: '~~~log\n42\n~~~', reveal: true)),
        overrides: [
          clientPluginsProvider.overrideWith(
            (_) => ClientPlugins(fences: const {'log': 'render:logger'}, renderers: {'logger': rule}),
          ),
        ],
      ),
    );
    await tester.pumpAndSettle();
    CodeBlock code() => tester.widget<CodeBlock>(find.byType(CodeBlock));
    expect(find.text('raw: 42', findRichText: true), findsOneWidget);
    expect(code().language, 'log');
    rule = {'target': 'code:python', 'line': r'print($0)'};
    ProviderScope.containerOf(
      tester.element(find.byType(MarkdownBody)),
      listen: false,
    ).invalidate(clientPluginsProvider);
    await tester.pumpAndSettle();
    expect(find.text('print(42)', findRichText: true), findsOneWidget);
    expect(code().language, 'python');
    await tester.tap(find.byTooltip('复制'));
    await tester.pumpAndSettle();
    expect(copied.single, '42');
  });

  testWidgets('formula and diagram previews copy the unexpanded source', (tester) async {
    debugDesktop = true;
    addTearDown(() => debugDesktop = false);
    final copied = _clipboard(tester);
    await tester.pumpWidget(
      _page(
        '~~~square\nx\n~~~\n\n~~~edge\nA:B\n~~~',
        {'square': 'render:squared', 'edge': 'render:flow'},
        renderers: {
          'squared': {'target': 'math', 'line': r'$0^2'},
          'flow': {'target': 'mermaid', 'header': 'graph LR', 'line': r'$1 --> $2', 'split': ':'},
        },
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.widget<MathFormula>(find.byType(MathFormula)).tex, 'x^2');
    await tester.tap(find.byType(MathFormula));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(AppIcons.code));
    await tester.pumpAndSettle();
    expect(find.text('x'), findsOneWidget);
    await tester.tap(find.descendant(of: find.byType(Dialog), matching: find.byIcon(AppIcons.copy)));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(AppIcons.close));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('预览'));
    await tester.pumpAndSettle();
    expect(tester.widget<MermaidPreviewPage>(find.byType(MermaidPreviewPage)).source, 'graph LR\nA --> B');
    await tester.tap(find.byIcon(AppIcons.copy));
    await tester.pumpAndSettle();
    expect(copied, ['x', 'A:B']);
  });

  testWidgets('unknown, cyclic and unsupported targets fall back to the original fence', (tester) async {
    await tester.pumpWidget(
      _page(
        '~~~math\nx\n~~~\n\n~~~custom\nfoo\n~~~\n\n~~~other\nbar\n~~~',
        {'math': 'render:absent', 'custom': 'render:loop', 'other': 'render:unsafe'},
        renderers: {
          'loop': {'target': 'render:loop', 'line': 'hidden'},
          'unsafe': {'target': 'dsh-app', 'line': 'hidden'},
        },
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.widget<MathFormula>(find.byType(MathFormula)).tex, 'x');
    expect(find.byType(DshUiAppBlock), findsNothing);
    final blocks = tester.widgetList<CodeBlock>(find.byType(CodeBlock));
    expect(blocks.map((block) => block.code), ['foo', 'bar']);
    expect(blocks.every((block) => block.renderedCode == null), isTrue);
  });

  testWidgets('standalone Markdown without a provider scope retains built-ins', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: testTheme(Brightness.light),
        home: const Scaffold(body: MarkdownBody(text: '~~~math\nx\n~~~\n\n~~~table\na\tb\n~~~')),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(MathFormula), findsOneWidget);
    expect(find.byType(Table), findsNothing);
    expect(tester.widget<CodeBlock>(find.byType(CodeBlock)).language, 'table');
  });
}
