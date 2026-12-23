// Portions derived from Libraries.dev Voice ring (https://github.com/Jakubantalik/Libraries.dev), MIT, Copyright (c) 2026 Jakub Antalik. See THIRD_PARTY_NOTICES.md.


import 'dart:ui' as ui;

import 'package:flutter/painting.dart';

import 'frame.dart';

class EdgeLens {
  static ui.FragmentProgram? _program;
  static bool _loading = false;

  static void load() {
    if (_loading) return;
    _loading = true;
    ui.FragmentProgram.fromAsset('shaders/fx/voice_ring_refract.frag').then(
      (p) => _program = p,
      onError: (Object _) {},
    );
  }

  static ui.FragmentProgram? get program => _program;

  ui.FragmentShader? _shader;
  final Paint _paint = Paint();

  void paint(
    Canvas canvas,
    Rect box,
    double dpr,
    OrbContact contact,
    OrbLens lens,
    ui.FragmentProgram program,
    void Function(Canvas canvas) paintMarks,
  ) {
    final recorder = ui.PictureRecorder();
    final offscreen = Canvas(recorder)
      ..scale(dpr)
      ..translate(-box.left, -box.top);
    paintMarks(offscreen);
    final picture = recorder.endRecording();
    final image = picture.toImageSync((box.width * dpr).ceil(), (box.height * dpr).ceil());
    picture.dispose();
    final shader = _shader ??= program.fragmentShader();
    shader
      ..setFloat(0, image.width / dpr)
      ..setFloat(1, image.height / dpr)
      ..setFloat(2, contact.x - box.left)
      ..setFloat(3, contact.side)
      ..setFloat(4, lens.zone)
      ..setFloat(5, lens.gap)
      ..setFloat(6, lens.flare)
      ..setFloat(7, lens.split)
      ..setFloat(8, lens.blur)
      ..setFloat(9, lens.cy - box.top)
      ..setImageSampler(0, image, filterQuality: FilterQuality.low);
    canvas
      ..save()
      ..translate(box.left, box.top)
      ..drawRect(Offset.zero & box.size, _paint..shader = shader)
      ..restore();
    image.dispose();
  }

  void dispose() => _shader?.dispose();
}
