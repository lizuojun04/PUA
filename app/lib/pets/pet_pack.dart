import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'pet_state.dart';

@immutable
class PetFrame {
  const PetFrame(this.i, this.ms);

  final int i;
  final int ms;
}

@immutable
class PetAnimation {
  const PetAnimation({
    required this.name,
    required this.sheet,
    required this.frameWidth,
    required this.frameHeight,
    required this.cols,
    required this.box,
    required this.frames,
    this.loop = true,
  });

  final String name;

  final String sheet;

  final int frameWidth;
  final int frameHeight;
  final int cols;

  final Rect box;
  final List<PetFrame> frames;
  final bool loop;

  int get durationMs => frames.fold(0, (sum, f) => sum + f.ms);

  Rect sourceRect(int index) => Rect.fromLTWH(
    ((index % cols) * frameWidth).toDouble(),
    ((index ~/ cols) * frameHeight).toDouble(),
    frameWidth.toDouble(),
    frameHeight.toDouble(),
  );
}

@immutable
class PetTier {
  const PetTier(this.min, this.anim);

  final int min;
  final String anim;
}

enum PetFacing { left, right, front }

@immutable
class PetPack {
  const PetPack({
    required this.id,
    required this.name,
    required this.canvas,
    required this.anchorX,
    required this.baseline,
    required this.contentBox,
    required this.animations,
    required this.states,
    this.author,
    this.license,
    this.source,
    this.pixelArt = true,
    this.scale = 1,
    this.tiers = const {},
    this.minDisplay = const {},
    this.autoReturn = const {},
    this.playMs = const {},
    this.reactions = const {},
    this.roamAnim,
    this.roamFacing = PetFacing.front,
    this.sleepAfter = const Duration(seconds: 60),
    this.wakeMs,
    this.hitBoxes = const {},
    this.hitBoxByAnim = const {},
    this.idlePool = const [],
    this.idleEvery = const PetEvery(),
    this.bonus = const {},
    this.dir,
  });

  final String id;

  final String? dir;
  final String name;
  final String? author;
  final String? license;
  final String? source;

  final bool pixelArt;

  final int scale;

  final Size canvas;

  final double anchorX;
  final double baseline;

  final Rect contentBox;
  final Map<String, PetAnimation> animations;

  final Map<String, List<String>> states;

  final Map<String, List<PetTier>> tiers;

  final Map<String, int> minDisplay;

  final Map<String, int> autoReturn;

  final Map<String, int> playMs;

  final Map<String, List<String>> reactions;

  final String? roamAnim;

  final PetFacing roamFacing;
  final Duration sleepAfter;

  final int? wakeMs;

  final Map<String, Rect> hitBoxes;

  final Map<String, Rect> hitBoxByAnim;

  final List<PetIdle> idlePool;

  final PetEvery idleEvery;

  final Map<String, PetBonus> bonus;

  static const schema = 1;

  static String folder(String id) => 'assets/pets/$id';

  PetAnimation animFor(PetStateName state, {int tier = 0}) {
    if (tier > 0) {
      for (final t in tiers[state.name] ?? const <PetTier>[]) {
        if (tier >= t.min) return animations[t.anim]!;
      }
    }
    if (states[state.name]?.firstOrNull case final name?) return animations[name]!;
    return animations[states['idle']?.firstOrNull] ?? animations.values.first;
  }

  List<PetIdle> get idles {
    if (idlePool.isNotEmpty) return idlePool;
    return [
      for (final name in (states['idle'] ?? const <String>[]).skip(1))
        PetIdle(name, ms: playMs[name] ?? animations[name]!.durationMs * 2),
    ];
  }

  PetBonus? bonusOf(PetStateName state) {
    if (bonus[state.name] case final b?) return b;
    if (state == PetStateName.idle) return null;
    final names = (states[state.name] ?? const <String>[]).skip(1).toList();
    return names.isEmpty ? null : PetBonus(names, chance: 1 / 3);
  }

  List<PetAnimation> variants(PetStateName state) => [
    for (final name in (states[state.name] ?? const <String>[]).skip(1)) animations[name]!,
  ];

  PetAnimation? reaction(String key) => animations[reactions[key]?.firstOrNull];

  PetAnimation? reactionOutOf(String key, math.Random random) {
    final names = reactions[key];
    if (names == null || names.isEmpty) return null;
    return animations[names.length == 1 ? names.first : names[random.nextInt(names.length)]];
  }

  PetAnimation get roam => animations[roamAnim] ?? animFor(PetStateName.idle);

  int playOf(PetAnimation anim) => playMs[anim.name] ?? anim.durationMs;

