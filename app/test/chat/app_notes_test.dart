import 'package:dsh_app/state/chat_state.dart';
import 'package:dsh_app/ui/chat/chat_screen.dart';
import 'package:dsh_app/ui/chat/composer.dart';
import 'package:dsh_app/ui/settings/settings_widgets.dart' show SettingsTile;
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/harness.dart';

const _sent = '<dsh-note>literal</dsh-note>周末去哪儿玩';

void main() {
  setUpAll(loadTestFonts);

  testWidgets('the bubble and 编辑后重发 preserve literal user markup', (tester) async {
    SharedPreferences.setMockInitialValues({});
    usePhoneView(tester);
    mockClipboard(tester);
    final harness = ChatHarness(
      session: 's1',
      states: {
        's1': ChatState(
          items: [
            UserChatItem(seq: 1, time: DateTime(2026, 11, 14, 9), text: _sent, images: const [], files: const []),
            AssistantChatItem(id: 'a2', seq: 2, time: DateTime(2026, 11, 14, 9), text: '去郊外走走吧。', reasoning: ''),
          ],
          title: '周末',
          loading: false,
        ),
      },
    );
    await tester.pumpWidget(testApp(const ChatScreen(), overrides: harness.overrides));
    await pumpFrames(tester);
    final chat = harness.controllers['s1']!;
    chat.branchPoints[2] = 7;
    chat.emit(chat.state.copyWith());
    await pumpFrames(tester);

    expect(find.text(_sent), findsOneWidget);

    await tester.longPress(find.text(_sent));
    await pumpFrames(tester);
    await tester.tap(find.widgetWithText(TextSelectionToolbarTextButton, '更多'));
    await pumpFrames(tester);
    final edit = find.widgetWithText(SettingsTile, '编辑后重发').hitTestable();
    expect(edit, findsOneWidget);
    await tester.tap(edit);
    await pumpFrames(tester);
    expect(chat.edited, [1]);
    expect(harness.controllers, contains('fork-session'));
    final field = tester.widget<TextField>(
      find.descendant(of: find.byType(Composer), matching: find.byType(TextField)),
    );
    expect(field.controller!.text, _sent);
  });
}
