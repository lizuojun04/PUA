import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../common/expand_reveal.dart';
import '../../pets/pet_perch.dart';
import '../../theme/theme.dart';

abstract final class DockMetrics {
  static const height = 36.0;

  static const radius = height / 2;

  static const glyph = 20.0;

  static const edge = (height - glyph) / 2;

  static const textStart = 40.0;

  static const glyphGap = textStart - edge - glyph;

  static const trailingGap = 10.0;

  static const gap = 6.0;

  static const shape = BorderRadius.all(Radius.circular(radius));
}

class DockGlyph extends StatelessWidget {
  const DockGlyph({super.key, required this.child});

  DockGlyph.icon(IconData icon, {Key? key, required Color color})
    : this(
        key: key,
        child: Icon(icon, size: iconSize, color: color),
      );

  static const iconSize = 18.0;

  final Widget child;

  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: DockMetrics.glyph,
    child: Center(child: child),
  );
}

class DockRow extends StatelessWidget {
  const DockRow({super.key, required this.leading, required this.content, this.accessory, this.trailing});

  final Widget leading;
  final Widget content;

  final Widget? accessory;

  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: DockMetrics.height),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: DockMetrics.edge),
        child: Row(
          children: [
            leading,
            const SizedBox(width: DockMetrics.glyphGap),
            Expanded(child: content),
            if (accessory != null) ...[const SizedBox(width: DockMetrics.trailingGap), accessory!],
            if (trailing != null) ...[
              const SizedBox(width: DockMetrics.trailingGap),
              trailing!,
            ] else
              const SizedBox(width: DockMetrics.edge),
          ],
        ),
      ),
    );
  }
}

abstract final class DockText {
  static TextStyle title(BuildContext context, {Color? color}) {
    final theme = Theme.of(context);
    return theme.textTheme.labelMedium!.copyWith(color: color ?? theme.colorScheme.onSurface, height: 1.3);
  }

  static TextStyle detail(BuildContext context, {Color? color}) {
    final theme = Theme.of(context);
    return theme.textTheme.bodySmall!.copyWith(color: color ?? theme.colorScheme.onSurfaceVariant, height: 1.3);
  }
}

class DockProgressLine extends StatelessWidget {
  const DockProgressLine({super.key, required this.fraction, this.width = 28});

  final double fraction;
  final double width;

  static const thickness = 3.0;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final dsh = DshColors.of(context);
    final target = fraction.clamp(0.0, 1.0);
    return TweenAnimationBuilder<double>(
      tween: Tween(end: target),
      duration: AppMotion.of(context, AppMotion.standard),
      curve: AppMotion.std,
      builder: (context, value, _) => Container(
        width: width,
        height: thickness,
        alignment: Alignment.centerLeft,
        decoration: ShapeDecoration(color: colors.onSurface.withValues(alpha: 0.10), shape: const StadiumBorder()),
        child: FractionallySizedBox(
          widthFactor: value,
          child: DecoratedBox(
            decoration: ShapeDecoration(
              color: target >= 1 ? dsh.success : colors.primary,
              shape: const StadiumBorder(),
            ),
            child: const SizedBox(height: thickness),
          ),
        ),
      ),
    );
  }
}

class DockCardParentData extends ContainerBoxParentData<RenderBox> {
  _RenderPeekPaint? _face;
  double? _peekHeight;

  Path? _cover;
  Path? get cover => _cover;
  set cover(Path? value) {
    if (identical(_cover, value)) return;
    _cover = value;
    _face?._outline = null;
    _face?.markNeedsPaint();
  }

  bool get isPeek => _face != null && (_peekHeight ?? 0) > 0;

  Path cardOutline(Size slot) {
    final finish = _face?.material.finish;
    final height = isPeek ? DockMetrics.height : slot.height - DockMetrics.gap;
    final bounds = Rect.fromLTWH(0, 0, slot.width, height);
    return (finish?.shape ?? const StadiumBorder()).getOuterPath(bounds, textDirection: finish?.direction);
  }

  set peekHeight(double? value) {
    if (_peekHeight == value) return;
    _peekHeight = value;
    _face?.markNeedsPaint();
  }

  ({Path path, ImageFilterConfig filter, BackdropKey? key})? get peekBackdrop {
    final face = _face;
    final height = _peekHeight;
    if (face == null || height == null || height <= 0) return null;
    final filter = face.material.finish.filter;
    if (filter == null) return null;
    RenderObject child = face;
    while (child.parentData != this) {
      final parent = child.parent;
      if (parent == null || !parent.paintsChild(child)) return null;
      child = parent;
    }
    return (path: face.outline(height), filter: filter, key: face.material.key);
  }
}

