import 'dart:typed_data';

import 'authoring.dart';
import 'authoring_preview.dart';
import 'authoring_render.dart';
import 'authoring_run.dart';
import 'authoring_script_preview.dart';
import 'authoring_seed.dart';
import 'authoring_simulation.dart';
import 'backup.dart';
import 'director.dart';
import 'gameplay.dart';
import 'gameplay_bindings.dart';
import 'gameplay_cast.dart';
import 'gameplay_export.dart';
import 'gameplay_packs.dart';
import 'import_report.dart';
import 'inspection.dart';
import 'lorebook_library.dart';
import 'persona.dart';
import 'preset_library.dart';
import 'regex_library.dart';
import 'script_library.dart';
import 'scripts.dart';
import 'state.dart';
import 'tools.dart';
import 'worldinfo/world_info.dart' show WorldInfoSource;

part 'group.dart';

enum PresetSelectionSource { chat, chatInline, globalDefault, globalInline, stDefault }

class TavernPresetSelection {
  const TavernPresetSelection({
    required this.source,
    required this.boundPresetId,
    required this.defaultPresetId,
    required this.effectivePresetId,
    this.missingPresetIds = const [],
  });
  final PresetSelectionSource source;
  final String? boundPresetId;
  final String? defaultPresetId;
  final String? effectivePresetId;
  final List<String> missingPresetIds;
}

class TavernCharacter {
  const TavernCharacter({
    required this.id,
    required this.name,
    this.nickname,
    this.creator,
    this.tags = const [],
    this.avatarPath,
    this.theme,
    this.assets = const [],
    this.description = '',
    this.creatorNotes = '',
    this.greetings = const [],
    this.regexCount = 0,
    this.scriptCount = 0,
    this.hasLorebook = false,
    this.chatCount = 0,
    this.lastChatAt,
    this.importedAt,
    this.regexDiagnostics = const [],
  });

  final String id;
  final String name;
  final String? nickname;
  final String? creator;
  final List<String> tags;

  final String? avatarPath;

  final Object? theme;

  final List<TavernCharacterAsset> assets;
  final String description;

  final String creatorNotes;

  final List<String> greetings;

  final int regexCount;
  final int scriptCount;
  final bool hasLorebook;

  final int chatCount;
  final DateTime? lastChatAt;
  final DateTime? importedAt;

  final List<TavernRegexDiagnostic> regexDiagnostics;
}

class TavernCharacterAsset {
  const TavernCharacterAsset({this.type, this.name, this.uri, this.ext, this.localPath});

  final String? type;
  final String? name;

  final String? uri;
  final String? ext;

  final String? localPath;
}

class TavernChatSummary {
  TavernChatSummary({
    required this.id,
    required this.characterId,
    required this.title,
    required this.updatedAt,
    this.lastText,
    this.messageCount = 0,
    this.kind = TavernChatKind.single,
    List<String> memberCharacterIds = const [],
  }) : memberCharacterIds = List<String>.unmodifiable(memberCharacterIds);

  final String id;
  final String characterId;
  final String title;
  final DateTime updatedAt;

  final String? lastText;
  final int messageCount;
  final TavernChatKind kind;
  final List<String> memberCharacterIds;
}

enum TavernRole { user, character, narrator, system }

class TavernMessage {
  const TavernMessage({
    required this.nodeId,
    required this.role,
    required this.speaker,
    required this.text,
    required this.at,
    this.parentId,
    this.reasoning,
    this.siblingIndex = 0,
    this.siblingCount = 1,
    this.hidden = false,
    this.usage,
    this.reportedUsage,
    this.speakerCharacterId,
  });

  final String nodeId;
  final String? parentId;
  final TavernRole role;

  final String speaker;

  final String? speakerCharacterId;

  final String text;
  final String? reasoning;
  final DateTime at;
  final int siblingIndex;
  final int siblingCount;

  final bool hidden;
  final TavernUsage? usage;

  final TavernUsage? reportedUsage;
}

class TavernTreeNode {
  const TavernTreeNode({
    required this.nodeId,
    required this.role,
    required this.speaker,
    required this.preview,
    required this.at,
    required this.isCurrentPath,
    this.parentId,
    this.siblingIndex = 0,
    this.siblingCount = 1,
    this.hidden = false,
    this.branchName,
    this.speakerCharacterId,
  });

