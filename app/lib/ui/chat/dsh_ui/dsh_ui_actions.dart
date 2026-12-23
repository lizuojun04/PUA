import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../../../feel/feel.dart';
import '../../../l10n/l10n.dart';
import '../../common/app_sheet.dart';
import '../../theme/app_icons.dart';
import '../widgets/image_actions.dart' show saveImageToGallery, shareImageFile;
import '../widgets/message_actions.dart' show copyMessage;
import '../widgets/message_menu.dart' show MenuItem, MenuSheet, MenuTextPreview;
import 'dsh_ui_actions_csv.dart';
import 'dsh_ui_actions_image.dart';
import 'dsh_ui_fullscreen.dart';
import 'dsh_ui_model.dart';
import 'dsh_ui_widgets.dart' show DshUiNodeView;

enum DshUiCardAction {
  fullscreen(AppIcons.fullscreen),
  saveImage(AppIcons.save),
  shareImage(AppIcons.share),
  copyData(AppIcons.spreadsheet),
  copyText(AppIcons.copy);

  const DshUiCardAction(this.icon);
  final IconData icon;

  String get label => switch (this) {
    DshUiCardAction.fullscreen => appL10n.viewFullOpen,
    DshUiCardAction.saveImage => appL10n.viewShareSaveImage,
    DshUiCardAction.shareImage => appL10n.viewCardShareImage,
    DshUiCardAction.copyData => appL10n.viewCardCopyData,
    DshUiCardAction.copyText => appL10n.viewCardCopyText,
  };
}

Future<DshUiCardAction?> showDshUiCardMenu(
  BuildContext context, {
  required String preview,
  required List<DshUiCardAction> actions,
}) {
  Feel.press();
  return showAppSheet<DshUiCardAction>(
    context,
    isScrollControlled: true,
    builder: (sheet) => MenuSheet(
      preview: MenuTextPreview(preview),
      groups: [
        [
          for (final action in actions)
            MenuItem(icon: action.icon, label: action.label, onTap: () => Navigator.pop(sheet, action)),
        ],
      ],
    ),
  );
}

class DshUiCardActions extends StatefulWidget {
  const DshUiCardActions({super.key, required this.view, required this.child});

  final DshUiView view;
  final Widget child;

  @override
  State<DshUiCardActions> createState() => _DshUiCardActionsState();
}

class _DshUiCardActionsState extends State<DshUiCardActions> with DshUiPictureTaker {
  BuildContext? _body;

  bool _free(Offset position) {
    final box = _body?.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return false;
    final result = BoxHitTestResult();
    box.hitTest(result, position: box.globalToLocal(position));
    return !result.path.any(
      (entry) => switch (entry.target) {
        RenderPointerListener() => true,
        RenderMouseRegion(:final cursor) =>
          cursor != MouseCursor.defer && cursor != SystemMouseCursors.basic && cursor != SystemMouseCursors.text,
        TextSpan(:final recognizer) => recognizer != null,
        _ => false,
      },
    );
  }

  Future<Uint8List> _picture() {
    final view = widget.view;
    final body = _body!;
    final width = (body.findRenderObject()! as RenderBox).size.width;
    return takePicture(
      DshUiPicture(
        title: view.title,
        child: DshUiNodeView(node: view.root),
      ),
      width: width + 2 * DshUiPicture.padding,
      seeds: dshUiPictureSeeds(body),
    );
  }

  Future<void> _menu() async {
    final view = widget.view;
    final summary = dshUiSummary(view);
    final action = await showDshUiCardMenu(
      context,
      preview: summary,
      actions: const [DshUiCardAction.saveImage, DshUiCardAction.shareImage, DshUiCardAction.copyText],
    );
    if (!mounted || action == null) return;
    switch (action) {
      case DshUiCardAction.saveImage:
        await saveImageToGallery(context, _picture, name: view.title);
      case DshUiCardAction.shareImage:
        await shareImageFile(context, _picture, name: view.title);
      case DshUiCardAction.copyText:
        await copyMessage(context, summary);
      case DshUiCardAction.fullscreen || DshUiCardAction.copyData:
        break;
    }
  }

