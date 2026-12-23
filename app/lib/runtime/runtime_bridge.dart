import 'dart:async';

import 'package:flutter/services.dart';

import 'background_protection.dart';

enum RuntimePhase {
  notInstalled,
  installing,
  installed,
  starting,
  running,
  stopping,
  error;

  static RuntimePhase parse(Object? wire) =>
      RuntimePhase.values.firstWhere((p) => p.name == wire, orElse: () => RuntimePhase.error);

  bool get isBusy => this == installing || this == starting || this == stopping;
}

enum EngineMode {
  normal,
  safe;

  static EngineMode parse(Object? wire) => wire == 'safe' ? safe : normal;
}

enum SafeModeState {
  off,

  on,

  probation;

  static SafeModeState parse(Object? wire) => switch (wire) {
    'on' => on,
    'probation' => probation,
    _ => off,
  };
}

enum FailureKind {
  launchFailed,

  startupFailed,

  crashedEarly,

  crashedLate,

  killed,

  noSpace;

  static FailureKind? parse(Object? wire) => FailureKind.values.where((k) => k.name == wire).firstOrNull;

  bool get counts => this == startupFailed || this == crashedEarly;

  bool get isFatal => this == startupFailed || this == crashedEarly || this == crashedLate;
}

class RuntimeFailure {
  const RuntimeFailure({
    required this.kind,
    required this.at,
    this.exitCode = 0,
    this.safeMode = false,
    this.summary,
    this.requiredRows = const [],
    this.suspects = const [],
    this.recent = const [],
    this.diagnostics,
    this.upSeconds,
    this.causeUnknown = false,
  });

  static RuntimeFailure? fromMap(Object? raw) {
    if (raw is! Map) return null;
    final kind = FailureKind.parse(raw['kind']);
    if (kind == null) return null;
    List<String> strings(Object? v) => v is List
        ? [
            for (final e in v)
              if (e is String && e.isNotEmpty) e,
          ]
        : const [];
    return RuntimeFailure(
      kind: kind,
      at: DateTime.fromMillisecondsSinceEpoch((raw['at'] as num?)?.toInt() ?? 0),
      exitCode: (raw['exitCode'] as num?)?.toInt() ?? 0,
      safeMode: raw['safeMode'] == true,
      summary: raw['summary'] as String?,
      requiredRows: strings(raw['requiredRows']),
      suspects: strings(raw['suspects']),
      recent: strings(raw['recent']),
      diagnostics: raw['diagnostics'] as String?,
      upSeconds: (raw['upSeconds'] as num?)?.toInt(),
      causeUnknown: raw['causeUnknown'] == true,
    );
  }

  final FailureKind kind;
  final DateTime at;
  final int exitCode;

  final bool safeMode;

  final String? summary;

  final List<String> requiredRows;

  final List<String> suspects;

  final List<String> recent;

  final String? diagnostics;
  final int? upSeconds;

  final bool causeUnknown;

  List<String> get culprits => {...suspects, ...recent}.toList();
}

class RuntimeBackgroundTask {
  const RuntimeBackgroundTask({required this.phase, required this.foreground});

  static const longRunningPhase = 7;

  final int phase;

  final bool foreground;

  bool get longRunning => phase == longRunningPhase;

  static RuntimeBackgroundTask? fromMap(Object? raw) => switch (raw) {
    {'phase': final num phase, 'foreground': final bool foreground} => RuntimeBackgroundTask(
      phase: phase.toInt(),
      foreground: foreground,
    ),
    _ => null,
  };
}

