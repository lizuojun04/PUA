import 'package:flutter/services.dart';

class InstalledApp {
  const InstalledApp({
    this.versionName,
    this.versionCode,
    this.abi,
    this.canRequestInstalls = true,
    this.freeBytes,
    this.apkPath,
    this.lastUpdateTime,
  });

  factory InstalledApp.fromMap(Map<Object?, Object?> map) => InstalledApp(
    versionName: map['versionName'] as String?,
    versionCode: (map['versionCode'] as num?)?.toInt(),
    abi: map['abi'] as String?,
    canRequestInstalls: map['canRequestInstalls'] != false,
    freeBytes: (map['freeBytes'] as num?)?.toInt(),
    apkPath: map['apkPath'] as String?,
    lastUpdateTime: (map['lastUpdateTime'] as num?)?.toInt(),
  );

  final String? versionName;
  final int? versionCode;

  final String? abi;

  String? get androidAbi => switch (abi) {
    'arm64' => 'arm64-v8a',
    'arm' => 'armeabi-v7a',
    'x86_64' => 'x86_64',
    'x86' => 'x86',
    _ => null,
  };

  final bool canRequestInstalls;

  final int? freeBytes;

  final String? apkPath;

  final int? lastUpdateTime;
}

class ApkInspection {
  const ApkInspection({
    required this.valid,
    this.packageName,
    this.versionName,
    this.versionCode,
    this.samePackage = true,
    this.signatureMatches,
  });

  factory ApkInspection.fromMap(Map<Object?, Object?> map) => ApkInspection(
    valid: map['valid'] == true,
    packageName: map['packageName'] as String?,
    versionName: map['versionName'] as String?,
    versionCode: (map['versionCode'] as num?)?.toInt(),
    samePackage: map['samePackage'] != false,
    signatureMatches: map['signatureMatches'] as bool?,
  );

  final bool valid;
  final String? packageName;
  final String? versionName;
  final int? versionCode;
  final bool samePackage;

  final bool? signatureMatches;
}

enum InstallStatus {
  success,

  aborted,

  signature,

  downgrade,

  incompatible,
  storage,

  invalid,

  blocked,
  conflict,
  failure,
}

class InstallResult {
  const InstallResult(this.status, [this.message]);

  factory InstallResult.fromMap(Map<Object?, Object?> map) => InstallResult(
    InstallStatus.values.where((s) => s.name == map['status']).firstOrNull ?? InstallStatus.failure,
    map['message'] as String?,
  );

  final InstallStatus status;

  final String? message;
}

abstract interface class UpdateInstaller {
  Future<InstalledApp> installedApp();
  Future<bool> canRequestInstalls();

  Future<bool> openInstallPermission();
  Future<ApkInspection> inspect(String path);

  Future<InstallResult> install(String path);

  Future<bool> openWithSystemInstaller(String path);
}

class ChannelUpdateInstaller implements UpdateInstaller {
  const ChannelUpdateInstaller();

  static const _channel = MethodChannel('dsh/update');

  Future<Map<Object?, Object?>> _map(String method, [Object? args]) async =>
      await _channel.invokeMethod<Map<Object?, Object?>>(method, args) ?? const {};

  @override
  Future<InstalledApp> installedApp() async => InstalledApp.fromMap(await _map('info'));

  @override
  Future<bool> canRequestInstalls() async => await _channel.invokeMethod<bool>('canRequestInstalls') ?? true;

  @override
  Future<bool> openInstallPermission() async => await _channel.invokeMethod<bool>('openInstallPermission') ?? false;

  @override
  Future<ApkInspection> inspect(String path) async => ApkInspection.fromMap(await _map('inspect', {'path': path}));

  @override
  Future<InstallResult> install(String path) async => InstallResult.fromMap(await _map('install', {'path': path}));

  @override
  Future<bool> openWithSystemInstaller(String path) async =>
      await _channel.invokeMethod<bool>('openWithSystem', {'path': path}) ?? false;
}
