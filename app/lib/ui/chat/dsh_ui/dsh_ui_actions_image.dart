import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../../../state/app_info.dart';
import '../../theme/theme.dart';
import 'dsh_ui_style.dart';

class DshUiPictureScope extends InheritedWidget {
  const DshUiPictureScope({super.key, this.seeds = const {}, required super.child});

  final Map<String, Object?> seeds;

  static bool drawing(BuildContext context) => context.getInheritedWidgetOfExactType<DshUiPictureScope>() != null;

  static Object? seedOf(BuildContext context, String key) =>
      context.getInheritedWidgetOfExactType<DshUiPictureScope>()?.seeds[key];

  @override
  bool updateShouldNotify(DshUiPictureScope old) => false;
}

abstract interface class DshUiPictureSeed {
  String get pictureKey;

  Object? get pictureSeed;
}

Map<String, Object?> dshUiPictureSeeds(BuildContext context) {
  final seeds = <String, Object?>{};
  void visit(Element element) {
    if (element case StatefulElement(:final DshUiPictureSeed state)) seeds[state.pictureKey] = state.pictureSeed;
    element.visitChildren(visit);
  }

  context.visitChildElements(visit);
  return seeds;
}

double dshUiPictureRatio(Size size) => math.min(3, _maxPixels / math.max(size.width, size.height));

const _maxPixels = 4096.0;

class DshUiPicture extends StatelessWidget {
  const DshUiPicture({super.key, required this.child, this.title, this.footer = AppInfo.name});

  final Widget child;
  final String? title;

  final String? footer;

  static const padding = 20.0;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final footer = this.footer;
    return ColoredBox(
      color: context.dshUiCardSurface,
      child: Padding(
        padding: const EdgeInsets.all(padding),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (title case final title?) ...[
              Text(title, style: theme.textTheme.titleMedium?.copyWith(color: theme.colorScheme.onSurface)),
              const SizedBox(height: 12),
            ],
            child,
            if (footer != null) ...[
              const SizedBox(height: 16),
              Text(
                footer,
                textAlign: TextAlign.end,
                style: theme.textTheme.labelSmall?.copyWith(color: DshColors.of(context).textTertiary),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

double dshUiSidewaysOverflow(BuildContext context) {
  var extra = 0.0;
  void visit(Element element) {
    if (element case StatefulElement(:final ScrollableState state)
        when state.position.axis == Axis.horizontal && state.position.hasContentDimensions) {
      extra = math.max(extra, state.position.maxScrollExtent);
    }
    element.visitChildren(visit);
  }

  context.visitChildElements(visit);
  return extra;
}

mixin DshUiPictureTaker<T extends StatefulWidget> on State<T> {
  final _portal = OverlayPortalController();
  ({GlobalKey key, Widget picture, double width, Map<String, Object?> seeds})? _shot;

  Future<void> _queue = Future.value();

  Widget withPictures(Widget child) =>
      OverlayPortal(controller: _portal, overlayChildBuilder: _offscreen, child: child);

  Widget _offscreen(BuildContext context) {
    final shot = _shot!;
    final media = MediaQuery.of(context);
    return Positioned(
      left: media.size.width,
      top: 0,
      width: shot.width,
      child: IgnorePointer(
        child: ExcludeSemantics(
          child: MediaQuery(
            data: media.copyWith(disableAnimations: true),
            child: DshUiPictureScope(
              seeds: shot.seeds,
              child: RepaintBoundary(key: shot.key, child: shot.picture),
            ),
          ),
        ),
      ),
    );
  }

  Future<Uint8List> takePicture(Widget picture, {required double width, Map<String, Object?> seeds = const {}}) {
    final taken = _queue.then((_) => _take(picture, width, seeds));
    _queue = taken.then<void>((_) {}, onError: (_) {});
    return taken;
  }

  Future<Uint8List> _take(Widget picture, double width, Map<String, Object?> seeds) async {
    if (!mounted || Overlay.maybeOf(context) == null) throw StateError('nowhere to draw the picture');
    final key = GlobalKey();
    setState(() => _shot = (key: key, picture: picture, width: width, seeds: seeds));
    _portal.show();
    try {
      await WidgetsBinding.instance.endOfFrame;
      final boundary = key.currentContext?.findRenderObject();
      if (boundary is! RenderRepaintBoundary) throw StateError('the picture was not drawn');
      final image = await boundary.toImage(pixelRatio: dshUiPictureRatio(boundary.size));
      try {
        final png = await image.toByteData(format: ui.ImageByteFormat.png);
        if (png == null) throw StateError('PNG encoding failed');
        return png.buffer.asUint8List();
      } finally {
        image.dispose();
      }
    } finally {
      if (mounted) {
        _portal.hide();
        setState(() => _shot = null);
      }
    }
  }
}
