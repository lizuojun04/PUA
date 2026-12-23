import 'dart:async';

import 'package:dsh_client/dsh_client.dart' show DshGoScope;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../l10n/l10n.dart';
import '../../../plugins/native/native_model.dart';
import '../../../plugins/native/native_state.dart';
import '../../../state/android_features.dart';
import '../../../ui_config/ui_config_model.dart';
import '../../../ui_config/ui_config_state.dart';
import '../../common/edge_fade.dart';
import '../../pets/pet_perch.dart';
import '../../theme/app_icons.dart';
import '../../theme/theme.dart';
import 'chat_plugins_sheet.dart';
import 'native_taps.dart';
import 'rise_reveal.dart';

@immutable
class CapsuleItem {
  const CapsuleItem({required this.id, required this.label, this.icon, this.source, this.busyKey, required this.onTap});

  final String id;
  final String label;
  final IconData? icon;

  final String? source;

  final String? busyKey;
  final VoidCallback onTap;
}

abstract final class CapsuleMetrics {
  static const height = 34.0;

  static const inset = 14.0;
  static const icon = 16.0;
  static const iconGap = 6.0;

  static const gap = 8.0;

  static const below = 8.0;
}

class ComposerCapsule extends ConsumerWidget {
  const ComposerCapsule({super.key, required this.item});

  final CapsuleItem item;

