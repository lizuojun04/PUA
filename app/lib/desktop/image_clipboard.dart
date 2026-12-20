import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// Ask GTK only on an explicit paste. Flutter keeps ownership of text paste,
/// including selection replacement, input formatters and undo.
class PasteImageAction extends Action<PasteTextIntent> {
  PasteImageAction(this.context, this.insert);

  final BuildContext context;
  final ValueChanged<KeyboardInsertedContent> insert;
  static const _clipboard = MethodChannel('pua/image_clipboard');

  @override
  Future<void> invoke(PasteTextIntent intent) async {
    final pasteText = callingAction;
    final focus = FocusManager.instance.primaryFocus;
    Uint8List? bytes;
    try {
      bytes = await _clipboard.invokeMethod<Uint8List>('readPng');
    } on PlatformException {
      bytes = Uint8List(0);
    } on MissingPluginException {
      // A desktop embedder without the GTK channel still accepts text.
    }
    if (!context.mounted || focus != FocusManager.instance.primaryFocus) return;
    if (bytes == null) {
      pasteText?.invoke(intent);
    } else {
      insert(KeyboardInsertedContent(mimeType: 'image/png', uri: '', data: bytes));
    }
  }
}
