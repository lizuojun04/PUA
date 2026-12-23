import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../performance/performance_state.dart';
import 'pet_library.dart';
import 'pet_state.dart';

const builtInPets = ['deepy-whale', 'whale-girl', 'pink-fish'];

const defaultPetId = 'deepy-whale';

@immutable
class PetPrefs {
  const PetPrefs({
    this.packId = defaultPetId,
    this.packExplicit = true,
    this.size = PetSize.medium,
    this.customHeight = 30,
    this.quiet = false,
    this.position = defaultPosition,
    this.hiddenUntil,
    this.fade = true,
    this.loaded = false,
  });

  static const defaultPosition = 0.25;

  final String packId;
  final bool packExplicit;
  final PetSize size;

  final double customHeight;

  double get bodyHeight => size == PetSize.custom ? customHeight : size.bodyHeight;

  final bool quiet;

  final double position;

  final DateTime? hiddenUntil;

  final bool fade;
  final bool loaded;

  bool get enabled => packId != noPetId;

  bool hiddenAt(DateTime now) => hiddenUntil != null && hiddenUntil!.isAfter(now);

  PetPrefs copyWith({
    String? packId,
    bool? packExplicit,
    PetSize? size,
    double? customHeight,
    bool? quiet,
    double? position,
    DateTime? hiddenUntil,
    bool clearHidden = false,
    bool? fade,
    bool? loaded,
  }) => PetPrefs(
    packId: packId ?? this.packId,
    packExplicit: packExplicit ?? this.packExplicit,
    size: size ?? this.size,
    customHeight: customHeight ?? this.customHeight,
    quiet: quiet ?? this.quiet,
    position: position ?? this.position,
    hiddenUntil: clearHidden ? null : (hiddenUntil ?? this.hiddenUntil),
    fade: fade ?? this.fade,
    loaded: loaded ?? this.loaded,
  );

  @override
  bool operator ==(Object other) =>
      other is PetPrefs &&
      other.packId == packId &&
      other.packExplicit == packExplicit &&
      other.size == size &&
      other.customHeight == customHeight &&
      other.quiet == quiet &&
      other.position == position &&
      other.hiddenUntil == hiddenUntil &&
      other.fade == fade &&
      other.loaded == loaded;

  @override
  int get hashCode => Object.hash(packId, packExplicit, size, customHeight, quiet, position, hiddenUntil,
      fade, loaded);
}

class PetPrefsController extends Notifier<PetPrefs> {
  static const keys = (
    pack: 'pet.pack',
    size: 'pet.size',
    customHeight: 'pet.custom_height',
    quiet: 'pet.quiet',
    position: 'pet.position',
    hidden: 'pet.hidden_until',
    fade: 'pet.overlay_fade',
  );

  late Future<void> _loaded;

  @override
  PetPrefs build() {
    ref.listen(performanceDefaultsProvider.select((p) => p.petEnabled), (_, next) {
      if (!state.packExplicit) state = state.copyWith(packId: next ? defaultPetId : noPetId);
    });
    _loaded = _load();
    return const PetPrefs(packExplicit: false);
  }

  static double? _readDouble(SharedPreferences prefs, String key) => switch (prefs.get(key)) {
    num value => value.toDouble(),
    _ => null,
  };

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!ref.mounted) return;
      await performanceReady(ref);
      if (!ref.mounted) return;
      final pack = prefs.getString(keys.pack);
      final explicit = pack == noPetId || builtInPets.contains(pack) || (pack != null && isUserPet(pack));
      final hidden = prefs.getInt(keys.hidden);
      state = PetPrefs(
        packId: explicit
            ? pack!
            : ref.read(performanceDefaultsProvider).petEnabled
            ? defaultPetId
            : noPetId,
        packExplicit: explicit,
        size: PetSize.fromName(prefs.getString(keys.size)),
        customHeight: _customHeight(_readDouble(prefs, keys.customHeight)),
        quiet: prefs.getBool(keys.quiet) ?? false,
        position: (_readDouble(prefs, keys.position) ?? PetPrefs.defaultPosition).clamp(0.0, 1.0),
        hiddenUntil: hidden == null ? null : DateTime.fromMillisecondsSinceEpoch(hidden),
        fade: prefs.getBool(keys.fade) ?? true,
        loaded: true,
      );
    } catch (_) {
      if (ref.mounted) state = state.copyWith(loaded: true);
    }
  }

  Future<void> _save(PetPrefs Function(PetPrefs) apply, Future<void> Function(SharedPreferences) write) async {
    await _loaded;
    if (!ref.mounted) return;
    state = apply(state);
    try {
      await write(await SharedPreferences.getInstance());
    } catch (_) {
    }
  }

  Future<void> setPack(String id) =>
      _save((s) => s.copyWith(packId: id, packExplicit: true, clearHidden: true), (p) async {
        await p.setString(keys.pack, id);
        await p.remove(keys.hidden);
      });

  Future<void> replacePack(String id) =>
      _save((s) => s.copyWith(packId: id, packExplicit: true), (p) => p.setString(keys.pack, id));

  Future<void> adoptDefault() async {
    await _loaded;
    if (!ref.mounted || state.packExplicit) return;
    await setPack(defaultPetId);
  }

  Future<void> setSize(PetSize v) => _save((s) => s.copyWith(size: v), (p) => p.setString(keys.size, v.name));

  Future<void> setCustomHeight(double dp) {
    final h = _customHeight(dp);
    return _save((s) => s.copyWith(customHeight: h), (p) => p.setDouble(keys.customHeight, h));
  }

  static double _customHeight(double? dp) =>
      dp == null || !dp.isFinite ? 30 : dp.clamp(PetSize.customMin, PetSize.customMax).toDouble();
  Future<void> setQuiet(bool v) => _save((s) => s.copyWith(quiet: v), (p) => p.setBool(keys.quiet, v));
  Future<void> setFade(bool v) => _save((s) => s.copyWith(fade: v), (p) => p.setBool(keys.fade, v));
  Future<void> setPosition(double v) {
    final x = v.clamp(0.0, 1.0);
    return _save((s) => s.copyWith(position: x), (p) => p.setDouble(keys.position, x));
  }

  Future<void> hideUntil(DateTime until) =>
      _save((s) => s.copyWith(hiddenUntil: until), (p) => p.setInt(keys.hidden, until.millisecondsSinceEpoch));

  Future<void> unhide() => _save((s) => s.copyWith(clearHidden: true), (p) => p.remove(keys.hidden));
}

final petPrefsProvider = NotifierProvider<PetPrefsController, PetPrefs>(PetPrefsController.new);
