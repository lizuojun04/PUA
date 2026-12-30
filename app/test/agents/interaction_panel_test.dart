import 'dart:typed_data';

import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/ui/chat/agent/panel_voice.dart';
import 'package:dsh_app/ui/chat/agent/interaction_panel.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../chat/support/harness.dart' show testTheme;

class _Host extends Fake implements AgentChannel {
  final writes = <Map<String, Object?>>[];

  @override
  Future<Object?> request(String op, Map<String, Object?> args, {Duration? timeout}) async {
    expect(op, 'panel');
    expect(args['instanceId'], 'id');
    expect(args['command'], 'demo');
    expect(args['key'], 'peer/session');
    writes.add(args);
    if (args['voice'] != null) return {'ended': 'Account access required'};
    if (args['action'] == 'apply') return {'closed': true, 'notice': 'Done'};
    return {
      'ticket': 'active',
      'schema': {
        'title': 'Test panel',
        'voice': true,
        'components': [
          {'type': 'markdown', 'label': '', 'text': '**Demo**'},
          {'type': 'input', 'id': 'text', 'label': 'Text', 'value': '', 'required': true},
          {'type': 'toggle', 'id': 'check', 'label': 'Switch', 'value': false},
          {
            'type': 'select',
            'id': 'mode',
            'label': 'Mode',
            'options': ['One', 'Two'],
            'value': 'One',
          },
          {
            'type': 'table',
            'label': '',
            'columns': ['A', 'B'],
            'rows': [
              ['First', 'Second'],
            ],
          },
          {'type': 'file', 'label': 'Data', 'mime': 'audio/wav', 'text': 'AA=='},
          {'type': 'progress', 'label': '', 'value': 0.5},
        ],
        'actions': [
          {'id': 'apply', 'label': 'Apply', 'confirm': 'Continue?'},
        ],
      },
    };
  }
}

void main() {
  test('Microphone PCM converts 20ms frames to 24kHz and preserves signed samples', () {
    final samples = Int16List(320)..fillRange(0, 320, -42);
    final frame = voicePcm24k(samples.buffer.asUint8List());
    expect(frame.length, 960);
    expect(frame.buffer.asInt16List(), everyElement(-42));
  });
  for (final width in [390.0, 1100.0]) {
    testWidgets('Host panel validates and confirms a single action at width $width', (tester) async {
      tester.view.physicalSize = Size(width, 820);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final host = _Host();
      final target = AgentSubmitReceipt.fromJson({
        'accepted': true,
        'command': true,
        'panel': {'command': 'demo', 'instanceId': 'id', 'ticket': 'start'},
      }).panel!;
      final session = AgentPanelSession(host, 'peer/session', target);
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
                  onPressed: () => Navigator.push(
                    context,
                    MaterialPageRoute<String>(builder: (_) => InteractionPanel(session: session)),
                  ),
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        ),
      );
      Future<void> tap(String label) async {
        final f = find.text(label).last;
        await tester.ensureVisible(f);
        await tester.tap(f);
        await tester.pumpAndSettle();
      }

      await tap('Open');
      expect(find.text('Test panel'), findsOneWidget);
      expect(find.byType(DataTable), findsOneWidget);
      expect(find.text('Save file · audio/wav'), findsOneWidget);
      expect(find.text('Start microphone'), findsOneWidget);
      await tap('Apply');
      expect(find.text('Text *'), findsOneWidget);
      await tester.enterText(find.byType(TextFormField), 'Hello');
      await tap('Switch');
      await tap('One');
      await tap('Two');
      await tap('Apply');
      expect(find.text('Continue?'), findsOneWidget);
      expect(host.writes, hasLength(1));
      await tap('Apply');
      expect(host.writes, hasLength(2));
      expect(host.writes.last['ticket'], 'active');
      expect(host.writes.last['values'], {'mode': 'Two', 'check': true, 'text': 'Hello'});
      expect(find.text('Open'), findsOneWidget);
      await tap('Open');
      await tap('Start microphone');
      expect(find.text('Open'), findsOneWidget);
      expect(host.writes.where((r) => r.containsKey('voice')).single['voice'], '');
      expect(host.writes.last['close'], true);
    });
  }
}
