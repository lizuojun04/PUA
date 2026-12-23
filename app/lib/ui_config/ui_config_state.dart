import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart' show AppLifecycleListener, Color, ThemeMode;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../plugins/seams/seat_models.dart' show SeatOverride, SeatOverrides;
import '../runtime/runtime_bridge.dart' show RuntimePhase;
import '../runtime/runtime_state.dart';
import '../share_code/guest_fs.dart';
import '../state/appearance_state.dart';
import '../state/connection_state.dart';
import '../state/drawer_view_state.dart';
import '../state/hosts_state.dart';
import '../state/sessions_state.dart';
import '../state/settings_state.dart';
import '../themes/accent.dart';
import 'ui_config_ignores.dart';
import 'ui_config_model.dart';
import 'ui_config_parser.dart';
import 'ui_config_source.dart';


final uiConfigKicksProvider = Provider<Stream<void>>((ref) => ref.watch(networkKicksProvider));

final uiLocalKicksProvider = Provider<Stream<void>>((ref) {
  final kicks = StreamController<void>.broadcast();
  final lifecycle = AppLifecycleListener(onResume: () => kicks.add(null));
  ref.onDispose(() {
    lifecycle.dispose();
    unawaited(kicks.close());
  });
  return kicks.stream;
});

typedef UiRootfsResolver = Future<Directory?> Function();

final uiRootfsResolverProvider = Provider<UiRootfsResolver>(
  (ref) =>
      () async => (await GuestFs.local())?.root,
);

typedef UiConfigSourceBuilder = UiConfigSource? Function(Ref ref, HostRef host);

UiConfigSourceBuilder defaultUiConfigSourceBuilder = defaultUiConfigSource;

final uiConfigSourceBuilderProvider = Provider<UiConfigSourceBuilder>((ref) => defaultUiConfigSourceBuilder);

UiConfigSource? defaultUiConfigSource(Ref ref, HostRef host) {
  if (host.isLocal) {
    final kicks = StreamController<void>.broadcast();
    ref.onDispose(kicks.close);
    ref.listen(localRuntimeProvider.select((s) => s.status.phase), (_, _) => kicks.add(null));
    final resumes = ref.watch(uiLocalKicksProvider).listen(kicks.add);
    ref.onDispose(resumes.cancel);
    return LocalUiConfigSource(
      rootfs: ref.read(uiRootfsResolverProvider),
      kicks: kicks.stream,
      mayWrite: () => ref.read(localRuntimeProvider).status.phase != RuntimePhase.installing,
    );
  }
  if (ref.watch(activeHostProvider) != host) return null;
  final conn = ref.watch(activeConnectionProvider.select((c) => c.value));
  if (conn == null || conn.isLocal || conn.kind != host.kind || conn.hostId != host.id) return null;
  return RemoteUiConfigSource(
    host: DshUiRemoteHost(
      conn.client,
      knownSessions: () async {
        if (!ref.mounted || !ref.exists(sessionsProvider)) return null;
        if (ref.read(activeHostProvider) != host) return null;
        if (!identical(ref.read(activeConnectionProvider).value?.client, conn.client)) return null;
        final loaded = ref.read(sessionsProvider);
        if (loaded.isLoading) {
          try {
            await ref.read(sessionsProvider.future);
          } catch (_) {
            return null;
          }
          if (!ref.mounted || ref.read(activeHostProvider) != host) return null;
          if (!identical(ref.read(activeConnectionProvider).value?.client, conn.client)) return null;
        } else if (!loaded.hasValue) {
          return null;
        }
        final all = ref.read(sessionsProvider.notifier).allSessions;
        return all.isEmpty ? null : all;
      },
    ),
    kicks: ref.watch(uiConfigKicksProvider),
  );
}


enum UiConfigAvailability {
  idle,

  live,

  cached,

  absent,

  noRuntime,

  noSession,

  noSkill,

  unsupported,

  denied,
}

class UiConfigState {
  const UiConfigState({
    this.load,
    this.availability = UiConfigAvailability.idle,
    this.restored = false,
    this.skillMissing = false,
  });

  final UiConfigLoad? load;
  final UiConfigAvailability availability;

  final bool restored;

  final bool skillMissing;

  bool get needsSkill => skillMissing || availability == UiConfigAvailability.noSkill;

  UiConfigState copyWith({
    UiConfigLoad? Function()? load,
    UiConfigAvailability? availability,
    bool? restored,
    bool? skillMissing,
  }) => UiConfigState(
    load: load != null ? load() : this.load,
    availability: availability ?? this.availability,
    restored: restored ?? this.restored,
    skillMissing: skillMissing ?? this.skillMissing,
  );
}

