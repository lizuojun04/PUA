import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

class LocalPaths {
  LocalPaths._();

  static String? _root;

  static String? get root => _root;

  static bool get noGuest => _root != null;

  static String get home => '${_root ?? ''}/root';

  static String get workspace => '$home/workspace';

  static Future<void> load({bool? ohos, MethodChannel channel = const MethodChannel('dsh/runtime')}) async {
    if (!(ohos ?? (Platform.operatingSystem == 'ohos' || Platform.isIOS))) return;
    try {
      final root = await channel.invokeMethod<String>('guestRoot');
      if (root != null && root.startsWith('/')) _root = root;
    } on PlatformException catch (_) {} on MissingPluginException catch (_) {}
  }

  @visibleForTesting
  static set debugRoot(String? root) => _root = root;
}
