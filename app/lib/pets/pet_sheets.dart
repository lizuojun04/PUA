import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'pet_pack.dart';

class PetSheets {
  PetSheets._();

  static final instance = PetSheets._();

  static const capacity = 3;

  final LinkedHashMap<String, ui.Image> _images = LinkedHashMap();
  final Map<String, _Decode> _loading = {};
  final Set<String> _pinned = {};

  static String keyOf(PetPack pack, PetAnimation anim) => '${pack.id}/${anim.sheet}';

  @visibleForTesting
  static bool enabled = true;

  ui.Image? peek(PetPack pack, PetAnimation anim) {
    if (!enabled) return null;
    final key = keyOf(pack, anim);
    final image = _images.remove(key);
    if (image == null) return null;
    _images[key] = image;
    return image.clone();
  }

  Future<ui.Image> load(PetPack pack, PetAnimation anim, AssetBundle bundle) async {
    if (!enabled) throw StateError('pet sheets are off');
    final ready = peek(pack, anim);
    if (ready != null) return ready;
    final key = keyOf(pack, anim);
    final job =
        _loading[key] ??
        _start(key, () async {
          if (pack.dir case final dir?) return File('$dir/${anim.sheet}').readAsBytes();
          final data = await bundle.load('${PetPack.folder(pack.id)}/${anim.sheet}');
          return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
        });
    try {
      await job.done;
    } on Object {
      if (job.stale) return load(pack, anim, bundle);
      rethrow;
    }
    final kept = job.stale ? null : _images[key];
    if (kept == null) return load(pack, anim, bundle);
    return kept.clone();
  }

  void pin(PetPack pack, PetAnimation anim) {
    _pinned
      ..clear()
      ..add(keyOf(pack, anim));
    _evict();
  }

  void unpin() {
    _pinned.clear();
    _evict();
  }

  _Decode _start(String key, Future<Uint8List> Function() read) {
    final job = _Decode();
    _loading[key] = job;
    job.done = _decode(key, job, read);
    return job;
  }

  Future<void> _decode(String key, _Decode job, Future<Uint8List> Function() read) async {
    try {
      final codec = await ui.instantiateImageCodec(await read());
      final frame = await codec.getNextFrame();
      codec.dispose();
      if (job.stale) {
        frame.image.dispose();
        return;
      }
      _images.remove(key)?.dispose();
      _images[key] = frame.image;
      _evict();
    } finally {
      unawaited(
        Future<void>.microtask(() {
          if (identical(_loading[key], job)) _loading.remove(key);
        }),
      );
    }
  }

  void _evict() {
    var unpinned = _images.keys.where((k) => !_pinned.contains(k)).length;
    for (final key in [..._images.keys]) {
      if (unpinned <= capacity) break;
      if (_pinned.contains(key)) continue;
      _images.remove(key)?.dispose();
      unpinned--;
    }
  }

  void trim() {
    for (final key in [..._images.keys]) {
      if (!_pinned.contains(key)) _images.remove(key)?.dispose();
    }
  }

  void forget(String packId) {
    final prefix = '$packId/';
    for (final key in [..._images.keys]) {
      if (key.startsWith(prefix)) _images.remove(key)?.dispose();
    }
    _pinned.removeWhere((key) => key.startsWith(prefix));
    _loading.removeWhere((key, job) {
      if (!key.startsWith(prefix)) return false;
      job.stale = true;
      return true;
    });
  }

  void clear() {
    for (final image in _images.values) {
      image.dispose();
    }
    _images.clear();
    _pinned.clear();
    for (final job in _loading.values) {
      job.stale = true;
    }
    _loading.clear();
  }
}

class _Decode {
  bool stale = false;
  late final Future<void> done;
}