class RuntimeStatus {
  const RuntimeStatus({
    required this.phase,
    this.abi,
    this.bundledVersion,
    this.installedVersion,
    this.dshVersion,
    this.nodeVersion,
    this.baseUrl,
    this.token,
    this.managedSkillGeneration,
    this.error,
    this.mode = EngineMode.normal,
    this.workspaceRecovery = false,
    this.safeState = SafeModeState.off,
    this.safeReason,
    this.strikes = 0,
    this.autoSafe = true,
    this.failure,
    this.mainFailure,
    this.healthyAt,
    this.networkBlocked = false,
    this.networkBlockedAt,
    this.directEngineEnabled = false,
    this.directEngineAvailable = false,
    this.directEngineActive = false,
    this.directEngineFallbackReason,
    this.tawcEngineEnabled = false,
    this.tawcEngineAvailable = false,
    this.tawcEngineActive = false,
    this.tawcRecoveryAvailable = false,
    this.currentExecutionMode,
    this.launchSelectedMode,
    this.launchSpawned = false,
    this.launchFailureReason,
    this.tidyingFiles = false,
    this.resetPending = false,
    this.backgroundTask,
    this.longTaskEligible = false,
    this.continuedRun = false,
    this.safShareAvailable = false,
    this.workspaceShareEnabled = false,
    this.rootMaintenanceEnabled = false,
    this.documentsAuthority,
  });

  const RuntimeStatus.unknown() : this(phase: RuntimePhase.notInstalled);

  final RuntimePhase phase;

  final RuntimeBackgroundTask? backgroundTask;

  final bool longTaskEligible;
  final String? abi;
  final String? bundledVersion;
  final String? installedVersion;
  final String? dshVersion;
  final String? nodeVersion;
  final String? baseUrl;
  final String? token;

  final int? managedSkillGeneration;
  final String? error;

  final EngineMode mode;

  final bool workspaceRecovery;
  final SafeModeState safeState;

  final String? safeReason;

  final int strikes;

  final bool autoSafe;

  final RuntimeFailure? failure;

  final RuntimeFailure? mainFailure;

  final DateTime? healthyAt;

  final bool networkBlocked;

  final DateTime? networkBlockedAt;

  final bool directEngineEnabled;
  final bool directEngineAvailable;
  final bool directEngineActive;
  final String? directEngineFallbackReason;

  final bool tawcEngineEnabled;
  final bool tawcEngineAvailable;
  final bool tawcEngineActive;

  final bool tawcRecoveryAvailable;

  final String? currentExecutionMode;

  final String? launchSelectedMode;
  final bool launchSpawned;
  final String? launchFailureReason;

  final bool tidyingFiles;

  final bool resetPending;

  final bool continuedRun;

  final bool safShareAvailable;

  final bool workspaceShareEnabled;

  final bool rootMaintenanceEnabled;

  final String? documentsAuthority;

  Map<String, Object?> get launchDiagnostics => {
    'directEngineEnabled': directEngineEnabled,
    'directEngineAvailable': directEngineAvailable,
    'directEngineActive': directEngineActive,
    'directEngineFallbackReason': directEngineFallbackReason,
    'tawcEngineEnabled': tawcEngineEnabled,
    'tawcEngineAvailable': tawcEngineAvailable,
    'tawcEngineActive': tawcEngineActive,
    'currentExecutionMode': currentExecutionMode,
    'launchSelectedMode': launchSelectedMode,
    'launchSpawned': launchSpawned,
    'launchFailureReason': launchFailureReason,
  };

  bool get isRunning => phase == RuntimePhase.running && baseUrl != null && token != null;

  bool get keepFailed => phase == RuntimePhase.error && (error?.startsWith('install failed: keep: ') ?? false);

  bool get inSafeMode => mode == EngineMode.safe;

  bool get onProbation => safeState == SafeModeState.probation;

