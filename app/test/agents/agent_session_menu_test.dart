import 'package:dsh_app/desktop/platform.dart';
import 'package:flutter/gestures.dart';
import 'package:dsh_app/ui/chat/widgets/message_selection.dart';
import 'package:dsh_app/state/agent_branch.dart';
import 'package:dsh_app/ui/chat/agent_chat_list.dart';
import 'package:dsh_app/ui/hive/second_look_sheet.dart';
import 'package:dsh_app/ui/shell/drawer/agent_session_list.dart';
import 'package:dsh_app/ui/shell/drawer/agent_session_menu.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../chat/support/harness.dart';

void main() {
  setUpAll(loadTestFonts);
  test('Fork and review stop at the chosen message even if the same text is repeated', () {
    UserChatItem user(int seq, String id) =>
        UserChatItem(seq: seq, requestId: id, time: DateTime(2026), text: 'same', images: const [], files: const []);
    const first = AssistantChatItem(id: 'first', text: 'first reply', reasoning: 'secret');
    const last = AssistantChatItem(id: 'last', text: 'later', reasoning: '', streaming: true);
    final items = <ChatItem>[user(1, 'one'), first, user(3, 'two'), last];
    expect(dialogueThrough(items, through: user(5, 'two')).map((m) => m['text']), ['same', 'first reply', 'same']);
    expect(dialogueThrough(items, through: first), [
      {'role': 'user', 'text': 'same'},
      {'role': 'assistant', 'text': 'first reply'},
    ]);
    expect(dialogueThrough(items, through: user(1, 'one')), hasLength(1));
    expect(() => dialogueThrough(items, through: last), throwsStateError);
    expect(() => dialogueThrough(items, through: user(1, 'absent')), throwsStateError);
  });
  testWidgets('long press opens all six session actions without switching', (tester) async {
    usePhoneView(tester);
    const session = AgentSessionSummary(id: 'one', title: '搜索小红书具身智能帖子', cwd: '/root/workspace');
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

  testWidgets('each message forks and an earlier reply can be independently reviewed', (tester) async {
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
            onSecondLook: (i) => picked = i,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final forks = find.byTooltip('从这里 Fork');
    expect(forks, findsNWidgets(2));
    await tester.tap(forks.first);
    expect(picked, items.first);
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
    await tester.tap(find.text('从这里 Fork'));
    await tester.pumpAndSettle();
    expect(picked, items[1]);
    picked = null;
    await menu();
    await tester.pumpAndSettle();
    await tester.tap(find.text('叫别的 Agent 看看'));
    await tester.pumpAndSettle();
    expect(picked, items[1]);
  });

  testWidgets('review picker returns selected agent ids and optional focus', (tester) async {
    ReviewSelection? review;
    await tester.pumpWidget(
      testApp(
        Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                review = await chooseReviewers(context, 'one');
              },
              child: const Text('review'),
            ),
          ),
        ),
        overrides: [
          secondLookProvider('one').overrideWithValue(const [(id: 'two', name: 'Two'), (id: 'three', name: 'Three')]),
        ],
      ),
    );
    await tester.tap(find.text('review'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Three'));
    await tester.enterText(find.byType(TextField), 'scope');
    await tester.tap(find.text('请它看看'));
    await tester.pumpAndSettle();
    expect(review?.targets, ['two', 'three']);
    expect(review?.focus, 'scope');
  });
}
