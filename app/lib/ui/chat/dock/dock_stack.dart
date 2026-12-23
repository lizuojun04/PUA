import 'dart:math' as math;

import 'package:flutter/foundation.dart' show listEquals, precisionErrorTolerance;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../feel/feel.dart';
import '../../../l10n/l10n.dart';
import '../../theme/app_icons.dart';
import '../../theme/theme.dart';
import 'dock_pill.dart';

class DockFoldController extends Notifier<bool> {
  static const key = 'chat_dock_folded';

  late Future<void> _loaded;

  @override
  bool build() {
    _loaded = _load();
    return true;
  }

  Future<void> _load() async {
    try {
      final stored = (await SharedPreferences.getInstance()).getBool(key);
      if (stored != null && ref.mounted) state = stored;
    } catch (_) {
    }
  }

  Future<void> set(bool folded) async {
    await _loaded;
    if (!ref.mounted) return;
    state = folded;
    try {
      await (await SharedPreferences.getInstance()).setBool(key, folded);
    } catch (_) {
    }
  }
}

final dockFoldedProvider = NotifierProvider<DockFoldController, bool>(DockFoldController.new);

abstract final class DockStackMetrics {
  static const peek = 6.0;

  static const peeks = 2;

  static const shrink = 0.05;

  static const fade = 0.18;

  static const accessoryGap = 8.0;

  static const foldSize = DockMetrics.height;

  static const turnDistance = 48.0;

  static const turnVelocity = 300.0;
}

class DockStack extends ConsumerStatefulWidget {
  const DockStack({super.key, required this.cards, this.accessory});

  final List<Widget> cards;
  final Widget? accessory;

  @override
  ConsumerState<DockStack> createState() => _DockStackState();
}

class _DockStackState extends ConsumerState<DockStack> with TickerProviderStateMixin {
  late final AnimationController _spread = AnimationController(
    vsync: this,
    value: ref.read(dockFoldedProvider) ? 0 : 1,
  );
  late final CurvedAnimation _curve = CurvedAnimation(parent: _spread, curve: AppMotion.glide);

  late final AnimationController _turn = AnimationController.unbounded(vsync: this);
  double _swipeFrom = 0;

  List<int> _shown = const [];

  @override
  void dispose() {
    _curve.dispose();
    _spread.dispose();
    _turn.dispose();
    super.dispose();
  }

  void _onShown(List<int> shown) {
    if (!mounted || listEquals(shown, _shown)) return;
    setState(() => _shown = shown);
    _turn.value = 0;
  }

  void _fold(bool folded) => ref.read(dockFoldedProvider.notifier).set(folded);

  void _swipeStart(DragStartDetails _) {
    _turn.stop();
    _swipeFrom = _turn.value.roundToDouble();
  }

  void _swipe(DragUpdateDetails details) {
    final next = _turn.value + details.primaryDelta! / DockStackMetrics.turnDistance;
    _turn.value = next.clamp(_swipeFrom - 1, _swipeFrom + 1);
  }

  void _swipeEnd(DragEndDetails details) {
    final v = details.primaryVelocity ?? 0;
    final moved = _turn.value - _swipeFrom;
    final target = v > DockStackMetrics.turnVelocity || moved > 0.35
        ? _swipeFrom + 1
        : v < -DockStackMetrics.turnVelocity || moved < -0.35
        ? _swipeFrom - 1
        : _swipeFrom;
    if (target != _swipeFrom) Feel.tick();
    _turnTo(target);
  }