  final String nodeId;
  final String? parentId;
  final TavernRole role;
  final String speaker;

  final String preview;
  final DateTime at;

  final bool isCurrentPath;
  final int siblingIndex;
  final int siblingCount;
  final bool hidden;

  final String? branchName;
  final String? speakerCharacterId;
}

class TavernUsage {
  const TavernUsage({this.promptTokens = 0, this.cacheHitTokens = 0, this.completionTokens = 0, this.model});

  final int promptTokens;
  final int cacheHitTokens;
  final int completionTokens;
  final String? model;
}

class TavernPathUsage {
  const TavernPathUsage({
    required this.model,
    required this.utcWeekday,
    required this.utcHour,
    required this.promptTokens,
    required this.cacheHitTokens,
    required this.completionTokens,
    required this.replyCount,
  });

  final String? model;

  final int utcWeekday;

  final int utcHour;
  final int promptTokens;
  final int cacheHitTokens;
  final int completionTokens;
  final int replyCount;
}

class TavernToolTurnSummary {
  const TavernToolTurnSummary({required this.logicalTurnId, required this.replyNodeId});

  final String logicalTurnId;

  final String? replyNodeId;
}

sealed class TavernEvent {
  const TavernEvent();
}

class TavernTurnSnapshot extends TavernEvent {
  const TavernTurnSnapshot({
    required this.chatId,
    required this.generationType,
    required this.startedAt,
    this.message,
    this.logicalTurnId,
  });

  final String chatId;
  final String generationType;
  final DateTime startedAt;
  final String? logicalTurnId;

  final TavernMessage? message;
}

class TavernTurnStarted extends TavernEvent {
  const TavernTurnStarted(this.message, {this.logicalTurnId});

  final TavernMessage message;
  final String? logicalTurnId;
}

class TavernToolActivity extends TavernEvent {
  const TavernToolActivity(this.logicalTurnId, {this.requestId, this.executionId, this.proposalId});
  final String logicalTurnId;
  final String? requestId;
  final String? executionId;
  final String? proposalId;
}

class TavernTextDelta extends TavernEvent {
  const TavernTextDelta(this.nodeId, this.text);
  final String nodeId;
  final String text;
}

class TavernReasoningDelta extends TavernEvent {
  const TavernReasoningDelta(this.nodeId, this.text);
  final String nodeId;
  final String text;
}

class TavernTurnDone extends TavernEvent {
  TavernTurnDone(this.message, {this.finishReason, this.logicalTurnId, List<TavernScriptIssue> hookIssues = const []})
    : hookIssues = List.unmodifiable(hookIssues);

  final TavernMessage message;

  final String? finishReason;
  final String? logicalTurnId;
  final List<TavernScriptIssue> hookIssues;
}

enum TavernFailure {
  noKey,
  badKey,
  busy,
  network,
  server,
  contextTooLong,
  cancelled,
  invalidCard,
  insufficientBalance,
  invalidParameters,
  toolFailure,
}

class TavernTurnFailed extends TavernEvent {
  TavernTurnFailed(
    this.kind, {
    this.detail,
    this.partial,
    this.logicalTurnId,
    this.toolFailureCode,
    List<TavernScriptIssue> hookIssues = const [],
  }) : hookIssues = List.unmodifiable(hookIssues);
  final TavernFailure kind;
  final String? logicalTurnId;

  final String? toolFailureCode;

  final String? detail;

  final TavernMessage? partial;
  final List<TavernScriptIssue> hookIssues;
}

enum TavernCardFormat { png, json, charx }

final class TavernChatFile {
  TavernChatFile({required this.fileName, required Uint8List bytes})
    : bytes = Uint8List.fromList(bytes).asUnmodifiableView();

  final String fileName;
  final Uint8List bytes;
}

final class TavernChatImportResult {
  TavernChatImportResult({
    required List<String> chatIds,
    required Map<String, String> chatsByFile,
    required List<String> notices,
  }) : chatIds = List<String>.unmodifiable(chatIds),
       chatsByFile = Map<String, String>.unmodifiable(chatsByFile),
       notices = List<String>.unmodifiable(notices);