class UiConfigController extends Notifier<UiConfigState> {
  UiConfigController(this.host);

  final HostRef host;

  static String cacheKey(HostRef host) => 'ui_config.cache.${uiHostKey(host)}';

  UiConfigState _now = const UiConfigState();
  String? _lastText;
  bool _sawLive = false;
  UiConfigSource? _source;

  UiConfig? get _lastGood {
    final load = _now.load;
    if (load == null) return null;
    return load.config;
  }

  @override
  UiConfigState build() {
    if (host.isLocal) ref.keepAlive();
    final source = ref.read(uiConfigSourceBuilderProvider)(ref, host);
    _source = source;
    if (!_now.restored) unawaited(_restore());
    if (source != null) {
      final sub = source.watch().listen(_onRead, onError: (Object _) {});
      ref.onDispose(sub.cancel);
    } else {
      _sawLive = false;
    }
    return _now = _now.copyWith(
      availability: source == null
          ? UiConfigAvailability.cached
          : (_sawLive ? _now.availability : UiConfigAvailability.idle),
    );
  }

  void _set(UiConfigState next) {
    _now = next;
    state = next;
  }

  Future<void> _restore() async {
    String? text;
    try {
      final prefs = await SharedPreferences.getInstance();
      text = prefs.getString(cacheKey(host));
    } catch (_) {}
    if (!ref.mounted) return;
    if (text != null && _lastText == null && !_sawLive) {
      final load = parseUiConfig(text);
      _set(_now.copyWith(load: load.fatal ? null : () => load, restored: true));
    } else {
      _set(_now.copyWith(restored: true));
    }
  }

  Future<void> _remember(String? text) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      text == null ? await prefs.remove(cacheKey(host)) : await prefs.setString(cacheKey(host), text);
    } catch (_) {}
  }

  void _onRead(UiConfigRead read) {
    if (!ref.mounted) return;
    _sawLive = true;
    switch (read) {
      case UiConfigText(:final text, :final version):
        if (text == _lastText && _now.load != null) {
          if (_now.availability != UiConfigAvailability.live) {
            _set(_now.copyWith(availability: UiConfigAvailability.live));
          }
          return;
        }
        _lastText = text;
        final load = parseUiConfig(text, lastGood: _lastGood, sourceVersion: version);
        _set(
          _now.copyWith(load: () => load, availability: UiConfigAvailability.live, restored: true, skillMissing: false),
        );
        if (!load.fatal) {
          unawaited(_remember(text));
          unawaited(ref.read(uiIgnoresProvider.notifier).prune(host, load.config));
        }
        _report(load);
      case UiConfigBroken(:final message, :final version):
        _lastText = null;
        final lastGood = _lastGood;
        final load = UiConfigLoad(
          config: lastGood ?? UiConfig.empty,
          issues: [UiConfigIssue('', message, UiIssueKind.fatal)],
          readAt: DateTime.now(),
          sourceVersion: version,
          fromLastGood: lastGood != null,
        );
        _set(_now.copyWith(load: () => load, availability: UiConfigAvailability.live, restored: true));
        _report(load);
      case UiConfigAbsent(:final skillMissing):
        _lastText = null;
        _set(UiConfigState(availability: UiConfigAvailability.absent, restored: true, skillMissing: skillMissing));
        unawaited(_remember(null));
        _report(null);
      case UiConfigUnavailable(:final reason):
        final availability = switch (reason) {
          UiConfigUnavailableReason.noRuntime => UiConfigAvailability.noRuntime,
          UiConfigUnavailableReason.noSession => UiConfigAvailability.noSession,
          UiConfigUnavailableReason.noSkill => UiConfigAvailability.noSkill,
          UiConfigUnavailableReason.unsupported => UiConfigAvailability.unsupported,
          UiConfigUnavailableReason.denied => UiConfigAvailability.denied,
        };
        if (reason == UiConfigUnavailableReason.noRuntime) {
          _lastText = null;
          _set(UiConfigState(availability: availability, restored: true));
        } else {
          _set(_now.copyWith(availability: availability, restored: true));
        }
    }
  }

  void _report(UiConfigLoad? load) {
    if (_source case final UiConfigStatusSink sink) unawaited(sink.writeStatus(load));
  }
}

final uiConfigProvider = NotifierProvider.autoDispose.family<UiConfigController, UiConfigState, HostRef>(
  UiConfigController.new,
);


class UiOverrides {
  const UiOverrides({required this.host, this.config = UiConfig.empty, this.load});

