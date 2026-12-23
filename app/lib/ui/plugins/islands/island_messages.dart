import 'dart:convert';
import 'dart:ui';

import 'package:flutter/foundation.dart';

enum IslandFailure {
  boot,

  slotMissing,

  empty,

  crash,

  timeout,

  load,

  renderer,

  evicted;

  static IslandFailure parse(Object? code) => switch (code) {
    'boot' => boot,
    'slot-missing' => slotMissing,
    'empty' => empty,
    'crash' => crash,
    _ => crash,
  };
}

@immutable
sealed class IslandMessage {
  const IslandMessage();
}

final class IslandReady extends IslandMessage {
  const IslandReady({required this.slot, this.cell, this.release, this.found = 0, this.probe = false});
  final String slot;
  final String? cell;

  final String? release;

  final int found;

  final bool probe;
}

final class IslandGaveUp extends IslandMessage {
  const IslandGaveUp({required this.slot, required this.failure, this.detail = ''});
  final String slot;
  final IslandFailure failure;
  final String detail;
}

final class IslandSize extends IslandMessage {
  const IslandSize(this.height);
  final double height;
}

final class IslandHit extends IslandMessage {
  const IslandHit(this.rects);
  final List<Rect> rects;
}

final class IslandLink extends IslandMessage {
  const IslandLink(this.url);
  final Uri url;
}

final class IslandOpenSession extends IslandMessage {
  const IslandOpenSession(this.sessionId);
  final String sessionId;
}

abstract final class IslandMessageLimits {
  static const maxBytes = 16 * 1024;
  static const maxRects = 16;
  static const maxExtent = 100000.0;
  static const maxUrl = 2048;
  static const maxText = 200;
  static final sessionId = RegExp(r'^[A-Za-z0-9._:-]{1,200}$');
}

IslandMessage? parseIslandMessage(String raw) {
  if (raw.length > IslandMessageLimits.maxBytes) return null;
  final Object? json;
  try {
    json = jsonDecode(raw);
  } on FormatException {
    return null;
  }
  if (json is! Map) return null;
  String? text(Object? v) {
    if (v is! String) return null;
    final s = v.length > IslandMessageLimits.maxText ? v.substring(0, IslandMessageLimits.maxText) : v;
    return s;
  }

  final slot = text(json['slot']) ?? '';
  switch (json['t']) {
    case 'ready':
      final found = json['found'];
      return IslandReady(
        slot: slot,
        cell: text(json['cell']),
        release: text(json['release']),
        found: found is int && found >= 0 ? found : 0,
        probe: json['probe'] == true,
      );
    case 'empty':
    case 'error':
      final code = json['code'];
      return IslandGaveUp(
        slot: slot,
        failure: json['t'] == 'empty' && code == 'empty' ? IslandFailure.empty : IslandFailure.parse(code),
        detail: text(json['detail']) ?? '',
      );
    case 'size':
      final h = json['h'];
      if (h is! num || !h.isFinite || h < 0) return null;
      return IslandSize(h.toDouble().clamp(0, IslandMessageLimits.maxExtent));
    case 'hit':
      final rects = json['rects'];
      if (rects is! List || rects.length > IslandMessageLimits.maxRects) return null;
      final out = <Rect>[];
      for (final r in rects) {
        if (r is! List || r.length != 4 || r.any((v) => v is! num || !v.isFinite)) return null;
        double c(Object v) =>
            (v as num).toDouble().clamp(-IslandMessageLimits.maxExtent, IslandMessageLimits.maxExtent);
        final w = c(r[2]);
        final h = c(r[3]);
        if (w <= 0 || h <= 0) continue;
        out.add(Rect.fromLTWH(c(r[0]), c(r[1]), w, h));
      }
      return IslandHit(List.unmodifiable(out));
    case 'link':
      final url = json['url'];
      if (url is! String || url.length > IslandMessageLimits.maxUrl) return null;
      final uri = Uri.tryParse(url);
      if (uri == null || uri.scheme != 'https' || uri.host.isEmpty || uri.userInfo.isNotEmpty) return null;
      return IslandLink(uri);
    case 'session':
      final id = json['id'];
      if (id is! String || !IslandMessageLimits.sessionId.hasMatch(id)) return null;
      return IslandOpenSession(id);
  }
  return null;
}