  Rect hitBoxFor(PetAnimation anim) => hitBoxByAnim[anim.name] ?? hitBoxes['default'] ?? contentBox;

  bool mirrorWalking({required bool right}) => switch (roamFacing) {
    PetFacing.left => right,
    PetFacing.right => !right,
    PetFacing.front => false,
  };

  int get wakeDuration {
    if (wakeMs case final ms?) return ms;
    final anim = animations[states['waking']?.firstOrNull];
    final length = anim?.durationMs ?? 0;
    return length > 0 ? length : 1500;
  }

  factory PetPack.parse(Map<String, Object?> json, {String? dir}) {
    if (json['schema'] != schema) throw const FormatException('pack.json: schema');
    final id = _string(json['id']);
    if (id == null || id.isEmpty) throw const FormatException('pack.json: id');
    final canvasJson = _map(json['canvas']);
    final w = _num(canvasJson['w']);
    final h = _num(canvasJson['h']);
    if (w == null || h == null || w <= 0 || h <= 0) throw const FormatException('pack.json: canvas');
    final scale = _num(json['scale'])?.round() ?? 1;
    if (scale <= 0) throw const FormatException('pack.json: scale');
    final anchor = _map(json['anchor']);
    final contentBox = _rect(json['contentBox']);
    if (contentBox == null) throw const FormatException('pack.json: contentBox');

    final animations = <String, PetAnimation>{};
    for (final MapEntry(:key, :value) in _map(json['animations']).entries) {
      final a = _map(value);
      final sheet = _string(a['sheet']);
      final fw = _num(a['frameW'])?.round();
      final fh = _num(a['frameH'])?.round();
      final cols = _num(a['cols'])?.round();
      final box = _rect(a['box']);
      final frames = [
        for (final f in _list(a['frames']))
          if (_map(f) case final m when _num(m['i']) != null && _num(m['ms']) != null)
            PetFrame(_num(m['i'])!.round(), _num(m['ms'])!.round()),
      ];
      if (sheet == null || fw == null || fh == null || cols == null || box == null) {
        throw FormatException('pack.json: animation $key');
      }
      if (fw <= 0 || fh <= 0 || cols <= 0 || frames.isEmpty || frames.any((f) => f.i < 0 || f.ms <= 0)) {
        throw FormatException('pack.json: frames of $key');
      }
      animations[key] = PetAnimation(
        name: key,
        sheet: sheet,
        frameWidth: fw,
        frameHeight: fh,
        cols: cols,
        box: box,
        frames: frames,
        loop: a['loop'] != false,
      );
    }
    if (animations.isEmpty) throw const FormatException('pack.json: animations');

    String known(Object? name, String where) {
      if (name is String && animations.containsKey(name)) return name;
      throw FormatException('pack.json: $where → $name');
    }

    Map<String, List<String>> reactionMap(Object? raw) {
      final map = <String, List<String>>{};
      for (final MapEntry(:key, :value) in _map(raw).entries) {
        final names = [
          for (final name in value is List ? value : [value]) known(name, 'reactions.$key'),
        ];
        if (names.isNotEmpty) map[key] = names;
      }
      for (final key in map.keys.toList()) {
        final match = RegExp(r'^(.*?)(\d+)$').firstMatch(key);
        final base = match?.group(1);
        if (base == null || !map.containsKey(base) || int.parse(match!.group(2)!) < 2) continue;
        final extra = map.remove(key)!;
        map.update(base, (names) => [...names, ...extra]);
      }
      return map;
    }

    final states = <String, List<String>>{
      for (final MapEntry(:key, :value) in _map(json['states']).entries)
        key: [for (final name in _list(value)) known(name, 'states.$key')],
    }..removeWhere((_, v) => v.isEmpty);
    if (!states.containsKey('idle')) throw const FormatException('pack.json: states.idle');

    final tiers = <String, List<PetTier>>{
      for (final MapEntry(:key, :value) in _map(json['tiers']).entries)
        key: [
          for (final t in _list(value))
            PetTier((_num(_map(t)['min']) ?? 1).round(), known(_map(t)['anim'], 'tiers.$key')),
        ]..sort((a, b) => b.min.compareTo(a.min)),
    }..removeWhere((_, v) => v.isEmpty);

    final timings = _map(json['timings']);
    Map<String, int> ms(Object? raw) => {
      for (final MapEntry(:key, :value) in _map(raw).entries)
        if (_num(value) case final v? when v > 0) key: v.round(),
    };
    final roam = _map(json['roam']);
    final sleep = _map(json['sleep']);
    final hits = _map(json['hitBoxes']);
    final hitBoxes = <String, Rect>{
      for (final k in const ['default', 'wide', 'sleeping']) k: ?_rect(hits[k]),
    };
    final hitBoxByAnim = <String, Rect>{
      for (final name in _list(hits['wideAnims']).whereType<String>()) name: ?hitBoxes['wide'],
      for (final name in _list(hits['sleepingAnims']).whereType<String>()) name: ?hitBoxes['sleeping'],
      for (final MapEntry(:key, :value) in _map(hits['byAnim']).entries) key: ?_rect(value),
    };
    final pool = json['idlePool'];
    final poolMap = _map(pool);
    final idlePool = [
      for (final item in pool is List ? pool : _list(poolMap['anims']))
        if (_map(item) case final m)
          PetIdle(
            known(m['anim'], 'idlePool'),
            ms: (_num(m['ms']) ?? 0).round(),
            weight: (_num(m['weight']) ?? 1).clamp(0, 1000).toDouble(),
          ),
    ];
    final every = _map(poolMap['everyMs']);
    final bonus = <String, PetBonus>{
      for (final MapEntry(:key, :value) in _map(json['bonus']).entries)
        key: PetBonus([
          for (final name in _list(_map(value)['anims'])) known(name, 'bonus.$key'),
        ], chance: (_num(_map(value)['chance']) ?? 0).clamp(0, 1).toDouble()),
    }..removeWhere((_, b) => b.anims.isEmpty || b.chance <= 0);
    final faces = _string(roam['faces']) ?? _string(roam['facing']);

    return PetPack(
      id: id,
      name: _string(json['name']) ?? id,
      author: _string(json['author']),
      license: _string(json['license']),
      source: _string(json['source']),
      pixelArt: json['pixelArt'] != false,
      scale: scale,
      canvas: Size(w, h),
      anchorX: _num(anchor['x']) ?? w / 2,
      baseline: _num(anchor['baseline']) ?? h,
      contentBox: contentBox,
      animations: animations,
      states: states,
      tiers: tiers,
      minDisplay: ms(timings['minDisplay']),
      autoReturn: ms(timings['autoReturn']),
      playMs: ms(timings['playMs']),
      reactions: reactionMap(json['reactions']),
      roamAnim: roam['anim'] == null ? null : known(roam['anim'], 'roam'),
      roamFacing: roam['flip'] == false ? PetFacing.front : PetFacing.values.asNameMap()[faces] ?? PetFacing.front,
      sleepAfter: Duration(milliseconds: (_num(sleep['afterMs']) ?? 60000).round()),
      wakeMs: _num(timings['wakeMs'])?.round(),
      hitBoxes: hitBoxes,
      hitBoxByAnim: hitBoxByAnim,
      idlePool: idlePool,
      idleEvery: PetEvery(
        mean: (_num(every['mean']) ?? 120000).round(),
        min: (_num(every['min']) ?? 45000).round(),
        max: (_num(every['max']) ?? 300000).round(),
      ),
      bonus: bonus,
      dir: dir,
    );
  }