  final List<String> chatIds;
  final Map<String, String> chatsByFile;
  final List<String> notices;
}

final class TavernDeepSeekSession {
  const TavernDeepSeekSession({
    required this.id,
    required this.title,
    required this.messageCount,
    this.updatedAt,
    this.imported,
  });

  final String id;

  final String title;
  final int messageCount;
  final DateTime? updatedAt;

  final TavernDeepSeekImported? imported;
}

final class TavernDeepSeekImported {
  const TavernDeepSeekImported({required this.sessionId, required this.characterId, required this.chatId});

  final String sessionId;
  final String characterId;
  final String chatId;
}

class TavernModelConfig {
  const TavernModelConfig({
    required this.apiKey,
    this.baseUrl = 'https://api.deepseek.com',
    this.model = 'deepseek-flash',
    this.deepseek = true,
    this.thinking = false,
    this.headers = const {},
    this.auxiliary,
  });

  final Future<String?> Function() apiKey;
  final String baseUrl;
  final String model;

  final bool deepseek;
  final bool thinking;

  final Map<String, String> headers;

  final TavernModelConfig? auxiliary;
}

abstract interface class Tavern {
  TavernScriptBridge get scripts;


  Future<TavernAuthoringDraft> createAuthoringDraft(List<TavernAuthoringTarget> targets);
  Future<TavernAuthoringDraft?> readAuthoringDraft(String draftId);

  Future<List<TavernAuthoringDraftSummary>> listAuthoringDrafts();

  Future<TavernAuthoringDraft> editAuthoringDraft(
    String draftId, {
    required int draftRevision,
    required List<TavernAuthoringChange> changes,
  });

  Future<TavernAuthoringDraft> rebaseAuthoringDraft(
    String draftId, {
    required int draftRevision,
    required List<TavernAuthoringChange> changes,
  });
  Future<void> deleteAuthoringDraft(String draftId, {required int draftRevision});

  Future<TavernAuthoringPreview> previewAuthoringDraft(
    String draftId, {
    required int draftRevision,
    required List<String> changeIds,
  });
  Future<TavernAuthoringRegexTest> testAuthoringRegex(
    String draftId, {
    required int draftRevision,
    required List<String> changeIds,
    required String physicalResourceId,
    required String scriptPath,
    required String text,
  });

  Future<TavernAuthoringReceipt> applyAuthoringChanges(
    String draftId, {
    required int draftRevision,
    required String physicalResourceId,
    required List<String> changeIds,
    required TavernAuthorityRevision expectedAuthorityRevision,
    required String operationId,
  });

  Future<TavernAuthoringOperation?> readAuthoringOperation(String operationId, {required String domainId});

  Future<List<TavernAuthoringRevisionSummary>> listAuthoringRevisions(String physicalResourceId);

  Future<TavernAuthoringReceipt> restoreAuthoringRevision(
    String physicalResourceId, {
    required TavernAuthorityRevision revision,
    required TavernAuthorityRevision expectedAuthorityRevision,
    required String operationId,
  });

  TavernAuthoringRun startAuthoringRun(
    TavernAuthoringRunRequest request, {
    TavernAuthoringPromptHost? promptHost,
    TavernAuthoringPreviewHost? renderHost,
  });
  Future<TavernAuthoringRunSnapshot?> readAuthoringRun(String runId);
  Future<List<TavernAuthoringRunSummary>> listAuthoringRuns({String? draftId, int limit = 30, String? beforeRunId});
  Future<TavernAuthoringToolReceipt?> readAuthoringToolReceipt(String runId, String receiptId);
  Future<void> cancelAuthoringRun(String runId);

  Future<TavernAuthoringDraft> createAuthoringSeed(TavernAuthoringSeedInput input);

  Future<TavernAuthoringSaveAsReceipt> saveAuthoringAsNew(
    String draftId, {
    required int draftRevision,
    required String physicalResourceId,
    required List<String> changeIds,
    required String operationId,
    required TavernAuthoringMediaSelection media,
    String? domainId,
  });

  TavernAuthoringTask<TavernAuthoringPromptPreview> previewAuthoringPrompt(
    TavernAuthoringPromptRequest request, {
    TavernAuthoringPromptHost? host,
  });

