import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:share_plus/share_plus.dart';

import '../../../feel/feel.dart';
import '../../../l10n/l10n.dart';
import '../../../media/gallery.dart';
import '../../common/brief_notice.dart';
import '../../common/fluid_bits.dart';
import '../../shell/page_frame.dart' show GlassIconButton;
import '../../theme/app_icons.dart';
import '../../theme/theme.dart';
import 'message_menu.dart';

typedef ImageBytes = Future<Uint8List> Function();

String gallerySaveErrorText(String code) => switch (code) {
  'permission' => wordsForIos ? appL10n.iosPhotosDenied : appL10n.chatImageStorageDenied,
  'unsupported' => appL10n.chatImageCannotSave,
  'download' => appL10n.chatImageDownloadFailed,
  _ => appL10n.chatImageSaveFailed,
};

Future<bool> saveImageToGallery(BuildContext context, ImageBytes load, {String? name}) async {
  final l10n = context.l10n;
  final messenger = ScaffoldMessenger.maybeOf(context);
  final media = ProviderScope.containerOf(context, listen: false).read(mediaChannelProvider);
  String? failure;
  try {
    await saveToGallery(media, await load(), name: name);
  } on GallerySaveException catch (e) {
    failure = e.code;
  } catch (_) {
    failure = 'failed';
  }
  if (failure == null) {
    Feel.tap();
    messenger?.showBriefNotice(l10n.chatImageSavedToPhotos);
    return true;
  }
  if (failure == 'cancelled') return false;
  messenger
    ?..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Text(gallerySaveErrorText(failure)),
        persist: false,
        action: failure == 'permission'
            ? SnackBarAction(label: l10n.chatGoToSettings, onPressed: media.openSettings)
            : null,
      ),
    );
  return false;
}

Future<void> shareImageFile(BuildContext context, ImageBytes load, {String? name}) async {
  final l10n = context.l10n;
  final messenger = ScaffoldMessenger.maybeOf(context);
  try {
    final image = await galleryImage(await load());
    final file = galleryFileName(name, image.mime);
    await SharePlus.instance.share(
      ShareParams(
        files: [XFile.fromData(image.bytes, mimeType: image.mime, name: file)],
        fileNameOverrides: [file],
      ),
    );
  } catch (_) {
    messenger?.showSnackBar(SnackBar(content: Text(l10n.chatShareFailed)));
  }
}

Future<void> showImageActions(
  BuildContext context, {
  required ImageProvider image,
  required ImageBytes load,
  String? name,
}) async {
  final action = await showImageMenu(context, image: image, name: name);
  if (action == null || !context.mounted) return;
  switch (action) {
    case ImageAction.save:
      await saveImageToGallery(context, load, name: name);
    case ImageAction.share:
      await shareImageFile(context, load, name: name);
  }
}

class GallerySaveButton extends StatefulWidget {
  const GallerySaveButton({super.key, required this.load, this.name, this.grouped = true});

  final ImageBytes load;
  final String? name;

  final bool grouped;

  @override
  State<GallerySaveButton> createState() => _GallerySaveButtonState();
}

class _GallerySaveButtonState extends State<GallerySaveButton> {
  bool _busy = false;
  bool _saved = false;
  Timer? _reset;

  @override
  void dispose() {
    _reset?.cancel();
    super.dispose();
  }

  Future<void> _save() async {
    if (_busy) return;
    _busy = true;
    final saved = await saveImageToGallery(context, widget.load, name: widget.name);
    _busy = false;
    if (!mounted || !saved) return;
    setState(() => _saved = true);
    _reset?.cancel();
    _reset = Timer(const Duration(milliseconds: 1600), () {
      if (mounted) setState(() => _saved = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final tooltip = _saved ? l10n.commonSaved : ImageAction.save.label;
    final color = Theme.of(context).colorScheme.onSurface;
    return GlassIconButton(
      icon: _saved ? AppIcons.done : ImageAction.save.icon,
      glyph: _saved && AppMotion.fluid(context) ? DrawnCheck(size: 22, color: color) : null,
      tooltip: tooltip,
      grouped: widget.grouped,
      onPressed: _save,
    );
  }
}
