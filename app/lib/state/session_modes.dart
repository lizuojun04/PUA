import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'chat_state.dart';

class SessionModes {
  const SessionModes({this.preset, this.plan = false, this.agentPreset});

  static const unknown = SessionModes();

  final String? preset;

  final bool plan;

  final String? agentPreset;

  bool get risky => preset == 'danger-full-access' || preset == 'auto';

  @override
  bool operator ==(Object other) =>
      other is SessionModes && other.preset == preset && other.plan == plan && other.agentPreset == agentPreset;

  @override
  int get hashCode => Object.hash(preset, plan, agentPreset);
}

final _modesCache = Expando<
  ({int epoch, int asOfSeq, String? basePreset, bool basePlan, int? lastSeq, String? preset, bool plan})
>('sessionModes');

SessionModes foldSessionModes(SessionProjections projections, Iterable<SessionLogEvent> events) {
  final basePreset = projections.permissionPreset;
  final planValue = projections.values['plan'];
  final basePlan = planValue is Map && planValue['active'] == true;
  if (events is SessionLogView) {
    final cached = _modesCache[events];
    final bool incremental =
        cached != null &&
        cached.epoch == events.epoch &&
        cached.asOfSeq == projections.asOfSeq &&
        cached.basePreset == basePreset &&
        cached.basePlan == basePlan;
    var preset = incremental ? cached.preset : basePreset;
    var plan = incremental ? cached.plan : basePlan;
    var lastSeq = incremental ? cached.lastSeq : null;
    final fromSeq = lastSeq ?? projections.asOfSeq;
    for (final event in events.eventsAfter(fromSeq)) {
      lastSeq = event.seq;
      switch (event) {
        case PermissionPresetChangedEvent(preset: final next) when next.isNotEmpty:
          preset = next;
        case UnknownEvent(type: 'plan/mode', :final data):
          plan = data['active'] == true;
        default:
          break;
      }
    }
    _modesCache[events] = (
      epoch: events.epoch,
      asOfSeq: projections.asOfSeq,
      basePreset: basePreset,
      basePlan: basePlan,
      lastSeq: lastSeq,
      preset: preset,
      plan: plan,
    );
    return SessionModes(preset: preset, plan: plan, agentPreset: projections.agentPreset);
  }
  var preset = basePreset;
  var plan = basePlan;
  for (final event in events) {
    if (event.seq <= projections.asOfSeq) continue;
    switch (event) {
      case PermissionPresetChangedEvent(preset: final next) when next.isNotEmpty:
        preset = next;
      case UnknownEvent(type: 'plan/mode', :final data):
        plan = data['active'] == true;
      default:
        break;
    }
  }
  return SessionModes(preset: preset, plan: plan, agentPreset: projections.agentPreset);
}

final sessionModesProvider = Provider.autoDispose.family<SessionModes, String>((ref, sessionId) {
  ref.watch(chatProvider(sessionId).select((s) => s.turns));
  final chat = ref.read(chatProvider(sessionId).notifier);
  return foldSessionModes(chat.projections, chat.events);
});
