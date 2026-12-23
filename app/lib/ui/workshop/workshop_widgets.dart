import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../state/market_stats.dart';
import '../../state/workshop_dependencies.dart';
import '../../state/workshop_install_state.dart';
import '../../workshop/workshop_models.dart';
import '../../workshop/workshop_repository.dart';
import '../plugins/engagement_widgets.dart';
import '../plugins/plugin_widgets.dart' show PluginAvatar;
import '../theme/app_icons.dart';
import '../theme/theme.dart';
import 'workshop_text.dart';

class WorkshopAvatar extends StatelessWidget {
  const WorkshopAvatar(this.metadata, {super.key, this.size = 40});

  final WorkshopMetadata metadata;
  final double size;

  @override
  Widget build(BuildContext context) => PluginAvatar(
    name: metadata.identity,
    title: workshopTitleOf(metadata, Localizations.localeOf(context).languageCode),
    size: size,
  );
}

Uri? workshopPreviewUri(WidgetRef ref, WorkshopEntry entry) {
  if (entry.preview == null) return null;
  return switch (ref.watch(workshopClientProvider)) {
    AsyncData(:final value) => value.publicPreviewUri(entry),
    _ => null,
  };
}

class WorkshopPreviewImage extends StatelessWidget {
  const WorkshopPreviewImage({
    super.key,
    required this.uri,
    required this.kind,
    required this.fallback,
    this.fit = BoxFit.contain,
    this.cacheExtent,
  });

  final Uri uri;
  final String kind;
  final Widget fallback;
  final BoxFit fit;

  final int? cacheExtent;

  @override
  Widget build(BuildContext context) {
    final pixel = kind == 'pet';
    return Image.network(
      uri.toString(),
      fit: fit,
      filterQuality: pixel ? FilterQuality.none : FilterQuality.medium,
      cacheWidth: pixel ? null : cacheExtent,
      gaplessPlayback: true,
      excludeFromSemantics: true,
      frameBuilder: (context, child, frame, synchronous) => frame == null && !synchronous ? fallback : child,
      errorBuilder: (context, error, stack) => fallback,
    );
  }
}

class WorkshopEntryAvatar extends ConsumerWidget {
  const WorkshopEntryAvatar(this.entry, {super.key, this.size = 40});

  final WorkshopEntry entry;
  final double size;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final letter = WorkshopAvatar(entry.metadata, size: size);
    final uri = workshopPreviewUri(ref, entry);
    if (uri == null) return letter;
    final scheme = Theme.of(context).colorScheme;
    return SizedBox.square(
      dimension: size,
      child: DecoratedBox(
        decoration: ShapeDecoration(
          color: scheme.onSurface.withValues(alpha: 0.05),
          shape: Squircle.border(size * 0.25),
        ),
        child: ClipPath(
          clipper: ShapeBorderClipper(shape: Squircle.border(size * 0.25)),
          child: WorkshopPreviewImage(
            uri: uri,
            kind: entry.metadata.kind,
            fallback: letter,
            fit: entry.metadata.kind == 'pet' ? BoxFit.contain : BoxFit.cover,
            cacheExtent: (size * MediaQuery.devicePixelRatioOf(context)).ceil(),
          ),
        ),
      ),
    );
  }
}

class WorkshopPreviewPanel extends ConsumerWidget {
  const WorkshopPreviewPanel(this.entry, {super.key, this.height = 176});

  final WorkshopEntry entry;
  final double height;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final uri = workshopPreviewUri(ref, entry);
    if (uri == null) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: SizedBox(
        height: height,
        width: double.infinity,
        child: DecoratedBox(
          decoration: ShapeDecoration(
            color: scheme.onSurface.withValues(alpha: 0.04),
            shape: Squircle.border(AppShape.radiusLg.topLeft.x),
          ),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: WorkshopPreviewImage(
              uri: uri,
              kind: entry.metadata.kind,
              fallback: Center(child: WorkshopAvatar(entry.metadata, size: 72)),
              cacheExtent: (height * MediaQuery.devicePixelRatioOf(context)).ceil(),
            ),
          ),
        ),
      ),
    );
  }
}

enum WorkshopGetState { get, update, installed, running }

class WorkshopGetButton extends StatelessWidget {
  const WorkshopGetButton({super.key, required this.state, this.onPressed});

