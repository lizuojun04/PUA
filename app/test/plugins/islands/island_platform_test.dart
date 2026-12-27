import 'package:dsh_app/ui/plugins/islands/island_platform.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const _channel = MethodChannel('dsh/islands');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late List<MethodCall> calls;

  void answer(Object? Function(MethodCall call) reply) {
    calls = [];
    messenger.setMockMethodCallHandler(_channel, (call) async {
      calls.add(call);
      return reply(call);
    });
  }

  Future<void> everyCall(IslandPlatform platform) async {
    await platform.device();
    await platform.appPss();
    await platform.attach(7, dark: true, textZoom: 130);
    await platform.setDark(7, false);
    await platform.setTextZoom(7, 150);
    await platform.pause(7);
    await platform.resume(7);
    await platform.destroy(7);
  }

  final expected = <List<Object?>>[
    ['device', null],
    ['appPss', null],
    [
      'attach',
      {'id': 7, 'dark': true, 'textZoom': 130},
    ],
    [
      'setDark',
      {'id': 7, 'dark': false},
    ],
    [
      'setTextZoom',
      {'id': 7, 'zoom': 150},
    ],
    [
      'pause',
      {'id': 7},
    ],
    [
      'resume',
      {'id': 7},
    ],
    [
      'destroy',
      {'id': 7},
    ],
  ];

  List<List<Object?>> seen() => [
    for (final call in calls) [call.method, call.arguments],
  ];

  void fromNative(String method, Object? arguments) => messenger.handlePlatformMessage(
    _channel.name,
    _channel.codec.encodeMethodCall(MethodCall(method, arguments)),
    (_) {},
  );

  setUp(() => answer((_) => null));

  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    messenger.setMockMethodCallHandler(_channel, null);
  });

  test('Android goes through as before', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    await everyCall(MethodChannelIslandPlatform(_channel));
    expect(seen(), expected);
  });

  test('anywhere else nothing reaches the channel', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    final platform = MethodChannelIslandPlatform(_channel);
    await everyCall(platform);
    expect(await platform.attach(7, dark: false, textZoom: 100), isFalse);
    final events = <IslandPlatformEvent>[];
    final subscription = platform.events.listen(events.add);
    addTearDown(subscription.cancel);
    fromNative('rendererGone', {'id': 7, 'crashed': true});
    await pumpEventQueue();
    expect(seen(), isEmpty);
    expect(events, isEmpty);
  });
}
