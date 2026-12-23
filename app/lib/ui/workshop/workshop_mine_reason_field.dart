import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme/theme.dart';
import 'workshop_mine_text.dart';

class WorkshopReasonField extends StatelessWidget {
  const WorkshopReasonField({
    super.key,
    required this.controller,
    required this.label,
    this.hint,
    this.error,
    this.enabled = true,
    this.autofocus = false,
    this.onChanged,
  });

  final TextEditingController controller;
  final String label;
  final String? hint;

  final String? error;
  final bool enabled;
  final bool autofocus;
  final ValueChanged<String>? onChanged;

  static final _control = RegExp(r'[\u0000-\u001f]');

  @override
  Widget build(BuildContext context) {
    final colors = DshColors.of(context);
    return ValueListenableBuilder<TextEditingValue>(
      valueListenable: controller,
      builder: (context, value, _) {
        final count = value.text.runes.length;
        return TextField(
          controller: controller,
          enabled: enabled,
          autofocus: autofocus,
          minLines: 3,
          maxLines: 6,
          keyboardType: TextInputType.text,
          textInputAction: TextInputAction.done,
          textCapitalization: TextCapitalization.sentences,
          inputFormatters: [FilteringTextInputFormatter.deny(_control, replacementString: ' ')],
          onChanged: onChanged,
          decoration: InputDecoration(
            labelText: label,
            hintText: hint,
            hintMaxLines: 2,
            alignLabelWithHint: true,
            errorText: error,
            errorMaxLines: 3,
            counterText: '$count/$workshopReasonLimit',
            counterStyle: count > workshopReasonLimit
                ? AppType.tabular(Theme.of(context).textTheme.bodySmall!.copyWith(color: colors.danger))
                : null,
          ),
        );
      },
    );
  }
}