  final WorkshopGetState state;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final colors = DshColors.of(context);
    final dark = theme.brightness == Brightness.dark;
    final installed = state == WorkshopGetState.installed;
    final running = state == WorkshopGetState.running;
    final track = dark ? Colors.white.withValues(alpha: 0.09) : scheme.onSurface.withValues(alpha: 0.06);
    final fg = installed ? colors.textTertiary : scheme.primary;
    final label = switch (state) {
      WorkshopGetState.get => l10n.workshopGet,
      WorkshopGetState.update => l10n.commonUpdate,
      WorkshopGetState.installed => l10n.commonInstalled,
      WorkshopGetState.running => l10n.pluginsInstalling,
    };
    return FilledButton.tonal(
      style: FilledButton.styleFrom(
        backgroundColor: installed ? Colors.transparent : track,
        foregroundColor: fg,
        minimumSize: const Size(68, 30),
        padding: const EdgeInsets.symmetric(horizontal: 14),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        visualDensity: VisualDensity.compact,
        shape: const StadiumBorder(),
        elevation: 0,
        textStyle: theme.textTheme.labelLarge?.copyWith(fontSize: 13.5),
      ),
      onPressed: onPressed,
      child: AnimatedSwitcher(
        duration: AppMotion.of(context, AppMotion.quick),
        child: Row(
          key: ValueKey(label),
          mainAxisSize: MainAxisSize.min,
          children: [
            if (running) ...[
              SizedBox.square(
                dimension: 12,
                child: CircularProgressIndicator(strokeWidth: 1.8, strokeCap: StrokeCap.round, color: fg),
              ),
              const SizedBox(width: 6),
            ],
            Text(label),
          ],
        ),
      ),
    );
  }
}

enum WorkshopNoteTone { quiet, warning, danger }

class WorkshopNote extends StatelessWidget {
  const WorkshopNote(
    this.text, {
    super.key,
    this.tone = WorkshopNoteTone.quiet,
    this.actionLabel,
    this.onAction,
    this.padding = const EdgeInsets.fromLTRB(24, 0, 16, 12),
  });

  final String text;
  final WorkshopNoteTone tone;
  final String? actionLabel;
  final VoidCallback? onAction;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = DshColors.of(context);
    final color = switch (tone) {
      WorkshopNoteTone.quiet => colors.textTertiary,
      WorkshopNoteTone.warning => colors.warning,
      WorkshopNoteTone.danger => colors.danger,
    };
    return Padding(
      padding: padding,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Icon(tone == WorkshopNoteTone.quiet ? AppIcons.info : AppIcons.warning, size: 16, color: color),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              style: theme.textTheme.bodySmall?.copyWith(
                color: tone == WorkshopNoteTone.quiet ? colors.textTertiary : theme.colorScheme.onSurfaceVariant,
                height: 1.5,
              ),
            ),
          ),
          if (actionLabel != null && onAction != null) ...[
            const SizedBox(width: 4),
            TextButton(
              style: TextButton.styleFrom(
                visualDensity: VisualDensity.compact,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                minimumSize: const Size(44, 32),
                padding: const EdgeInsets.symmetric(horizontal: 8),
              ),
              onPressed: onAction,
              child: Text(actionLabel!),
            ),
          ],
        ],
      ),
    );
  }
}

class WorkshopGridCard extends ConsumerWidget {
  const WorkshopGridCard({
    super.key,
    required this.item,
    required this.previewHeight,
    required this.onTap,
  });

  final WorkshopItemState item;
  final double previewHeight;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final colors = DshColors.of(context);
    final surfaces = DshSurfaces.of(context);
    final dark = theme.brightness == Brightness.dark;
    final locale = Localizations.localeOf(context).languageCode;
    final meta = item.entry.metadata;
    final target = workshopStatsTarget(meta.kind, meta.id);
    final stats = ref.watch(marketItemStatsProvider(target));
    final liked = ref.watch(marketEngagementProvider.select((e) => e.isLiked(target)));
    final running = ref.watch(
      workshopInstallProvider.select((s) => s.busy && s.entry?.metadata.identity == meta.identity),
    );

    final previewUri = workshopPreviewUri(ref, item.entry);
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final fallback = Center(child: WorkshopAvatar(meta, size: 52));

