import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:dsh_app/state/artifact_files.dart';
import 'package:dsh_app/ui/chat/render/markdown_image.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

ChatTranscript fixtureTranscript(String name) {
  final transcript = ChatTranscript();
  for (final line in File('test/media/fixtures/$name.jsonl').readAsLinesSync()) {
    if (line.trim().isEmpty) continue;
    transcript.apply(SessionLogEvent.fromJson(jsonDecode(line)));
  }
  return transcript;
}

ToolChatItem fixtureTool(String name) => fixtureTranscript(name).items.whereType<ToolChatItem>().single;

MediaMeta mediaMeta({
  int n = 1,
  int width = 2048,
  int height = 2048,
  String aspect = '1:1',
  double? cost,
  String label = 'Seedream 5.0',
  String prompt = '画一只在窗台上打盹的橘猫',
  bool video = false,
  double? duration,
  int? asked,
}) => MediaMeta.fromJson({
  'v': 1,
  'rid': 'm_$n$aspect',
  'kind': video ? 'video' : 'image',
  'status': 'done',
  'items': [
    for (var i = 0; i < n; i++)
      {
        'path': '/root/workspace/generated/2026-10-28/${video ? 'clip' : 'pic'}-$aspect-$i.${video ? 'mp4' : 'png'}'
            .replaceAll(':', 'x'),
        'mime': video ? 'video/mp4' : 'image/png',
        'width': width,
        'height': height,
        'bytes': 2000000,
        'duration': ?duration,
        if (video) 'poster': '/root/workspace/generated/2026-10-28/clip-$aspect-$i.poster.png'.replaceAll(':', 'x'),
        if (video) 'codec': 'h264',
      },
  ],
  'request': {
    'provider': 'ark',
    'label': label,
    'aspect': aspect,
    'n': asked ?? n,
    if (video) 'seconds': duration ?? 5,
    if (video) 'resolution': '720p',
  },
  'prompt': prompt,
  'cost': ?(cost == null ? null : {'estimate': cost, 'currency': 'CNY'}),
})!;

const _palettes = [
  (Color(0xFFF4B183), Color(0xFF7A4E3A), Color(0xFFFFE7B0)),
  (Color(0xFF9CC6E8), Color(0xFF3F6E5A), Color(0xFFFFF4C9)),
  (Color(0xFFC9B6E4), Color(0xFF4B3F6B), Color(0xFFFBE3F0)),
  (Color(0xFF8FD3C8), Color(0xFF2F5D62), Color(0xFFFFF1C1)),
];

Future<Uint8List> drawPicture(int width, int height, {int index = 0}) async {
  final (sky, ground, sun) = _palettes[index % _palettes.length];
  final size = Size(width.toDouble(), height.toDouble());
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  canvas.drawRect(
    Offset.zero & size,
    Paint()..shader = ui.Gradient.linear(Offset.zero, Offset(0, size.height), [sky, Color.lerp(sky, ground, 0.35)!]),
  );
  canvas.drawCircle(Offset(size.width * 0.68, size.height * 0.36), size.shortestSide * 0.13, Paint()..color = sun);
  final hill = Path()
    ..moveTo(0, size.height * 0.72)
    ..quadraticBezierTo(size.width * 0.35, size.height * 0.58, size.width, size.height * 0.7)
    ..lineTo(size.width, size.height)
    ..lineTo(0, size.height)
    ..close();
  canvas.drawPath(hill, Paint()..color = ground);
  final image = await recorder.endRecording().toImage(width, height);
  final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  return bytes!.buffer.asUint8List();
}

class FakeMediaReader implements WorkspaceImageReader {
  FakeMediaReader(this.images);

  final Map<String, Uint8List> images;
  final reads = <String>[];

  @override
  Future<LoadedImage> read(String sessionId, String path) async {
    reads.add(path);
    final bytes = images[path.split('/').last];
    if (bytes == null) throw const ArtifactError('missing');
    return RasterImage(MemoryImage(bytes));
  }
}

Future<Map<String, Uint8List>> picturesFor(List<MediaMeta> metas) async {
  final out = <String, Uint8List>{};
  var i = 0;
  for (final meta in metas) {
    for (final item in meta.items) {
      final a = item.aspect ?? 1;
      final w = a >= 1 ? 360 : (360 * a).round();
      final h = a >= 1 ? (360 / a).round() : 360;
      out[(item.isVideo ? item.poster! : item.path).split('/').last] = await drawPicture(w, h, index: i++);
    }
  }
  return out;
}

Future<void> settlePictures(WidgetTester tester, Finder root) async {
  final images = find.descendant(of: root, matching: find.byType(Image));
  for (final element in images.evaluate().toList()) {
    final image = element.widget as Image;
    await tester.runAsync(() => precacheImage(image.image, element));
  }
  for (var i = 0; i < 4; i++) {
    await tester.pump(const Duration(milliseconds: 120));
  }
}

List<MethodCall> mockGallery() {
  final calls = <MethodCall>[];
  const channel = MethodChannel('dsh/media');
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(channel, (call) async {
    calls.add(call);
    return 'Pictures/PUA/${(call.arguments as Map)['name']}';
  });
  addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
  return calls;
}
