import 'package:flutter/material.dart';

import '../../l10n/l10n.dart';
import '../../state/workshop_auth_state.dart';
import '../common/app_sheet.dart';
import '../common/list_page_row.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';
import 'workshop_text.dart';
import 'workshop_widgets.dart';

Future<WorkshopDisclosure?> showWorkshopDisclosureSheet(BuildContext context, WorkshopDisclosure offer) {
  return showAppSheet<WorkshopDisclosure>(
    context,
    isScrollControlled: true,
    builder: (context) => SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: const EdgeInsets.only(bottom: 12),
        child: WorkshopDisclosureView(
          offer: offer,
          onAccept: (offer) => Navigator.of(context).pop(offer),
          onDecline: () => Navigator.of(context).pop(),
        ),
      ),
    ),
  );
}

class WorkshopDisclosureView extends StatelessWidget {
  const WorkshopDisclosureView({
    super.key,
    required this.offer,
    required this.onAccept,
    required this.onDecline,
    this.stale = false,
  });

  final WorkshopDisclosure offer;
  final ValueChanged<WorkshopDisclosure> onAccept;
  final VoidCallback onDecline;

  final bool stale;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final colors = DshColors.of(context);
    final body = theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant, height: 1.6);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 8, 24, 0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox.square(
                dimension: 48,
                child: GlassSurface(
                  tier: GlassTier.card,
                  circle: true,
                  child: Center(child: Icon(AppIcons.apiKey, size: 22, color: theme.colorScheme.onSurfaceVariant)),
                ),
              ),
              const SizedBox(height: 16),
              Semantics(
                header: true,
                child: Text(l10n.workshopDisclosureTitle, style: theme.textTheme.titleLarge),
              ),
              const SizedBox(height: 8),
              Text(l10n.workshopDisclosureLead, style: body),
            ],
          ),
        ),
        const SizedBox(height: 16),
        if (stale)
          WorkshopNote(l10n.workshopDisclosureStale, tone: WorkshopNoteTone.warning),
        ListPageCard(
          children: [
            _Party(label: l10n.workshopDisclosureWorker, host: workshopHostText(offer.worker)),
            _Party(label: l10n.workshopDisclosureAccount, host: workshopHostText(offer.account)),
          ],
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 16, 24, 0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(l10n.workshopDisclosureUse, style: body),
              const SizedBox(height: 8),
              Text(
                l10n.workshopDisclosureKept,
                style: theme.textTheme.bodySmall?.copyWith(color: colors.textTertiary, height: 1.5),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 24, 16, 0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              FilledButton(
                style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                onPressed: () => onAccept(offer),
                child: Text(l10n.workshopDisclosureAccept),
              ),
              const SizedBox(height: 4),
              TextButton(
                style: TextButton.styleFrom(minimumSize: const Size.fromHeight(44)),
                onPressed: onDecline,
                child: Text(l10n.workshopDisclosureDecline),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _Party extends StatelessWidget {
  const _Party({required this.label, required this.host});

  final String label;
  final String host;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(ListPageRow.horizontal, 10, ListPageRow.horizontal, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: theme.textTheme.bodySmall?.copyWith(color: DshColors.of(context).textTertiary)),
          const SizedBox(height: 2),
          Text(host, style: theme.textTheme.bodyLarge?.copyWith(fontSize: 15, height: 1.4)),
        ],
      ),
    );
  }
}
