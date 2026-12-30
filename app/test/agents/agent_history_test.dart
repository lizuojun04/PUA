import 'dart:io';

import 'package:dsh_app/desktop/platform.dart';
import 'package:dsh_app/state/agent_transcript_cache.dart';
import 'package:dsh_app/ui/chat/agent_chat_list.dart';
import 'package:dsh_app/ui/chat/chat_rows.dart';
import 'package:dsh_app/ui/chat/widgets/message_selection.dart';
import 'package:flutter/material.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_test/flutter_test.dart';

import '../chat/support/harness.dart';

List<AgentEvent> round(int n) => [
  {'type': 'turn.start', 'turn': n},
  {'type': 'user.message', 'text': 'ask $n', 'id': 'u$n', 'seq': 2 * n - 1},
  {
    'type': 'assistant.message',
    'attemptId': 'a$n',
    'seq': 2 * n,
    'blocks': [
      {'type': 'text', 'text': 'reply $n'},
    ],
  },
  {
    'type': 'turn.end',
    'turn': n,
    'reason': {'kind': 'completed'},
  },
];

void main() {
  setUpAll(loadTestFonts);
  test('settling a child message with the same attempt ID keeps the parent draft', () {
    final parent = {'type': 'assistant.delta', 'attemptId': 'same'};
    expect(settleAgentEvents([
      parent,
      {...parent, 'parentCallId': 'child'},
      {'type': 'assistant.attempt.end', 'attemptId': 'same', 'parentCallId': 'child'},
    ]), [parent, {'type': 'assistant.attempt.end', 'attemptId': 'same', 'parentCallId': 'child'}]);
  });
  test('a root reset replaces cached history while child resets stay in their lane', () {
    final old = round(1);
    final page = [
      ...round(2),
      {'type': 'session.reset', 'parentCallId': 'child'},
      ...round(3),
    ];
    final kept = joinAgentHistory([...old, ...round(2)], page);
    expect(kept.first['text'], 'ask 1');
    expect(joinAgentHistory(old, [...page, {'type': 'session.reset'}, ...round(4)]), round(4));
  });
  testWidgets('scrolling back after four answers reveals the first question and answer', (tester) async {
    debugDesktop = true;
    addTearDown(() => debugDesktop = false);
    final log = AgentTranscript();
    for (var i = 1; i <= 4; i++) {
      log.apply(round(i));
      await tester.pumpWidget(
        testApp(
          Scaffold(
            body: SizedBox(
              height: 240,
              child: AgentChatList(items: log.items, turns: log.turns, running: false),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }
    final list = find.byType(CustomScrollView).first;
    final position = tester.widget<CustomScrollView>(list).controller!.position;
    expect(position.pixels, greaterThan(position.minScrollExtent));
    await tester.drag(list, const Offset(0, 650));
    await tester.pumpAndSettle();
    expect(position.pixels, closeTo(position.minScrollExtent, 1));
    for (final text in ['ask 1', 'reply 1']) {
      expect(find.byWidgetPredicate((w) => w is MessageSelection && w.text == text).hitTestable(), findsOneWidget);
    }
  });

  test('a steer does not expose progress actions in a paginated preview or a compacted turn', () {
    final events = [...round(1).take(3), ...round(2).skip(1).take(2), round(1).last, ...round(3)];
    for (final history in [
      events,
      joinAgentHistory(events, round(3)),
      [
        round(1)[1],
        {...round(1)[2], 'phase': 'commentary'},
        ...round(2).skip(1).take(2),
        ...round(3),
      ],
    ]) {
      final log = AgentTranscript()..reset(history);
      final rows = deriveRows(items: log.items, turns: log.turns);
      expect(rows.whereType<AssistantRow>().map((row) => row.showActions), [false, true, true]);
    }
  });

  test('resuming the tail and asking again keeps all prompts and answers once', () {
    final old = [...round(1), ...round(2), ...round(3)];
    final page = round(3);
    final events = joinAgentHistory(old, page);
    final log = AgentTranscript()
      ..reset(joinAgentHistory(events, page))
      ..apply(round(4));
    expect(log.items.whereType<UserChatItem>().map((m) => m.text), [for (var i = 1; i <= 4; i++) 'ask $i']);
    expect(log.items.whereType<AssistantChatItem>().map((m) => m.text), [for (var i = 1; i <= 4; i++) 'reply $i']);
    expect(log.items.map((m) => m.key).toSet(), hasLength(8));
    expect(joinAgentHistory(old, round(5)), round(5));
    final resumed = AgentTranscript()
      ..reset(
        joinAgentHistory(old, [
          {'type': 'session.ready'},
        ]),
      );
    expect(resumed.items, hasLength(6));
    expect(
      joinAgentHistory(old, [
        {'type': 'session.reset'},
        ...page,
      ]),
      page,
    );
  });

  test('a large tool result cannot evict the dialogue from disk', () async {
    final dir = await Directory.systemTemp.createTemp('pua-history');
    addTearDown(() => dir.delete(recursive: true));
    AgentTranscriptCache cache() => AgentTranscriptCache(root: () async => dir);
    final first = cache();
    first.write('h', 's', [
      ...round(1),
      {
        'type': 'goal.change',
        'goal': {'id': '1', 'objective': 'Check', 'phase': 'complete'},
      },
      {'type': 'native.message', 'label': 'Plan', 'nativeKind': 'plan', 'text': 'Verify'},
      ...round(2),
      {'type': 'tool.result', 'text': 'x' * AgentTranscriptCache.fileBytes},
      ...round(3),
    ]);
    await first.flush();
    final saved = await cache().read('h', 's');
    final log = AgentTranscript()..reset(saved!);
    expect(saved.where((e) => e['type'] == 'goal.change'), hasLength(1));
    expect(log.outputs.map((item) => item.text), ['Check', 'Verify']);
    expect(log.goal?.phase, 'complete');
    expect(log.items.whereType<UserChatItem>().map((m) => m.text), ['ask 1', 'ask 2', 'ask 3']);
    expect(log.items.whereType<AssistantChatItem>().map((m) => m.text), ['reply 1', 'reply 2', 'reply 3']);
  });
}