  TavernAuthoringTask<TavernAuthoringRenderResult> renderAuthoringDraft(
    TavernAuthoringRenderRequest request, {
    required TavernAuthoringPreviewHost host,
  });

  TavernAuthoringSimulationTask simulateAuthoringDraft(TavernAuthoringSimulationRequest request);


  Future<TavernPackImportResult> importGameplayPack(Uint8List bytes);

  Future<List<TavernPackVersion>> listGameplayPacks({bool includeRemoved = false});

  Future<TavernPackVersion?> readGameplayPack(TavernPackVersionRef ref);

  Future<TavernPackResource?> readGameplayPackResource(TavernPackVersionRef ref, String localId);

  Future<Uint8List> exportInstalledGameplayPack(TavernPackVersionRef ref);

  Future<TavernPackRemovalReceipt> removeGameplayPackVersion(
    TavernPackVersionRef ref, {
    required TavernGameplayRevision expected,
    required String operationId,
  });

  Future<TavernPackScopeSnapshot> readGameplayBindings(TavernPackScopeTarget scope);

  Future<TavernPackBindingReceipt> updateGameplayBindings(
    TavernPackScopeTarget scope, {
    required TavernGameplayRevision expected,
    required String operationId,
    required List<TavernPackBindingEdit> edits,
  });

  Future<TavernGameplayResolution> resolveGameplayConfig(
    TavernGameplayContext context, {
    List<TavernPackScopePreview> proposedScopes = const [],
    bool validateCurrentState = false,
  });

  Future<TavernCastImportResult> importDshgoCastMember(
    TavernCastSource source,
    String localCastId, {
    required String operationId,
    String? domainId,
  });

  Future<TavernCastImportResult?> readDshgoCastImport(String domainId, String operationId);

  Future<TavernGameplayExportPreview> previewGameplayExport(TavernGameplayExportRequest request);

  Future<Uint8List> exportCharacterWithPacks(TavernGameplayExportRequest request, {required String expectedPreviewId});

  Future<Uint8List> exportGameplayPackFromDraft(
    TavernGameplayExportRequest request, {
    required String expectedPreviewId,
  });


  Future<TavernImportReport?> readImportReport(TavernImportKind kind, String assetId);

  Future<TavernImportReport> recheckImport(TavernImportKind kind, String assetId);

  Stream<List<TavernCharacter>> watchCharacters();

  Future<TavernCharacter?> character(String id);

  Future<Map<String, Object?>?> characterFields(String characterId);

  Future<TavernCharacter> updateCharacterFields(String characterId, Map<String, Object?> fields);

  Future<TavernCharacter> addCharacterBookEntry(String characterId, Map<String, Object?> entry);

  Future<TavernCharacter> updateCharacterBookEntry(String characterId, int index, Map<String, Object?> fields);

  Future<TavernCharacter> deleteCharacterBookEntry(String characterId, int index);

  Future<Map<String, Object?>> previewCharacterBook(String characterId, String text, {String? chatId, int seed = 0});

  Future<TavernCharacter> importCard(Uint8List bytes, {String? fileName});

  Future<Uint8List> exportCard(String characterId, {TavernCardFormat format = TavernCardFormat.png});

  Future<void> deleteCharacter(String characterId);


  Stream<List<TavernPersona>> watchPersonas();

  Future<TavernPersona?> persona(String personaId);

  Future<TavernPersona> createPersona({
    required String name,
    String description = '',
    String? avatarPath,
    int descriptionPosition = PersonaDescriptionPosition.inPrompt,
  });

  Future<TavernPersona> updatePersona(
    String personaId, {
    String? name,
    String? description,
    String? avatarPath,
    bool clearAvatar = false,
    int? descriptionPosition,
  });

  Future<void> deletePersona(String personaId);

  Future<PersonaSelection> personaSelection({String? chatId});

  Future<void> setDefaultPersona(String? personaId);

  Future<void> bindPersona(String chatId, String? personaId);


  Stream<List<TavernChatSummary>> watchChats({String? characterId});

  Future<List<DateTime>> sentTimes(DateTime from, DateTime to);

  Future<String> createChat(String characterId, {int greeting = 0});

