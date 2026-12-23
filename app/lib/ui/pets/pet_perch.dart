import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

enum PerchKind {
  composer,

  strip,

  dock,

  banner,

  plugin,
}

@immutable
class PerchSpot {
  const PerchSpot(this.perch, this.rect);

  final PetPerchState perch;
  final Rect rect;

  PerchKind get kind => perch.widget.kind;
  LayerLink get link => perch.link;
}

class PerchRegistry extends ChangeNotifier {
  final List<PetPerchState> _perches = [];
  final List<PetAvoidState> _avoids = [];
  final List<PetCoverState> _covers = [];

  final occupied = ValueNotifier<PerchKind?>(null);

  final leading = ValueNotifier<bool>(false);

  void _add(PetPerchState p) {
    _perches.add(p);
    notifyListeners();
  }

  void _remove(PetPerchState p) {
    _perches.remove(p);
    if (!_disposed) notifyListeners();
  }

  bool _disposed = false;

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  void notifyGeometryChanged() {
    if (!_disposed) notifyListeners();
  }

  List<PerchSpot> spots(RenderBox stage) => [
    for (final p in _perches)
      if (p.widget.active)
        if (p.rectIn(stage) case final rect?) PerchSpot(p, rect),
  ];

  List<Rect> avoids(RenderBox stage) => [
    for (final a in _avoids)
      if (a.widget.active) ?a.rectIn(stage),
  ];

  bool get covered => _covers.any((c) => c.widget.active);

  @override
  void dispose() {
    _disposed = true;
    occupied.dispose();
    leading.dispose();
    super.dispose();
  }
}

class PetPerchScope extends InheritedWidget {
  const PetPerchScope({super.key, required this.registry, required super.child});

  final PerchRegistry registry;

  static PerchRegistry? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<PetPerchScope>()?.registry;

  @override
  bool updateShouldNotify(PetPerchScope old) => old.registry != registry;
}

Rect? _rectOf(BuildContext context, RenderBox stage, {double minSide = 0}) {
  final box = context.findRenderObject();
  if (box is! RenderBox || !box.attached || !box.hasSize || !stage.attached) return null;
  if (box.size.shortestSide < minSide) return null;
  try {
    final topLeft = box.localToGlobal(Offset.zero, ancestor: stage);
    return topLeft & box.size;
  } catch (_) {
    return null;
  }
}

class PetPerch extends StatefulWidget {
  const PetPerch({super.key, required this.kind, this.active = true, required this.child});

  final PerchKind kind;
  final bool active;
  final Widget child;

  @override
  State<PetPerch> createState() => PetPerchState();
}

class PetPerchState extends State<PetPerch> {
  final link = LayerLink();
  PerchRegistry? _registry;

  Rect? rectIn(RenderBox stage) => _rectOf(context, stage, minSide: 1);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final registry = PetPerchScope.maybeOf(context);
    if (registry == _registry) return;
    _registry?._remove(this);
    _registry = registry;
    registry?._add(this);
  }

  @override
  void didUpdateWidget(PetPerch oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.active != widget.active || oldWidget.kind != widget.kind) _registry?._changed();
  }

  @override
  void dispose() {
    _registry?._remove(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final registry = _registry;
    if (registry == null) return widget.child;
    return ValueListenableBuilder<bool>(
      valueListenable: registry.leading,
      builder: (context, leading, child) =>
          _PetLeader(link: link, active: leading, onGeometryChanged: registry.notifyGeometryChanged, child: child),
      child: widget.child,
    );
  }
}

class _PetLeader extends SingleChildRenderObjectWidget {
  const _PetLeader({required this.link, required this.active, required this.onGeometryChanged, super.child});

  final LayerLink link;
  final bool active;
  final VoidCallback onGeometryChanged;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderPetLeader(link, active, onGeometryChanged);

  @override
  void updateRenderObject(BuildContext context, _RenderPetLeader renderObject) => renderObject
    ..link = link
    ..active = active
    ..onGeometryChanged = onGeometryChanged;
}

class _RenderPetLeader extends RenderProxyBox {
  _RenderPetLeader(this._link, this._active, this.onGeometryChanged);

  LayerLink _link;
  set link(LayerLink value) {
    if (value == _link) return;
    _link = value;
    markNeedsPaint();
  }

  bool _active;
  set active(bool value) {
    if (value == _active) return;
    _active = value;
    markNeedsCompositingBitsUpdate();
    markNeedsPaint();
  }

  VoidCallback onGeometryChanged;
  Size? _lastSize;
  Offset? _lastOffset;

  @override
  bool get alwaysNeedsCompositing => _active;

  @override
  void performLayout() {
    super.performLayout();
    _link.leaderSize = size;
    if (_lastSize != size) {
      _lastSize = size;
      onGeometryChanged();
    }
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    if (_lastOffset != offset) {
      _lastOffset = offset;
      onGeometryChanged();
    }
    if (!_active) {
      layer = null;
      super.paint(context, offset);
      return;
    }
    final leader = layer;
    if (leader is LeaderLayer) {
      leader
        ..link = _link
        ..offset = offset;
    } else {
      layer = LeaderLayer(link: _link, offset: offset);
    }
    context.pushLayer(layer!, super.paint, Offset.zero);
  }
}

class PetAvoid extends StatefulWidget {
  const PetAvoid({super.key, this.active = true, required this.child});

  final bool active;
  final Widget child;

  @override
  State<PetAvoid> createState() => PetAvoidState();
}

class PetAvoidState extends State<PetAvoid> {
  PerchRegistry? _registry;

  Rect? rectIn(RenderBox stage) => _rectOf(context, stage);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final registry = PetPerchScope.maybeOf(context);
    if (registry == _registry) return;
    _registry?._avoids.remove(this);
    _registry = registry;
    registry?._avoids.add(this);
    registry?._changed();
  }

  @override
  void didUpdateWidget(PetAvoid oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.active != widget.active) _registry?._changed();
  }

  @override
  void dispose() {
    _registry?._avoids.remove(this);
    _registry?._changed();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

class PetCover extends StatefulWidget {
  const PetCover({super.key, this.active = true, required this.child});

  final bool active;
  final Widget child;

  @override
  State<PetCover> createState() => PetCoverState();
}

class PetCoverState extends State<PetCover> {
  PerchRegistry? _registry;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final registry = PetPerchScope.maybeOf(context);
    if (registry == _registry) return;
    _registry?._covers.remove(this);
    _registry = registry;
    registry?._covers.add(this);
    registry?._changed();
  }

  @override
  void didUpdateWidget(PetCover oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.active != widget.active) _registry?._changed();
  }

  @override
  void dispose() {
    _registry?._covers.remove(this);
    _registry?._changed();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
