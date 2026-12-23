import 'package:flutter/material.dart';

import '../../l10n/l10n.dart';
import '../../state/phone_state.dart';
import '../common/app_sheet.dart';
import '../common/expand_reveal.dart';
import '../common/list_page_row.dart';
import '../phone/phone_widgets.dart';
import '../theme/app_icons.dart';

const phoneModeChoices = [PhoneConfirmMode.ask, PhoneConfirmMode.always];

Future<PhoneConfirmMode?> showPhoneModeSheet(BuildContext context) => showAppSheet<PhoneConfirmMode>(
  context,
  isScrollControlled: true,
  builder: (_) => const PhoneModeSheet(),
);

class PhoneModeSheet extends StatefulWidget {
  const PhoneModeSheet({super.key});

  @override
  State<PhoneModeSheet> createState() => _PhoneModeSheetState();
}

class _PhoneModeSheetState extends State<PhoneModeSheet> {
  PhoneConfirmMode? _picked;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final picked = _picked;
    final auto = picked == PhoneConfirmMode.always;
    return SafeArea(
      top: false,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SheetHeader(l10n.phoneModeTitle),
          Flexible(
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(kSheetGutter, 0, kSheetGutter, 12),
                    child: Text(
                      l10n.phoneModeMessage,
                      style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                    ),
                  ),
                  SheetGroup(
                    key: const ValueKey('phone-mode-choices'),
                    children: [
                      for (final mode in phoneModeChoices)
                        _ModeRow(mode: mode, selected: mode == picked, onTap: () => setState(() => _picked = mode)),
                    ],
                  ),
                  ExpandReveal(
                    open: auto,
                    child: PhoneNote(
                      key: const ValueKey('phone-mode-auto-note'),
                      icon: AppIcons.lock,
                      title: l10n.phoneModeAutoNoteTitle,
                      text: '${l10n.phoneModeAutoNote}\n${l10n.phoneModeAutoUnlockNote}',
                      margin: const EdgeInsets.fromLTRB(kSheetGutter, 12, kSheetGutter, 0),
                    ),
                  ),
                ],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(kSheetGutter, 20, kSheetGutter, 12),
            child: FilledButton(
              key: const ValueKey('phone-mode-confirm'),
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
              onPressed: picked == null ? null : () => Navigator.pop(context, picked),
              child: Text(auto ? l10n.phoneModeConfirmAuto : l10n.commonContinue),
            ),
          ),
        ],
      ),
    );
  }
}

class _ModeRow extends StatelessWidget {
  const _ModeRow({required this.mode, required this.selected, required this.onTap});

  final PhoneConfirmMode mode;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final ask = mode == PhoneConfirmMode.ask;
    return MergeSemantics(
      child: Semantics(
        inMutuallyExclusiveGroup: true,
        checked: selected,
        child: ListPageRow(
          key: ValueKey('phone-mode-${mode.name}'),
          icon: ask ? AppIcons.askFirst : AppIcons.noConfirm,
          title: ask ? l10n.phoneModeAsk : l10n.phoneModeAuto,
          subtitle: ask ? l10n.phoneModeAskHint : l10n.phoneModeAutoHint,
          subtitleMaxLines: 2,
          chevron: false,
          onTap: onTap,
          trailing: Icon(
            selected ? AppIcons.radioOn : AppIcons.radioOff,
            key: ValueKey('phone-mode-${mode.name}-mark'),
            size: 22,
            color: selected ? scheme.primary : scheme.onSurfaceVariant,
          ),
        ),
      ),
    );
  }
}
