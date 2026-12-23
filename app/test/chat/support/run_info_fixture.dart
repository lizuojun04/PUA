import 'dart:convert';
import 'dart:io';

import 'package:dsh_app/state/chat_state.dart';
import 'package:dsh_client/dsh_client.dart';

const runInfoFixture = 'test/chat/fixtures/follow_run_info.jsonl';

const runInfoTurnOneEnd = 39;

final runInfoT0 = DateTime.fromMillisecondsSinceEpoch(1792720800000);

final runInfoTurnTwoStart = runInfoT0.add(const Duration(seconds: 140));
final runInfoTestDispatched = runInfoTurnTwoStart.add(const Duration(milliseconds: 7650));

ChatTranscript runInfoTranscript({int? throughSeq}) {
  final transcript = ChatTranscript();
  for (final line in File(runInfoFixture).readAsLinesSync()) {
    if (line.trim().isEmpty) continue;
    final event = parseFollowFrame('s1', jsonDecode(line));
    if (throughSeq != null && event is SessionLogEvent) {
      if (event.seq > throughSeq) continue;
    }
    transcript.apply(event);
  }
  return transcript;
}

ChatState runInfoState({bool finished = false}) {
  final t = runInfoTranscript(throughSeq: finished ? runInfoTurnOneEnd : null);
  return ChatState(
    items: t.items,
    running: t.running,
    title: t.title,
    loading: false,
    turns: t.turns,
    todos: t.todos,
    model: const ModelSelection(provider: 'deepseek-official', model: 'deepseek-flash', reasoningEffort: 'high'),
  );
}
