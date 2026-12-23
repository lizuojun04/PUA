import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../pets/overlay_channel.dart';
import '../pets/pet_prefs.dart';
import '../runtime/background_net.dart' show backgroundSettingsProvider;
import '../runtime/runtime_bridge.dart' show RuntimePhase;
import '../runtime/runtime_state.dart';
import '../voice/voice_bridge.dart' show VoicePermission;
import 'android_features.dart';
import 'engine_control.dart';
import 'notify_state.dart';
import 'phone_state.dart';
import 'settings_state.dart';
import 'system_actions_state.dart';
import 'voice_model_state.dart' show VoiceModelController, voiceModelDefaultBytes;
import 'voice_state.dart';

final voiceModelApproxMb = (voiceModelDefaultBytes / 1000000).round();

const onboardingWantsVoiceKey = VoiceModelController.onboardingKey;

enum AccessFeature { files, pet, phone, background, voice, alerts, systemActions }

List<AccessFeature> accessFeaturesFor(String os) => switch (os) {
  'ohos' => const [AccessFeature.alerts, AccessFeature.systemActions, AccessFeature.voice],
  _ when androidSystemFeaturesOn(os) => const [
    AccessFeature.files,
    AccessFeature.pet,
    AccessFeature.phone,
    AccessFeature.background,
    AccessFeature.voice,
  ],
  _ => const [AccessFeature.alerts, AccessFeature.voice],
};

bool accessVoiceDownloads(String os) => androidSystemFeaturesOn(os);

enum AccessItem {
  mic,
  storage,
  notifications,
  battery,
  vendorBackground,
  autostart,
  accessibility,
  popup,
  overlay;

  bool get vendor => vendorWire != null;

  String? get vendorWire => switch (this) {
    vendorBackground => 'background',
    autostart => 'autostart',
    popup => 'popup',
    _ => null,
  };

  bool dialogOn(String os) =>
      this == mic || this == storage || this == battery || (this == notifications && !androidSystemFeaturesOn(os));
}

enum AccessState {
  on,

  off,

  visited,

  unknown;

  bool get settled => this == on || this == visited;
}

const vendorSwitches = <String, List<AccessItem>>{
  'vivo': [AccessItem.vendorBackground, AccessItem.autostart, AccessItem.popup],
  'xiaomi': [AccessItem.vendorBackground, AccessItem.autostart, AccessItem.popup],
  'huawei': [AccessItem.vendorBackground],
  'honor': [AccessItem.vendorBackground],
  'oppo': [AccessItem.vendorBackground],
};

List<AccessItem> accessItemsFor(AccessFeature feature, String? vendor) {
  final own = vendorSwitches[vendor] ?? const <AccessItem>[];
  final items = switch (feature) {
    AccessFeature.files => [AccessItem.storage],
    AccessFeature.pet => [AccessItem.overlay],
    AccessFeature.phone => [AccessItem.accessibility, AccessItem.notifications, AccessItem.popup],
    AccessFeature.background => [
      AccessItem.notifications,
      AccessItem.battery,
      AccessItem.vendorBackground,
      AccessItem.autostart,
    ],
    AccessFeature.voice => [AccessItem.mic],
    AccessFeature.alerts => [AccessItem.notifications],
    AccessFeature.systemActions => <AccessItem>[],
  };
  return [
    for (final item in AccessItem.values)
      if (items.contains(item) && (!item.vendor || own.contains(item))) item,
  ];
}

List<AccessItem> accessWalk(Iterable<AccessFeature> features, String? vendor) {
  final wanted = {for (final f in features) ...accessItemsFor(f, vendor)};
  return [
    for (final item in AccessItem.values)
      if (wanted.contains(item)) item,
  ];
}

class AccessReadings {
  const AccessReadings({
    this.vendor,
    this.appLabel,
    this.mic,
    this.storage,
    this.notifications,
    this.battery,
    this.accessibility,
    this.overlay,
    this.overlayBlocked = false,
    this.restricted,
    this.sdk,
    this.manufacturer,
    this.sideloaded,
    this.metered,
  });

