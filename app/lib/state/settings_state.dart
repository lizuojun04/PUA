import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../desktop/platform.dart';
import '../performance/performance_state.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'provider_keys.dart';
import 'read_list_epoch.dart';

class AppSettings {
  const AppSettings({
    this.apiKey = '',
    this.themeMode = ThemeMode.system,
    this.autoStartLocal = true,
    this.autoStartLocalExplicit = true,
    this.autoApproveCommands = false,
    this.automaticDiagnostics = false,
    this.phoneStorage = false,
    this.webPhoneLayout = true,
    this.chatSuggestions = true,
    this.hardwareEnterSends = false,
    this.chatTextScale = 1.0,
    this.desktopScale = 100,
    this.wheelSpeed = defaultWheelSpeed,
    this.wheelDuration = defaultWheelDuration,
    this.foldCompletedTurns = true,
    this.visualReplies = true,
    this.hiveAcross = true,
    this.customProviderIds = const {},
    this.loaded = false,
  });

  final String apiKey;
  final ThemeMode themeMode;

  final bool autoStartLocal;

  final bool autoStartLocalExplicit;

  final bool autoApproveCommands;

  final bool automaticDiagnostics;

  final bool phoneStorage;

  final bool webPhoneLayout;

  final bool chatSuggestions;

  final bool hardwareEnterSends;

  final double chatTextScale;
  static const desktopScales = [80, 90, 100, 110, 120, 125, 135, 150];
  final int desktopScale;
  static const defaultWheelSpeed = 150;
  static const defaultWheelDuration = 180;
  static final wheelSpeeds = List.generate(23, (i) => 50 + i * 25, growable: false);
  static final wheelDurations = List.generate(17, (i) => i * 20, growable: false);
  final int wheelDuration;
  final int wheelSpeed;

  final bool foldCompletedTurns;

  final bool visualReplies;

  final bool hiveAcross;


  final Set<String> customProviderIds;
  final bool loaded;

  bool get hasApiKey => apiKey.trim().isNotEmpty;

  bool get hasModelAccess => hasApiKey || customProviderIds.isNotEmpty;

  AppSettings copyWith({
    String? apiKey,
    ThemeMode? themeMode,
    bool? autoStartLocal,
    bool? autoStartLocalExplicit,
    bool? autoApproveCommands,
    bool? automaticDiagnostics,
    bool? phoneStorage,
    bool? webPhoneLayout,
    bool? chatSuggestions,
    bool? hardwareEnterSends,
    double? chatTextScale,
    int? desktopScale,
    int? wheelSpeed,
    int? wheelDuration,
    bool? foldCompletedTurns,
    bool? visualReplies,
    bool? hiveAcross,
    Set<String>? customProviderIds,
    bool? loaded,
  }) => AppSettings(
    apiKey: apiKey ?? this.apiKey,
    themeMode: themeMode ?? this.themeMode,
    autoStartLocal: autoStartLocal ?? this.autoStartLocal,
    autoStartLocalExplicit: autoStartLocalExplicit ?? this.autoStartLocalExplicit,
    autoApproveCommands: autoApproveCommands ?? this.autoApproveCommands,
    automaticDiagnostics: automaticDiagnostics ?? this.automaticDiagnostics,
    phoneStorage: phoneStorage ?? this.phoneStorage,
    webPhoneLayout: webPhoneLayout ?? this.webPhoneLayout,
    chatSuggestions: chatSuggestions ?? this.chatSuggestions,
    hardwareEnterSends: hardwareEnterSends ?? this.hardwareEnterSends,
    chatTextScale: chatTextScale ?? this.chatTextScale,
    desktopScale: desktopScale ?? this.desktopScale,
    wheelSpeed: wheelSpeed ?? this.wheelSpeed,
    wheelDuration: wheelDuration ?? this.wheelDuration,
    foldCompletedTurns: foldCompletedTurns ?? this.foldCompletedTurns,
    visualReplies: visualReplies ?? this.visualReplies,
    hiveAcross: hiveAcross ?? this.hiveAcross,
    customProviderIds: customProviderIds ?? this.customProviderIds,
    loaded: loaded ?? this.loaded,
  );
}

abstract final class ChatTextSize {
  static const base = 16.0;
  static const min = 8;
  static const max = 32;

  static bool isValidScale(double scale) => scale.isFinite && scale >= min / base && scale <= max / base;
}

typedef _Credentials = ({String apiKey, Set<String> providerIds});

