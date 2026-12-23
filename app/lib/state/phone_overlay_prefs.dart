import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'phone_state.dart';

class PhoneOverlayPrefsController extends Notifier<PhoneOverlayPrefs> {
  late Future<void> _loaded;

  PhoneChannel get _channel => ref.read(phoneChannelProvider);

  @override
  PhoneOverlayPrefs build() {
    _loaded = _load();
    return const PhoneOverlayPrefs();
  }

  Future<void> _load() async {
    final stored = await _channel.overlayPrefs();
    if (stored != null && ref.mounted) state = stored;
  }

  Future<void> setIdleOpacity(double opacity) async {
    await _loaded;
    if (!ref.mounted) return;
    final next = state.copyWith(idleOpacity: opacity);
    if (next == state) return;
    state = next;
    await _channel.setOverlayPrefs(idleOpacity: next.idleOpacity);
  }

  Future<void> setAutoCollapse(bool on) async {
    await _loaded;
    if (!ref.mounted || state.autoCollapse == on) return;
    state = state.copyWith(autoCollapse: on);
    await _channel.setOverlayPrefs(autoCollapse: on);
  }

  Future<void> setEdgeGlow(bool on) async {
    await _loaded;
    if (!ref.mounted || state.edgeGlow == on) return;
    state = state.copyWith(edgeGlow: on);
    await _channel.setOverlayPrefs(edgeGlow: on);
  }

  Future<void> setSystemIsland(bool on) async {
    await _loaded;
    if (!ref.mounted || state.systemIsland == on) return;
    state = state.copyWith(systemIsland: on);
    await _channel.setOverlayPrefs(systemIsland: on);
  }
}

final phoneSystemIslandProvider = FutureProvider.autoDispose<({bool vendor, bool shows})>(
  (ref) => ref.read(phoneChannelProvider).systemIsland(),
);

final phoneOverlayPrefsProvider = NotifierProvider<PhoneOverlayPrefsController, PhoneOverlayPrefs>(
  PhoneOverlayPrefsController.new,
);
