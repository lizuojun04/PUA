import 'dart:typed_data';

import 'package:dsh_app/desktop/platform.dart';
import 'package:dsh_app/ui/chat/widgets/attachments.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/gestures.dart';
import 'package:dsh_app/ui/chat/widgets/message_selection.dart';
import 'package:dsh_app/ui/chat/agent_chat_list.dart';
import 'package:dsh_app/ui/shell/drawer/agent_session_list.dart';
import 'package:dsh_app/ui/shell/drawer/agent_session_menu.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../chat/support/harness.dart';

void main() {
  setUpAll(loadTestFonts);
  testWidgets('missing agent photo is a red label in the attachment slot on phone', (tester) async {
    usePhoneView(tester);
    await tester.pumpWidget(
      testApp(
        Scaffold(
          body: SentAttachments.held([
            (
              tag: 'gone',
              name: null,
              width: null,
              height: null,
              watch: (_) => const AsyncData<Uint8List?>(null),
              read: (_) async => null,
            ),
          ]),
        ),
      ),
    );
    final missing = find.text('[Image not found]');
    expect(missing, findsOneWidget);
    expect(tester.widget<Text>(missing).style?.color, Theme.of(tester.element(missing)).colorScheme.error);
  });

  testWidgets('long press opens all six session actions without switching', (tester) async {
    usePhoneView(tester);
    const session = AgentSessionSummary(
      actions: ['fork', 'rename', 'delete', 'archived'],
      id: 'one',
      title: '搜索小红书具身智能帖子',
      cwd: '/root/workspace',
    );
    SessionAction? picked;
    await tester.pumpWidget(
      testApp(
        brightness: Brightness.dark,
        Scaffold(
          body: Builder(
            builder: (context) => AgentSessionTile(
              row: (session: session, current: false, running: false),
              onTap: () => fail('opened the conversation'),
              onLongPress: () async {
                picked = await showSessionActions(context, session);
              },
            ),
          ),
        ),
      ),
    );
    await tester.longPress(find.text('搜索小红书具身智能帖子'));
    await tester.pumpAndSettle();
    for (final action in SessionAction.values) {
      expect(find.byKey(ValueKey('session-${action.name}')), findsOneWidget);
    }
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('goldens/agent_session_menu_dark.png'));
    await tester.tap(find.byKey(const ValueKey('session-fork')));
    await tester.pumpAndSettle();
    expect(picked, SessionAction.fork);
  });

  testWidgets('only the completed reply offers a fork', (tester) async {
    debugDesktop = true;
    addTearDown(() => debugDesktop = false);
    final items = <ChatItem>[
      UserChatItem(seq: 1, time: DateTime(2026), text: 'question', images: const [], files: const []),
      const AssistantChatItem(id: 'a2', seq: 2, text: 'first reply', reasoning: ''),
      const AssistantChatItem(id: 'a3', seq: 3, text: 'second reply', reasoning: ''),
    ];
    ChatItem? picked;
    await tester.pumpWidget(
      testApp(
        Scaffold(
          body: AgentChatList(
            items: items,
            turns: const [],
            running: false,
            scrollable: false,
            onFork: (i) => picked = i,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final forks = find.byTooltip('从这里 Fork');
    expect(forks, findsOneWidget);
    await tester.tap(forks.last);
    expect(picked, items.last);
    Future<void> menu() async {
      await tester.tap(
        find.byWidgetPredicate((w) => w is MessageSelection && w.text == 'first reply'),
        kind: PointerDeviceKind.mouse,
        buttons: kSecondaryMouseButton,
      );
      await tester.pumpAndSettle();
    }

    await menu();
    expect(find.text('从这里 Fork'), findsNothing);
  });
}