class SettingsController extends Notifier<AppSettings> {
  static const _apiKeyKey = 'deepseek_api_key';
  static const _themeKey = 'theme_mode';
  static const _autoStartKey = 'auto_start_local';
  static const _autoApproveKey = 'auto_approve_commands';
  static const _automaticDiagnosticsKey = 'automatic_diagnostics';
  static const _phoneStorageKey = 'phone_storage';
  static const _webPhoneLayoutKey = 'web_phone_layout';
  static const _chatSuggestionsKey = 'chat_suggestions';
  static const _hardwareEnterKey = 'hardware_enter_sends';
  static const _desktopScaleKey = 'desktop_ui_scale';
  static const _wheelDurationKey = 'desktop_wheel_duration';
  static const _wheelSpeedKey = 'desktop_wheel_speed';
  static const _chatTextScaleKey = 'chat_text_scale';
  static const _foldTurnsKey = 'fold_completed_turns';
  static const _visualRepliesKey = 'visual_replies';
  static const _hiveAcrossKey = 'hive_across';
  static const _secure = FlutterSecureStorage();
  late Future<void> _loaded;

  @override
  AppSettings build() {
    ref.listen(performanceDefaultsProvider.select((p) => p.autoStartLocal), (_, next) {
      if (!state.autoStartLocalExplicit) state = state.copyWith(autoStartLocal: next);
    });
    _loaded = _load();
    return const AppSettings(autoStartLocalExplicit: false);
  }

  Future<_Credentials> _readCredentials(ProviderKeyVault vault) async {
    if (vault is SecureProviderKeyVault && vault.sharesAppSecureStorage) {
      try {
        final all = await _secure.readAll();
        final keys = SecureProviderKeyVault.extractProviderKeys(all);
        return (apiKey: all[_apiKeyKey] ?? '', providerIds: keys.keys.toSet());
      } catch (_) {
        var apiKey = '';
        try {
          apiKey = await _secure.read(key: _apiKeyKey) ?? '';
        } catch (_) {
        }
        return (apiKey: apiKey, providerIds: const <String>{});
      }
    }
    Future<String?> read(String key) => _secure.read(key: key).then<String?>((v) => v, onError: (Object _) => null);
    final (apiKey, keys) = await (
      read(_apiKeyKey),
      vault.readAll().catchError((Object _) => const <String, String>{}),
    ).wait;
    return (apiKey: apiKey ?? '', providerIds: keys.keys.toSet());
  }

  Future<void> _load() async {
    final vault = ref.read(providerKeyVaultProvider);
    final credsFuture = _readCredentials(vault);
    final perfFuture = performanceReady(ref).catchError((Object _) {});
    final prefsFuture = SharedPreferences.getInstance().then<SharedPreferences?>(
      (p) => p,
      onError: (Object _) => null,
    );
    final results = await Future.wait<Object?>([credsFuture, prefsFuture, perfFuture]);
    if (!ref.mounted) return;
    final creds = results[0]! as _Credentials;
    final prefs = results[1] as SharedPreferences?;
    final explicitAutoStart = prefs?.containsKey(_autoStartKey) ?? false;
    final scale = prefs?.get(_chatTextScaleKey);
    final desktopScale = prefs?.get(_desktopScaleKey);
    final wheelSpeed = prefs?.get(_wheelSpeedKey);
    final duration = prefs?.get(_wheelDurationKey);
    state = AppSettings(
      apiKey: creds.apiKey,
      themeMode: ThemeMode.values.firstWhere(
        (m) => m.name == prefs?.getString(_themeKey),
        orElse: () => ThemeMode.system,
      ),
      autoStartLocal: prefs?.getBool(_autoStartKey) ?? ref.read(performanceDefaultsProvider).autoStartLocal,
      autoStartLocalExplicit: explicitAutoStart,
      autoApproveCommands: prefs?.getBool(_autoApproveKey) ?? false,
      automaticDiagnostics: prefs?.getBool(_automaticDiagnosticsKey) ?? false,
      phoneStorage: prefs?.getBool(_phoneStorageKey) ?? false,
      webPhoneLayout: prefs?.getBool(_webPhoneLayoutKey) ?? true,
      chatSuggestions: prefs?.getBool(_chatSuggestionsKey) ?? true,
      hardwareEnterSends: prefs?.getBool(_hardwareEnterKey) ?? isDesktop,
      desktopScale: desktopScale is int && AppSettings.desktopScales.contains(desktopScale) ? desktopScale : 100,
      wheelSpeed: wheelSpeed is int && AppSettings.wheelSpeeds.contains(wheelSpeed)
          ? wheelSpeed
          : AppSettings.defaultWheelSpeed,
      wheelDuration: duration is int && AppSettings.wheelDurations.contains(duration)
          ? duration
          : AppSettings.defaultWheelDuration,
      chatTextScale: scale is double && ChatTextSize.isValidScale(scale) ? scale : 1.0,
      foldCompletedTurns: prefs?.getBool(_foldTurnsKey) ?? true,
      visualReplies: prefs?.getBool(_visualRepliesKey) ?? true,
      hiveAcross: prefs?.getBool(_hiveAcrossKey) ?? true,
      customProviderIds: creds.providerIds,
      loaded: true,
    );
  }

