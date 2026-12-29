import 'dart:async';

import 'package:dsh_app/state/chat_state.dart';
import 'package:dsh_app/state/connection_state.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class ScriptedClient extends DshClient {
  ScriptedClient() : super(DshConnection(Uri.parse('http://127.0.0.1:9')));

  final events = StreamController<DshEvent>.broadcast();
  final answered = <(String, ApprovalDecision)>[];
  final failing = <String>{};
  final questionAnswers = <String>[];

  @override
  Future<void> answerQuestion(UserQuestionRequest request, List<QuestionAnswer> answers) async {
    questionAnswers.add(request.eventId);
  }

  @override
  Future<void> rejectQuestion(
    UserQuestionRequest request, {
    String name = 'UserQuestionError',
    String message = 'declined',
    String? code,
  }) async {
    questionAnswers.add(request.eventId);
  }

  @override
  Stream<DshEvent> watch(String sessionId, {WatchOptions options = const WatchOptions()}) => events.stream;

  @override
  Future<void> respondApproval(ApprovalRequest request, ApprovalDecision decision) async {
    if (failing.contains(request.eventId)) throw StateError('offline');
    answered.add((request.eventId, decision));
  }
}

ApprovalRequest request(String id) =>
    ApprovalRequest(eventId: id, sessionId: 's', toolName: 'bash', callId: 'call-$id');

Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 60));

void main() {
  late ScriptedClient client;
  late ProviderContainer container;
  late ChatController chat;

  setUp(() {
    client = ScriptedClient();
    container = ProviderContainer(
      overrides: [
        activeConnectionProvider.overrideWithValue(
          AsyncData<HostConnection?>(HostConnection(client: client, label: '本机', isLocal: true)),
        ),
      ],
    );
    container.listen(chatProvider('s'), (_, _) {});
    chat = container.read(chatProvider('s').notifier);
  });

  tearDown(() async {
    container.dispose();
    await client.events.close();
  });

  ChatState state() => container.read(chatProvider('s'));

  test('off by default: approvals wait for a person', () async {
    client.events.add(ApprovalRequestedEvent(request('a')));
    await settle();
    expect(state().approvals.single.eventId, 'a');
    expect(client.answered, isEmpty);
  });

  test('approving once never approves a second request or a replay', () async {
    client.events.add(ApprovalRequestedEvent(request('a')));
    await settle();
    await chat.respond(request('a'), ApprovalDecision.allowOnce);
    await chat.respond(request('a'), ApprovalDecision.allowOnce);
    client.events.add(ApprovalRequestedEvent(request('b')));
    await settle();
    expect(state().openApproval?.eventId, 'b');
    expect(client.answered, [('a', ApprovalDecision.allowOnce)]);
  });

  test('auto approval never answers or suppresses schedule authorization questions', () async {
    final question = UserQuestionRequest.fromWaterfall('schedule-consent', 's', {
      'purpose': 'schedule-authorization',
      'questions': [
        {
          'id': 'pua-schedule-authorization-one',
          'question': 'Session: s\nCreate\nAutonomous execution risk\n{"prompt":"full prompt","at":"tomorrow"}',
          'options': [
            {'label': '授权 / Authorize'},
            {'label': '拒绝 / Reject'},
          ],
        },
      ],
    });
    client.events.add(UserQuestionRequestedEvent(question));
    await settle();
    await settle();
    expect(state().questions.single.eventId, 'schedule-consent');
    expect(client.questionAnswers, isEmpty);
    expect(state().answeredApprovals, isEmpty);
    client.events.add(UserQuestionRequestedEvent(question));
    client.events.add(ApprovalRequestedEvent(request('ordinary-command')));
    await settle();
    expect(state().questions.single.eventId, 'schedule-consent', reason: 'redelivery keeps one manual card');
    expect(client.questionAnswers, isEmpty);
    expect(client.answered, isEmpty);
    expect(state().openApproval?.eventId, 'ordinary-command');
    client.events.add(const HostRequestCancelledEvent('schedule-consent'));
    await settle();
    expect(state().questions, isEmpty);
    expect(client.questionAnswers, isEmpty);
  });

  test('a failed answer puts the card back with an error', () async {
    client.failing.add('e');
    client.events.add(ApprovalRequestedEvent(request('e')));
    await settle();
    await chat.respond(request('e'), ApprovalDecision.allowOnce);
    await settle();
    expect(client.answered, isEmpty);
    expect(state().answeredApprovals, isEmpty);
    expect(state().approvals.single.eventId, 'e');
    expect(state().error, isNotEmpty);
  });
}