  void _turnTo(double target) => _turn.animateTo(
    target,
    duration: AppMotion.of(context, AppMotion.standard),
    curve: AppMotion.glide,
  );

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final deck = _shown.length >= 2;
    final preference = ref.watch(dockFoldedProvider);
    final folded = deck && preference;
    _spread.duration = AppMotion.of(context, AppMotion.emphasized);
    if (preference && _spread.status != AnimationStatus.reverse && _spread.value > 0) {
      _spread.reverse();
    } else if (!preference && _spread.status != AnimationStatus.forward && _spread.value < 1) {
      _spread.forward();
    }
    final accessory = widget.accessory;
    final layout = AnimatedBuilder(
      animation: Listenable.merge([_curve, _turn]),
      builder: (context, _) => _DockStackLayout(
        spread: _curve.value,
        turn: _turn.value,
        hasAccessory: accessory != null,
        onShown: _onShown,
        children: [
          for (final card in widget.cards)
            IgnorePointer(
              ignoring: folded,
              child: ExcludeSemantics(excluding: folded, child: card),
            ),
          ?accessory,
          ExcludeSemantics(
            excluding: !deck || folded,
            child: _FoldButton(onTap: () => _fold(true)),
          ),
        ],
      ),
    );
    return Semantics(
      button: folded ? true : null,
      label: folded ? l10n.chatDockFolded(_shown.length) : null,
      onTapHint: folded ? l10n.chatDockSpread : null,
      onTap: folded ? () => _fold(false) : null,
      customSemanticsActions: folded
          ? {
              CustomSemanticsAction(label: l10n.chatDockNext): () => _turnTo(_turn.value.roundToDouble() + 1),
              CustomSemanticsAction(label: l10n.chatDockPrevious): () => _turnTo(_turn.value.roundToDouble() - 1),
            }
          : null,
      child: GestureDetector(
        behavior: folded ? HitTestBehavior.opaque : HitTestBehavior.deferToChild,
        onTap: folded ? () => _fold(false) : null,
        onVerticalDragStart: folded ? _swipeStart : null,
        onVerticalDragUpdate: folded ? _swipe : null,
        onVerticalDragEnd: folded ? _swipeEnd : null,
        child: layout,
      ),
    );
  }
}

class _FoldButton extends StatelessWidget {
  const _FoldButton({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      label: context.l10n.chatDockFold,
      excludeSemantics: true,
      onTap: onTap,
      child: GlassSurface(
        key: const ValueKey('dock-fold'),
        tier: GlassTier.chrome,
        stadium: true,
        grouped: true,
        onTap: onTap,
        child: SizedBox.square(
          dimension: DockStackMetrics.foldSize,
          child: Icon(AppIcons.foldTurns, size: DockGlyph.iconSize, color: colors.onSurfaceVariant),
        ),
      ),
    );
  }
}

class _DockStackLayout extends MultiChildRenderObjectWidget {
  const _DockStackLayout({
    required this.spread,
    required this.turn,
    required this.hasAccessory,
    required this.onShown,
    required super.children,
  });

  final double spread;
  final double turn;
  final bool hasAccessory;
  final ValueChanged<List<int>> onShown;

  @override
  RenderDockStack createRenderObject(BuildContext context) =>
      RenderDockStack(spread: spread, turn: turn, hasAccessory: hasAccessory, onShown: onShown);

  @override
  void updateRenderObject(BuildContext context, RenderDockStack renderObject) {
    renderObject
      ..spread = spread
      ..turn = turn
      ..hasAccessory = hasAccessory
      ..onShown = onShown;
  }
}

class DockStackParentData extends DockCardParentData {
  double scale = 1;
  double opacity = 1;

  double? clipHeight;

  double? depth;

  final clipHandle = LayerHandle<ClipRectLayer>();
  final transformHandle = LayerHandle<TransformLayer>();
  final opacityHandle = LayerHandle<OpacityLayer>();

  Matrix4 transformFor(Size size) {
    final o = offset;
    if (scale == 1) return Matrix4.translationValues(o.dx, o.dy, 0);
    final cx = size.width / 2;
    return Matrix4.translationValues(o.dx + cx * (1 - scale), o.dy, 0)..scaleByDouble(scale, scale, 1, 1);
  }
}

typedef _Place = ({double y, double scale, double opacity, double clip, double depth});

