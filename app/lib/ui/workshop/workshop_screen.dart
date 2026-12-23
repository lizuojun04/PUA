import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../feel/feel.dart';
import '../../l10n/l10n.dart';
import '../../state/market_stats.dart';
import '../../state/workshop_catalog_state.dart';
import '../../state/workshop_dependencies.dart';
import '../../state/workshop_installed_state.dart';
import '../../workshop/workshop_models.dart';
import '../common/segmented_pill.dart';
import '../shell/page_frame.dart';
import '../theme/app_icons.dart';
import 'workshop_browse.dart';
import 'workshop_installed.dart';
import 'workshop_mine.dart';
import 'workshop_publish_page.dart';
import 'workshop_report_sheet.dart';

enum WorkshopTab { browse, installed, mine }

final workshopAvailableProvider = Provider<bool>((ref) => ref.watch(workshopOriginProvider) != null);

class WorkshopScreen extends ConsumerStatefulWidget {
  const WorkshopScreen({super.key, this.initialTab = WorkshopTab.browse});

  final WorkshopTab initialTab;

  @override
  ConsumerState<WorkshopScreen> createState() => _WorkshopScreenState();
}

class _WorkshopScreenState extends ConsumerState<WorkshopScreen> {
  late WorkshopTab _tab = widget.initialTab;
  bool _refreshing = false;

  Future<void> _refresh() async {
    if (_refreshing) return;
    setState(() => _refreshing = true);
    try {
      switch (_tab) {
        case WorkshopTab.browse:
          ref.invalidate(marketStatsProvider);
          await ref.read(workshopCatalogProvider.notifier).refresh();
        case WorkshopTab.installed:
          final shown = ref.read(workshopInstalledProvider).removal;
          await ref.read(workshopCatalogProvider.notifier).refresh();
          if (!mounted) return;
          await ref.read(workshopInstalledProvider.notifier).refresh();
          if (!mounted) return;
          final now = ref.read(workshopInstalledProvider);
          if (now.loadError == null && identical(now.removal, shown)) {
            ref.read(workshopInstalledProvider.notifier).acknowledgeRemoval();
          }
        case WorkshopTab.mine:
          ref.invalidate(marketStatsProvider);
          await refreshWorkshopMine(ref);
      }
    } finally {
      if (mounted) setState(() => _refreshing = false);
    }
  }

  Future<void> _publish() async {
    final openMine = await WorkshopPublishPage.open(context);
    if (mounted && openMine == true) setState(() => _tab = WorkshopTab.mine);
  }

  void _report(WorkshopEntry entry) => unawaited(showWorkshopReportSheet(context, entry));

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scroll = ScrollConfiguration.of(context);
    return ScrollConfiguration(
      behavior: scroll.copyWith(physics: AlwaysScrollableScrollPhysics(parent: scroll.getScrollPhysics(context))),
      child: RefreshIndicator(
        onRefresh: feelRefresh(_refresh),
        edgeOffset: MediaQuery.paddingOf(context).top + 56,
        child: AppPage(
          title: l10n.workshopTitle,
          subtitle: Text(l10n.workshopSubtitle),
          actions: [
            GlassIconButton(
              icon: AppIcons.refresh,
              tooltip: l10n.workshopRefresh,
              onPressed: _refreshing ? null : () => unawaited(_refresh()),
            ),
          ],
          slivers: [
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                child: SegmentedPill<WorkshopTab>(
                  segments: [
                    PillSegment(WorkshopTab.browse, l10n.workshopTabBrowse),
                    PillSegment(WorkshopTab.installed, l10n.commonInstalled),
                    PillSegment(WorkshopTab.mine, l10n.workshopTabMine),
                  ],
                  selected: _tab,
                  onChanged: (t) => setState(() => _tab = t),
                ),
              ),
            ),
            if (_tab == WorkshopTab.browse && ref.watch(workshopAvailableProvider))
              SliverToBoxAdapter(
                child: Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: TextButton.icon(
                    icon: const Icon(AppIcons.add),
                    label: Text(l10n.workshopMinePublish),
                    onPressed: () => unawaited(_publish()),
                  ),
                ),
              ),
            switch (_tab) {
              WorkshopTab.browse => WorkshopBrowseSliver(onReport: _report),
              WorkshopTab.installed => WorkshopInstalledSliver(
                onBrowse: () => setState(() => _tab = WorkshopTab.browse),
              ),
              WorkshopTab.mine => const WorkshopMineSliver(),
            },
          ],
        ),
      ),
    );
  }
}
