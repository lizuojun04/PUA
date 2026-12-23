import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'drawer_destination.dart';

class QuickPanelPrefs {
  const QuickPanelPrefs({this.swipe = true, this.items = defaultItems});

  static const defaultItems = [DrawerDestination.plugins, DrawerDestination.engine, DrawerDestination.settings];

  final bool swipe;

  final List<DrawerDestination> items;

  bool get available => swipe && items.isNotEmpty;

  QuickPanelPrefs copyWith({bool? swipe, List<DrawerDestination>? items}) =>
      QuickPanelPrefs(swipe: swipe ?? this.swipe, items: items ?? this.items);
}

class QuickPanelController extends Notifier<QuickPanelPrefs> {
  static const swipeKey = 'quick_panel_swipe';
  static const itemsKey = 'quick_panel_items';

  late Future<void> _loaded;

  @override
  QuickPanelPrefs build() {
    _loaded = _load();
    return const QuickPanelPrefs();
  }

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!ref.mounted) return;
      final stored = prefs.getStringList(itemsKey);
      state = QuickPanelPrefs(
        swipe: prefs.getBool(swipeKey) ?? true,
        items: stored == null
            ? QuickPanelPrefs.defaultItems
            : {for (final id in stored) ?DrawerDestination.values.asNameMap()[id]}.toList(),
      );
    } catch (_) {
    }
  }

  Future<void> setSwipe(bool on) async {
    await _loaded;
    if (!ref.mounted) return;
    state = state.copyWith(swipe: on);
    try {
      await (await SharedPreferences.getInstance()).setBool(swipeKey, on);
    } catch (_) {
    }
  }

  Future<void> setItems(List<DrawerDestination> items) async {
    await _loaded;
    if (!ref.mounted) return;
    state = state.copyWith(items: List.unmodifiable(items));
    try {
      await (await SharedPreferences.getInstance()).setStringList(itemsKey, [for (final d in items) d.name]);
    } catch (_) {
    }
  }
}

final quickPanelProvider = NotifierProvider<QuickPanelController, QuickPanelPrefs>(QuickPanelController.new);
