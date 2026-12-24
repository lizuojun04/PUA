import 'package:flutter/material.dart';

import '../../l10n/l10n.dart';
import '../../state/commands_state.dart';
import '../common/app_sheet.dart' show groupTitleStyle;
import '../common/smooth_size.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';

({int leading, String suffix}) slashCompletionContext(List<SlashCommand> commands, String text, int caret) {
  final leading = text.length - text.trimLeft().length;
  final full = parseSlashInput(text);
  final end = full != null && resolveSlashCommand(commands, full.token) != null
      ? leading + 1 + full.token.length
      : caret;
  return (leading: leading, suffix: text.substring(end));
}

bool slashPickInsertsText(SlashCommand command, {required bool hasSuffix}) =>
    hasSuffix ||
    command.kind == SlashCommandKind.skill ||
    (command.kind == SlashCommandKind.host && command.takesInput);

final _skillToken = RegExp(r'(?:^|\s)(\$[a-zA-Z0-9_-]*)$');
final _skillTail = RegExp(r'[a-zA-Z0-9_-]*');

TextEditingValue insertAgentSkill(TextEditingValue value, String name) {
  final caret = value.selection.extentOffset;
  final token = _skillToken.firstMatch(value.text.substring(0, caret))!.group(1)!;
  final start = caret - token.length;
  final end = _skillTail.matchAsPrefix(value.text, caret)!.end;
  final replacement = end == value.text.length ? '$name ' : name;
  return value
      .replaced(TextRange(start: start, end: end), replacement)
      .copyWith(selection: TextSelection.collapsed(offset: start + replacement.length));
}

PaletteContent? agentPalette(List<SlashCommand> commands, TextEditingValue value) {
  final caret = value.selection.extentOffset;
  if (!value.selection.isCollapsed || caret < 0) return null;
  final token = _skillToken.firstMatch(value.text.substring(0, caret))?.group(1);
  if (token != null) {
    final matches = commands
        .where((c) => c.kind == SlashCommandKind.skill && c.name.toLowerCase().startsWith(token.toLowerCase()))
        .toList();
    if (matches.isEmpty) return null;
    return PaletteMatches(matches, typed: token.length > 1 && !matches.any((c) => c.name == token));
  }
  return PaletteContent.of(commands.where((c) => c.kind != SlashCommandKind.skill).toList(), value.text, caret: caret);
}

sealed class PaletteContent {
  const PaletteContent();

  static PaletteContent? of(List<SlashCommand> commands, String text, {int? caret}) {
    final draft = text;
    if (caret != null) {
      if (caret < 0 || caret > text.length) return null;
      text = text.substring(0, caret);
    }
    final input = parseSlashInput(text);
    if (input == null) return null;
    if (!input.hasArgs) {
      final completion = slashCompletionContext(commands, draft, caret ?? draft.length);
      return PaletteMatches(
        filterSlashCommands(commands, input.token),
        typed: input.token.isNotEmpty,
        hasSuffix: completion.suffix.isNotEmpty,
      );
    }
    if (input.rest!.trim().isNotEmpty ||
        (caret != null && draft.substring(caret).trim().isNotEmpty) ||
        text.contains('\n') ||
        text.contains('\r')) {
      return null;
    }
    final command = resolveSlashCommand(commands, input.token);
    if (command != null && (command.hint?.trim().isNotEmpty ?? false)) return PaletteHint(command);
    return null;
  }
}

final class PaletteMatches extends PaletteContent {
  const PaletteMatches(this.commands, {this.typed = false, this.hasSuffix = false});
  final List<SlashCommand> commands;

  final bool hasSuffix;

  final bool typed;
}

final class PaletteHint extends PaletteContent {
  const PaletteHint(this.command);
  final SlashCommand command;
}

class SlashPalette extends StatelessWidget {
  const SlashPalette({super.key, required this.content, required this.onPick, this.iconOf = slashIcon});

  final PaletteContent content;
  final ValueChanged<SlashCommand> onPick;

  final IconData Function(SlashCommand command) iconOf;

  static const _rowHeight = 56.0;
  static const _maxRows = 5.5;

  static const radius = AppShape.xl;
  static const rowInset = 6.0;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final dsh = DshColors.of(context);