  final HostRef host;

  final UiConfig config;

  final UiConfigLoad? load;

  UiConfigEntry? entryFor(UiSettingKey key) => config.entries[key];

  bool fromUiJson(UiSettingKey key) => config.entries.containsKey(key);

  bool hides(UiHideItem item) => config.hides(item);
}

final uiOverridesProvider = Provider<UiOverrides>((ref) {
  final host = ref.watch(activeHostProvider);
  final load = ref.watch(uiConfigProvider(host).select((s) => s.load));
  if (load == null) return UiOverrides(host: host);
  final ignores = ref.watch(uiIgnoresProvider);
  final aside = {
    for (final entry in load.config.entries.values)
      if (ignores.any((i) => i.matches(host, entry))) entry.key,
  };
  return UiOverrides(host: host, config: load.config.without(aside), load: load);
});

final uiSettingEntryProvider = Provider.family<UiConfigEntry?, UiSettingKey>(
  (ref, key) => ref.watch(uiOverridesProvider.select((o) => o.entryFor(key))),
);

Future<void> restoreUiDefault(UiOverrides overrides, UiIgnoresController ignores, UiSettingKey key) async {
  final entry = overrides.entryFor(key);
  if (entry != null) await ignores.ignore(overrides.host, entry);
}


class UiValue<T> {
  const UiValue(this.value, [this.entry]);

  final T value;
  final UiConfigEntry? entry;

  bool get fromUiJson => entry != null;

  @override
  bool operator ==(Object other) => other is UiValue<T> && other.value == value && other.entry == entry;

  @override
  int get hashCode => Object.hash(value, entry);
}

final uiThemeModeProvider = Provider<UiValue<ThemeMode>>((ref) {
  final mode = ref.watch(uiOverridesProvider.select((o) => o.config.themeMode));
  if (mode == null) return UiValue(ref.watch(settingsProvider.select((s) => s.themeMode)));
  return UiValue(switch (mode) {
    UiThemeMode.system => ThemeMode.system,
    UiThemeMode.light => ThemeMode.light,
    UiThemeMode.dark => ThemeMode.dark,
  }, ref.watch(uiSettingEntryProvider(UiSettingKey.themeMode)));
});

final uiAccentProvider = Provider<UiValue<AppAccent>>((ref) {
  final accent = ref.watch(uiOverridesProvider.select((o) => o.config.accent));
  if (accent == null) return UiValue(ref.watch(accentProvider));
  final entry = ref.watch(uiSettingEntryProvider(UiSettingKey.accent));
  if (accent.presetId case final id?) return UiValue(AppAccent.preset(id), entry);
  return UiValue(AppAccent.derive(Color(0xFF000000 | accent.rgb!)), entry);
});

final uiDrawerSortProvider = Provider<UiValue<DrawerSort>>((ref) {
  final sort = ref.watch(uiOverridesProvider.select((o) => o.config.drawerSort));
  if (sort == null) return UiValue(ref.watch(drawerViewProvider.select((v) => v.sort)));
  return UiValue(DrawerSort.values.byName(sort.name), ref.watch(uiSettingEntryProvider(UiSettingKey.drawerSort)));
});

final uiDrawerFilterProvider = Provider<UiValue<DrawerFilter>>((ref) {
  final filter = ref.watch(uiOverridesProvider.select((o) => o.config.drawerFilter));
  if (filter == null) return const UiValue(DrawerFilter.all);
  return UiValue(DrawerFilter.values.byName(filter.name), ref.watch(uiSettingEntryProvider(UiSettingKey.drawerFilter)));
});

final uiDensityProvider = Provider<UiValue<UiDensity>>((ref) {
  final density = ref.watch(uiOverridesProvider.select((o) => o.config.density));
  if (density == null) return const UiValue(UiDensity.comfortable);
  return UiValue(density, ref.watch(uiSettingEntryProvider(UiSettingKey.density)));
});

final uiSeatOverridesProvider = Provider<SeatOverrides>((ref) {
  final seats = ref.watch(uiOverridesProvider.select((o) => o.config.seats));
  if (seats.isEmpty) return SeatOverrides.none;
  return SeatOverrides({
    for (final MapEntry(key: slot, value: packages) in seats.entries)
      slot: {
        for (final MapEntry(key: package, value: mode) in packages.entries) package: ?SeatOverride.tryParse(mode.name),
      },
  });
});

final uiHiddenProvider = Provider.family<bool, UiHideItem>(
  (ref, item) => ref.watch(uiOverridesProvider.select((o) => o.hides(item))),
);
