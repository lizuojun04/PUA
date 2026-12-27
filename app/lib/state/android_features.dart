import 'dart:io' show Platform;

import 'package:flutter_riverpod/flutter_riverpod.dart';

final operatingSystemProvider = Provider<String>((ref) => Platform.operatingSystem);

final androidSystemFeaturesProvider = Provider<bool>(
  (ref) => androidSystemFeaturesOn(ref.watch(operatingSystemProvider)),
);

final webRtcAvailableProvider = Provider<bool>((ref) => webRtcOn(ref.watch(operatingSystemProvider)));

bool androidSystemFeaturesOn(String os) => os == 'android' || os == 'linux';

bool webRtcOn(String os) => os == 'android' || os == 'linux';