  static Future<PetPack> load(String id, [AssetBundle? bundle]) async {
    final raw = await (bundle ?? rootBundle).loadString('${folder(id)}/pack.json');
    final json = jsonDecode(raw);
    if (json is! Map<String, Object?>) throw const FormatException('pack.json');
    return PetPack.parse(json);
  }

  static String? _string(Object? v) => v is String ? v : null;
  static double? _num(Object? v) {
    if (v is! num) return null;
    final number = v.toDouble();
    if (!number.isFinite) throw const FormatException('pack.json: non-finite number');
    return number;
  }
  static Map<String, Object?> _map(Object? v) =>
      v is Map ? {for (final MapEntry(:key, :value) in v.entries) '$key': value} : const {};
  static List<Object?> _list(Object? v) => v is List ? v : const [];
  static Rect? _rect(Object? v) {
    final m = _map(v);
    final x = _num(m['x']), y = _num(m['y']), w = _num(m['w']), h = _num(m['h']);
    if (x == null || y == null || w == null || h == null || w <= 0 || h <= 0) return null;
    return Rect.fromLTWH(x, y, w, h);
  }
}

@immutable
class PetIdle {
  const PetIdle(this.anim, {required this.ms, this.weight = 1});

  final String anim;

  final int ms;
  final double weight;
}

@immutable
class PetBonus {
  const PetBonus(this.anims, {required this.chance});

  final List<String> anims;
  final double chance;
}

@immutable
class PetEvery {
  const PetEvery({this.mean = 120000, this.min = 45000, this.max = 300000});

  final int mean;
  final int min;
  final int max;

  Duration draw(double u) {
    final extra = -(mean - min) * math.log(1 - u.clamp(0.0, 0.999999));
    return Duration(milliseconds: math.min(max, min + extra.round()));
  }
}