  static const ring = 14.0;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final style = theme.textTheme.labelMedium?.copyWith(color: colors.onSurface, fontWeight: FontWeight.w500);
    final source = item.source;
    final key = item.busyKey;
    final work = key == null ? null : ref.watch(nativeWorkOfProvider(key));
    final busy = work != null;
    final cancel = work?.cancel;
    final duration = AppMotion.of(context, AppMotion.quick);
    final l10n = context.l10n;
    return Semantics(
      button: true,
      label: busy ? '${item.label} ${work.label ?? l10n.plugslotsWorking}' : item.label,
      hint: cancel != null
          ? l10n.plugslotsTapToCancel
          : source == null
          ? null
          : l10n.plugslotsFromPlugin(source),
      excludeSemantics: true,
      child: GlassSurface(
        tier: GlassTier.chrome,
        stadium: true,
        grouped: true,
        style: ref.watch(operatingSystemProvider) == 'android'
            ? DshSurfaces.of(context).chrome.copyWith(blurSigma: 0)
            : null,
        onTap: busy ? cancel : item.onTap,
        child: SizedBox(
          height: CapsuleMetrics.height,
          child: Stack(
            alignment: Alignment.center,
            children: [
              AnimatedOpacity(
                opacity: busy ? 0 : 1,
                duration: duration,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: CapsuleMetrics.inset),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (item.icon case final icon?) ...[
                        Icon(icon, size: CapsuleMetrics.icon, color: colors.onSurfaceVariant),
                        const SizedBox(width: CapsuleMetrics.iconGap),
                      ],
                      Text(item.label, maxLines: 1, softWrap: false, style: style),
                    ],
                  ),
                ),
              ),
              AnimatedOpacity(
                opacity: busy ? 1 : 0,
                duration: duration,
                child: SizedBox.square(
                  key: busy ? const ValueKey('capsule-ring') : null,
                  dimension: ring,
                  child: busy
                      ? CircularProgressIndicator(strokeWidth: 1.6, color: colors.onSurfaceVariant)
                      : const SizedBox.shrink(),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class ComposerCapsuleRow extends StatelessWidget {
  const ComposerCapsuleRow({super.key, required this.items, this.leading, this.bleed = 12});

  final List<CapsuleItem> items;

  final Widget? leading;

  final double bleed;

  static const shadowRoom = 32.0;

  @override
  Widget build(BuildContext context) {
    final leading = this.leading;
    return Padding(
      padding: const EdgeInsets.only(bottom: CapsuleMetrics.below),
      child: SizedBox(
        height: CapsuleMetrics.height,
        child: leading == null
            ? _band(left: bleed)
            : Row(
                children: [
                  leading,
                  if (items.isNotEmpty) ...[
                    const SizedBox(width: CapsuleMetrics.gap),
                    Expanded(child: _band(left: 0)),
                  ],
                ],
              ),
      ),
    );
  }

  Widget _band({required double left}) => LayoutBuilder(
    builder: (context, constraints) => OverflowBox(
      alignment: left == bleed ? Alignment.center : Alignment.centerLeft,
      minWidth: constraints.maxWidth + left + bleed,
      maxWidth: constraints.maxWidth + left + bleed,
      minHeight: CapsuleMetrics.height + 2 * shadowRoom,
      maxHeight: CapsuleMetrics.height + 2 * shadowRoom,
      child: BackdropGroup(
        child: HorizontalEdgeFade(
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: EdgeInsets.fromLTRB(left, shadowRoom, bleed, shadowRoom),
            child: Row(
              children: [
                for (final (i, item) in items.indexed) ...[
                  if (i > 0) const SizedBox(width: CapsuleMetrics.gap),
                  ComposerCapsule(key: ValueKey(item.id), item: item),
                ],
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

List<CapsuleItem> composerCapsules(
  BuildContext context,
  WidgetRef ref, {
  required String? sessionId,
  required List<UiQuickAction> quick,
  required List<NativeAction> plugins,
}) {
  final items = <CapsuleItem>[];
  for (final (i, q) in quick.indexed) {
    if (q.action is UiCommandAction && sessionId == null) continue;
    items.add(CapsuleItem(id: 'ui:$i', label: q.label, onTap: () => unawaited(runUiAction(context, ref, q.action))));
  }
  for (final a in plugins) {
    if (items.length >= NativeLimits.capsulesTotal) break;
    items.add(
      CapsuleItem(
        id: '${a.package}#${a.id}',
        label: a.label,
        icon: a.icon,
        source: ref.read(nativePluginTitleProvider(a.package)),
        busyKey: a.effects.isEmpty ? nativeControlKey(a.package, a.surface, a.id) : null,
        onTap: () => unawaited(runNativeAction(context, ref, a, scope: DshGoScope(sessionId: sessionId))),
      ),
    );
  }
  return items.length > NativeLimits.capsulesTotal ? items.sublist(0, NativeLimits.capsulesTotal) : items;
}

class ComposerCapsuleBar extends ConsumerStatefulWidget {
  const ComposerCapsuleBar({super.key, required this.sessionId, required this.visible, this.leading});

  final String? sessionId;
  final bool visible;

  final Widget? leading;

  @override
  ConsumerState<ComposerCapsuleBar> createState() => _ComposerCapsuleBarState();
}

class _ComposerCapsuleBarState extends ConsumerState<ComposerCapsuleBar> {
  List<CapsuleItem> _last = const [];
  Widget? _lastLeading;

  @override
  Widget build(BuildContext context) {
    final quick = ref.watch(uiOverridesProvider.select((o) => o.config.quickActions)) ?? const <UiQuickAction>[];
    final plugins = ref.watch(nativeComposerActionsProvider);
    final hidePluginCapsule = ref.watch(uiHiddenProvider(UiHideItem.pluginCapsule));
    final session = widget.sessionId;
    final items = [
      ...composerCapsules(context, ref, sessionId: session, quick: quick, plugins: plugins),
      if (!hidePluginCapsule && session != null && ref.watch(chatPluginsHaveContentProvider(session)))
        CapsuleItem(
          id: chatPluginsCapsuleId,
          label: context.l10n.plugslotsChatEntry,
          icon: AppIcons.plugin,
          onTap: () => unawaited(showChatPluginsSheet(context, sessionId: session)),
        ),
    ];
    final leading = widget.leading;
    final open = widget.visible && (items.isNotEmpty || leading != null);
    if (open) {
      _last = items;
      _lastLeading = leading;
    }
    return RiseReveal(
      open: open,
      child: _last.isEmpty && _lastLeading == null
          ? const SizedBox(width: double.infinity)
          : PetPerch(
              kind: PerchKind.plugin,
              active: open,
              child: ComposerCapsuleRow(items: _last, leading: _lastLeading),
            ),
    );
  }
}
