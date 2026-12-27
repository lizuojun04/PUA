
// ignore_for_file: depend_on_referenced_packages
import 'package:dsh_app/state/android_features.dart';
import 'package:dsh_app/ui/web/dsh_web_launcher.dart';
import 'package:dsh_app/ui/web/web_home.dart';
import 'package:dsh_app/ui/web/web_view_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:webview_flutter_platform_interface/webview_flutter_platform_interface.dart';

import '../chat/support/harness.dart';
import 'support/fake_webview.dart';

final url = Uri.parse('http://127.0.0.1:41234/');

Future<void> cycle(WidgetTester tester) async {
  for (final state in [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused]) {
    tester.binding.handleAppLifecycleStateChanged(state);
  }
  await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
  for (final state in [AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed]) {
    tester.binding.handleAppLifecycleStateChanged(state);
  }
  await tester.pump();
}

void main() {
  for (final os in ['android']) {
    for (final entry in ['home', 'launcher']) {
      testWidgets('$os $entry SSH background reload policy', (tester) async {
        SharedPreferences.setMockInitialValues({});
        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        try {
          final platform = FakeWebViewPlatform();
          WebViewPlatform.instance = platform;
          tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
          for (final channel in ['dsh/share', 'dsh/shortcuts']) {
            tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(MethodChannel(channel), (_) async => true);
          }
          addTearDown(() {
            debugDefaultTargetPlatformOverride = null;
            for (final channel in ['dsh/share', 'dsh/shortcuts']) {
              tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(MethodChannel(channel), null);
            }
          });
          final harness = ChatHarness();
          await tester.pumpWidget(
            testApp(
              entry == 'home'
                  ? const WebHome()
                  : Consumer(
                      builder: (context, ref, _) => Scaffold(
                        body: TextButton(onPressed: () => openDshWeb(context, ref), child: const Text('open SSH')),
                      ),
                    ),
              overrides: [
                ...harness.overrides,
                operatingSystemProvider.overrideWithValue(os),
                dshWebAccessProvider.overrideWithValue(SshDshWeb(url, 'fixture SSH')),
              ],
            ),
          );
          await tester.pump();
          if (entry == 'launcher') {
            await tester.tap(find.text('open SSH'));
            await tester.pump();
            await tester.pump(const Duration(milliseconds: 400));
          }
          final page = tester.widget<WebViewPage>(find.byType(WebViewPage));
          final policy = page.reloadAfterBackground;
          expect(
            policy,
            const Duration(seconds: 60),
            reason: 'both SSH entries retain the original 60 second recovery policy',
          );
          await tester.pumpWidget(const SizedBox());
          await tester.pump(const Duration(milliseconds: 500));
          final isolated = FakeWebViewPlatform();
          WebViewPlatform.instance = isolated;
          await tester.pumpWidget(
            testApp(
              WebViewPage(
                url: page.url,
                title: page.title,
                dshWeb: page.dshWeb,
                reloadAfterBackground: policy == null ? null : const Duration(milliseconds: 5),
              ),
            ),
          );
          await tester.pump();
          isolated.controller.results = (_) => 2;
          await cycle(tester);
          expect(isolated.controller.reloads, 1);
          tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
          tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
          await tester.pump();
          expect(isolated.controller.reloads, 1);
          await tester.pumpWidget(const SizedBox());
          await tester.pump(const Duration(milliseconds: 500));
        } finally {
          await tester.pumpWidget(const SizedBox());
          await tester.pump(const Duration(milliseconds: 500));
          debugDefaultTargetPlatformOverride = null;
        }
      });
    }
  }
}

Future<FakeWebViewPlatform> mountProbe(WidgetTester tester) async {
  SharedPreferences.setMockInitialValues({});
  debugDefaultTargetPlatformOverride = TargetPlatform.android;
  addTearDown(() => debugDefaultTargetPlatformOverride = null);
  tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  final platform = FakeWebViewPlatform();
  WebViewPlatform.instance = platform;
  await tester.pumpWidget(
    testApp(
      WebViewPage(url: url, title: 'SSH fixture', dshWeb: true, reloadAfterBackground: const Duration(milliseconds: 5)),
    ),
  );
  await tester.pump();
  return platform;
}

Future<void> unmountProbe(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(milliseconds: 500));
  debugDefaultTargetPlatformOverride = null;
}