    final Widget body = switch (content) {
      PaletteMatches(:final commands) when commands.isEmpty => Padding(
        padding: const EdgeInsets.fromLTRB(14, 14, 18, 14),
        child: Row(
          children: [
            SizedBox(width: 32, child: Icon(AppIcons.noResults, size: 20, color: dsh.textTertiary)),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                l10n.activitySlashNoMatch,
                style: theme.textTheme.bodySmall?.copyWith(color: dsh.textTertiary),
              ),
            ),
          ],
        ),
      ),
      PaletteMatches(:final commands, :final typed, :final hasSuffix) => ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: _rowHeight * _maxRows),
        child: Builder(
          builder: (context) {
            final rows = <Object>[
              for (final (i, command) in commands.indexed) ...[
                if (!typed && command.group != null && (i == 0 || commands[i - 1].group != command.group))
                  command.group!,
                command,
              ],
            ];
            return ListView.builder(
              shrinkWrap: true,
              padding: const EdgeInsets.symmetric(vertical: rowInset),
              itemCount: rows.length,
              itemBuilder: (context, i) => switch (rows[i]) {
                final String heading => _GroupHeading(heading),
                final command as SlashCommand => _CommandTile(
                  command: command,
                  icon: iconOf(command),
                  highlighted: typed && identical(command, commands.first),
                  hasSuffix: hasSuffix,
                  onTap: () => onPick(command),
                ),
              },
            );
          },
        ),
      ),
      PaletteHint(:final command) => Padding(
        padding: const EdgeInsets.symmetric(vertical: rowInset),
        child: _CommandTile(command: command, icon: iconOf(command), showHintOnly: true),
      ),
    };

    const shape = RoundedSuperellipseBorder(borderRadius: BorderRadius.all(Radius.circular(radius)));
    return Semantics(
      container: true,
      label: l10n.activitySlashCommands,
      child: GlassSurface(
        tier: GlassTier.sheet,
        borderRadius: const BorderRadius.all(Radius.circular(radius)),
        child: Material(
          color: DshSurfaces.of(context).backdropTop.withValues(alpha: 0.94),
          clipBehavior: Clip.antiAlias,
          shape: shape,
          child: SmoothSize(
            duration: AppMotion.of(context, AppMotion.quick),
            curve: AppMotion.std,
            alignment: Alignment.bottomCenter,
            child: body,
          ),
        ),
      ),
    );
  }
}

class _GroupHeading extends StatelessWidget {
  const _GroupHeading(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(14, 10, 18, 4),
    child: Semantics(
      header: true,
      child: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis, style: groupTitleStyle(context)),
    ),
  );
}

class _CommandTile extends StatelessWidget {
  const _CommandTile({
    required this.command,
    required this.icon,
    this.highlighted = false,
    this.showHintOnly = false,
    this.hasSuffix = false,
    this.onTap,
  });

  final SlashCommand command;
  final IconData icon;
  final bool highlighted;
  final bool hasSuffix;

  final bool showHintOnly;
  final VoidCallback? onTap;

  static const _shape = RoundedSuperellipseBorder(
    borderRadius: BorderRadius.all(Radius.circular(SlashPalette.radius - SlashPalette.rowInset)),
  );

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final dsh = DshColors.of(context);
    final hint = command.hint;
    final intent = command.kind == SlashCommandKind.skill
        ? l10n.activitySlashSkillIntent
        : slashPickInsertsText(command, hasSuffix: hasSuffix)
        ? l10n.activitySlashInsertIntent
        : l10n.activitySlashRunIntent;
    final description = showHintOnly
        ? (command.description.isEmpty
              ? l10n.activitySlashEnterArgs
              : l10n.activitySlashDescriptionArgs(command.description))
        : [intent, if (command.description.isNotEmpty) command.description].join(' · ');
    final named = command.label != command.name;

    return Semantics(
      button: onTap != null,
      label: l10n.activitySlashCommandSemantics(command.label, command.name),
      hint: description,
      onTap: onTap,
      excludeSemantics: true,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: SlashPalette.rowInset),
        child: Material(
          type: MaterialType.transparency,
          shape: _shape,
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            customBorder: _shape,
            child: AnimatedContainer(
              duration: AppMotion.of(context, AppMotion.quick),
              decoration: ShapeDecoration(
                color: colors.onSurface.withValues(alpha: highlighted ? 0.06 : 0),
                shape: _shape,
              ),
              constraints: const BoxConstraints(minHeight: 52),
              padding: const EdgeInsets.fromLTRB(2, 8, 12, 8),
              child: Row(
                children: [
                  SizedBox(width: 32, child: Icon(icon, size: 20, color: colors.onSurfaceVariant)),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text.rich(
                          TextSpan(
                            children: [
                              if (named)
                                TextSpan(
                                  text: '${command.label}  ',
                                  style: theme.textTheme.bodyMedium?.copyWith(
                                    fontWeight: FontWeight.w500,
                                    color: colors.onSurface,
                                    height: 1.35,
                                  ),
                                ),
                              TextSpan(
                                text: command.name.startsWith(r'$') ? command.name : '/${command.name}',
                                style: AppType.monoLabel(color: named ? colors.onSurfaceVariant : colors.onSurface),
                              ),
                              if (hint != null && hint.isNotEmpty)
                                TextSpan(
                                  text: ' $hint',
                                  style: AppType.monoLabel(color: dsh.textTertiary),
                                ),
                            ],
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        if (description.isNotEmpty)
                          Text(
                            description,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodySmall?.copyWith(color: dsh.textTertiary, height: 1.35),
                          ),
                      ],
                    ),
                  ),
                  AnimatedOpacity(
                    opacity: highlighted ? 1 : 0,
                    duration: AppMotion.of(context, AppMotion.quick),
                    child: Padding(
                      padding: const EdgeInsets.only(left: 8),
                      child: Icon(AppIcons.enterKey, size: 16, color: dsh.textTertiary),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

IconData slashIcon(SlashCommand command) =>
    command.kind == SlashCommandKind.skill ? AppIcons.skill : slashIconFor(command.name);

IconData slashIconFor(String name) => switch (name) {
  'new' => AppIcons.newChat,
  'model' => AppIcons.model,
  'compact' => AppIcons.compact,
  'permission' => AppIcons.permissions,
  'plan' => AppIcons.plan,
  'goal' => AppIcons.goal,
  'feedback' => AppIcons.feedback,
  'features' => AppIcons.allFeatures,
  'terminal' => AppIcons.terminal,
  _ => AppIcons.plugin,
};