  Future<String> createGroupChat(
    List<String> characterIds, {
    String? hostCharacterId,
    String? title,
    TavernGroupActivation activation = TavernGroupActivation.natural,
    int maxSpeakersPerTurn = 3,
    bool allowSelfResponses = false,
    bool addGreetings = true,
  });
  Future<TavernGroupChat?> groupChat(String chatId);
  Stream<TavernGroupChat?> watchGroupChat(String chatId);
  Future<TavernGroupChat> addGroupMember(
    String chatId,
    String characterId, {
    double? talkativeness,
    bool muted = false,
    TavernGroupModelRole? modelRole,
  });
  Future<TavernGroupChat> updateGroupMember(
    String chatId,
    String characterId, {
    double? talkativeness,
    bool? muted,
    TavernGroupModelRole? modelRole,
  });
  Future<TavernGroupChat> removeGroupMember(String chatId, String characterId);
  Future<TavernGroupChat> reorderGroupMembers(String chatId, List<String> characterIds);

  Future<TavernGroupChat> updateGroupChat(
    String chatId, {
    String? title,
    TavernGroupActivation? activation,
    int? maxSpeakersPerTurn,
    bool? allowSelfResponses,
  });

  Stream<TavernGroupEvent> sendGroup(String chatId, String text, {String? speakerCharacterId});

  Stream<TavernGroupEvent> resumeGroupTurn(String chatId);

  Future<TavernChatImportResult> importChats(
    String characterId,
    List<TavernChatFile> files, {
    Map<String, String> lorebookIds = const {},
  });

  Future<List<TavernChatFile>> exportChat(String chatId, {String? fileName});

  Future<List<TavernDeepSeekSession>> inspectDeepSeekExport(String zipPath);

  Future<List<TavernDeepSeekImported>> importDeepSeekSessions(String zipPath, List<String> sessionIds);

  Future<void> deleteChat(String chatId);

  Future<List<TavernMessage>> path(String chatId, {int limit = 60, String? beforeNodeId});

  Future<List<TavernPathUsage>> pathUsage(String chatId);

  Future<List<TavernTreeNode>> tree(String chatId);

  Future<Map<String, Object?>> readVariables(String chatId);

  Future<TavernStateSnapshot> readState(String chatId);

  Future<TavernStateEditResult> setStateValue(String chatId, String path, Object? value, {String? expectedNodeId});

  Future<List<TavernAgentRun>> readAgentRuns(String chatId, {String? nodeId, int limit = 50});

  Future<List<TavernToolTurnSummary>> recentToolTurns(String chatId, {int limit = 20});

  Future<TavernToolTurnSnapshot?> readToolTurn(String logicalTurnId);
  Future<TavernToolReceipt?> readToolReceipt(String executionId);

  Future<TavernToolReceipt> rollDice(
    String chatId, {
    required String actionId,
    required String dice,
    String? label,
    int? target,
    String? expectedNodeId,
  });

  Future<TavernMemoryDecisionReceipt> resolveMemoryProposal(
    String proposalId, {
    required String decisionId,
    required int expectedVersion,
    required TavernMemoryDecision decision,
    required TavernToolContextAnchor expectedContextAnchor,
  });
  Future<TavernToolPolicySnapshot> readToolPolicy({String? chatId});

  Future<TavernToolPolicyWriteResult> setToolPolicy(Map<String, Object?> patch, {String? chatId});

  Stream<void> pathChanges(String chatId);

  Future<TavernTurnInspection?> inspectTurn(String chatId, {String? nodeId});

  Future<TavernDisplayResult> displayText(
    String chatId, {
    String? nodeId,
    String? text,
    TavernRole? role,
    String? speaker,
    num? depth,
    bool reasoning = false,
  });


  Stream<TavernEvent> send(String chatId, String text);

  Future<TavernMessage> sendOnly(String chatId, String text);

  Future<TavernMessage> narrate(String chatId, String text, {String? speaker});

  Stream<TavernEvent> regenerate(String chatId, String nodeId);

  Stream<TavernEvent> continueReply(String chatId, String nodeId);

  Stream<TavernEvent> impersonate(String chatId);

  Stream<TavernEvent> resumeTurn(String chatId);

