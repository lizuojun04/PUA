import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

class TerminalKeyboard extends StatefulWidget {
  const TerminalKeyboard({
    super.key,
    required this.focusNode,
    required this.enabled,
    required this.deferAfterAndroidInsetLoss,
    required this.onText,
    required this.onBackspace,
    required this.onEnter,
    required this.onComposing,
    required this.child,
  });

  final FocusNode focusNode;
  final bool enabled;
  final bool deferAfterAndroidInsetLoss;

  final ValueChanged<String> onText;
  final VoidCallback onBackspace;
  final VoidCallback onEnter;

  final ValueChanged<String?> onComposing;
  final Widget child;

  @override
  State<TerminalKeyboard> createState() => TerminalKeyboardState();
}

class TerminalKeyboardState extends State<TerminalKeyboard> with TextInputClient, WidgetsBindingObserver {
  static const _sentinel = TextEditingValue(text: '  ', selection: TextSelection.collapsed(offset: 2));

  TextInputConnection? _connection;
  TextEditingValue _value = _sentinel;
  double _imeInset = 0;
  bool _deferAutomaticShow = false;

  bool get composing => _value.composing.isValid && !_value.composing.isCollapsed;

  bool get hasConnection => _connection?.attached ?? false;

  @override
  void initState() {
    super.initState();
    widget.focusNode.addListener(_sync);
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _imeInset = View.of(context).viewInsets.bottom;
  }

  @override
  void didChangeMetrics() {
    final inset = View.of(context).viewInsets.bottom;
    if (widget.deferAfterAndroidInsetLoss && widget.focusNode.hasFocus) {
      if (inset > 0) {
        _deferAutomaticShow = false;
      } else if (_imeInset > 0) {
        _deferAutomaticShow = true;
      }
    }
    _imeInset = inset;
  }

  @override
  void didUpdateWidget(TerminalKeyboard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.focusNode != widget.focusNode) {
      oldWidget.focusNode.removeListener(_sync);
      widget.focusNode.addListener(_sync);
    }
    if (oldWidget.enabled != widget.enabled) _sync();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.focusNode.removeListener(_sync);
    _close();
    super.dispose();
  }

  void show() {
    if (!widget.enabled) return;
    _deferAutomaticShow = false;
    final existing = _connection;
    if (widget.focusNode.hasFocus && existing != null && existing.attached && (_imeInset > 0 || composing)) {
      existing.show();
      return;
    }
    _close();
    if (!widget.focusNode.hasFocus) {
      widget.focusNode.requestFocus();
      return;
    }
    _open();
  }

  void flushComposing() {
    if (!composing) return;
    final text = _value.composing.textInside(_value.text);
    widget.onComposing(null);
    if (text.isNotEmpty) _emit(text);
    _reset();
  }

  void _sync() {
    if (!widget.enabled || !widget.focusNode.hasFocus) {
      _close();
    } else if (!_deferAutomaticShow) {
      _open();
    }
  }

  void _open() {
    final existing = _connection;
    if (existing != null && existing.attached) {
      existing.show();
      return;
    }
    final connection = TextInput.attach(
      this,
      const TextInputConfiguration(
        inputAction: TextInputAction.newline,
        keyboardAppearance: Brightness.dark,
        autocorrect: false,
        enableSuggestions: true,
        enableIMEPersonalizedLearning: false,
        smartDashesType: SmartDashesType.disabled,
        smartQuotesType: SmartQuotesType.disabled,
      ),
    );
    _connection = connection;
    _value = _sentinel;
    connection
      ..setEditingState(_sentinel)
      ..show();
  }

  void _close() {
    final connection = _connection;
    _connection = null;
    if (connection != null && connection.attached) connection.close();
    if (composing) widget.onComposing(null);
    _value = _sentinel;
  }

  void _reset() {
    _value = _sentinel;
    _connection?.setEditingState(_sentinel);
  }


  @override
  TextEditingValue? get currentTextEditingValue => _value;

  @override
  AutofillScope? get currentAutofillScope => null;

  @override
  void updateEditingValue(TextEditingValue value) {
    _value = value;
    if (composing) {
      widget.onComposing(value.composing.textInside(value.text));
      return;
    }
    widget.onComposing(null);
    final text = value.text;
    if (text == _sentinel.text) return;
    final base = _sentinel.text;
    var common = 0;
    while (common < text.length && common < base.length && text.codeUnitAt(common) == base.codeUnitAt(common)) {
      common++;
    }
    for (var i = common; i < base.length; i++) {
      widget.onBackspace();
    }
    final inserted = text.substring(common);
    if (inserted.isNotEmpty) _emit(inserted);
    _reset();
  }

  void _emit(String text) {
    final lines = text.replaceAll('\r\n', '\n').split(RegExp('[\r\n]'));
    for (var i = 0; i < lines.length; i++) {
      if (lines[i].isNotEmpty) widget.onText(lines[i]);
      if (i < lines.length - 1) widget.onEnter();
    }
  }

  @override
  void performAction(TextInputAction action) => widget.onEnter();

  @override
  void connectionClosed() {
    _connection = null;
    if (composing) widget.onComposing(null);
    _value = _sentinel;
  }

  @override
  void updateFloatingCursor(RawFloatingCursorPoint point) {}

  @override
  void showAutocorrectionPromptRect(int start, int end) {}

  @override
  void performPrivateCommand(String action, Map<String, dynamic> data) {}

  @override
  void insertTextPlaceholder(Size size) {}

  @override
  void removeTextPlaceholder() {}

  @override
  void showToolbar() {}

  @override
  void didChangeInputControl(TextInputControl? oldControl, TextInputControl? newControl) {}

  @override
  void performSelector(String selectorName) {}

  @override
  void insertContent(KeyboardInsertedContent content) {}

  @override
  Widget build(BuildContext context) => widget.child;
}
