import 'package:dsh_app/state/agent_channel_models.dart';
import 'package:dsh_app/desktop/platform.dart';
import 'package:dsh_app/state/agent_backend_state.dart';
import 'package:dsh_app/state/agent_settings_state.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:dsh_app/state/host_projection.dart';
import 'package:dsh_app/state/model_channels_state.dart';
import 'package:dsh_app/ui/chat/render/code_block.dart';
import 'package:dsh_app/ui/chat/render/markdown_prepare.dart';
import 'package:dsh_app/ui/workspace/agent_folder.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../chat/support/harness.dart';

class _Computer extends ActiveHostController {
  @override
  HostRef build() => HostRef.thisComputer;
}

void main() {
  setUpAll(loadTestFonts);
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    debugDesktop = true;
  });
  tearDown(() => debugDesktop = null);

  test('an unknown adapter keeps its advertised controls and opaque model IDs across discovery', () {
    final row = AgentBackendInfo.fromJson({
      'id': 'sample',
      'label': 'Sample',
      'installed': true,
      'kind': 'native',
      'features': {
        'supportsPreviewBeforeWake': true,
        'supportsApiKey': true,
        'defaultModes': ['audit'],
      },
    });
    final features = AgentBackendInfo.fromJson(row.toSummaryJson()).features;
    expect(features.previewBeforeWake, isTrue);
    expect(features.supportsApiKey, isTrue);
    expect(advertisedModes(features.defaultModes).single.id, 'audit');
    expect(features.steer, isFalse);
    final channel = ModelChannel.fromJson({
      'modelOptions': {
        'sample': [
          {'id': 'opaque/123', 'label': 'Example'},
        ],
      },
    });
    expect(channelModelOptions('sample', channel).single.id, 'opaque/123');
    expect(channelModelOptions('other', channel), isEmpty);
  });

  test('assigned gateway models are selectable and persist before the first session', () async {
    Map<String, Object?>? saved;
    final container = ProviderContainer(
      overrides: [
        activeHostProvider.overrideWith(_Computer.new),
        hostPreferencesWriterProvider.overrideWithValue((changes) async {
          saved = changes;
          return {
            'defaults': {changes['backend']: changes},
          };
        }),
        agentBackendsProvider.overrideWith(
          (ref) async => const AgentBackendsSnapshot(
            live: [],
            backends: [
              AgentBackendInfo(
                id: 'acp:dsh',
                label: 'DSH',
                installed: true,
                acp: true,
                activeChannel: AgentActiveChannelSummary(id: 'ch', name: 'Gateway'),
              ),
              AgentBackendInfo(
                id: 'codex',
                label: 'Codex',
                installed: true,
                acp: false,
                activeChannel: AgentActiveChannelSummary(id: 'ch', name: 'Gateway'),
              ),
            ],
          ),
        ),
        modelChannelsProvider.overrideWith(
          (ref) async => const ModelChannels(
            channels: [
              ModelChannel(
                id: 'ch',
                name: 'Gateway',
                uses: {'acp:dsh', 'codex'},
                models: ['kimi-k3[1m]', 'glm-5', 'kimi-k3'],
                modelOptions: {
                  'acp:dsh': [
                    AgentOption(id: '["pua","kimi-k3"]', label: 'kimi-k3'),
                    AgentOption(id: '["pua","glm-5"]', label: 'glm-5'),
                  ],
                  'codex': [AgentOption(id: 'glm-5', label: 'glm-5')],
                },
              ),
              ModelChannel(id: 'other', name: 'Other', uses: {'claude'}, models: ['other-model']),
            ],
          ),
        ),
      ],
    );
    addTearDown(container.dispose);
    final provider = agentChatDefaultsProvider('acp:dsh');
    container.listen(provider, (_, _) {});
    await container.read(agentBackendsProvider.future);
    await container.read(modelChannelsProvider.future);
    await container.pump();
    final defaults = container.read(provider);
    expect(defaults.models.map((m) => m.label), ['kimi-k3', 'glm-5']);
    expect(defaults.model, '["pua","kimi-k3"]');
    expect(container.read(agentChatDefaultsProvider('codex')).models.last.id, 'glm-5');
    await container.read(provider.notifier).pick(model: defaults.models.last.id);
    expect(saved?['backend'], 'acp:dsh');
    expect(saved?['model'], '["pua","glm-5"]');
    expect(container.read(provider).model, '["pua","glm-5"]');
  });

  testWidgets('a local directory may be entered before starting the first conversation', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [activeHostProvider.overrideWith(_Computer.new)],
        child: testApp(
          Scaffold(
            body: Consumer(
              builder: (context, ref, _) => TextButton(
                onPressed: () => pickAgentFolder(context, ref),
                child: Text(ref.watch(agentNewChatCwdProvider) ?? 'choose'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('choose'));
    await tester.pumpAndSettle();
    final field = find.byKey(const ValueKey('agent-folder-path'));
    await tester.enterText(field, '/tmp');
    await tester.runAsync(() async {
      tester.widget<TextField>(field).onSubmitted!('/tmp');
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await tester.pumpAndSettle();
    expect(find.widgetWithText(TextButton, '/tmp'), findsOneWidget);
  });

  test('document navigation wraps without changing fenced examples', () {
    const links = '[pr](pr.md) · [review](review.md)（note）';
    expect(wrapDocumentLinks(links), '[pr](pr.md)  \n[review](review.md)  \n（note）');
    const fenced = '~~~md\n$links\n~~~';
    expect(wrapDocumentLinks(fenced), fenced);
  });

  testWidgets('desktop replies and source previews use the same monospaced Tokyo Night tokens', (tester) async {
    const code = "client: link is SshHostLink\n  ? ref.read('FakeType()') : client, // 测试";
    for (final workspace in [false, true]) {
      await tester.pumpWidget(
        testApp(
          Scaffold(
            body: CodeBlock(code: code, language: 'dart', workspace: workspace),
          ),
          brightness: Brightness.dark,
        ),
      );
      await tester.pump();
      final span = tester
          .widgetList<Text>(find.byType(Text))
          .map((t) => t.textSpan)
          .whereType<TextSpan>()
          .singleWhere((s) => s.toPlainText() == code);
      expect(span.style?.fontFamily, 'JetBrainsMono');
      final styles = <String, TextStyle?>{};
      span.visitChildren((s) {
        if (s is TextSpan && s.text != null) styles[s.text!] = s.style;
        return true;
      });
      expect(styles['is']?.fontStyle, FontStyle.italic);
      expect(styles['is']?.color, const Color(0xffbb9af7));
      expect(styles['read']?.color, const Color(0xff7aa2f7));
      expect(styles['SshHostLink']?.color, const Color(0xff2ac3de));
      expect(styles["'FakeType()'"]?.color, const Color(0xff9ece6a));
      expect(styles['测试']?.fontStyle, FontStyle.normal);
      double width(String value, TextStyle? token) {
        final painter = TextPainter(
          text: TextSpan(text: value, style: span.style!.merge(token)),
          textDirection: TextDirection.ltr,
        )..layout();
        final measured = painter.width;
        painter.dispose();
        return measured;
      }

      expect(width('测试', styles['测试']), closeTo(width('WWWW', styles['read']), .05));
      expect(width('iiii', styles['is']), closeTo(width('WWWW', styles['read']), .01));
    }
  });
}
