import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../l10n/l10n.dart';

enum TileStyle {
  duotone,

  geometric,

  glassy;

  String get label => switch (this) {
    duotone => appL10n.stateTileDuotone,
    geometric => appL10n.stateTileGeometric,
    glassy => appL10n.stateTileGlassy,
  };

  static const fallback = TileStyle.duotone;

  static TileStyle fromName(String? name) => TileStyle.values.asNameMap()[name] ?? fallback;
}

class TileStyleController extends Notifier<TileStyle> {
  static const _key = 'tile_style';

  bool _chosen = false;

  @override
  TileStyle build() {
    _load();
    return TileStyle.fallback;
  }

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!ref.mounted || _chosen) return;
      state = TileStyle.fromName(prefs.getString(_key));
    } catch (_) {
    }
  }

  Future<void> select(TileStyle style) async {
    _chosen = true;
    state = style;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_key, style.name);
    } catch (_) {}
  }
}

final tileStyleProvider = NotifierProvider<TileStyleController, TileStyle>(TileStyleController.new);
