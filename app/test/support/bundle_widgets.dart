import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'bundle.dart';

void bundledWidgets(String path, void Function() body) {
  // Some integration suites clear the global override while registering tests.
  // Capture Flutter's HTTP guard before any suite can replace it.
  TestWidgetsFlutterBinding.ensureInitialized();
  _http ??= _WidgetTestHttp(HttpOverrides.current!);
  bundled(path, body, fresh: _freshBinding);
}

HttpOverrides? _http;

void _freshBinding() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = _http;
  binding.platformDispatcher.clearAllTestValues();
  for (final view in binding.platformDispatcher.views) {
    view.reset();
  }
  binding.resetInternalState();
  imageCache.clear();
  imageCache.clearLiveImages();
}

class _WidgetTestHttp extends HttpOverrides {
  _WidgetTestHttp(this.refusing);

  final HttpOverrides refusing;

  @override
  HttpClient createHttpClient(SecurityContext? context) => TestWidgetsFlutterBinding.instance.inTest
      ? refusing.createHttpClient(context)
      : super.createHttpClient(context);
}