class DockCardFace extends StatelessWidget {
  const DockCardFace({super.key, this.stadium = false, required this.child});

  final bool stadium;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final finish = GlassSurface(
      tier: GlassTier.chrome,
      borderRadius: DockMetrics.shape,
      stadium: stadium,
      grouped: true,
    ).resolveFinish(context);
    return _PeekPaint(material: (finish: finish, key: BackdropGroup.of(context)?.backdropKey), child: child);
  }
}

typedef _PeekMaterial = ({GlassFinish finish, BackdropKey? key});

class _PeekPaint extends SingleChildRenderObjectWidget {
  const _PeekPaint({required this.material, required super.child});

  final _PeekMaterial material;

  @override
  _RenderPeekPaint createRenderObject(BuildContext context) => _RenderPeekPaint(material);

  @override
  void updateRenderObject(BuildContext context, _RenderPeekPaint renderObject) => renderObject.material = material;
}

class _RenderPeekPaint extends RenderProxyBox {
  _RenderPeekPaint(this._material);

  _PeekMaterial _material;
  _PeekMaterial get material => _material;
  set material(_PeekMaterial value) {
    if (value == _material) return;
    final old = _material.finish;
    final finish = value.finish;
    _material = value;
    if (old.shape != finish.shape || old.direction != finish.direction) {
      _outline = null;
      _deck?.markNeedsLayout();
    }
    if (_slot?._peekHeight == null) return;
    if (old != finish) markNeedsPaint();
    _deck?.markNeedsPaint();
  }

  DockCardParentData? _slot;
  RenderObject? _deck;

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    for (var node = parent; node != null; node = node.parent) {
      final data = node.parentData;
      if (data is! DockCardParentData) continue;
      _slot = data;
      _deck = node.parent;
      data._face = this;
      break;
    }
  }

  @override
  void detach() {
    _slot?._face = null;
    _slot = null;
    _deck = null;
    super.detach();
  }

  Path? _outline;
  Size? _paintSize;
  double _height = 0;

  Size get _shellSize => _slot?.cover == null ? size : Size(size.width, DockMetrics.height);

  Path outline(double height) {
    if (_outline != null && _paintSize == size && _height == height) return _outline!;
    _paintSize = size;
    _height = height;
    final finish = material.finish;
    final cover = _slot?.cover;
    final face = finish.shape.getOuterPath(Offset.zero & _shellSize, textDirection: finish.direction);
    return _outline = cover == null
        ? Path.combine(PathOperation.intersect, face, Path()..addRect(Rect.fromLTWH(0, 0, size.width, height)))
        : Path.combine(PathOperation.difference, face, cover);
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final height = _slot?._peekHeight;
    if (height == null) {
      super.paint(context, offset);
      return;
    }
    final finish = material.finish;
    final canvas = context.canvas;
    canvas.save();
    canvas.translate(offset.dx, offset.dy);
    if (_slot?.cover case final cover?) {
      canvas.clipPath(
        Path()
          ..fillType = PathFillType.evenOdd
          ..addRect(canvas.getLocalClipBounds())
          ..addPath(cover, Offset.zero),
      );
    }
    finish.shadow?.paint(canvas, _shellSize);
    canvas.drawPath(outline(height), Paint()..color = finish.fill);
    finish.edge.paint(canvas, _shellSize);
    canvas.restore();
  }
}

class DockSlot extends ConsumerStatefulWidget {
  const DockSlot({super.key, this.child});

  final Widget? child;

  @override
  ConsumerState<DockSlot> createState() => _DockSlotState();
}

class _DockSlotState extends ConsumerState<DockSlot> {
  Widget? _last;

  @override
  Widget build(BuildContext context) {
    final child = widget.child;
    if (child != null) _last = child;
    final last = _last;
    if (last == null) return const SizedBox(width: double.infinity);
    return ExpandReveal(
      open: child != null,
      clipWhenOpen: false,
      duration: AppMotion.standard,
      curve: AppMotion.std,
      child: Padding(
        padding: const EdgeInsets.only(bottom: DockMetrics.gap),
        child: PetPerch(
          kind: PerchKind.dock,
          active: child != null,
          child: DockCardFace(child: last),
        ),
      ),
    );
  }
}