class RenderDockStack extends RenderBox
    with ContainerRenderObjectMixin<RenderBox, DockStackParentData>, RenderBoxContainerDefaultsMixin<RenderBox, DockStackParentData> {
  RenderDockStack({required this._spread, required this._turn, required this._hasAccessory, required this.onShown});

  double get spread => _spread;
  double _spread;
  set spread(double value) {
    if (value == _spread) return;
    _spread = value;
    markNeedsLayout();
  }

  double get turn => _turn;
  double _turn;
  set turn(double value) {
    if (value == _turn) return;
    _turn = value;
    markNeedsLayout();
  }

  bool get hasAccessory => _hasAccessory;
  bool _hasAccessory;
  set hasAccessory(bool value) {
    if (value == _hasAccessory) return;
    _hasAccessory = value;
    markNeedsLayout();
  }

  ValueChanged<List<int>> onShown;
  List<int>? _reported;

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! DockStackParentData) child.parentData = DockStackParentData();
  }

  @override
  bool get isRepaintBoundary => false;

  List<RenderBox> get _children {
    final all = <RenderBox>[];
    var child = firstChild;
    while (child != null) {
      all.add(child);
      child = childAfter(child);
    }
    return all;
  }

  static List<int> order(List<int> shown, int turns) {
    final n = shown.length;
    if (n == 0) return const [];
    final lowestFirst = shown.reversed.toList();
    return [for (var j = 0; j < n; j++) lowestFirst[(j + turns) % n]];
  }

  @override
  void performLayout() {
    final width = constraints.maxWidth;
    final all = _children;
    final fold = all.isNotEmpty ? all.removeLast() : null;
    final accessory = hasAccessory && all.isNotEmpty ? all.removeLast() : null;
    final cards = all;
    for (final card in cards) {
      final probeWidth = card.hasSize ? card.size.width.clamp(0.0, width) : width;
      card.layout(BoxConstraints.tightFor(width: probeWidth), parentUsesSize: true);
    }
    final shown = [
      for (final (i, card) in cards.indexed)
        if (card.size.height > 0.5) i,
    ];
    final t = spread;
    final whole = turn.floor();
    final f = turn - whole;
    final from = order(shown, whole);
    final to = order(shown, whole + 1);
    final spreadFront = shown.lastOrNull;
    final spreadTop = shown.firstOrNull;
    final folding = shown.length >= 2 ? t : 0.0;

    Size? side;
    var accessoryRoom = 0.0;
    if (accessory != null) {
      accessory.layout(BoxConstraints(maxWidth: width / 2), parentUsesSize: true);
      side = accessory.size;
      accessoryRoom = side.width + DockStackMetrics.accessoryGap;
    }
    var foldRoom = 0.0;
    if (fold != null) {
      fold.layout(const BoxConstraints(), parentUsesSize: true);
      foldRoom = fold.size.width + DockStackMetrics.accessoryGap;
    }
    for (final i in shown) {
      final front = (from.first == i ? 1 - f : 0.0) + (to.first == i ? f : 0.0);
      final beside = front + ((i == spreadFront ? 1.0 : 0.0) - front) * t;
      final room = accessoryRoom * beside + (i == spreadTop ? foldRoom * folding : 0);
      cards[i].layout(BoxConstraints.tightFor(width: (width - room).clamp(0.0, width)), parentUsesSize: true);
    }
    double height(int i) => cards[i].size.height;

    final spreadY = <double>[];
    var y = 0.0;
    for (final card in cards) {
      spreadY.add(y);
      y += card.size.height;
    }
    final spreadHeight = y;

    final a = _fold(from, height);
    final b = _fold(to, height);
    double mix(double x, double z, double by) => x + (z - x) * by;
    final foldedHeight = mix(a.height, b.height, f);
    final deckHeight = mix(foldedHeight, spreadHeight, t);
    for (final (i, card) in cards.indexed) {
      final data = card.parentData! as DockStackParentData;
      final pa = a.places[i];
      final pb = b.places[i];
      if (pa == null || pb == null) {
        data
          ..offset = Offset(0, spreadY[i])
          ..scale = 1
          ..opacity = 1
          ..clipHeight = null
          ..depth = null
          ..peekHeight = null
          ..cover = null;
        continue;
      }
      final clip = mix(mix(pa.clip, pb.clip, f), height(i), t);
      data
        ..offset = Offset(0, mix(mix(pa.y, pb.y, f), spreadY[i], t))
        ..scale = mix(mix(pa.scale, pb.scale, f), 1, t)
        ..opacity = mix(mix(pa.opacity, pb.opacity, f), 1, t)
        ..clipHeight = clip >= height(i) - 0.01 ? null : clip
        ..depth = mix(pa.depth, pb.depth, f);
      data.peekHeight = clip * data.scale <= DockStackMetrics.peek + precisionErrorTolerance ? data.clipHeight : null;
    }
    if (accessory != null && side != null) {
      final data = accessory.parentData! as DockStackParentData;
      final top = spreadFront == null
          ? 0.0
          : mix(mix(a.frontTop, b.frontTop, f), spreadY[spreadFront], t);
      final visible = (deckHeight - top).clamp(0.0, side.height);
      data
        ..offset = Offset(width - side.width, top)
        ..scale = 1
        ..opacity = mix(mix(a.frontWeight, b.frontWeight, f), spreadFront == null ? 0 : _weight(height(spreadFront)), t)
        ..clipHeight = visible < side.height ? visible : null
        ..depth = spreadFront == null ? null : -1;
    }

    if (fold != null) {
      final data = fold.parentData! as DockStackParentData;
      data
        ..offset = Offset(
          width - fold.size.width,
          spreadTop == null ? 0 : (cards[spreadTop].parentData! as DockStackParentData).offset.dy,
        )
        ..scale = 1
        ..opacity = folding
        ..clipHeight = null
        ..depth = folding > 0 ? -2 : null;
    }

    _cutOutFront(cards, from, accessory);
    size = constraints.constrain(Size(width, deckHeight));
    if (!listEquals(_reported, shown)) {
      _reported = shown;
      SchedulerBinding.instance.addPostFrameCallback((_) {
        if (attached) onShown(shown);
      });
    }
  }

  void _cutOutFront(List<RenderBox> cards, List<int> order, RenderBox? accessory) {
    final chip = accessory?.parentData as DockStackParentData?;
    final folded = spread == 0 && turn == turn.roundToDouble();
    Path? covered;
    for (final (index, i) in order.indexed) {
      final card = cards[i];
      final data = card.parentData! as DockStackParentData;
      if (!folded ||
          accessory == null ||
          chip == null ||
          chip.opacity < 1 ||
          accessory.size.isEmpty ||
          !data.isPeek ||
          index == 0 ||
          card.size.height < DockMetrics.height + DockMetrics.gap) {
        data.cover = null;
        continue;
      }
      final nearer = cards[order[index - 1]];
      final front = nearer.parentData! as DockStackParentData;
      final outline = front.cardOutline(nearer.size).transform(front.transformFor(nearer.size).storage);
      covered = Path.combine(
        PathOperation.union,
        covered ?? const StadiumBorder().getOuterPath(chip.offset & accessory.size),
        outline,
      );
      data.cover = covered.transform(Matrix4.inverted(data.transformFor(card.size)).storage);
    }
  }

  static double _weight(double height) => (height / (DockMetrics.height + DockMetrics.gap)).clamp(0.0, 1.0);

  static ({Map<int, _Place> places, double height, double frontTop, double frontWeight}) _fold(
    List<int> order,
    double Function(int) height,
  ) {
    if (order.isEmpty) return (places: const {}, height: 0, frontTop: 0, frontWeight: 0);
    const bar = DockMetrics.height + DockMetrics.gap;
    final front = order.first;
    final behind = order.skip(1).toList();
    final frontWeight = _weight(height(front));
    final rises = <double>[];
    var rise = 0.0;
    for (final (k, i) in behind.indexed) {
      if (k < DockStackMetrics.peeks) rise += DockStackMetrics.peek * _weight(height(i)) * frontWeight;
      rises.add(rise);
    }
    var base = height(front);
    for (final i in behind) {
      final h = height(i).clamp(0.0, bar);
      if (h > base) base = h;
    }
    final deckHeight = rise + base;
    final frontTop = deckHeight - height(front);
    final places = <int, _Place>{
      front: (y: frontTop, scale: 1.0, opacity: 1.0, clip: height(front), depth: 0.0),
    };
    for (final (k, i) in behind.indexed) {
      final step = (k + 1).clamp(0, DockStackMetrics.peeks) * frontWeight;
      final cardY = rise - rises[k];
      final scale = 1 - DockStackMetrics.shrink * step;
      final nextTop = k == 0 ? frontTop : rise - rises[k - 1];
      places[i] = (
        y: cardY,
        scale: scale,
        opacity: k >= DockStackMetrics.peeks ? 1 - frontWeight : 1 - DockStackMetrics.fade * step,
        clip: ((nextTop - cardY) / scale).clamp(0.0, height(i)),
        depth: k + 1.0,
      );
    }
    return (places: places, height: deckHeight, frontTop: frontTop, frontWeight: frontWeight);
  }

  List<RenderBox> get _paintOrder {
    final drawn = [
      for (final child in _children)
        if ((child.parentData! as DockStackParentData).depth != null) child,
    ];
    double depth(RenderBox c) => (c.parentData! as DockStackParentData).depth!;
    drawn.sort((a, b) => depth(b).compareTo(depth(a)));
    return drawn;
  }

  final _peekClip = LayerHandle<ClipPathLayer>();
  final _peekFilter = LayerHandle<BackdropFilterLayer>();

  void _paintPeekBackdrop(PaintingContext context, Offset offset, List<RenderBox> cards) {
    Path? mask;
    ImageFilterConfig? filter;
    BackdropKey? key;
    for (final child in cards) {
      final data = child.parentData! as DockStackParentData;
      if (data.opacity <= 0 || data.clipHeight == null) continue;
      final backdrop = data.peekBackdrop;
      if (backdrop == null) continue;
      filter = backdrop.filter;
      key = backdrop.key;
      (mask ??= Path()).addPath(backdrop.path, Offset.zero, matrix4: data.transformFor(child.size).storage);
    }
    if (mask == null || filter == null) {
      _peekClip.layer = null;
      _peekFilter.layer = null;
      return;
    }
    final bounds = mask.getBounds();
    final bottom = math.max(bounds.top + DockMetrics.height, size.height - DockMetrics.gap);
    final sample = Rect.fromLTRB(bounds.left, bounds.top, bounds.right, bottom);
    final layer = _peekFilter.layer ??= BackdropFilterLayer();
    layer
      ..filter = filter.resolve(ImageFilterContext(bounds: sample.shift(offset)))
      ..backdropKey = key;
    _peekClip.layer = context.pushClipPath(
      true,
      offset,
      bounds,
      mask,
      (context, _) => context.addLayer(layer),
      oldLayer: _peekClip.layer,
    );
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final cards = _paintOrder;
    _paintPeekBackdrop(context, offset, cards);
    for (final child in cards) {
      final data = child.parentData! as DockStackParentData;
      void draw(PaintingContext context, Offset offset) {
        if (data.opacity >= 1) {
          data.opacityHandle.layer = null;
          context.paintChild(child, offset);
        } else if (data.opacity > 0) {
          data.opacityHandle.layer = context.pushOpacity(
            offset,
            (data.opacity * 255).round(),
            (context, offset) => context.paintChild(child, offset),
            oldLayer: data.opacityHandle.layer,
          );
        }
      }

      void place(PaintingContext context, Offset offset) {
        data.transformHandle.layer = context.pushTransform(
          needsCompositing,
          offset,
          data.transformFor(child.size),
          draw,
          oldLayer: data.transformHandle.layer,
        );
      }

      final clip = data.cover == null ? data.clipHeight : null;
      if (clip == null) {
        data.clipHandle.layer = null;
        place(context, offset);
      } else {
        final o = data.offset;
        data.clipHandle.layer = context.pushClipRect(
          needsCompositing,
          offset,
          Rect.fromLTRB(-size.width, o.dy - size.height, size.width * 2, o.dy + clip * data.scale),
          place,
          oldLayer: data.clipHandle.layer,
        );
      }
    }
  }

  @override
  void applyPaintTransform(RenderBox child, Matrix4 transform) {
    final data = child.parentData! as DockStackParentData;
    transform.multiply(data.transformFor(child.size));
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) {
    for (final child in _paintOrder.reversed) {
      final data = child.parentData! as DockStackParentData;
      if (data.opacity <= 0) continue;
      final hit = result.addWithPaintTransform(
        transform: data.transformFor(child.size),
        position: position,
        hitTest: (result, position) => child.hitTest(result, position: position),
      );
      if (hit) return true;
    }
    return false;
  }

  @override
  void detach() {
    _peekClip.layer = null;
    _peekFilter.layer = null;
    for (final child in _children) {
      final data = child.parentData! as DockStackParentData;
      data.clipHandle.layer = null;
      data.transformHandle.layer = null;
      data.opacityHandle.layer = null;
    }
    super.detach();
  }
}