    Widget previewChild;
    if (previewUri == null) {
      previewChild = fallback;
    } else if (meta.kind == 'pet') {
      previewChild = Padding(
        padding: const EdgeInsets.all(14),
        child: WorkshopPreviewImage(
          uri: previewUri,
          kind: meta.kind,
          fit: BoxFit.contain,
          fallback: fallback,
        ),
      );
    } else {
      previewChild = WorkshopPreviewImage(
        uri: previewUri,
        kind: meta.kind,
        fit: BoxFit.cover,
        fallback: fallback,
        cacheExtent: (previewHeight * 1.4 * dpr).ceil(),
      );
    }

    Widget? cornerPill;
    if (running) {
      cornerPill = _CardCornerPill(
        label: l10n.pluginsInstalling,
        bg: scheme.primaryContainer.withValues(alpha: 0.94),
        fg: scheme.onPrimaryContainer,
        spinning: true,
      );
    } else if (item.updateAvailable) {
      cornerPill = _CardCornerPill(
        label: l10n.commonUpdate,
        bg: scheme.primaryContainer.withValues(alpha: 0.94),
        fg: scheme.onPrimaryContainer,
      );
    } else if (item.installed != null) {
      cornerPill = _CardCornerPill(
        label: l10n.commonInstalled,
        bg: scheme.surface.withValues(alpha: dark ? 0.84 : 0.88),
        fg: colors.textTertiary,
      );
    } else if (meta.category case final cat?) {
      cornerPill = _CardCornerPill(
        label: workshopCategoryText(l10n, cat),
        bg: scheme.surface.withValues(alpha: dark ? 0.80 : 0.86),
        fg: scheme.onSurfaceVariant,
      );
    }

    final Color? statusDotColor = running || item.updateAvailable
        ? scheme.primary
        : item.installedWithdrawn || item.unavailable != null
        ? colors.warning
        : item.installed != null
        ? colors.success
        : null;

    final subtitle = [
      meta.author,
      if (meta.category case final cat?) workshopCategoryText(l10n, cat) else workshopKindText(l10n, meta.kind),
    ].join(' · ');

    return Material(
      color: surfaces.card.fill,
      clipBehavior: Clip.antiAlias,
      shape: RoundedSuperellipseBorder(
        borderRadius: AppShape.radiusLg,
        side: BorderSide(color: surfaces.card.hairline, width: 0.5),
      ),
      child: InkWell(
        onTap: onTap,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              height: previewHeight,
              child: ColoredBox(
                color: scheme.onSurface.withValues(alpha: dark ? 0.05 : 0.035),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    previewChild,
                    if (cornerPill != null)
                      Positioned(top: 8, right: 8, child: cornerPill),
                  ],
                ),
              ),
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      workshopTitleOf(meta, locale),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleSmall?.copyWith(fontSize: 13.5, height: 1.28),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(color: colors.textTertiary, fontSize: 11.5, height: 1.25),
                    ),
                    const Spacer(),
                    Row(
                      children: [
                        Expanded(
                          child: EngagementInlineRow(
                            downloads: stats.downloads,
                            likes: stats.likes,
                            liked: liked,
                          ),
                        ),
                        if (statusDotColor != null)
                          SizedBox.square(
                            dimension: 6,
                            child: DecoratedBox(
                              decoration: ShapeDecoration(color: statusDotColor, shape: const CircleBorder()),
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CardCornerPill extends StatelessWidget {
  const _CardCornerPill({
    required this.label,
    required this.bg,
    required this.fg,
    this.spinning = false,
  });

  final String label;
  final Color bg;
  final Color fg;
  final bool spinning;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return DecoratedBox(
      decoration: ShapeDecoration(color: bg, shape: const StadiumBorder()),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (spinning) ...[
              SizedBox.square(
                dimension: 10,
                child: CircularProgressIndicator(strokeWidth: 1.6, strokeCap: StrokeCap.round, color: fg),
              ),
              const SizedBox(width: 4),
            ],
            Text(
              label,
              maxLines: 1,
              softWrap: false,
              style: theme.textTheme.labelSmall?.copyWith(
                color: fg,
                fontSize: 10.5,
                fontWeight: FontWeight.w600,
                height: 1.15,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
