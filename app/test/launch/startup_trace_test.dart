import 'dart:async';

import 'package:dsh_app/launch/launch_state.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('a launch screen that answers late', () {
    const channel = MethodChannel('dsh/launch-late');
    late Completer<Map<String, Object?>> answer;
    const page = <String, Object?>{'active': true, 'sdk': 26, 'iconPx': 4, 'background': 0xFFFFFFFF};

    setUp(() {
      SharedPreferences.setMockInitialValues({});
      answer = Completer();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        (call) async => call.method == 'begin' ? answer.future : null,
      );
    });

    tearDown(() {
      LaunchController.resetGaveUp();
      LaunchController.active.value = null;
    });

    testWidgets('doesn\'t come over an app that went on without it', (tester) async {
      await tester.runAsync(() async {
        final begun = LaunchController.begin(channel: const LaunchChannel(channel));
        LaunchController.giveUp();
        answer.complete(page);
        expect(await begun, isNull);
      });
      expect(LaunchController.active.value, isNull);
    });

    testWidgets('in time, it comes as always', (tester) async {
      await tester.runAsync(() async {
        final begun = LaunchController.begin(channel: const LaunchChannel(channel));
        answer.complete(page);
        expect(await begun, isNotNull);
      });
      expect(LaunchController.active.value, isNotNull);
    });
  });

}