  final String? vendor;

  final String? appLabel;
  final bool? mic;
  final bool? storage;
  final bool? notifications;
  final bool? battery;
  final bool? accessibility;

  final bool? overlay;

  final bool overlayBlocked;

  final RestrictedSettingsState? restricted;
  final int? sdk;
  final String? manufacturer;
  final bool? sideloaded;

  final bool? metered;

  bool? granted(AccessItem item) => switch (item) {
    AccessItem.mic => mic,
    AccessItem.storage => storage,
    AccessItem.notifications => notifications,
    AccessItem.battery => battery,
    AccessItem.accessibility => accessibility,
    AccessItem.overlay => overlay,
    AccessItem.vendorBackground || AccessItem.autostart || AccessItem.popup => null,
  };

  bool get mayNeedRestricted =>
      PhoneDevice(sdkInt: sdk, sideloaded: sideloaded, restricted: restricted).mayNeedRestrictedSettings;
}

AccessState? accessStateOf(AccessItem item, AccessReadings readings, Set<AccessItem> visited) {
  if (item.vendor) return visited.contains(item) ? AccessState.visited : AccessState.unknown;
  return switch (readings.granted(item)) {
    true => AccessState.on,
    false => AccessState.off,
    null => null,
  };
}

int? restrictedStep({
  required RestrictedSettingsState? state,
  required bool mayNeed,
  required bool tried,
  required bool wasRestricted,
  required bool appInfoVisited,
}) => switch (state) {
  RestrictedSettingsState.guarded => 1,
  RestrictedSettingsState.acknowledged => 2,
  RestrictedSettingsState.clear => wasRestricted ? 3 : null,
  null => !mayNeed || !tried ? null : (appInfoVisited ? 3 : 2),
};


abstract class AccessDriver {
  Future<AccessReadings> read();

  Future<bool> open(AccessItem item, {bool again = false});

  Future<bool> openAppInfo();
}

class SystemAccessDriver implements AccessDriver {
  SystemAccessDriver(this.ref);

  final Ref ref;

  static const _voice = MethodChannel('dsh/voice');

  static Future<T?> _safe<T>(Future<T?> Function() read) async {
    try {
      return await read();
    } catch (_) {
      return null;
    }
  }

  Future<bool?> _readMic() => _safe(
    () async => switch (await _voice.invokeMethod<String>('permission')) {
      'granted' => true,
      'denied' => false,
      _ => null,
    },
  );

  Future<bool?> _readNotifications() => _safe(() async {
    final s = await ref.read(notifyChannelProvider).status();
    return s.native ? s.enabled : null;
  });

  @override
  Future<AccessReadings> read() async {
    if (!androidSystemFeaturesOn(ref.read(operatingSystemProvider))) {
      final mic = _readMic();
      final notify = _readNotifications();
      final readings = AccessReadings(mic: await mic, notifications: await notify);
      ref.invalidate(notifySystemStatusProvider);
      return readings;
    }
    final bridge = ref.read(runtimeBridgeProvider);
    final phone = ref.read(phoneProvider.notifier);
    final pet = ref.read(petOverlayProvider.notifier);
    final info = _safe(() => ref.read(backgroundSettingsProvider.future));
    final mic = _readMic();
    final storage = _safe(() async => (await bridge.storageStatus()).granted);
    final notify = _readNotifications();
    final battery = _safe(bridge.batteryExempt);
    final metered = _safe(bridge.networkMetered);
    final phoneRead = _safe(() async {
      await phone.refreshStatus();
      return true;
    });
    final overlay = _safe(pet.refresh);
    await phoneRead;
    final status = ref.read(phoneProvider).status;
    final petStatus = await overlay;
    final settings = await info;
    ref.invalidate(batteryExemptProvider);
    ref.invalidate(notifySystemStatusProvider);
    return AccessReadings(
      vendor: settings?.vendor,
      appLabel: settings?.label,
      mic: await mic,
      storage: await storage,
      notifications: await notify,
      battery: await battery,
      accessibility: status.ready ? status.a11y.enabled : null,
      overlay: petStatus == null || !petStatus.native ? null : petStatus.permission.usable,
      overlayBlocked: petStatus?.permission == PetOverlayPermission.blocked,
      restricted: status.device.restricted,
      sdk: status.device.sdkInt ?? (petStatus?.sdk == 0 ? null : petStatus?.sdk),
      manufacturer: status.device.manufacturer,
      sideloaded: status.device.sideloaded,
      metered: await metered,
    );
  }

