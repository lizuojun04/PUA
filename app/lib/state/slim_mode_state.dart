import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

enum SlimFeature {
  pets,

  community,
}

class SlimModeState {
  const SlimModeState({this.hidden = const {}, this.loaded = false});

  final Set<SlimFeature> hidden;
  final bool loaded;

  bool get on => hidden.isNotEmpty;

  bool shows(SlimFeature feature) => !hidden.contains(feature);
}

class SlimModeController extends Notifier<SlimModeState> {
  static const key = 'slim_mode.hidden';

  late Future<void> _loaded;

  Future<void> get ready => _loaded;

  @override
  SlimModeState build() {
    _loaded = _load();
    return const SlimModeState();
  }

  Future<void> _load() async {
    var hidden = const <SlimFeature>{};
    try {
      final prefs = await SharedPreferences.getInstance();
      final names = SlimFeature.values.asNameMap();
      hidden = {for (final name in prefs.getStringList(key) ?? const <String>[]) ?names[name]};
    } catch (_) {
    }
    if (ref.mounted && !state.loaded) state = SlimModeState(hidden: hidden, loaded: true);
  }

  Future<void> set(Set<SlimFeature> hidden) async {
    state = SlimModeState(hidden: Set.unmodifiable(hidden), loaded: true);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(key, [
        for (final feature in SlimFeature.values)
          if (hidden.contains(feature)) feature.name,
      ]);
    } catch (_) {}
  }

  Future<void> show(SlimFeature feature, bool shown) =>
      set(shown ? state.hidden.difference({feature}) : {...state.hidden, feature});
}

final slimModeProvider = NotifierProvider<SlimModeController, SlimModeState>(SlimModeController.new);
