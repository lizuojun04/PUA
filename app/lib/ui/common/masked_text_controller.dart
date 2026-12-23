import 'package:flutter/widgets.dart';

class MaskedTextController extends TextEditingController {
  MaskedTextController({super.text});

  bool get masked => _masked;
  bool _masked = true;
  set masked(bool value) {
    if (value == _masked) return;
    _masked = value;
    notifyListeners();
  }

  @override
  TextSpan buildTextSpan({required BuildContext context, TextStyle? style, required bool withComposing}) => _masked
      ? TextSpan(style: style, text: '•' * text.length)
      : super.buildTextSpan(context: context, style: style, withComposing: withComposing);
}
