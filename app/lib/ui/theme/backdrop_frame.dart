import 'package:flutter/widgets.dart';

class BackdropFrame extends InheritedWidget {
  const BackdropFrame({super.key, required this.origin, required this.area, required super.child});

  final Offset origin;
  final Size area;

  static BackdropFrame? maybeOf(BuildContext context) => context.dependOnInheritedWidgetOfExactType<BackdropFrame>();

  @override
  bool updateShouldNotify(BackdropFrame oldWidget) => oldWidget.origin != origin || oldWidget.area != area;
}
