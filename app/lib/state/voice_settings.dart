import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'android_features.dart';
import 'connection_state.dart';
import 'hosts_state.dart';

enum VoiceMode { auto, deepseek, system, engine, cloud }

VoiceMode voiceModeOnHarmonyLocal(VoiceMode mode) => mode == VoiceMode.engine ? VoiceMode.auto : mode;

final harmonyLocalVoiceProvider = Provider<bool>(
  (ref) => ref.watch(operatingSystemProvider) == 'ohos' && ref.watch(activeHostProvider).isLocal,
);

class VoiceSettingsController extends Notifier<VoiceMode> {
  static const preferenceKey = 'voice_recognition_mode';
  late Future<void> _loaded;
  VoiceMode _saved = VoiceMode.auto;
  DshClient? _remote;
  ProviderSubscription<AsyncValue<HostConnection?>>? _hostChanges;

  bool allowsRemote(DshClient client) =>
      ref.mounted && identical(client, _remote) && identical(client, ref.read(activeConnectionProvider).value?.client);

  @override
  bool updateShouldNotify(VoiceMode previous, VoiceMode next) => previous != next || next == VoiceMode.engine;

  @override
  VoiceMode build() {
    _loaded = _load();
    return VoiceMode.auto;
  }

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!ref.mounted) return;
      final stored = prefs.getString(preferenceKey);
      _saved = VoiceMode.values.firstWhere((mode) => mode.name == stored, orElse: () => VoiceMode.auto);
      state = _saved;
    } catch (_) {
    }
  }

  Future<VoiceMode> ready() async {
    await _loaded;
    return ref.mounted ? state : VoiceMode.auto;
  }

  Future<void> setMode(VoiceMode mode, {DshClient? remote}) async {
    await _loaded;
    if (!ref.mounted) return;
    if (remote != null && mode == VoiceMode.engine) {
      if (!identical(ref.read(activeConnectionProvider).value?.client, remote)) return;
      _hostChanges ??= ref.listen(activeConnectionProvider, (_, next) {
        if (!identical(next.value?.client, _remote)) {
          _clearRemote();
          state = _saved;
        }
      }, weak: true);
      _remote = remote;
      state = mode;
      return;
    }
    _clearRemote();
    _saved = mode;
    state = mode;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(preferenceKey, mode.name);
  }

  void _clearRemote() {
    _remote = null;
    _hostChanges?.close();
    _hostChanges = null;
  }
}

final voiceSettingsProvider = NotifierProvider<VoiceSettingsController, VoiceMode>(VoiceSettingsController.new);