  factory RuntimeStatus.fromMap(Map<Object?, Object?> map) => RuntimeStatus(
    phase: RuntimePhase.parse(map['phase']),
    backgroundTask: RuntimeBackgroundTask.fromMap(map['transientTask']),
    longTaskEligible: map['longTaskEligible'] == true,
    abi: map['abi'] as String?,
    bundledVersion: map['bundledVersion'] as String?,
    installedVersion: map['installedVersion'] as String?,
    dshVersion: map['dshVersion'] as String?,
    nodeVersion: map['nodeVersion'] as String?,
    baseUrl: map['baseUrl'] as String?,
    token: map['token'] as String?,
    managedSkillGeneration: switch (map['managedSkillGeneration']) {
      final int value when value > 0 => value,
      _ => null,
    },
    error: map['error'] as String?,
    mode: EngineMode.parse(map['mode']),
    workspaceRecovery: map['workspaceRecovery'] == true,
    safeState: SafeModeState.parse(map['safeState']),
    safeReason: map['safeReason'] as String?,
    strikes: (map['strikes'] as num?)?.toInt() ?? 0,
    autoSafe: map['autoSafe'] != false,
    failure: RuntimeFailure.fromMap(map['failure']),
    mainFailure: RuntimeFailure.fromMap(map['mainFailure']),
    healthyAt: switch (map['healthyAt']) {
      final num ms => DateTime.fromMillisecondsSinceEpoch(ms.toInt()),
      _ => null,
    },
    networkBlocked: map['networkBlocked'] == true,
    networkBlockedAt: switch (map['networkBlockedAt']) {
      final num ms => DateTime.fromMillisecondsSinceEpoch(ms.toInt()),
      _ => null,
    },
    directEngineEnabled: map['directEngineEnabled'] == true,
    directEngineAvailable: map['directEngineAvailable'] == true,
    directEngineActive: map['directEngineActive'] == true,
    directEngineFallbackReason: map['directEngineFallbackReason'] as String?,
    tawcEngineEnabled: map['tawcEngineEnabled'] == true,
    tawcEngineAvailable: map['tawcEngineAvailable'] == true,
    tawcEngineActive: map['tawcEngineActive'] == true,
    tawcRecoveryAvailable: map['tawcRecoveryAvailable'] == true,
    currentExecutionMode: map['currentExecutionMode'] as String?,
    launchSelectedMode: map['launchSelectedMode'] as String?,
    launchSpawned: map['launchSpawned'] == true,
    launchFailureReason: map['launchFailureReason'] as String?,
    tidyingFiles: map['tidyingFiles'] == true,
    resetPending: map['resetPending'] == true,
    continuedRun: map['continuedRun'] == true,
    safShareAvailable: map['safShareAvailable'] == true,
    workspaceShareEnabled: map['workspaceShareEnabled'] == true,
    rootMaintenanceEnabled: map['rootMaintenanceEnabled'] == true,
    documentsAuthority: map['documentsAuthority'] as String?,
  );
}

class LastKnownGood {
  const LastKnownGood({
    required this.available,
    this.at,
    this.disable = const [],
    this.enable = const [],
    this.changed = const [],
    this.patchChanged = false,
    this.empty = true,
  });

  const LastKnownGood.none() : this(available: false);

  factory LastKnownGood.fromMap(Map<Object?, Object?> map) {
    List<String> strings(Object? v) => v is List
        ? [
            for (final e in v)
              if (e is String) e,
          ]
        : const [];
    return LastKnownGood(
      available: map['available'] == true,
      at: switch (map['at']) {
        final num ms when ms > 0 => DateTime.fromMillisecondsSinceEpoch(ms.toInt()),
        _ => null,
      },
      disable: strings(map['disable']),
      enable: strings(map['enable']),
      changed: strings(map['changed']),
      patchChanged: map['patchChanged'] == true,
      empty: map['empty'] != false,
    );
  }

  final bool available;
  final DateTime? at;

  final List<String> disable;

  final List<String> enable;

  final List<String> changed;

  final bool patchChanged;

  final bool empty;

  bool get useful => available && !empty;
}

class SafeHazard {
  const SafeHazard({required this.path, required this.kind, required this.detail});

  factory SafeHazard.fromMap(Map<Object?, Object?> map) => SafeHazard(
    path: map['path'] as String? ?? '',
    kind: map['kind'] as String? ?? '',
    detail: map['detail'] as String? ?? '',
  );

  final String path;

  final String kind;

  final String detail;
}

class StorageAccess {
  const StorageAccess({
    required this.granted,
    required this.permission,
    required this.legacy,
    this.guestPath = '/sdcard',
  });

  factory StorageAccess.fromMap(Map<Object?, Object?> map) => StorageAccess(
    granted: map['granted'] == true,
    permission: map['permission'] == true,
    legacy: map['legacy'] == true,
    guestPath: map['guestPath'] as String? ?? '/sdcard',
  );

  final bool granted;

  final bool permission;
  final bool legacy;
  final String guestPath;
}

sealed class RuntimeEvent {
  const RuntimeEvent();
}

class RuntimeStatusEvent extends RuntimeEvent {
  const RuntimeStatusEvent(this.status);
  final RuntimeStatus status;
}