  void stop(String chatId);


  Future<void> selectSibling(String chatId, String nodeId, [int? index]);

  Future<void> selectNode(String chatId, String nodeId, {bool restoreDescendants = false});

  Future<void> nameBranch(String chatId, String nodeId, String? name);

  Future<void> deleteMessage(String chatId, String nodeId);

  Future<void> edit(String chatId, String nodeId, String text);

  Future<String> deleteFrom(String chatId, String nodeId);

  Future<bool> undoDeleteFrom(String chatId, String deletionId);

  Future<List<TavernMessage>> searchChat(String chatId, String query, {int limit = 50});

  Future<void> setHidden(String chatId, String nodeId, bool hidden);


  Future<List<TavernPresetSummary>> listPresets();
  Stream<List<TavernPresetSummary>> watchPresets();
  Future<TavernPreset?> preset(String presetId);

  Future<TavernPresetImportResult> importPreset(String text, {String? fileName});

  Future<TavernPresetImportResult> updatePreset(String presetId, Map<String, Object?> patch, {String? name});
  Future<TavernPresetImportResult> updatePresetPrompt(String presetId, String identifier, Map<String, Object?> patch);

  Future<TavernPresetImportResult> setPresetOrder(String presetId, List<String> identifiers);
  Future<TavernPresetImportResult> setPresetPromptEnabled(String presetId, String identifier, bool enabled);

  Future<String> exportPreset(String presetId);

  Future<TavernPresetSelection> presetSelection({String? chatId});
  Future<void> setDefaultPreset(String? presetId);

  Future<void> updateDefaultPresetNumbers(Map<String, num> fields);

  Future<void> bindPreset(String chatId, String? presetId);

  Future<void> deletePreset(String presetId);


  Future<List<TavernScriptLibraryEntry>> listGlobalScripts();
  Stream<List<TavernScriptLibraryEntry>> watchGlobalScripts();

  Future<List<TavernScriptLibraryEntry>> importGlobalScripts(String text);
  Future<TavernScriptLibraryEntry> setGlobalScriptEnabled(String id, bool enabled);

  Future<void> setGlobalScriptOrder(List<String> ids, {String? folderId});

  Future<void> deleteGlobalScript(String id);

  Future<String> exportGlobalScripts({String? id});

  Future<TavernChatScripts> chatScripts(String chatId, {String? characterId});

  Stream<TavernChatScripts> watchChatScripts(String chatId, {String? characterId});


  Future<List<TavernRegexScript>> listRegexScripts();
  Future<TavernRegexImportResult> importRegexScripts(String text);

  Future<TavernRegexScript> updateRegexScript(String regexId, Map<String, Object?> patch);
  Future<TavernRegexScript> setRegexEnabled(String regexId, bool enabled);
  Future<void> deleteRegex(String regexId);

  Future<String> exportRegex({String? regexId});


  Future<List<TavernLorebookSummary>> listLorebooks();

  Future<TavernLorebookImportResult> importLorebook(String text, {String? fileName});
  Future<Map<String, Object?>?> lorebook(String id);
  Future<void> putLorebook(String id, Map<String, Object?> json);
  Future<String> exportLorebook(String id);

  Future<void> deleteLorebook(String id);

  Future<void> bindLorebooks(
    List<String> ids, {
    WorldInfoSource source = WorldInfoSource.global,
    String? chatId,
    String? characterId,
    String? personaId,
  });


  void configure(TavernModelConfig config);

  Future<Map<String, Object?>> readSettings({String? chatId});

  Future<void> setSettings(Map<String, Object?> patch, {String? chatId});

  Future<TavernDirectorSnapshot> readDirector(String chatId);

  Stream<TavernDirectorSnapshot> watchDirector(String chatId);

  Future<TavernDirectorRun> runDirector(String chatId);

  Future<List<TavernDirectorEvent>> readDirectorEvents(String chatId, {int limit = 50, String? beforeEventId});

  Future<TavernBackupInfo> backup(String destinationPath);

  Future<void> close();
}

class TavernImportError implements Exception {
  const TavernImportError(this.message, {this.isLorebook = false});
  final String message;
  final bool isLorebook;

  @override
  String toString() => 'TavernImportError: $message';
}
