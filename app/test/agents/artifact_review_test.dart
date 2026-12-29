import 'dart:async';

import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/ui/chat/agent/artifact_review.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../chat/support/harness.dart' show testTheme;

class _Host extends Fake implements AgentChannel {
  final updates = StreamController<AgentChannelPush>.broadcast();
  final writes = <Map<String, Object?>>[];
  String? decision;
  bool empty = false;
  @override
  Stream<AgentChannelPush> get pushes => updates.stream;

  @override
  Future<Object?> request(String op, Map<String, Object?> args, {Duration? timeout}) async {
    expect(op, 'review');
    expect(args['instanceId'], 'id');
    expect(args['command'], 'artifact');
    expect(args['key'], 'peer/session');
    final items = [
      {'id': 'a.md', 'revision': 'v1', 'canComment': true, 'canDecide': true, 'text': '# Plan', 'decision': decision},
      {'id': 'b.txt', 'revision': 'v2', 'canComment': true, 'canDecide': true, 'text': 'Details'},
    ];
    if (args['action'] == 'list') return {'items': empty ? [] : items};
    if (args['action'] == 'read') return {'item': items.firstWhere((e) => e['id'] == args['artifact'])};
    writes.add(args);
    return {'accepted': true};
  }
}

Future<_Host> _show(WidgetTester tester, double width, {int? number, bool empty = false}) async {
  tester.view.physicalSize = Size(width, 700);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final host = _Host()..empty = empty;
  addTearDown(host.updates.close);
  final receipt = AgentSubmitReceipt.fromJson({
    'accepted': true,
    'command': true,
    'review': {'command': 'artifact', 'instanceId': 'id', 'number': number},
  });
  final session = AgentReviewSession(host, 'peer/session', receipt.review!);
  await tester.pumpWidget(
    ProviderScope(
      child: MaterialApp(
        locale: AppLocale.en,
        theme: testTheme(Brightness.dark),
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () {
                Navigator.push(context, MaterialPageRoute<bool>(builder: (_) => ArtifactReviewPage(session: session)));
              },
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    ),
  );
  await _tap(tester, 'Open');
  return host;
}

Future<void> _tap(WidgetTester tester, String text) async {
  await tester.tap(find.text(text).last);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('desktop review switches artifacts and sends the selected version only after confirmation', (
    tester,
  ) async {
    final host = await _show(tester, 1024);
    await _tap(tester, 'Reject');
    await _tap(tester, 'Cancel');
    expect(host.writes, isEmpty);
    await _tap(tester, 'b.txt');
    await _tap(tester, 'Approve');
    await tester.enterText(find.byType(TextField), '  好的  ');
    await tester.pump();
    await _tap(tester, 'Send');
    expect(host.writes.single, containsPair('revision', 'v2'));
    expect(host.writes.single, containsPair('action', 'approve'));
    expect(host.writes.single, containsPair('comment', '好的'));
    expect(find.text('Open'), findsOneWidget);
  });

  testWidgets('phone opens numbered artifact, switches and comments without approval', (tester) async {
    final host = await _show(tester, 360, number: 2);
    await _tap(tester, 'b.txt');
    await _tap(tester, 'a.md');
    await _tap(tester, 'Add comment');
    expect(tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Send')).onPressed, isNull);
    await tester.enterText(find.byType(TextField), '调整计划');
    await tester.pump();
    await _tap(tester, 'Send');
    expect(host.writes.single, containsPair('revision', 'v1'));
    expect(host.writes.single, containsPair('action', 'comment'));
  });

  testWidgets('review refreshes from same session, preserves comment access after rejection', (tester) async {
    final host = await _show(tester, 360, empty: true);
    expect(find.text('No artifacts in this session.'), findsOneWidget);
    host.empty = false;
    host.decision = 'reject';
    for (final key in ['other', 'peer/session']) {
      host.updates.add(
        AgentEventsPush(key, [
          {'type': 'review.changed'},
        ]),
      );
      await tester.pumpAndSettle();
      expect(find.text('Rejection sent'), key == 'other' ? findsNothing : findsOneWidget);
    }
    expect(find.text('Approve'), findsNothing);
    expect(find.text('Add comment'), findsOneWidget);
  });
}