class RuntimeProgressEvent extends RuntimeEvent {
  const RuntimeProgressEvent({required this.step, required this.done, required this.total});
  final String step;
  final int done;
  final int total;

  double get fraction => total <= 0 ? 0 : (done / total).clamp(0, 1).toDouble();
}

class RuntimeLogEntry {
  const RuntimeLogEntry(this.seq, this.line, this.stream);

  factory RuntimeLogEntry.fromMap(Map<Object?, Object?> raw) =>
      RuntimeLogEntry(raw['seq'] as int, raw['line'] as String, raw['stream'] as String);

  final int seq;
  final String line;
  final String stream;
}

class RuntimeLogsEvent extends RuntimeEvent {
  const RuntimeLogsEvent(this.entries);
  final List<RuntimeLogEntry> entries;
}

class RuntimeLogSnapshot {
  const RuntimeLogSnapshot(this.entries, this.throughSeq);
  final List<RuntimeLogEntry> entries;
  final int throughSeq;
}

List<RuntimeLogEntry> _logEntries(Object? raw) => [
  for (final entry in raw as List) RuntimeLogEntry.fromMap(entry as Map<Object?, Object?>),
];

class RuntimeNoticeEvent extends RuntimeEvent {
  const RuntimeNoticeEvent(this.text);
  final String text;
}

class BackgroundSettingsInfo {
  const BackgroundSettingsInfo({this.vendor, this.label});
  final String? vendor;
  final String? label;
}

class ResetKeep {
  const ResetKeep({this.uiAndSkills = false, this.pluginsAndSettings = false});

  final bool uiAndSkills;

  final bool pluginsAndSettings;

  static const suggested = ResetKeep(uiAndSkills: true);

  List<String> get wire => [if (uiAndSkills) 'uiAndSkills', if (pluginsAndSettings) 'pluginsAndSettings'];

  ResetKeep copyWith({bool? uiAndSkills, bool? pluginsAndSettings}) => ResetKeep(
    uiAndSkills: uiAndSkills ?? this.uiAndSkills,
    pluginsAndSettings: pluginsAndSettings ?? this.pluginsAndSettings,
  );

  @override
  bool operator ==(Object other) =>
      other is ResetKeep && other.uiAndSkills == uiAndSkills && other.pluginsAndSettings == pluginsAndSettings;

  @override
  int get hashCode => Object.hash(uiAndSkills, pluginsAndSettings);

  @override
  String toString() => 'ResetKeep(${wire.join(', ')})';
}

class ManagedSkillInstallResponse {
  const ManagedSkillInstallResponse({this.result, this.current = false, this.reason});
  final String? result;
  final bool current;
  final String? reason;
}

class RuntimeBridge {
  RuntimeBridge({MethodChannel? methods, EventChannel? events})
    : _methods = methods ?? const MethodChannel('dsh/runtime'),
      _events = events ?? const EventChannel('dsh/runtime/events');

  final MethodChannel _methods;
  final EventChannel _events;
  Stream<RuntimeEvent>? _stream;

  Stream<RuntimeEvent> get events => _stream ??= _events
      .receiveBroadcastStream()
      .map((raw) => _parse(raw as Map<Object?, Object?>))
      .where((e) => e != null)
      .cast<RuntimeEvent>();

  Future<RuntimeStatus> status() async {
    final map = await _methods.invokeMapMethod<Object?, Object?>('getStatus');
    return map == null ? const RuntimeStatus.unknown() : RuntimeStatus.fromMap(map);
  }

  Future<ManagedSkillInstallResponse> installManagedSkill({
    required String requestId,
    required String expectedRoot,
    required String expectedToken,
    required int? expectedGeneration,
    required String name,
    required Map<String, String> files,
  }) async {
    final map = await _methods.invokeMapMethod<Object?, Object?>('installManagedSkill', {
      'requestId': requestId,
      'expectedRoot': expectedRoot,
      'expectedToken': expectedToken,
      'expectedGeneration': expectedGeneration,
      'name': name,
      'files': files,
    });
    return ManagedSkillInstallResponse(
      result: map?['result'] as String?,
      current: map?['current'] == true,
      reason: map?['reason'] as String?,
    );
  }