  @override
  Future<bool> open(AccessItem item, {bool again = false}) async {
    final bridge = ref.read(runtimeBridgeProvider);
    final opened = await _safe<bool>(() async {
      switch (item) {
        case AccessItem.mic:
          final voice = ref.read(voiceBridgeProvider);
          if (await voice.requestPermission() == VoicePermission.blocked) await voice.openSettings();
          return true;
        case AccessItem.storage:
          final access = await bridge.requestStorage();
          if (access.granted) return true;
          if (access.permission && !access.legacy) return bridge.openAllFilesAccess();
          if (again) return ref.read(phoneProvider.notifier).openAppDetails();
          return true;
        case AccessItem.notifications:
          final notify = ref.read(notifyChannelProvider);
          if (again || androidSystemFeaturesOn(ref.read(operatingSystemProvider))) return notify.openSettings();
          await notify.requestPermission();
          return true;
        case AccessItem.battery:
          return await bridge.requestBatteryExempt() ?? false;
        case AccessItem.vendorBackground || AccessItem.autostart || AccessItem.popup:
          return await bridge.openVendorSettings(item.vendorWire!) != null;
        case AccessItem.accessibility:
          return ref.read(phoneProvider.notifier).openAccessibilitySettings();
        case AccessItem.overlay:
          await ref.read(petOverlayProvider.notifier).turnOn();
          return true;
      }
    });
    return opened ?? false;
  }

  @override
  Future<bool> openAppInfo() async => await _safe(ref.read(phoneProvider.notifier).openAppDetails) ?? false;
}

final accessDriverProvider = Provider<AccessDriver>((ref) => SystemAccessDriver(ref));

final accessReadingsProvider = AsyncNotifierProvider<AccessReadingsController, AccessReadings>(
  AccessReadingsController.new,
);

class AccessReadingsController extends AsyncNotifier<AccessReadings> {
  @override
  Future<AccessReadings> build() => ref.read(accessDriverProvider).read();

  Future<AccessReadings> refresh() async {
    final readings = await ref.read(accessDriverProvider).read();
    if (ref.mounted) state = AsyncData(readings);
    return readings;
  }
}

final accessVisitedProvider = NotifierProvider<AccessVisitedController, Set<AccessItem>>(AccessVisitedController.new);

class AccessVisitedController extends Notifier<Set<AccessItem>> {
  static const prefsKey = 'system_access_visited';

  @override
  Set<AccessItem> build() {
    unawaited(_load());
    return const {};
  }

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final names = prefs.getStringList(prefsKey) ?? const [];
      if (!ref.mounted) return;
      state = {...state, for (final n in names) ?AccessItem.values.asNameMap()[n]};
    } catch (_) {}
  }

  Future<void> mark(AccessItem item) async {
    if (state.contains(item)) return;
    state = {...state, item};
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(prefsKey, [for (final i in state) i.name]);
    } catch (_) {}
  }
}


class AccessSetup {
  const AccessSetup({this.loaded = false, this.features, this.skipped = const {}});

  final bool loaded;

  final Set<AccessFeature>? features;

  final Set<AccessItem> skipped;
}

final accessSetupProvider = NotifierProvider<AccessSetupController, AccessSetup>(AccessSetupController.new);

class AccessSetupController extends Notifier<AccessSetup> {
  static const prefsKey = 'onboarding_access';

