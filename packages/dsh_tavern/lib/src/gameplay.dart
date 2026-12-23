import 'gameplay_packs.dart';

final class TavernGameplayContext {
  const TavernGameplayContext({required this.characterId, this.chatId});

  final String characterId;
  final String? chatId;
}

enum TavernGameplayScope { global, character, chat }

final class TavernPackScopePreview {
  const TavernPackScopePreview({required this.scope, required this.bindings, this.targetId});

  final TavernGameplayScope scope;
  final String? targetId;
  final List<TavernPackBindingPreview> bindings;
}

final class TavernPackBindingPreview {
  const TavernPackBindingPreview({
    required this.bindingId,
    required this.packRef,
    this.enabled = true,
    this.aliases = const {},
  });

  final String bindingId;
  final TavernPackVersionRef packRef;
  final bool enabled;
  final Map<String, String> aliases;
}

final class TavernGameplayResolution {
  const TavernGameplayResolution({
    required this.context,
    required this.hostCharacterId,
    required this.rawPresent,
    required this.raw,
    required this.effective,
    required this.sources,
    required this.fieldSources,
    required this.resources,
    required this.definitions,
    required this.conflicts,
    required this.effectiveConfigId,
    this.currentState,
  });

  final TavernGameplayContext context;
  final String hostCharacterId;

  final bool rawPresent;
  final Object? raw;
  final Object? effective;
  final List<Map<String, Object?>> sources;
  final List<Map<String, Object?>> fieldSources;

  final List<Map<String, Object?>> resources;
  final List<Map<String, Object?>> definitions;
  final List<Map<String, Object?>> conflicts;
  final ({
    Map<String, Object?> source,
    bool valueExists,
    Object? value,
    bool validated,
    List<Map<String, Object?>> issues,
  })?
  currentState;

  final String effectiveConfigId;
}
