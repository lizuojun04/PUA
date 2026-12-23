import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

abstract class WindowControls {
  ValueListenable<bool> get maximized;

  bool get drawsKeys;

  void minimize();
  void toggleMaximize();

  void close();

  void startDragging();
}

class _StillWindow implements WindowControls {
  @override
  final ValueNotifier<bool> maximized = ValueNotifier(false);

  @override
  bool get drawsKeys => true;

  @override
  void minimize() {}

  @override
  void toggleMaximize() => maximized.value = !maximized.value;

  @override
  void close() {}

  @override
  void startDragging() {}
}

final windowControlsProvider = Provider<WindowControls>((ref) => _StillWindow());
