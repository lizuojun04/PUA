import 'dart:convert';

import 'package:dsh_client/dsh_client.dart';
import 'package:test/test.dart';

typedef Event = Map<String, Object?>;

Event user(int seq, String text, {String id = 'c1', String source = 'user'}) => {
  'type': 'user.message',
  'id': id,
  'anchor': id,
  'seq': seq,
  'time': 1,
  'source': source,
  'text': text,
  'blocks': [],
};

Event call(int seq, String callId, String name, Object args, {Object? presentation, String? parent}) => {
  'type': 'tool.call',
  'seq': seq,
  'turn': 1,
  'step': 1,
  'callId': callId,
  'name': name,
  'argsJson': jsonEncode(args),
  'presentation': ?presentation,
  'parentCallId': ?parent,
  'time': 2,
};

Event result(int seq, String callId, {String text = '', bool error = false, Object? presentation}) => {
  'type': 'tool.result',
  'seq': seq,
  'turn': 1,
  'step': 1,
  'callId': callId,
  'isError': error,
  'time': 3,
  'content': [],
  'text': text,
  'errorText': ?(error ? text : null),
  'presentation': ?presentation,
};

Event turnStart([int turn = 1]) => {'type': 'turn.start', 'turn': turn, 'origin': 'user', 'time': 1};

Event turnEnd(String kind, [int turn = 1]) => {
  'type': 'turn.end',
  'turn': turn,
  'time': 9,
  'reason': {'kind': kind},
};

T only<T>(AgentTranscript transcript) => transcript.items.whereType<T>().single;

