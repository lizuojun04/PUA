import 'dart:async';
import 'dart:io';

import 'package:dsh_app/links/app_links.dart';
import 'package:dsh_app/links/share_intake.dart';
import 'package:dsh_app/state/compose_inbox.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

var _serial = 0;

class _Input {
  _Input(this.channel, this.intake, this.directory, this.id, this.calls);
  final MethodChannel channel;
  final ShareIntake intake;
  final Directory directory;
  final String id;
  final List<MethodCall> calls;
  Object? ackResult = true;
  bool throwAck = false;

  Future<IncomingShare> receive(List<File> files, {bool withId = true}) async {
    final received = intake.shares.first;
    await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.handlePlatformMessage(
      channel.name,
      const StandardMethodCodec().encodeMethodCall(
        MethodCall('share', {
          if (withId) 'shareId': id,
          'files': [
            for (final file in files) {'path': file.path, 'name': file.uri.pathSegments.last},
          ],
        }),
      ),
      (_) {},
    );
    return received;
  }

  List<MethodCall> get acks => calls.where((c) => c.method == 'consumed').toList();
}

Future<_Input> _input() async {
  final serial = ++_serial;
  final channel = MethodChannel('test/share-consumption-$serial');
  final directory = await Directory.systemTemp.createTemp('share-consumption-');
  late _Input input;
  final calls = <MethodCall>[];
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(channel, (call) async {
    calls.add(call);
    if (call.method == 'ready') return true;
    if (call.method != 'consumed') throw MissingPluginException(call.method);
    if (input.throwAck) throw PlatformException(code: 'retired');
    return input.ackResult;
  });
  input = _Input(
    channel,
    ShareIntake(channel: channel),
    directory,
    '11111111-2222-4333-8444-${serial.toString().padLeft(12, '0')}',
    calls,
  );
  addTearDown(() async {
    input.intake.dispose();
    messenger.setMockMethodCallHandler(channel, null);
    if (await directory.exists()) await directory.delete(recursive: true);
  });
  return input;
}

Future<File> _file(_Input input, String name) => File('${input.directory.path}/$name').writeAsString('%PDF-1.7\n$name');
Future<void> _tick() => Future<void>.delayed(Duration.zero);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('Android deletes the staged share after the read', () async {
    final input = await _input();
    final file = await _file(input, 'old.pdf');
    final share = await input.receive([file]);
    expect(input.calls.where((c) => c.method == 'ready').single.arguments, isNull);
    final result = await ComposeRequest.fromShare(share);
    expect(result.attachments, hasLength(1));
    expect(file.existsSync(), isFalse);
    expect(input.acks, isEmpty);
  });

  test('ordinary user file routing and fromFile never delete or create an ACK', () async {
    final input = await _input();
    final file = await _file(input, 'user.pdf');
    final links = StreamController<Uri>();
    final router = LinkRouter(links.stream);
    router.registerFileFallback((uri) async {
      expect((await ComposeRequest.fromFile(uri.toFilePath())).attachments, hasLength(1));
      return true;
    });
    expect(await router.open(file.uri), isTrue);
    router.dispose();
    await links.close();
    await _tick();
    expect(file.existsSync(), isTrue);
    expect(input.acks, isEmpty);
  });
}