  Future<void>? _finishing;

  @override
  AccessSetup build() {
    unawaited(_load());
    return const AccessSetup();
  }

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(prefsKey);
      if (!ref.mounted) return;
      if (raw == null) {
        state = const AccessSetup(loaded: true);
        return;
      }
      final map = jsonDecode(raw) as Map<String, Object?>;
      Set<T> names<T extends Enum>(Object? list, List<T> values) => {
        if (list is List)
          for (final n in list) ?values.asNameMap()[n],
      };
      state = AccessSetup(
        loaded: true,
        features: names(map['features'], AccessFeature.values),
        skipped: names(map['skipped'], AccessItem.values),
      );
    } catch (_) {
      if (ref.mounted) state = const AccessSetup(loaded: true);
    }
  }

  Future<void> _save() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final features = state.features;
      if (features == null) {
        await prefs.remove(prefsKey);
      } else {
        await prefs.setString(
          prefsKey,
          jsonEncode({
            'features': [for (final f in features) f.name],
            'skipped': [for (final i in state.skipped) i.name],
          }),
        );
      }
    } catch (_) {}
  }

  Future<void> choose(Set<AccessFeature> features, {PhoneConfirmMode? phoneMode}) async {
    state = AccessSetup(loaded: true, features: {...features});
    await _save();
    try {
      final prefs = await SharedPreferences.getInstance();
      final os = ref.read(operatingSystemProvider);
      await prefs.setBool(onboardingWantsVoiceKey, features.contains(AccessFeature.voice) && accessVoiceDownloads(os));
    } catch (_) {}
    if (phoneMode != null && features.contains(AccessFeature.phone)) {
      try {
        await ref.read(phoneProvider.notifier).chooseConfirmMode(phoneMode);
      } catch (_) {
      }
    }
  }

  Future<void> skip(AccessItem item) async {
    state = AccessSetup(loaded: true, features: state.features, skipped: {...state.skipped, item});
    await _save();
  }

  Future<void> clear() async {
    state = const AccessSetup(loaded: true);
    await _save();
  }

  Future<void> finish() => _finishing ??= _finish().whenComplete(() => _finishing = null);

  Future<void> _finish() async {
    final readings = await ref.read(accessReadingsProvider.notifier).refresh();
    await apply(readings);
    await clear();
  }

  Future<void> apply(AccessReadings readings) async {
    final features = state.features ?? const <AccessFeature>{};
    Future<T?> attempt<T>(Future<T> Function() step) async {
      try {
        return await step();
      } catch (_) {
        return null;
      }
    }

    var restart = false;
    if (features.contains(AccessFeature.files) &&
        readings.storage == true &&
        !ref.read(settingsProvider).phoneStorage) {
      await attempt(() => ref.read(settingsProvider.notifier).setPhoneStorage(true));
      restart = true;
    }
    var restarting = false;
    if (features.contains(AccessFeature.phone) && !ref.read(phoneProvider).status.enabled) {
      restarting = (await attempt(() => ref.read(phoneProvider.notifier).setEnabled(true)))?.restarting ?? false;
    }
    if (features.contains(AccessFeature.phone)) {
      await attempt(ref.read(phoneProvider.notifier).applyPendingConfirmMode);
    }
    if (features.contains(AccessFeature.systemActions)) {
      await attempt(() => ref.read(systemActionsProvider.notifier).setEnabled(true));
    }
    final phase = ref.read(localRuntimeProvider).status.phase;
    if (restart && !restarting && (phase == RuntimePhase.running || phase == RuntimePhase.starting)) {
      unawaited(EngineControl.restart(ref.container));
    }
    if (features.contains(AccessFeature.pet)) {
      await attempt(ref.read(petPrefsProvider.notifier).adoptDefault);
      if (readings.overlay == true && !ref.read(petOverlayProvider).working) {
        await attempt(ref.read(petOverlayProvider.notifier).turnOn);
      }
    }
  }
}