  Future<void> cancelManagedSkill(String requestId) =>
      _methods.invokeMethod<void>('cancelManagedSkill', {'requestId': requestId});

  Future<void> install({bool dropKept = false}) =>
      _methods.invokeMethod<void>('install', dropKept ? const {'dropKept': true} : null);

  Future<void> start({
    Map<String, String> env = const {},
    bool phoneStorage = false,
    EngineMode? mode,
    bool visualReplies = true,
  }) => _methods.invokeMethod<void>('start', {
    'env': env,
    'phoneStorage': phoneStorage,
    'mode': mode?.name,
    'visualReplies': visualReplies,
  });

  Future<LastKnownGood> lastKnownGood() async {
    final map = await _methods.invokeMapMethod<Object?, Object?>('lastKnownGood');
    return map == null ? const LastKnownGood.none() : LastKnownGood.fromMap(map);
  }

  Future<LastKnownGood> restoreLastKnownGood() async {
    final map = await _methods.invokeMapMethod<Object?, Object?>('restoreLastKnownGood');
    return map == null ? const LastKnownGood.none() : LastKnownGood.fromMap({...map, 'available': true});
  }

  Future<List<String>> thirdPartyPlugins() async {
    try {
      final list = await _methods.invokeListMethod<Object?>('thirdPartyPlugins') ?? const [];
      return [
        for (final e in list)
          if (e is String && e.isNotEmpty) e,
      ];
    } on MissingPluginException {
      return const [];
    }
  }

  Future<List<String>> disableThirdPartyPlugins() async {
    final list = await _methods.invokeListMethod<Object?>('disableThirdPartyPlugins') ?? const [];
    return [
      for (final e in list)
        if (e is String && e.isNotEmpty) e,
    ];
  }

  Future<String?> reminderAccess() => _methods.invokeMethod<String>('reminderAccess');

  Future<List<SafeHazard>> safePreflight() async {
    final list = await _methods.invokeListMethod<Object?>('safePreflight') ?? const [];
    return [
      for (final e in list)
        if (e is Map) SafeHazard.fromMap(e.cast<Object?, Object?>()),
    ];
  }

  Future<List<String>> moveAside(List<String> paths) async {
    final list = await _methods.invokeListMethod<Object?>('moveAside', {'paths': paths}) ?? const [];
    return [
      for (final e in list)
        if (e is Map && e['to'] is String) e['to'] as String,
    ];
  }

  Future<void> clearFailure() => _methods.invokeMethod<void>('clearFailure');

  Future<void> setAutoSafe(bool enabled) => _methods.invokeMethod<void>('setAutoSafe', {'enabled': enabled});

  Future<void> setWorkspaceRecovery(bool enabled) =>
      _methods.invokeMethod<void>('setWorkspaceRecovery', {'enabled': enabled});

  Future<void> setWorkspaceShare(bool enabled) =>
      _methods.invokeMethod<void>('setWorkspaceShare', {'enabled': enabled});

  Future<void> setRootMaintenance(bool enabled) =>
      _methods.invokeMethod<void>('setRootMaintenance', {'enabled': enabled});

  Future<bool> openDocumentsUi({String scope = 'workspace'}) async {
    try {
      return await _methods.invokeMethod<bool>('openDocumentsUi', {'scope': scope}) ?? false;
    } on MissingPluginException {
      return false;
    }
  }

  Future<void> setDirectEngine(bool enabled) => _methods.invokeMethod<void>('setDirectEngine', {'enabled': enabled});
  Future<void> setTawcEngine(bool enabled) => _methods.invokeMethod<void>('setTawcEngine', {'enabled': enabled});

  Future<List<String>> failureLog() async => (await _methods.invokeListMethod<String>('failureLog')) ?? const [];

  Future<StorageAccess> storageStatus() async =>
      StorageAccess.fromMap(await _methods.invokeMapMethod<Object?, Object?>('storageStatus') ?? const {});

  Future<StorageAccess> requestStorage() async =>
      StorageAccess.fromMap(await _methods.invokeMapMethod<Object?, Object?>('requestStorage') ?? const {});

