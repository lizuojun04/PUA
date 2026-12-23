import 'dart:io';

import 'package:dsh_app/feel/feel.dart';
import 'package:dsh_app/ui/chat/widgets/whale_tail.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/method_channel_shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

import 'test_defaults.dart';

void bundled(String path, void Function() body, {void Function()? fresh}) {
  group(path, () {
    setUpAll(() {
      goldenFileComparator = LocalFileComparator(File(path).absolute.uri);
      applyTestDefaults();
      rootBundle.clear();
      WhaleSprites.reset();
      Feel.debugReset();
      SharedPreferences.resetStatic();
      SharedPreferencesStorePlatform.instance = MethodChannelSharedPreferencesStore();
      SharedPreferencesAsyncPlatform.instance = null;
      fresh?.call();
    });
    body();
  });
}
