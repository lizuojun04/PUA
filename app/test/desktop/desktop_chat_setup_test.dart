import 'package:dsh_app/desktop/platform.dart';
import 'package:dsh_app/state/agent_backend_state.dart';
import 'package:dsh_app/state/agent_settings_state.dart';
import 'package:dsh_app/state/hosts_state.dart';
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
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    debugDesktop = true;
  });
  tearDown(() => debugDesktop = null);

  test('assigned gateway models are selectable and persist before the first session', () async {
    final container = ProviderContainer(
      overrides: [
        activeHostProvider.overrideWith(_Computer.new),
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
    expect((await readAgentChatDefaults(HostRef.thisComputer, 'acp:dsh')).model, '["pua","glm-5"]');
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

  testWidgets('shell code and Chinese comments use the UI font and upright text', (tester) async {
    await tester.pumpWidget(
      testApp(
        const Scaffold(
          body: CodeBlock(code: 'iperf3 -t 30 # 测本机上传', language: 'bash'),
        ),
      ),
    );
    await tester.pump();
    final spans = tester
        .widgetList<RichText>(find.byType(RichText))
        .map((r) => r.text)
        .where((s) => s.toPlainText().contains('测本机上传'));
    expect(spans, isNotEmpty);
    final body = Theme.of(tester.element(find.byType(CodeBlock))).textTheme.bodyLarge!;
    for (final span in spans) {
      expect(span.style?.fontFamily, body.fontFamily);
      span.visitChildren((s) {
        if (s.toPlainText().contains('测本机上传')) expect(s.style?.fontStyle, isNot(FontStyle.italic));
        return true;
      });
    }
  });
}