  Future<bool> openAllFilesAccess() async => await _methods.invokeMethod<bool>('openAllFilesAccess') ?? false;

  Future<BackgroundProtection?> backgroundProtection() async {
    try {
      return BackgroundProtection.fromMap(await _methods.invokeMapMethod<Object?, Object?>('backgroundProtection'));
    } on MissingPluginException {
      return null;
    }
  }

  Future<BackgroundProtection?> setBackgroundProtection({
    bool? audioEnabled,
    bool? locationEnabled,
    bool? taskEnabled,
  }) async => BackgroundProtection.fromMap(
    await _methods.invokeMapMethod<Object?, Object?>('setBackgroundProtection', {
      'audioEnabled': ?audioEnabled,
      'locationEnabled': ?locationEnabled,
      'taskEnabled': ?taskEnabled,
    }),
  );

  Future<bool> openBackgroundProtectionSettings() async {
    try {
      return await _methods.invokeMethod<bool>('openBackgroundProtectionSettings') ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  Future<bool?> batteryExempt() async {
    try {
      return await _methods.invokeMethod<bool>('batteryExempt');
    } on MissingPluginException {
      return null;
    }
  }

  Future<bool?> requestBatteryExempt() async {
    try {
      return await _methods.invokeMethod<bool>('requestBatteryExempt');
    } on MissingPluginException {
      return null;
    }
  }

  Future<BackgroundSettingsInfo?> backgroundSettings() async {
    try {
      final map = await _methods.invokeMapMethod<Object?, Object?>('backgroundSettings');
      if (map == null) return null;
      return BackgroundSettingsInfo(vendor: map['vendor'] as String?, label: map['label'] as String?);
    } on MissingPluginException {
      return null;
    }
  }

  Future<String?> openBackgroundSettings() async {
    try {
      return await _methods.invokeMethod<String>('openBackgroundSettings');
    } on MissingPluginException {
      return null;
    }
  }

  Future<String?> openVendorSettings(String vendorSwitch) async {
    try {
      return await _methods.invokeMethod<String>('openVendorSettings', {'switch': vendorSwitch});
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  Future<bool?> networkMetered() async {
    try {
      return await _methods.invokeMethod<bool>('networkMetered');
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  Future<void> stop() => _methods.invokeMethod<void>('stop');

  Future<void> reopenApp() => _methods.invokeMethod<void>('reopenApp');

  Future<void> setTurnRunning(bool running) => _methods.invokeMethod<void>('turnRunning', {'running': running});

  Future<void> setLocalWorkRunning(bool running) => _methods.invokeMethod<void>('localWorkRunning', {'running': running});

  Future<void> reset({ResetKeep keep = const ResetKeep()}) => _methods.invokeMethod<void>('reset', {'keep': keep.wire});

  Future<void> resetAndReinstall({ResetKeep keep = const ResetKeep()}) =>
      _methods.invokeMethod<void>('reset', {'keep': keep.wire, 'reinstall': true});

  Future<List<String>> logs({int lines = 500}) async =>
      (await _methods.invokeListMethod<String>('getLogs', {'lines': lines})) ?? const [];

  Future<RuntimeLogSnapshot> logSnapshot({int lines = 300}) async {
    final raw = await _methods.invokeMapMethod<Object?, Object?>('getLogSnapshot', {'lines': lines});
    return RuntimeLogSnapshot(_logEntries(raw!['entries']), raw['throughSeq'] as int);
  }

  static RuntimeEvent? _parse(Map<Object?, Object?> raw) {
    switch (raw['type']) {
      case 'status':
        return RuntimeStatusEvent(RuntimeStatus.fromMap(raw['status'] as Map<Object?, Object?>));
      case 'progress':
        return RuntimeProgressEvent(
          step: raw['step'] as String? ?? 'extract',
          done: (raw['done'] as num?)?.toInt() ?? 0,
          total: (raw['total'] as num?)?.toInt() ?? 0,
        );
      case 'logs':
        return RuntimeLogsEvent(_logEntries(raw['entries']));
      case 'notice':
        final text = raw['text'] as String?;
        return text == null || text.isEmpty ? null : RuntimeNoticeEvent(text);
    }
    return null;
  }
}
