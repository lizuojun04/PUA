import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../clipboard/paste_reader.dart';
import '../../state/android_features.dart';
import 'brief_notice.dart';

mixin FieldPaste<T extends StatefulWidget> on State<T> {
  PasteRead? _pasteRead;

  @protected
  Future<String?> readClipboard({void Function(String message)? say}) async {
    final scope = ProviderScope.containerOf(context, listen: false);
    if (scope.read(operatingSystemProvider) != 'ohos') {
      return (await Clipboard.getData(Clipboard.kTextPlain))?.text;
    }
    if (_pasteRead != null) return null;
    final read = _pasteRead = scope.read(pasteReaderProvider).begin();
    final result = await read.finish();
    _pasteRead = null;
    if (!mounted) return null;
    if (pasteFailureText(result) case final message?) {
      if (say != null) {
        say(message);
      } else {
        ScaffoldMessenger.maybeOf(context)?.showBriefNotice(message);
      }
    }
    return result.text;
  }

  @protected
  void cancelPaste() => _pasteRead?.cancel();

  @override
  void dispose() {
    _pasteRead?.cancel();
    super.dispose();
  }
}
