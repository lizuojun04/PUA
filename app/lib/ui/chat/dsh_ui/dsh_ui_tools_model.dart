part of 'dsh_ui_model.dart';


enum DshUiTimerMode {
  down,

  up,

  until,
}

const dshUiTimerLongest = 24 * 3600;

final class DshUiTimer extends DshUiNode {
  const DshUiTimer({required super.path, required this.mode, this.label, this.seconds = 0, this.until});

  final DshUiTimerMode mode;
  final String? label;

  final int seconds;

  final DateTime? until;
}

DshUiNode _timer(Map<String, Object?> raw, String path, _Ctx ctx) {
  final label = _clip(_string(raw['label'] ?? raw['title']), DshUiLimits.label);
  final rawUntil = raw['until'] ?? raw['to'] ?? raw['date'];
  if (raw['type'] == 'countdown' || rawUntil != null) {
    final until = rawUntil is String ? DateTime.tryParse(rawUntil.trim()) : null;
    if (until == null) return ctx.broken('$path.until', appL10n.viewUiTimerUntil, type: 'countdown');
    return DshUiTimer(path: path, mode: DshUiTimerMode.until, label: label, until: until);
  }
  final rawSeconds = raw['seconds'] ?? raw['duration'];
  final minutes = raw['minutes'];
  const ceiling = dshUiTimerLongest + 1.0;
  final seconds = switch ((rawSeconds, minutes)) {
    (final num s, _) when s.isFinite => s.clamp(-1.0, ceiling).round(),
    (null, final num m) when m.isFinite => (m.clamp(-1.0, ceiling / 60) * 60).round(),
    _ => null,
  };
  if (seconds == null || seconds <= 0) {
    if (rawSeconds == null && minutes == null) {
      return DshUiTimer(path: path, mode: DshUiTimerMode.up, label: label);
    }
    return ctx.broken('$path.seconds', appL10n.viewUiTimerSeconds, type: 'timer');
  }
  if (seconds > dshUiTimerLongest) ctx.note('$path.seconds', appL10n.viewUiTimerSeconds);
  return DshUiTimer(path: path, mode: DshUiTimerMode.down, label: label, seconds: seconds.clamp(1, dshUiTimerLongest));
}


const dshUiChecklistItems = 30;

final class DshUiCheckItem {
  const DshUiCheckItem(this.label, {this.detail, this.done = false});

  final String label;
  final String? detail;

  final bool done;
}

final class DshUiChecklist extends DshUiNode {
  const DshUiChecklist({required super.path, required this.items, this.label, super.truncation});

  final String? label;
  final List<DshUiCheckItem> items;
}

DshUiNode _checklist(Map<String, Object?> raw, String path, _Ctx ctx) {
  final rawItems = raw['items'] ?? raw['options'];
  if (rawItems is! List || rawItems.isEmpty) {
    return ctx.broken('$path.items', appL10n.viewUiNoOptions, type: 'checklist');
  }
  final items = <DshUiCheckItem>[];
  for (final item in rawItems) {
    if (items.length == dshUiChecklistItems) break;
    final label = _string(item is Map ? item['label'] ?? item['text'] : item)?.trim();
    if (label == null || label.isEmpty) continue;
    items.add(
      DshUiCheckItem(
        _clip(label, DshUiLimits.label)!,
        detail: item is Map ? _clip(_string(item['detail'])?.trim(), DshUiLimits.label) : null,
        done: item is Map && (item['done'] == true || item['checked'] == true),
      ),
    );
  }
  if (items.isEmpty) return ctx.broken('$path.items', appL10n.viewUiNoOptions, type: 'checklist');
  final cut = rawItems.length > dshUiChecklistItems;
  if (cut) ctx.note('$path.items', appL10n.viewUiItemLimit(rawItems.length, dshUiChecklistItems));
  return DshUiChecklist(
    path: path,
    label: _clip(_string(raw['label'] ?? raw['title']), DshUiLimits.label),
    items: List.unmodifiable(items),
    truncation: cut ? appL10n.viewUiTruncated(appL10n.viewUiChecklistFirst(dshUiChecklistItems)) : null,
  );
}
