import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../runtime/runtime_state.dart';
import 'phone_state.dart';

final _skillOutcomesProvider = Provider<StreamController<PhoneSkillOutcomeEvent>>((ref) {
  final outcomes = StreamController<PhoneSkillOutcomeEvent>.broadcast(sync: true);
  ref.onDispose(outcomes.close);
  return outcomes;
});

class PhoneSkillsController extends AsyncNotifier<PhoneSkillListing> {
  PhoneChannel get _channel => ref.read(phoneChannelProvider);
  Stream<PhoneSkillOutcomeEvent> get outcomes => ref.read(_skillOutcomesProvider).stream;

  @override
  Future<PhoneSkillListing> build() async {
    final owner = ref;
    owner.watch(localRuntimeProvider.select((s) => s.status.installedVersion));
    final channel = owner.read(phoneChannelProvider);
    final outcomes = owner.read(_skillOutcomesProvider);
    var initialRead = true;
    var changed = false;
    var refreshing = false;
    Future<void> refresh() async {
      if (initialRead || refreshing) {
        changed = true;
        return;
      }
      refreshing = true;
      try {
        do {
          changed = false;
          await reload();
        } while (changed && owner.mounted);
      } finally {
        refreshing = false;
      }
    }

    StreamSubscription<PhoneSkillEvent> listen() {
      final sub = channel.skillEvents.listen((event) {
        if (event is PhoneSkillOutcomeEvent) outcomes.add(event);
        refresh();
      }, onError: (_) => refresh());
      owner.onDispose(sub.cancel);
      return sub;
    }

    final early = channel.canListenBeforeSkillListing ? listen() : null;
    late final PhoneSkillListing listing;
    try {
      listing = await channel.listSkills();
    } catch (_) {
      unawaited(early?.cancel());
      rethrow;
    }
    if (!owner.mounted) return listing;
    initialRead = false;
    if (early == null) listen();
    return changed ? channel.listSkills() : listing;
  }

  Future<void> reload() async {
    final owner = ref;
    final channel = owner.read(phoneChannelProvider);
    final next = await AsyncValue.guard(channel.listSkills);
    if (owner.mounted) state = next;
  }

  Future<void> setLearn(bool on) async {
    await _channel.setSkillLearning(on);
    await reload();
  }

  Future<PhoneSkill> importMarkdown(String markdown) => _then(_channel.importSkillMarkdown(markdown));

  Future<PhoneSkill> accept(String draftId, {PhoneSkillSections? edited, String? acceptedFingerprint}) =>
      _then(_channel.acceptSkill(draftId, edited: edited, acceptedFingerprint: acceptedFingerprint), reloadOnChanged: true);

  Future<void> discard(String draftId) => _then(_channel.discardSkill(draftId));

  Future<PhoneSkill> save(
    String name, {
    String? display,
    String? description,
    String? whenToUse,
    PhoneSkillSections? sections,
    Map<String, String>? sectionEdits,
  }) => _then(
    _channel.saveSkill(name, display: display, description: description, whenToUse: whenToUse,
        sections: sections, sectionEdits: sectionEdits),
  );

  Future<PhoneSkill> setEnabled(String name, bool on) => _then(_channel.setSkillEnabled(name, on));

  Future<PhoneSkill> restore(String name, {int? expectedVersion}) =>
      _then(_channel.restoreSkill(name, expectedVersion: expectedVersion));

  Future<PhoneSkill> removeScript(String name) => _then(_channel.removeScript(name));

  Future<PhoneSkill> renameScriptParameter(String name, String parameter, String newName, {SkillWireMap? expectedTarget}) =>
      _then(_channel.renameScriptParameter(name, parameter, newName, expectedTarget: expectedTarget));

  Future<void> delete(String name) => _then(_channel.deleteSkill(name));

  Future<T> _then<T>(Future<T> action, {bool reloadOnChanged = false}) async {
    final owner = ref;
    final T result;
    try {
      result = await action;
    } on PhoneSkillException catch (e) {
      if (owner.mounted && (e.code == 'io' || (reloadOnChanged && e.code == 'changed'))) await reload();
      rethrow;
    }
    if (owner.mounted) await reload();
    return result;
  }
}

final phoneSkillsProvider = AsyncNotifierProvider<PhoneSkillsController, PhoneSkillListing>(PhoneSkillsController.new);

final phoneSkillDetailProvider = FutureProvider.autoDispose.family<PhoneSkill, String>((ref, name) {
  ref.watch(phoneSkillsProvider);
  return ref.read(phoneChannelProvider).getSkill(name);
});

final phoneAppInfoProvider = FutureProvider.autoDispose.family<Map<String, ({String label, Uint8List icon})>, String>(
  (ref, packages) => ref.read(phoneChannelProvider).appInfo(packages.isEmpty ? const [] : packages.split(',')),
);

String appInfoKey(Iterable<String> packages) => (packages.toSet().toList()..sort()).join(',');