  @override
  Widget build(BuildContext context) => _ShownCard(
    view: widget.view,
    child: withPictures(
      RawGestureDetector(
        behavior: HitTestBehavior.translucent,
        excludeFromSemantics: true,
        gestures: {
          _RestingPress: GestureRecognizerFactoryWithHandlers<_RestingPress>(
            () => _RestingPress(debugOwner: this),
            (press) => press
              ..allows = _free
              ..onLongPress = _menu,
          ),
        },
        child: Builder(
          builder: (context) {
            _body = context;
            return widget.child;
          },
        ),
      ),
    ),
  );
}

class _ShownCard extends InheritedWidget {
  const _ShownCard({required this.view, required super.child});

  final DshUiView view;

  static DshUiView? of(BuildContext context) => context.getInheritedWidgetOfExactType<_ShownCard>()?.view;

  @override
  bool updateShouldNotify(_ShownCard old) => false;
}

class _RestingPress extends LongPressGestureRecognizer {
  _RestingPress({super.debugOwner});

  bool Function(Offset position) allows = _always;

  static bool _always(Offset _) => true;

  @override
  bool isPointerAllowed(PointerDownEvent event) => super.isPointerAllowed(event) && allows(event.position);
}

class DshUiPieceActions extends StatefulWidget {
  const DshUiPieceActions({super.key, required this.node, required this.child});

  final DshUiNode node;
  final Widget child;

  @override
  State<DshUiPieceActions> createState() => _DshUiPieceActionsState();
}

class _DshUiPieceActionsState extends State<DshUiPieceActions> with DshUiPictureTaker {
  Future<Uint8List> _picture(String? title) {
    final width = (context.findRenderObject()! as RenderBox).size.width + dshUiSidewaysOverflow(context);
    return takePicture(
      DshUiPicture(title: title, child: widget.child),
      width: width + 2 * DshUiPicture.padding,
    );
  }

  Future<void> _menu() async {
    final node = widget.node;
    final card = _ShownCard.of(context);
    final title = card?.title;
    final csv = dshUiCsv(node);
    final summary = card == null ? null : dshUiSummary(card);
    final action = await showDshUiCardMenu(
      context,
      preview: summary ?? dshUiSummary(DshUiView(root: node)),
      actions: [
        if (dshUiExpands(node)) DshUiCardAction.fullscreen,
        DshUiCardAction.saveImage,
        DshUiCardAction.shareImage,
        if (csv != null) DshUiCardAction.copyData,
        if (summary != null) DshUiCardAction.copyText,
      ],
    );
    if (!mounted || action == null) return;
    switch (action) {
      case DshUiCardAction.fullscreen:
        await dshUiOpenFullscreen(context, node, title: title);
      case DshUiCardAction.saveImage:
        await saveImageToGallery(context, () => _picture(title), name: title);
      case DshUiCardAction.shareImage:
        await shareImageFile(context, () => _picture(title), name: title);
      case DshUiCardAction.copyData:
        await copyMessage(context, csv!);
      case DshUiCardAction.copyText:
        await copyMessage(context, summary!);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (DshUiPictureScope.drawing(context)) return widget.child;
    final card = _ShownCard.of(context);
    return withPictures(
      RawGestureDetector(
        excludeFromSemantics: true,
        gestures: {
          LongPressGestureRecognizer: GestureRecognizerFactoryWithHandlers<LongPressGestureRecognizer>(
            () => LongPressGestureRecognizer(debugOwner: this),
            (press) => press.onLongPress = _menu,
          ),
        },
        child: card == null ? widget.child : DshUiExpandable(node: widget.node, title: card.title, child: widget.child),
      ),
    );
  }
}
