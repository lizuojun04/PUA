import 'dart:async';

import 'package:dsh_app/clipboard/paste_reader.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  tearDown(() => messenger.setMockMethodCallHandler(SystemChannels.platform, null));

  test('dispose cancels in-flight reads and rejects later reads', () async {
    final reply = Completer<Object?>();
    messenger.setMockMethodCallHandler(SystemChannels.platform, (_) => reply.future);
    final reader = PasteReader();
    final read = reader.begin();
    reader.dispose();
    expect((await read.result).status, PasteStatus.cancelled);
    expect((await reader.begin().result).status, PasteStatus.cancelled);
    reply.complete({'text': 'late'});
  });

  test('what a failed read says: silent when cancelled or already toasted, otherwise what happened', () {
    String? say(PasteStatus status, {bool shown = false}) => pasteFailureText(PasteResult(status, shown: shown));
    expect(say(PasteStatus.text), isNull);
    expect(say(PasteStatus.cancelled), isNull);
    expect(say(PasteStatus.empty), '剪贴板里没有可粘贴的文字');
    expect(say(PasteStatus.denied), '未获粘贴权限，请再点一次「粘贴」');
    expect(say(PasteStatus.busy), '粘贴弹窗还没关好，请先完成或取消再试');
    expect(say(PasteStatus.readFailed), '读不到剪贴板，请重试或手动输入');
    expect(say(PasteStatus.unavailable), '读不到剪贴板，请重试或手动输入');
    for (final status in PasteStatus.values) {
      expect(say(status, shown: true), isNull, reason: status.name);
    }
  });

  test('Android uses only the original Flutter Clipboard.getData contract', () async {
    var ordinary = 0;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      expect(call.method, 'Clipboard.getData');
      expect(call.arguments, Clipboard.kTextPlain);
      ordinary++;
      return {'text': 'Android原文\n'};
    });
    final reader = PasteReader();
    addTearDown(reader.dispose);
    final result = await reader.begin().result;
    expect(result.text, 'Android原文\n');
    expect(ordinary, 1);
  });
}