void main() {
  test('a parent turn ending does not hide a child approval', () {
    final log = AgentTranscript();
    log.apply([
      {
        'type': 'permission.request',
        'parentCallId': 'child',
        'request': {'requestId': 'p', 'toolName': 'Read'},
      },
      {'type': 'turn.end', 'turn': 1},
    ]);
    expect(log.approvals, hasLength(1));
    log.apply([
      {'type': 'permission.settled', 'requestId': 'p', 'outcome': 'cancelled'},
    ]);
    expect(log.approvals, isEmpty);
  });

  test('native replay patches by identity and keeps child messages separate through reset', () {
    final log = AgentTranscript();
    final plan = {'type': 'native.message', 'nativeKind': 'plan', 'nativeId': 'm'};
    log.apply([
      user(1, 'root'),
      {'type': 'subagent.start', 'agentId': 's', 'parentCallId': 'acp:s', 'canStop': true},
      {...user(1, 'child'), 'parentCallId': 'acp:s'},
      {'type': 'subagent.start', 'agentId': 's', 'parentCallId': 'acp:s', 'status': 'idle', 'canStop': false},
      {...plan, 'text': 'draft'},
      {...plan, 'text': 'revised'},
      {'type': 'compaction.start', 'compactionId': 'a'},
      {'type': 'compaction.start', 'compactionId': 'a', 'summary': 'half'},
      {'type': 'compaction.end', 'compactionId': 'a', 'summary': 'full', 'ok': true},
      {
        'type': 'agent.message',
        'message': {'messageId': 'm', 'text': 'text'},
      },
      {
        'type': 'agent.message',
        'message': {'messageId': 'm', 'text': '', 'replace': true},
      },
    ]);
    expect(log.items.whereType<UserChatItem>(), hasLength(1));
    expect(log.lanes['acp:s']!.status, 'idle');
    expect(log.lanes['acp:s']!.canStop, isFalse);
    expect(log.outputs.single.text, 'revised');
    expect(log.compactions.single.summary, 'full');
    expect(log.relays.single.text, '');
    log.apply([
      {...plan, 'removed': true},
    ]);
    expect(log.outputs, isEmpty);
    log.apply([
      {'type': 'session.reset'},
    ]);
    expect(log.lanes, isEmpty);
    expect(log.items, isEmpty);
    expect(log.compactions, isEmpty);
    expect(log.relays, isEmpty);
  });
  test('paged goals keep their position, updates replace state and clearing does not remove history', () {
    final transcript = AgentTranscript();
    final goal = {'id': 'g', 'objective': 'Original', 'phase': 'active'};
    transcript.reset([
      user(-5, 'first'),
      {'type': 'goal.message', 'seq': -4, 'goal': goal},
      user(1, 'second', id: 'u2'),
      {
        'type': 'goal.change',
        'seq': 2,
        'historical': true,
        'goal': {...goal, 'phase': 'paused'},
      },
    ]);
    final original = transcript.outputs.single;
    expect(original.seq, lessThan(0));
    expect(original.phase, 'paused');
    expect(transcript.goal?.phase, 'paused');
    transcript.apply([
      {
        'type': 'goal.change',
        'seq': 3,
        'goal': {...goal, 'objective': 'Different'},
      },
      {'type': 'goal.change', 'seq': 4, 'operation': 'clear'},
    ]);
    expect(transcript.outputs.map((o) => (o.text, o.phase)), [('Original', 'paused'), ('Different', 'cleared')]);
    expect(transcript.goal, isNull);
    expect(transcript.items.whereType<UserChatItem>().map((u) => u.text), ['first', 'second']);
  });

  test('removing a native status keeps later goal updates in their original row', () {
    final transcript = AgentTranscript();
    final status = {'type': 'native.message', 'nativeKind': 'extension.status', 'nativeId': 'job'};
    final goal = {'id': 'g', 'objective': 'Build', 'phase': 'active'};
    transcript.apply([
      {...status, 'text': 'Busy'},
      {'type': 'goal.change', 'goal': goal},
      {...status, 'removed': true},
      {
        'type': 'goal.change',
        'goal': {...goal, 'phase': 'paused'},
      },
    ]);
    expect(transcript.outputs.single.phase, 'paused');
    expect(transcript.outputs.single.text, 'Build');
  });

  test('native plan replaces the streamed draft and hooks are not user prompts', () {
    final transcript = AgentTranscript()
      ..reset([
        turnStart(),
        user(1, 'start'),
        {'type': 'assistant.attempt.start', 'attemptId': 'a1', 'turn': 1, 'step': 1, 'time': 2},
        {
          'type': 'assistant.delta',
          'attemptId': 'a1',
          'index': 0,
          'delta': {'kind': 'text', 'text': 'Draft'},
        },
        {
          'type': 'native.message',
          'nativeKind': 'plan',
          'label': 'Plan',
          'attemptId': 'a1',
          'blocks': [
            {'type': 'text', 'text': 'One step'},
          ],
        },
        {'type': 'native.message', 'nativeKind': 'injected', 'label': 'Hook', 'text': 'Workspace'},
      ]);
    expect(transcript.items.whereType<AssistantChatItem>(), isEmpty);
    expect(transcript.items.whereType<UserChatItem>(), hasLength(1));
    expect(transcript.outputs.map((o) => (o.label, o.text)), [('Plan', 'One step'), ('Hook', 'Workspace')]);
  });

  test('host command metadata, aliases and refusals survive the wire and the display cache', () {
    final row = {
      'name': 'ask',
      'invocation': 'agent:ask',
      'aliasOf': 'side',
      'execution': 'host',
      'argumentHint': '<question>',
      'enabled': false,
      'disabledReason': 'Not ready',
      'active': true,
    };
    expect(AgentCommand.fromJson(row).toJson(), row);
    expect(AgentSubmitReceipt.fromJson({'accepted': true, 'command': true}).command, isTrue);
    expect(AgentSubmitReceipt.fromJson({'accepted': false, 'code': 'unknown-command'}).code, 'unknown-command');
  });

  test('command output replaces its pending row without claiming a turn, including replay', () {
    final log = AgentTranscript();
    final events = <Event>[
      {'type': 'command.started', 'id': 'q', 'name': 'side'},
      turnStart(),
      {'type': 'command.result', 'id': 'q', 'name': 'side', 'text': 'Answer'},
      {'type': 'commands.changed', 'parentCallId': 'nested', 'commands': []},
    ];
    log.apply([events.first]);
    expect(log.recorded('q'), isTrue);
    final seq = log.outputs.single.seq;
    expect(log.outputs.single.done, isFalse);
    log.apply(events.skip(1).toList());
    expect(log.outputs.single.seq, seq);
    expect(log.outputs.single.done, isTrue);
    expect(log.outputs.single.text, 'Answer');
    expect(log.commandsRevision, 0);
    log.reset(events);
    expect(log.outputs.single.label, '/side');
    log.reset([
      {'type': 'command.result', 'id': 'e', 'name': 'side', 'error': true, 'text': 'Declined'},
    ]);
    expect(log.outputs.single.success, isFalse);
  });

  test('the same replay renders notices in each viewport language and preserves raw text', () {
    final events = [
      {
        'type': 'notice',
        'level': 'warning',
        'text': 'Retrying',
        'localizedText': {'zh': '正在重试'},
      },
      {'type': 'notice', 'level': 'info', 'text': '原始消息'},
    ];
    for (final lang in ['en', 'zh', 'en']) {
      final log = AgentTranscript(language: () => lang)..reset(events);
      expect(log.items.whereType<NoticeChatItem>().map((item) => item.text), [
        lang == 'zh' ? '正在重试' : 'Retrying',
        '原始消息',
      ]);
    }
  });

  test('live and replayed tool progress preserves metadata, plans and compaction status', () {
    final events = [
      turnStart(),
      call(2, 'mcp', 'lookup', {}),
      <String, Object?>{'type': 'tool.progress', 'callId': 'mcp', 'elapsedMs': 1200, 'message': 'Looking up'},
      <String, Object?>{
        'type': 'todo.write',
        'items': [
          {'content': 'Review', 'status': 'in_progress'},
        ],
      },
      <String, Object?>{'type': 'compaction.start', 'trigger': 'manual', 'preTokens': 4000},
    ];
    final transcript = AgentTranscript()..reset(events);
    expect((only<ToolChatItem>(transcript).meta as Map)['progress'], 'Looking up');
    expect(transcript.activeTodos.single.content, 'Review');
    expect(transcript.compacting?.trigger, 'manual');
    transcript.apply([
      {'type': 'compaction.end', 'ok': true, 'postTokens': 500},
    ]);
    expect(transcript.compactions.single.preTokens, 4000);
    expect(transcript.compacting, isNull);
    expect(transcript.contextUsed, 500);
    transcript.reset(events);
    transcript.apply([
      {
        'type': 'turn.end',
        'turn': 1,
        'reason': {'kind': 'interrupted'},
      },
    ]);
    expect(transcript.compacting, isNull);
    expect(transcript.compactions.single.ok, isFalse);
    expect(transcript.activeTodos, isEmpty);
  });

  test('stopping clears outstanding questions and permissions without individual settlement events', () {
    for (final end in [
      {
        'type': 'turn.end',
        'turn': 1,
        'reason': {'kind': 'interrupted'},
      },
      {'type': 'session.status', 'status': 'disposed'},
    ]) {
      final transcript = AgentTranscript()
        ..reset([
          turnStart(),
          {
            'type': 'permission.request',
            'request': {'requestId': 'p', 'toolName': 'test'},
          },
          {
            'type': 'question.request',
            'request': {
              'requestId': 'q',
              'questions': [
                {'question': 'Continue?'},
              ],
            },
          },
        ]);
      expect(transcript.questions, hasLength(1));
      expect(transcript.approvals, hasLength(1));
      transcript.apply([end]);
      expect(transcript.questions, isEmpty);
      expect(transcript.approvals, isEmpty);
      expect(transcript.running, isFalse);
    }
  });

  test('a reply streams as a draft and settles into the durable message', () {
    final transcript = AgentTranscript()
      ..reset([
        turnStart(),
        user(1, 'hi'),
        {'type': 'assistant.attempt.start', 'attemptId': 'a1', 'turn': 1, 'step': 1, 'time': 2},
        {
          'type': 'assistant.delta',
          'attemptId': 'a1',
          'index': 0,
          'time': 2,
          'delta': {'kind': 'text', 'text': 'On it.'},
        },
      ]);
    expect(transcript.running, isTrue);
    final draft = only<AssistantChatItem>(transcript);
    expect((draft.text, draft.streaming), ('On it.', true));

    transcript.apply([
      {
        'type': 'assistant.message',
        'seq': 2,
        'anchor': 'm',
        'attemptId': 'a1',
        'time': 3,
        'canonical': true,
        'blocks': [
          {'type': 'reasoning', 'text': ''},
          {'type': 'text', 'text': 'Done.'},
        ],
        'usage': {'input': 10, 'output': 4},
      },
      turnEnd('completed'),
    ]);
    final reply = only<AssistantChatItem>(transcript);
    expect((reply.text, reply.streaming), ('Done.', false));
    final turn = transcript.turns.single;
    expect(turn.endReason?.isCompleted, isTrue);
    expect(turn.usage.output, 4);
    expect(only<UserChatItem>(transcript).seq, lessThan(turn.startSeq));
    expect(reply.seq, inInclusiveRange(turn.startSeq, turn.endSeq!));
    expect(reply.key, draft.key);
  });

  test('a reply that names no model carries the session\'s at the time', () {
    Map<String, Object?> reply(int seq, [String? model]) => {
      'type': 'assistant.message',
      'seq': seq,
      'attemptId': 'a$seq',
      'time': seq,
      'blocks': [
        {'type': 'text', 'text': 'ok'},
      ],
      'model': ?model,
    };
    final transcript = AgentTranscript()
      ..reset([
        {'type': 'session.ready', 'model': 'gemini-pro'},
        reply(1),
        {'type': 'model.changed', 'model': 'gemini-flash'},
        reply(2),
        reply(3, 'named'),
      ]);
    expect(
      [for (final item in transcript.items.whereType<AssistantChatItem>()) item.model],
      ['gemini-pro', 'gemini-flash', 'named'],
    );
  });

  test('a call keeps its row from streamed arguments to its result', () {
    final transcript = AgentTranscript()
      ..reset([
        turnStart(),
        {'type': 'assistant.attempt.start', 'attemptId': 'a1', 'turn': 1, 'step': 1, 'time': 2},
        {
          'type': 'assistant.delta',
          'attemptId': 'a1',
          'time': 2,
          'delta': {'kind': 'tool-args', 'callId': 't', 'name': 'Bash', 'partialJson': '{"command": "l'},
        },
      ]);
    final key = only<ToolChatItem>(transcript).key;
    transcript.apply([
      call(2, 't', 'Bash', {'command': 'ls'}),
    ]);
    expect(only<ToolChatItem>(transcript).key, key);
    transcript.apply([result(3, 't', text: 'a')]);
    expect(only<ToolChatItem>(transcript).key, key);
  });

  group('tools use DSH names and arguments', () {
    ToolChatItem fold(List<Event> events) => only<ToolChatItem>(AgentTranscript()..reset([turnStart(), ...events]));

    test('Claude Bash is a command with its output', () {
      final tool = fold([
        call(2, 't', 'Bash', {'command': 'ls', 'description': 'List'}),
        result(3, 't', text: 'a\nb', presentation: {'card': 'terminal', 'output': 'a\nb', 'exitCode': 0}),
      ]);
      expect((tool.name, jsonDecode(tool.arguments)['command'], tool.resultText), ('bash', 'ls', 'a\nb'));
    });

    test('Codex shell takes its command from the card title; a failing exit is kept', () {
      final tool = fold([
        call(
          2,
          't',
          'shell',
          {
            'command': ['bash', '-lc', 'make'],
          },
          presentation: {'card': 'terminal', 'title': 'make', 'cwd': '/w'},
        ),
        result(3, 't', presentation: {'card': 'terminal', 'output': 'boom', 'exitCode': 2}),
      ]);
      expect((tool.name, jsonDecode(tool.arguments)['command']), ('bash', 'make'));
      expect(tool.resultText, 'boom\n[exit 2]');
    });

    test('a Codex patch becomes old/new blocks per hunk', () {
      final tool = fold([
        call(
          2,
          't',
          'apply_patch',
          {},
          presentation: {
            'card': 'diff',
            'title': 'a.dart',
            'diffs': [
              {'path': 'a.dart', 'patch': '@@ -1,2 +1,2 @@\n keep\n-old\n+new\n', 'change': 'update'},
            ],
          },
        ),
      ]);
      expect(tool.name, 'edit');
      expect(jsonDecode(tool.arguments)['file_path'], 'a.dart');
      expect((tool.meta! as Map)['diffs'], [
        {'oldText': 'keep\nold', 'newText': 'keep\nnew'},
      ]);
    });

    test('a Claude Read result becomes the numbered read window', () {
      final tool = fold([
        call(2, 't', 'Read', {'file_path': '/w/a.txt'}),
        result(
          3,
          't',
          presentation: {
            'card': 'read',
            'path': '/w/a.txt',
            'content': [
              {'type': 'text', 'text': '     1→first\n     2→second'},
            ],
          },
        ),
      ]);
      expect(tool.name, 'read');
      expect((tool.meta! as Map)['lines'], [
        {'number': 1, 'text': 'first'},
        {'number': 2, 'text': 'second'},
      ]);
    });

    test('ACP diffs ride in structured', () {
      final tool = fold([
        call(2, 't', 'Write file', {}),
        {
          ...result(3, 't'),
          'structured': {
            'diffs': [
              {'path': 'n.txt', 'oldText': null, 'newText': 'hello'},
            ],
          },
        },
      ]);
      expect((tool.meta! as Map)['diffs'], [
        {'newText': 'hello'},
      ]);
    });

    test('only the current active plan is pinned, including after replay', () {
      Event plan(String status) => {
        'type': 'todo.write',
        'items': [
          {'content': 'scan', 'status': status},
        ],
      };
      final first = [turnStart(), plan('in_progress')];
      final chat = AgentTranscript()..reset(first);
      expect(chat.activeTodos.single.status, 'in_progress');
      chat.apply([turnEnd('completed')]);
      expect(chat.activeTodos, isEmpty);
      expect(chat.todos.single.status, 'in_progress');
      chat.reset([...first, turnEnd('completed'), turnStart(2)]);
      expect(chat.activeTodos, isEmpty);
      chat.apply([plan('completed')]);
      expect(chat.activeTodos.single.status, 'completed');
      chat.apply([turnEnd('aborted', 2)]);
      expect(chat.activeTodos, isEmpty);
      expect(chat.todos.single.status, 'completed');
    });

    test("Claude's task list is the dock's, not a row", () {
      final transcript = AgentTranscript()
        ..reset([
          turnStart(),
          call(2, 't', 'TaskCreate', {'subject': 'x'}),
          {
            'type': 'todo.write',
            'items': [
              {'content': 'x', 'status': 'pending'},
            ],
          },
        ]);
      expect(transcript.items, isEmpty);
      expect(transcript.todos.single.content, 'x');
    });
  });

  test('a permission waits on its tool row and is declined', () {
    final transcript = AgentTranscript()
      ..reset([
        turnStart(),
        call(2, 't', 'Bash', {'command': 'rm -rf build'}),
        {
          'type': 'permission.request',
          'request': {
            'requestId': 'p1',
            'toolName': 'Bash',
            'callId': 't',
            'options': [
              {'id': 'y', 'kind': 'allow-once'},
              {'id': 'n', 'kind': 'reject'},
            ],
          },
        },
      ]);
    final waiting = only<ToolChatItem>(transcript);
    expect(waiting.status, ToolStatus.awaitingApproval);
    expect(waiting.pendingApproval?.eventId, 'p1');

    transcript.apply([
      {'type': 'permission.settled', 'requestId': 'p1', 'outcome': 'rejected'},
      result(3, 't', text: 'denied', error: true),
    ]);
    final settled = only<ToolChatItem>(transcript);
    expect((settled.status, settled.pendingApproval), (ToolStatus.denied, null));
    expect(transcript.approvals, isEmpty);
  });

  test('a plan review keeps its intent and detail', () {
    final transcript = AgentTranscript()
      ..reset([
        {
          'type': 'question.request',
          'request': {
            'requestId': 'q',
            'questions': [
              {
                'question': 'Ready to code?',
                'detail': '# Plan',
                'options': [
                  {'label': 'Yes'},
                  {'label': 'Keep planning'},
                ],
                'intent': {'kind': 'plan-review', 'approve': 'Yes', 'decline': 'Keep planning'},
              },
            ],
          },
        },
      ]);
    final question = transcript.questions.single.questions.single;
    expect((question.id, question.detail, question.intent?['kind']), ('q0', '# Plan', 'plan-review'));
  });

  test("a subagent's events fill its lane, not the main list", () {
    final transcript = AgentTranscript()
      ..reset([
        turnStart(),
        call(2, 'call1', 'Agent', {'description': 'Explore', 'prompt': 'look'}),
        {
          'type': 'subagent.start',
          'agentId': 'task9',
          'parentCallId': 'call1',
          'description': 'Explore',
          'model': 'haiku',
          'background': false,
          'time': 2,
        },
        call(3, 'inner', 'Grep', {'pattern': 'TODO'}, parent: 'call1'),
        {'type': 'subagent.progress', 'agentId': 'task9', 'parentCallId': 'call1', 'lastTool': 'Grep', 'time': 3},
        {
          'type': 'subagent.end',
          'agentId': 'task9',
          'parentCallId': 'call1',
          'status': 'completed',
          'summary': 'found 3',
          'time': 4,
        },
      ]);
    final row = only<ToolChatItem>(transcript);
    expect((row.name, (row.meta! as Map)['subagentId']), ('subagent', 'call1'));
    final lane = transcript.lanes['call1']!;
    expect(
      (lane.agentId, lane.model, lane.lastTool, lane.status, lane.summary),
      ('task9', 'haiku', 'Grep', 'completed', 'found 3'),
    );
    expect(lane.transcript.items.whereType<ToolChatItem>().single.name, 'grep');
  });

  test('subagents form a tree under the one that sent them out', () {
    Map<String, Object?> start(String call, String agent, {String? parent}) => {
      'type': 'subagent.start',
      'agentId': agent,
      'parentCallId': call,
      'description': agent,
      'parentAgentId': ?parent,
      'depth': parent == null ? 1 : 2,
      'time': 1,
    };
    final transcript = AgentTranscript()
      ..reset([
        turnStart(),
        start('c1', 'scout'),
        start('c2', 'tester'),
        start('c3', 'scout-child', parent: 'scout'),
        start('c4', 'stray', parent: 'gone'),
      ]);
    expect(
      [for (final row in transcript.laneTree) (row.lane.agentId, row.indent)],
      [('scout', 0), ('scout-child', 1), ('tester', 0), ('stray', 0)],
    );
  });

  test('a queued message that was let go keeps its words until they go out', () {
    Map<String, Object?> queue(List<String> texts, {List<String> dropped = const []}) => {
      'type': 'pending.changed',
      'items': [
        for (final text in texts) {'id': 'id-$text', 'text': text, 'placement': 'followup'},
      ],
      'dropped': dropped,
    };
    final transcript = AgentTranscript()
      ..reset([
        queue(['a', 'b']),
        queue(['b'], dropped: ['id-a']),
        queue([]),
      ]);
    expect([for (final q in transcript.queued) (q.text, q.dropped)], [('a', true)]);
    transcript.apply([
      {'type': 'user.message', 'id': 'again', 'seq': 9, 'text': 'a'},
    ]);
    expect(transcript.queued, isEmpty);
  });

  test('a message between agents is told twice and keeps its text', () {
    Map<String, Object?> told(Map<String, Object?> message) => {
      'type': 'agent.message',
      'message': {'messageId': 'm1', 'via': 'agent-relay', 'observedAt': 5, ...message},
    };
    final transcript = AgentTranscript()
      ..reset([
        told({'from': 'scout', 'to': 'tester', 'text': 'look in auth/', 'state': 'issued'}),
        told({'text': '', 'state': 'delivered'}),
      ]);
    final relay = transcript.relays.single;
    expect((relay.from, relay.to, relay.text, relay.state), ('scout', 'tester', 'look in auth/', 'delivered'));
  });

  test('a plan stays on record once its card is answered', () {
    final transcript = AgentTranscript()
      ..reset([
        {
          'type': 'question.request',
          'time': 1000,
          'request': {
            'requestId': 'q',
            'questions': [
              {
                'question': 'Ready?',
                'detail': '# Plan',
                'intent': {'kind': 'plan-review'},
              },
            ],
          },
        },
      ]);
    expect(transcript.plans.single.open, isTrue);
    transcript.apply([
      {'type': 'question.settled', 'requestId': 'q'},
    ]);
    final plan = transcript.plans.single;
    expect((plan.text, plan.open, plan.time?.millisecondsSinceEpoch), ('# Plan', false, 1000));
    expect(transcript.questions, isEmpty);
  });

  test("only a Codex spawn opens a lane; agy's step list is not a row", () {
    final transcript = AgentTranscript()
      ..reset([
        turnStart(),
        call(2, 'spawn', 'collab_agent', {'tool': 'spawnAgent', 'prompt': 'look'}),
        call(3, 'wait', 'collab_agent', {'tool': 'wait'}),
        call(4, 'steps', 'update_steps', {'steps': <Object?>[]}),
      ]);
    expect(
      [for (final row in transcript.items.whereType<ToolChatItem>()) (row.callId, (row.meta as Map?)?['subagentId'])],
      [('spawn', 'spawn'), ('wait', null)],
    );
  });

  test('a live session names its running turn for a cancel', () {
    final running = AgentLiveSession.fromJson({
      'key': 'codex/s1',
      'instanceId': 'i1',
      'activeTurn': {'turn': 3, 'turnToken': 7},
    });
    expect(running.turn, (instanceId: 'i1', turnToken: 7));
    expect(AgentLiveSession.fromJson({'key': 'codex/s1', 'instanceId': 'i1', 'activeTurn': null}).turn, isNull);
  });

  test('an input the backend claims without a user message is recorded', () {
    final transcript = AgentTranscript()
      ..reset([
        {
          'type': 'pending.changed',
          'items': [],
          'claimed': ['m1'],
        },
      ]);
    expect((transcript.recorded('m1'), transcript.recorded('m2')), (true, false));
  });

  test('a full reset leaves nothing of the previous session', () {
    final transcript = AgentTranscript()
      ..reset([
        {
          'type': 'goal.change',
          'goal': {'objective': 'ship it', 'phase': 'active'},
        },
        {'type': 'context.usage', 'used': 10, 'max': 100},
        {
          'type': 'todo.write',
          'items': [
            {'content': 'a', 'status': 'pending'},
          ],
        },
      ]);
    expect(transcript.contextUsed, 10);
    transcript.reset(const []);
    expect((transcript.goal, transcript.contextUsed, transcript.contextMax, transcript.cost), (null, null, null, null));
    expect(transcript.todos, isEmpty);
  });

  test('compaction, command output and background tasks are kept aside', () {
    final transcript = AgentTranscript()
      ..reset([
        {'type': 'compaction.start', 'trigger': 'manual', 'cancellable': false, 'time': 1},
        {'type': 'compaction.end', 'ok': true, 'preTokens': 9000, 'postTokens': 1200, 'time': 2},
        user(3, 'Summary of the work so far', id: 'k', source: 'compaction'),
        user(4, 'diff --git', id: 'o', source: 'command-output'),
        {
          'type': 'task.start',
          'taskId': 'job',
          'kind': 'shell',
          'description': 'dev server',
          'background': true,
          'time': 5,
        },
        {'type': 'task.output', 'taskId': 'job', 'text': 'listening', 'time': 6},
      ]);
    expect(transcript.items, isEmpty);
    final compaction = transcript.compactions.single;
    expect((compaction.done, compaction.summary, transcript.contextUsed), (true, 'Summary of the work so far', 1200));
    expect(transcript.outputs.single.text, 'diff --git');
    final task = transcript.tasks.single;
    expect((task.live, task.output), (true, 'listening'));
  });

  test('a cancelled turn closes the draft and leaves one notice; keyed notices replace', () {
    final transcript = AgentTranscript()
      ..reset([
        turnStart(),
        {'type': 'assistant.attempt.start', 'attemptId': 'a1', 'turn': 1, 'step': 1, 'time': 2},
        {'type': 'notice', 'level': 'warning', 'text': 'retry 1', 'key': 'retry'},
        {'type': 'notice', 'level': 'warning', 'text': 'retry 2', 'key': 'retry'},
        turnEnd('interrupted'),
      ]);
    final draft = only<AssistantChatItem>(transcript);
    expect((draft.streaming, draft.interrupted), (false, true));
    final notices = transcript.items.whereType<NoticeChatItem>().toList();
    expect(notices.map((n) => (n.kind, n.text)), [('warning', 'retry 2'), ('interrupted', '')]);
    expect(transcript.items.map((i) => i.key).toSet(), hasLength(transcript.items.length));
  });

  test('permission options read label with fallback to name and expose allowAlwaysLabel', () {
    final transcript = AgentTranscript()
      ..reset([
        turnStart(),
        call(2, 't1', 'Bash', {'command': 'npm test'}),
        {
          'type': 'permission.request',
          'request': {
            'requestId': 'p1',
            'toolName': 'Bash',
            'callId': 't1',
            'options': [
              {'id': 'once', 'kind': 'allow-once', 'label': 'Allow once'},
              {'id': 'always', 'kind': 'allow-always', 'label': 'Always allow npm test'},
              {'id': 'legacy', 'kind': 'reject', 'name': 'Deny legacy'},
            ],
          },
        },
        call(3, 't2', 'Bash', {'command': 'rm -rf tmp'}),
        {
          'type': 'permission.request',
          'request': {
            'requestId': 'p2',
            'toolName': 'Bash',
            'callId': 't2',
            'options': [
              {'id': 'once', 'kind': 'allow-once', 'label': 'Allow once'},
              {'id': 'always-blank', 'kind': 'allow-always', 'label': '   '},
            ],
          },
        },
      ]);
    final p1 = transcript.approvals.singleWhere((a) => a.eventId == 'p1');
    final p2 = transcript.approvals.singleWhere((a) => a.eventId == 'p2');
    expect(p1.agentOptions, [
      (id: 'once', kind: 'allow-once', label: 'Allow once'),
      (id: 'always', kind: 'allow-always', label: 'Always allow npm test'),
      (id: 'legacy', kind: 'reject', label: 'Deny legacy'),
    ]);
    expect(p1.offersAllowAlways, isTrue);
    expect(p1.allowAlwaysLabel, 'Always allow npm test');
    expect(p2.offersAllowAlways, isTrue);
    expect(p2.allowAlwaysLabel, isNull);
  });

  test('transcript tracks mode across session.ready, mode.changed, and reset', () {
    final transcript = AgentTranscript()
      ..reset([
        {'type': 'session.ready', 'permissionMode': 'bypassPermissions'},
      ]);
    expect(transcript.mode, 'bypassPermissions');

    transcript.apply([
      {'type': 'mode.changed', 'modeId': 'default'},
    ]);
    expect(transcript.mode, 'default');

    transcript.apply([
      {'type': 'mode.changed', 'modeId': 'bypassPermissions'},
    ]);
    expect(transcript.mode, 'bypassPermissions');

    transcript.apply([
      {'type': 'mode.changed', 'mode': 'plan'},
    ]);
    expect(transcript.mode, 'plan');

    transcript.reset(const []);
    expect(transcript.mode, null);
  });
}
