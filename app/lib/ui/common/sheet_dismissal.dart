import 'package:flutter/widgets.dart';

enum SheetDismissal { drag, button }

class SheetDismissScope extends InheritedWidget {
  const SheetDismissScope({super.key, required this.dismissal, this.holds, required super.child});

  final SheetDismissal dismissal;

  final SheetDragHolds? holds;

  static SheetDismissal of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<SheetDismissScope>()?.dismissal ?? SheetDismissal.button;

  static SheetDragHolds? holdsOf(BuildContext context) =>
      context.getInheritedWidgetOfExactType<SheetDismissScope>()?.holds;

  @override
  bool updateShouldNotify(SheetDismissScope oldWidget) => dismissal != oldWidget.dismissal || holds != oldWidget.holds;
}

class SheetDragHolds {
  final _holds = <bool Function()>{};

  bool get held => _holds.any((hold) => hold());

  VoidCallback add(bool Function() hold) {
    _holds.add(hold);
    return () => _holds.remove(hold);
  }
}