  Future<void> reloadCredentials() async {
    await _loaded;
    if (!ref.mounted) return;
    final creds = await _readCredentials(ref.read(providerKeyVaultProvider));
    if (!ref.mounted) return;
    state = state.copyWith(apiKey: creds.apiKey, customProviderIds: creds.providerIds);
  }

  Future<void> saveProviderKey(String id, String key) async {
    ref.read(readListCredentialEpochProvider.notifier).advance();
    await ref.read(providerKeyVaultProvider).write(id, key);
    state = state.copyWith(customProviderIds: {...state.customProviderIds, id});
  }

  Future<void> removeProviderKey(String id) async {
    ref.read(readListCredentialEpochProvider.notifier).advance();
    await ref.read(providerKeyVaultProvider).delete(id);
    state = state.copyWith(customProviderIds: {...state.customProviderIds}..remove(id));
  }

  Future<void> setApiKey(String key) async {
    ref.read(readListCredentialEpochProvider.notifier).advance();
    final trimmed = key.trim();
    if (trimmed.isEmpty) {
      await _secure.delete(key: _apiKeyKey);
    } else {
      await _secure.write(key: _apiKeyKey, value: trimmed);
    }
    state = state.copyWith(apiKey: trimmed);
  }

  Future<void> setThemeMode(ThemeMode mode) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_themeKey, mode.name);
    state = state.copyWith(themeMode: mode);
  }

  Future<void> setAutoApproveCommands(bool value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_autoApproveKey, value);
    state = state.copyWith(autoApproveCommands: value);
  }

  Future<void> setAutomaticDiagnostics(bool value) async {
    await _loaded;
    if (!ref.mounted) return;
    if (!value) state = state.copyWith(automaticDiagnostics: false);
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!await prefs.setBool(_automaticDiagnosticsKey, value)) {
        throw StateError('automatic_diagnostics_store_failed');
      }
      if (ref.mounted && value) state = state.copyWith(automaticDiagnostics: true);
    } catch (_) {
      if (ref.mounted) state = state.copyWith(automaticDiagnostics: false);
      rethrow;
    }
  }

  Future<void> setPhoneStorage(bool value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_phoneStorageKey, value);
    state = state.copyWith(phoneStorage: value);
  }

  Future<void> setDesktopScale(int percent) async {
    if (!AppSettings.desktopScales.contains(percent)) return;
    if (!state.loaded) await _loaded;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_desktopScaleKey, percent);
    if (ref.mounted) state = state.copyWith(desktopScale: percent);
  }

  Future<void> setWheelDuration(int milliseconds) async {
    if (!AppSettings.wheelDurations.contains(milliseconds)) return;
    if (!state.loaded) await _loaded;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_wheelDurationKey, milliseconds);
    if (ref.mounted) state = state.copyWith(wheelDuration: milliseconds);
  }

  Future<void> setWheelSpeed(int percent) async {
    if (!AppSettings.wheelSpeeds.contains(percent)) return;
    if (!state.loaded) await _loaded;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_wheelSpeedKey, percent);
    if (ref.mounted) state = state.copyWith(wheelSpeed: percent);
  }

  Future<void> setChatTextScale(double value) async {
    if (!ChatTextSize.isValidScale(value)) return;
    if (!state.loaded) await _loaded;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setDouble(_chatTextScaleKey, value);
    if (ref.mounted) state = state.copyWith(chatTextScale: value);
  }

  Future<void> setFoldCompletedTurns(bool value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_foldTurnsKey, value);
    state = state.copyWith(foldCompletedTurns: value);
  }

  Future<void> setVisualReplies(bool value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_visualRepliesKey, value);
    state = state.copyWith(visualReplies: value);
  }

  Future<void> setHiveAcross(bool value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_hiveAcrossKey, value);
    state = state.copyWith(hiveAcross: value);
  }

  Future<void> setWebPhoneLayout(bool value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_webPhoneLayoutKey, value);
    state = state.copyWith(webPhoneLayout: value);
  }

  Future<void> setHardwareEnterSends(bool value) async {
    await _loaded;
    if (!ref.mounted) return;
    state = state.copyWith(hardwareEnterSends: value);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_hardwareEnterKey, value);
  }

  Future<void> setChatSuggestions(bool value) async {
    await _loaded;
    if (!ref.mounted) return;
    state = state.copyWith(chatSuggestions: value);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_chatSuggestionsKey, value);
  }

  Future<void> setAutoStartLocal(bool value) async {
    await _loaded;
    if (!ref.mounted) return;
    state = state.copyWith(autoStartLocal: value, autoStartLocalExplicit: true);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_autoStartKey, value);
  }
}

final settingsProvider = NotifierProvider<SettingsController, AppSettings>(SettingsController.new);
