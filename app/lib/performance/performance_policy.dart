enum DeviceTier { low, medium, high }

enum PerformanceMode { auto, full, light }

class PerformanceSnapshot {
  const PerformanceSnapshot({
    this.sequence = -1,
    this.device = const {},
    this.thermal = const {},
    this.loaded = false,
    this.available = false,
  });

  factory PerformanceSnapshot.fromMap(Map<Object?, Object?> raw) {
    Map<String, Object?> section(Object? value) => value is Map
        ? {
            for (final entry in value.entries)
              if (entry.key is String) entry.key as String: entry.value,
          }
        : const {};
    return PerformanceSnapshot(
      sequence: (raw['sequence'] as num?)?.toInt() ?? 0,
      device: section(raw['device']),
      thermal: section(raw['thermal']),
      loaded: raw['device'] is Map,
      available: true,
    );
  }

  final int sequence;
  final Map<String, Object?> device;
  final Map<String, Object?> thermal;
  final bool loaded;
  final bool available;

  DeviceTier get tier => DeviceTier.values.asNameMap()[device['tier']] ?? DeviceTier.medium;
  bool get thermalLightweight => thermal['lightweight'] == true;

  Map<String, Object?> toMap() => {'available': available, 'loaded': loaded, 'device': device, 'thermal': thermal};
}

enum RefreshRateMode {
  auto,

  max,

  system,
}

class PerformancePrefs {
  const PerformancePrefs({
    this.mode = PerformanceMode.auto,
    this.blur,
    this.animations,
    this.fluid,
    this.progressiveBlur,
    this.textShimmer,
    this.textScramble,
    this.dynamicToolbar,
    this.refreshRate = RefreshRateMode.auto,
    this.frameCache = true,
    this.loaded = false,
  });

  final PerformanceMode mode;
  final bool? blur;
  final bool? animations;

  final bool? fluid;

  final bool? progressiveBlur;

  final bool? textShimmer;

  final bool? textScramble;

  final bool? dynamicToolbar;
  final RefreshRateMode refreshRate;

  final bool frameCache;
  final bool loaded;

  bool get hasEffectOverrides =>
      blur != null ||
      animations != null ||
      fluid != null ||
      progressiveBlur != null ||
      textShimmer != null ||
      textScramble != null ||
      dynamicToolbar != null;

  PerformancePrefs copyWith({
    PerformanceMode? mode,
    bool? blur,
    bool? animations,
    bool? fluid,
    bool? progressiveBlur,
    bool? textShimmer,
    bool? textScramble,
    bool? dynamicToolbar,
    RefreshRateMode? refreshRate,
    bool? frameCache,
    bool? loaded,
    bool resetEffects = false,
  }) => PerformancePrefs(
    mode: mode ?? this.mode,
    blur: resetEffects ? null : blur ?? this.blur,
    animations: resetEffects ? null : animations ?? this.animations,
    fluid: resetEffects ? null : fluid ?? this.fluid,
    progressiveBlur: resetEffects ? null : progressiveBlur ?? this.progressiveBlur,
    textShimmer: resetEffects ? null : textShimmer ?? this.textShimmer,
    textScramble: resetEffects ? null : textScramble ?? this.textScramble,
    dynamicToolbar: resetEffects ? null : dynamicToolbar ?? this.dynamicToolbar,
    refreshRate: refreshRate ?? this.refreshRate,
    frameCache: frameCache ?? this.frameCache,
    loaded: loaded ?? this.loaded,
  );
}

class PerformanceDefaults {
  const PerformanceDefaults({
    required this.lightweight,
    required this.blur,
    required this.reduceMotion,
    required this.fluidMotion,
    this.progressiveBlur = false,
    this.textShimmer = false,
    this.textScramble = false,
    this.dynamicToolbar = false,
    required this.petEnabled,
    required this.autoStartLocal,
    required this.recommendRemote,
  });

  factory PerformanceDefaults.resolve(PerformanceSnapshot snapshot, PerformancePrefs prefs) {
    final light =
        snapshot.thermalLightweight ||
        switch (prefs.mode) {
          PerformanceMode.auto => snapshot.tier == DeviceTier.low,
          PerformanceMode.full => false,
          PerformanceMode.light => true,
        };
    final blur = prefs.blur ?? !light;
    final reduceMotion = !(prefs.animations ?? !light);
    return PerformanceDefaults(
      lightweight: light,
      blur: blur,
      reduceMotion: reduceMotion,
      fluidMotion: !reduceMotion && (prefs.fluid ?? !light),
      progressiveBlur: blur && !reduceMotion && (prefs.progressiveBlur ?? !light),
      textShimmer: !reduceMotion && (prefs.textShimmer ?? !light),
      textScramble: !reduceMotion && (prefs.textScramble ?? false),
      dynamicToolbar: !reduceMotion && (prefs.dynamicToolbar ?? !light),
      petEnabled: !light,
      autoStartLocal: !light,
      recommendRemote: light || snapshot.tier == DeviceTier.low,
    );
  }

  final bool lightweight;
  final bool blur;
  final bool reduceMotion;

  final bool fluidMotion;

  final bool progressiveBlur;

  final bool textShimmer;

  final bool textScramble;

  final bool dynamicToolbar;
  final bool petEnabled;
  final bool autoStartLocal;
  final bool recommendRemote;

  bool get keepEngineInBackground => false;

  Map<String, Object?> toMap() => {
    'lightweight': lightweight,
    'blur': blur,
    'reduceMotion': reduceMotion,
    'fluidMotion': fluidMotion,
    'progressiveBlur': progressiveBlur,
    'textShimmer': textShimmer,
    'textScramble': textScramble,
    'dynamicToolbar': dynamicToolbar,
    'petEnabledDefault': petEnabled,
    'autoStartLocalDefault': autoStartLocal,
    'recommendRemote': recommendRemote,
    'keepEngineInBackgroundDefault': keepEngineInBackground,
  };
}
