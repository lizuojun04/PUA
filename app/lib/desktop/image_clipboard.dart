import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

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
    } on MissingPluginException catch (_) {}
    if (!context.mounted || focus != FocusManager.instance.primaryFocus) return;
    if (bytes == null) {
      pasteText?.invoke(intent);
    } else {
      insert(KeyboardInsertedContent(mimeType: 'image/png', uri: '', data: bytes));
    }
  }
}
