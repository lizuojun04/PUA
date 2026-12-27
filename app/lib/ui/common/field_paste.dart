import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
mixin FieldPaste<T extends StatefulWidget> on State<T> {

  @protected
  Future<String?> readClipboard({void Function(String message)? say}) async {
    return (await Clipboard.getData(Clipboard.kTextPlain))?.text;
  }
}
