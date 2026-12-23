// SPDX-FileCopyrightText: 2026 CikeSeven
// SPDX-License-Identifier: MIT

import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../agents/header_agents.dart' show HeaderBack;
import '../engine/file_sharing_actions.dart';
import '../engine/root_maintenance_banner.dart';
import '../../diagnostics/app_error_log.dart';
import '../../desktop/platform.dart';
import '../../feel/feel.dart';
import '../../l10n/l10n.dart';
import '../../notify/chat_alerts.dart' show AlertKind, approvalText, questionText;
import '../../runtime/local_footprint.dart' show RuntimeMissing;
import '../../runtime/runtime_bridge.dart' show RuntimePhase;
import '../../runtime/runtime_state.dart' show localRuntimeProvider;
import '../../speech/read_aloud.dart';
import '../speech/voice_call_page.dart';
import '../../state/agents_state.dart' show subagentParentProvider;
import '../../state/attachments.dart';
import '../../state/balance_state.dart';
import '../../state/chat_error_text.dart';
import '../../state/chat_state.dart';
import '../../state/session_hub.dart';
import '../../state/commands_state.dart';
import '../../state/compose_inbox.dart';
import '../../state/composer_insert.dart';
import '../../state/phone_skill_use.dart';
import '../../state/composer_quote.dart';
import '../../state/connection_state.dart';
import '../../state/draft_store.dart';
import '../../state/drawer_view_state.dart';
import '../../state/engine_control.dart';
import '../../state/engine_settings_state.dart' show engineSettingsProvider;
import '../../state/exec_host_state.dart' show execHostStateProvider;
import '../../state/features_state.dart' show agentPresetsProvider, jobsProvider, permissionStateProvider;
import '../../state/fork_prompt_receipt.dart';
import '../../state/hosts_state.dart' show HostKind, HostRef, activeHostProvider, hostLabel, hostsProvider;
import '../../state/media_generation.dart';
import '../../state/mention_state.dart';
import '../../state/models_state.dart';
import '../../state/new_chat_modes.dart';
import '../../state/notify_state.dart' show isViewedChat, viewedChatProvider;
import '../../state/session_search.dart' show folderLabel;
import '../../state/reply_versions_state.dart';
import '../../state/safe_mode_state.dart';
import '../../state/sessions_state.dart';
import '../../state/settings_state.dart';
import '../../state/slim_mode_state.dart';
import '../../state/usage_state.dart';
import '../../state/voice_state.dart';
import '../../state/workspaces_state.dart' show selectedWorkspaceProvider, workspaceTitle;
import '../../usage/usage_stats.dart';
import '../common/brief_notice.dart';
import '../common/expandable_toolbar.dart';
import '../common/fluid_bits.dart';
import '../common/ui_trace.dart';
import '../common/smooth_size.dart';
import '../common/status_dot.dart';
import '../features/all_features_page.dart';
import '../features/session_export_page.dart';
import '../onboarding/local_install.dart';
import '../pets/pet_perch.dart';
import '../pets/pet_stage.dart';
import '../plugins/native/composer_strip.dart' show ComposerStripSlot;
import '../plugins/native/native_composer_bar.dart';
import '../plugins/native/native_taps.dart' show NativeComposerHost, NativeComposerScope, runNativeAction;
import '../plugins/seats/plugin_overlay_layer.dart';
import '../remote/agents_page.dart';
import '../remote/host_status.dart';
import '../safe_mode/engine_failure_card.dart';
import '../safe_mode/safe_mode_banner.dart';
import '../session/exec_host_sheet.dart' show execHostLabel;
import '../session/session_detail_page.dart';
import '../settings/media_settings_page.dart' show MediaSettingsPage, showMediaInstallSheet, showMediaUnavailableSheet;
import '../shell/adaptive/adaptive_layout.dart' show WindowClass;
import '../shell/drawer/folder_sheets.dart';
import '../terminal/terminal_open.dart';
import '../theme/theme.dart';
import '../wallpaper/wallpaper_backdrop.dart';
import '../workspace/workspace_switcher.dart' show showWorkspaceSheet;
import '../workspace/workspaces_page.dart';
import 'balance_widgets.dart';
import 'chat_chrome.dart';
import 'chat_header.dart';
import 'chat_list.dart';
import 'composer.dart';
import 'composer_toast.dart';
import 'reply_feel.dart';
import 'dock/chat_dock.dart';
import 'dock/dock_stack.dart';
import 'dock/timeline_bar.dart';
import 'empty_state.dart';
import 'new_chat_options.dart';
import 'media/generate_mode.dart';
import 'media/generate_sheet.dart';
import 'media/media_card.dart' show MediaCardActions, mediaItemBytes;
import 'media/media_format.dart' show chatTitleShown;
import 'mention/mention_controller.dart';
import 'mention/mention_picker.dart';
import 'mention/mention_text_controller.dart';
import 'model_sheet.dart';
import 'run_info.dart';
import 'slash_palette.dart';
import 'trajectory_sheet.dart';
import 'usage_sheet.dart';
import 'voice/chat_voice.dart';
import 'voice/voice_controller.dart';
import 'widgets/activity_strip.dart';
import 'widgets/attachments.dart';
import 'widgets/notice_row.dart';
import 'widgets/permission_pill.dart';
import 'widgets/plus_panel.dart';
import 'widgets/quote_chip.dart';
import 'widgets/send_mode.dart';
import 'widgets/read_only_bar.dart';
import 'widgets/phone_skill_banner.dart';
import 'widgets/unknown_results_banner.dart';

class ChatScreen extends ConsumerStatefulWidget {
  const ChatScreen({super.key, this.onOpenDrawer, this.back, this.backdrop = true});

  final VoidCallback? onOpenDrawer;

  final HeaderBack? back;

  final bool backdrop;

  @override
  ConsumerState<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends ConsumerState<ChatScreen> with WidgetsBindingObserver {
  final _toTop = defaultTargetPlatform == TargetPlatform.iOS ? StatusBarTop() : null;

  void Function()? _endInteraction;
  bool _routeCurrent = true;
  ModalRoute<Object?>? _interactionRoute;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _keyboardInset ??= View.of(context).viewInsets.bottom;
    _interactionRoute = ModalRoute.of<Object?>(context);
    final current = ModalRoute.isCurrentOf(context) ?? true;
    if (current == _routeCurrent) return;
    _routeCurrent = current;
    if (current) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !_routeCurrent) return;
        final stored = ref.read(draftStoreProvider).drafts[_draftKey];
        if ((stored?.text ?? '') != _input.text || (stored?.attachments.length ?? 0) != _drafts.length) {
          _showDraft(stored);
        }
      });
      _scheduleInteraction();
    } else {
      _sendToolbar = null;
      _endInteraction?.call();
      _endInteraction = null;
    }
  }

  void _scheduleInteraction() {
    _endInteraction?.call();
    _endInteraction = null;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_routeCurrent) return;
      _endInteraction?.call();
      final sessionId = ref.read(currentSessionProvider);
      if (sessionId == null) return;
      _endInteraction = ref.read(chatProvider(sessionId).notifier).beginInteraction(() {
        final lifecycle = WidgetsBinding.instance.lifecycleState;
        return mounted &&
            (_interactionRoute?.isCurrent ?? true) &&
            ref.read(currentSessionProvider) == sessionId &&
            (lifecycle == null || lifecycle == AppLifecycleState.resumed);
      });
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _scheduleInteraction();
  }

  @override
  void didChangeMetrics() {
    final inset = View.of(context).viewInsets.bottom;
    final hidden = (_keyboardInset ?? 0) > 0 && inset == 0;
    _keyboardInset = inset;
    if (hidden && (_interactionRoute?.isCurrent ?? true)) _dismissSlashPalette();
  }

  final _input = MentionTextController();

  final _texture = StreamTexture();

  late final _nativeHost = _ChatComposerHost(this);

  late final _mentions = MentionPickerController(
    input: _input,
    source: () => ref.read(mentionSourceProvider),
    sessionId: () => ref.read(currentSessionProvider),
    localSessions: () => ref.read(sessionsProvider.future),
    recents: ref.read(mentionRecentsProvider),
  );

  late final VoiceInputController _voice;

  late final VoiceInputActiveController _voiceFlag;
  final _focus = FocusNode();

  String? _dismissedSlashText;
  final _slashDraft = ValueNotifier<TextEditingValue?>(null);
  double? _keyboardInset;
  final _composerGroup = Object();
  bool _fullscreenDraft = false;

  void _setDraftEditor(bool open) {
    if (open && _voice.active) return;
    setState(() {
      _sendToolbar = null;
      _fullscreenDraft = open;
    });
    if (open) _focus.requestFocus();
  }

  void _updateSlashDraft() {
    final value = _input.value;
    final text = value.text;
    if (_sendToolbar != null && text != _sendToolbar!.text) {
      setState(() => _sendToolbar = null);
    }
    final slash = text.trimLeft().startsWith('/');
    _slashDraft.value = slash ? value : null;
    final dismissed = _dismissedSlashText;
    if (dismissed == null) return;
    final newSlash = text.trim() == '/' && dismissed.trim() != '/';
    _dismissedSlashText = !slash || newSlash ? null : text;
  }

  void _dismissSlashPalette() {
    if (_dismissedSlashText != null || parseSlashInput(_input.text) == null) return;
    setState(() => _dismissedSlashText = _input.text);
  }

  PaletteContent? _slashContent(List<SlashCommand> commands) => _dismissedSlashText != null
      ? null
      : PaletteContent.of(
          commands,
          _input.text,
          caret: _input.selection.isCollapsed ? _input.selection.extentOffset : -1,
        );

  KeyEventResult _composerKey(FocusNode node, KeyEvent event) {
    final composing = _input.value.composing;
    if (composing.isValid && !composing.isCollapsed) return KeyEventResult.ignored;
    if (event is KeyDownEvent && event.logicalKey == LogicalKeyboardKey.escape && _sendToolbar != null) {
      _dismissSendToolbar();
      return KeyEventResult.handled;
    }
    final mention = _mentions.handleKey(node, event);
    if (mention != KeyEventResult.ignored) return mention;
    if (event is KeyDownEvent && event.logicalKey == LogicalKeyboardKey.escape && _slashContent(_commands) != null) {
      _dismissSlashPalette();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  final _edges = ChatScrollEdges();

  _SendToolbarIntent? _sendToolbar;

  void _dismissSendToolbar() {
    if (_sendToolbar != null) setState(() => _sendToolbar = null);
  }

  List<DraftAttachment> _drafts = const [];

  Object? _creating;

  Object? _applyingSetup;

  Object _draftScope = Object();

  Object? _syncWait;

  String? _spoken;

  late final DraftStore _draftStore;

  late String _draftKey;

  PreparedPhoneSkill? _preparedPhoneSkill;
  PreparedPhoneSkill? _sendingPhoneSkill;
  bool get _phoneSkillSending => _sendingPhoneSkill != null;

  void _dropPreparedPhoneSkill() {
    final prepared = _preparedPhoneSkill;
    _preparedPhoneSkill = null;
    if (prepared != null && !identical(prepared, _sendingPhoneSkill)) unawaited(prepared.discard());
  }

  bool _phoneSkillCurrent(PreparedPhoneSkill prepared) =>
      mounted &&
      identical(_preparedPhoneSkill, prepared) &&
      prepared.origin.current(ProviderScope.containerOf(context, listen: false));

  Future<void> _sendPhoneSkill() async {
    final prepared = _preparedPhoneSkill;
    if (prepared == null || _phoneSkillSending) return;
    if (!_phoneSkillCurrent(prepared)) {
      setState(_dropPreparedPhoneSkill);
      _composerToast(appL10n.phoneSkillReplaySourceChanged);
      return;
    }
    setState(() => _sendingPhoneSkill = prepared);
    final chat = ref.read(chatProvider(prepared.origin.sessionId).notifier);
    bool ok = false;
    try {
      ok = await chat.send(prepared.text, mode: SendMode.queue, deliveryAllowed: () => _phoneSkillCurrent(prepared));
    } finally {
      if (!ok) unawaited(prepared.discard());
      if (mounted) {
        final showReceipt = _phoneSkillCurrent(prepared);
        setState(() {
          if (identical(_preparedPhoneSkill, prepared)) _preparedPhoneSkill = null;
          if (identical(_sendingPhoneSkill, prepared)) _sendingPhoneSkill = null;
        });
        if (showReceipt) _composerToast(ok ? appL10n.phoneSkillReplayQueued : appL10n.phoneSkillReplaySendUncertain);
      }
    }
  }

  void _saveDraft() => _draftStore.save(_draftKey, _input.text, _drafts);

  void _showDraft(ChatDraft? draft) {
    _drafts = draft?.attachments ?? const [];
    _input.restoreDraft(draft?.text ?? '');
  }

  void _reportVoice() => _voiceFlag.set(_voice.active);

  void _switchDraft(String? sessionId) {
    final key = sessionId ?? 'new';
    if (key == _draftKey) return;
    _dropPreparedPhoneSkill();
    _fullscreenDraft = false;
    _draftScope = Object();
    _creating = null;
    _syncWait = null;
    _composerToastWait?.cancel();
    if (_voice.active) unawaited(_voice.cancel());
    _mentions.dismiss();
    _dismissedSlashText = null;
    _sendToolbar = null;
    _edges.resetBottom();
    _saveDraft();
    _draftKey = key;
    _spoken = null;
    _editing = false;
    setState(() => _showDraft(ref.read(draftStoreProvider).drafts[key]));
  }

  ChatError? _localError;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _scheduleInteraction();
    ref.listenManual(currentSessionProvider, (_, _) => _scheduleInteraction());
    _voice = chatVoiceInput(ref, _input, () => mounted);
    _voiceFlag = ref.read(voiceInputActiveProvider.notifier);
    _voice.addListener(_reportVoice);
    _draftKey = ref.read(currentSessionProvider) ?? 'new';
    _draftStore = ref.read(draftStoreProvider.notifier);
    ref.read(owedSetupsProvider.notifier);
    _input.addListener(_updateSlashDraft);
    _showDraft(ref.read(draftStoreProvider).drafts[_draftKey]);
    _input.addListener(_saveDraft);
    ref.listenManual(currentSessionProvider, (_, next) {
      ref.read(readAloudProvider.notifier).stop();
      _switchDraft(next);
    });
    ref.listenManual(activeConnectionProvider.select((c) => c.value?.client), (_, _) {
      _dropPreparedPhoneSkill();
      _draftScope = Object();
      if (_creating != null || _syncWait != null || _sendToolbar != null || _fullscreenDraft || _localError != null) {
        setState(() {
          _fullscreenDraft = false;
          _creating = null;
          _syncWait = null;
          _sendToolbar = null;
          _localError = null;
        });
      }
    });
    ref.listenManual(activeHostProvider, (previous, next) {
      if (previous == next || (_creating == null && _localError == null)) return;
      setState(() {
        _creating = null;
        _localError = null;
      });
    });
    ref.listenManual(draftStoreProvider.select((s) => s.loaded), (_, loaded) {
      if (loaded && _input.text.isEmpty) {
        setState(() => _showDraft(ref.read(draftStoreProvider).drafts[_draftKey]));
      }
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) ref.read(balanceProvider.notifier).refresh();
      if (mounted && ref.read(repairDraftProvider) != null) _takeRepairDraft();
      if (mounted && ref.read(composerInsertProvider) != null) {
        _takeComposerInsert();
      }
      if (mounted && ref.read(readyComposeProvider) != null) _takeCompose();
    });
  }

  void _takeRepairDraft() {
    final text = ref.read(repairDraftProvider.notifier).take();
    if (text == null || !mounted) return;
    ref.read(currentSessionProvider.notifier).select(null);
    _input.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
    _focus.requestFocus();
  }

  final _handedSkills = <String>{};

  void _takeComposerInsert() {
    final insert = ref.read(composerInsertProvider.notifier).take();
    if (insert == null || !mounted) return;
    if (insert.phoneSkill case final prepared?) {
      if (!prepared.origin.current(ProviderScope.containerOf(context, listen: false)) ||
          insert.sessionId != prepared.origin.sessionId) {
        unawaited(prepared.discard());
        _composerToast(appL10n.phoneSkillReplaySourceChanged);
        return;
      }
      setState(() {
        _dropPreparedPhoneSkill();
        _preparedPhoneSkill = prepared;
      });
      return;
    }
    if (ref.read(currentSessionProvider) != insert.sessionId) {
      ref.read(currentSessionProvider.notifier).select(insert.sessionId);
    }
    _switchDraft(insert.sessionId);
    if (insert.skill case final name?) _handedSkills.add(name);
    _input.value = insertComposerToken(_input.value, insert.token);
    _focus.requestFocus();
    _composerToast(composerInsertedText);
  }

  void _composerToast(String message, {String? actionLabel, VoidCallback? onAction}) {
    void show() {
      if (!mounted) return;
      showComposerToast(
        context,
        message,
        composerHeight: _edges.veilHeight.value + ChatLayout.overlap,
        actionLabel: actionLabel,
        onAction: onAction,
      );
    }

    WidgetsBinding.instance
      ..addPostFrameCallback((_) {
        if (!mounted) return;
        _composerToastWait?.cancel();
        final opening = _composerOpens(context) && _focus.hasFocus;
        _composerToastWait = Timer(AppMotion.of(context, opening ? AppMotion.emphasized : AppMotion.quick), show);
      })
      ..ensureVisualUpdate();
  }

  Timer? _composerToastWait;

  bool _composerOpens(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    return size.width < WindowClass.mediumMin && size.height >= WindowClass.compactHeight;
  }

  @override
  void dispose() {
    _toTop?.dispose();
    _dropPreparedPhoneSkill();
    WidgetsBinding.instance.removeObserver(this);
    _endInteraction?.call();
    _endInteraction = null;
    _draftScope = Object();
    _creating = null;
    _syncWait = null;
    _composerToastWait?.cancel();
    _input.removeListener(_updateSlashDraft);
    _slashDraft.dispose();
    _input.removeListener(_saveDraft);
    _mentions.dispose();
    _voice.removeListener(_reportVoice);
    _voice.dispose();
    final flag = _voiceFlag;
    scheduleMicrotask(() => flag.set(false));
    _input.dispose();
    _focus.dispose();
    _edges.dispose();
    super.dispose();
  }

  Future<String?> _ensureSession({required bool Function() isCurrent, void Function(String id)? onCreated}) async {
    if (!isCurrent()) return null;
    final current = ref.read(currentSessionProvider);
    if (current != null) {
      final host = ref.read(activeHostProvider);
      final owed = ref.read(owedSetupsProvider.notifier).of(host, current);
      if (owed != null && !await _applyOwedSetup(host, current, owed, isCurrent)) return null;
      return current;
    }
    if (_creating != null) return null;
    final host = ref.read(activeHostProvider);
    final pendingFolder = ref.read(pendingSessionFolderProvider);
    final presets = ref.read(agentPresetsProvider).value;
    final picked = ref.read(pendingNewChatModesProvider).preset;
    final preset = newChatPresetToApply(presets, picked);
    final attempt = Object();
    bool ownsCreation() => identical(_creating, attempt) && isCurrent();
    setState(() {
      _creating = attempt;
      _localError = null;
    });
    try {
      final String sessionId;
      try {
        sessionId = await ref
            .read(sessionsProvider.notifier)
            .create(
              agentPreset: preset,
              onPresetFallback: (missing, used) {
                if (!ownsCreation()) return;
                final name = presets?.where((p) => p.id == used).firstOrNull?.name ?? used;
                _toast(
                  missing == null
                      ? appL10n.chatPresetFallbackNoDefault(name)
                      : appL10n.chatPresetFallback(missing, name),
                );
              },
            );
      } catch (e) {
        if (ownsCreation()) {
          appErrorLog.record(
            AppErrorSource.session,
            'chat_create_failure host=${host.kind.name} category=${chatFailureCategory(e)}${chatFailureCode(e)}',
            StackTrace.empty,
          );
          setState(() => _localError = chatError(e, action: appL10n.chatCreateFailed));
        }
        return null;
      }
      if (!ownsCreation() || _draftKey != 'new' || ref.read(currentSessionProvider) != null) return null;
      if (ref.read(pendingSessionFolderProvider) != pendingFolder) return null;
      if (pendingFolder != null) {
        await ref
            .read(drawerViewProvider.notifier)
            .moveSessions(
              [sessionId],
              pendingFolder,
              isCurrent: () => ownsCreation() && ref.read(pendingSessionFolderProvider) == pendingFolder,
            );
        if (!ownsCreation() || ref.read(pendingSessionFolderProvider) != pendingFolder) return null;
      }
      final repicked = ref.read(pendingNewChatModesProvider).preset;
      final latest = ref.read(agentPresetsProvider).value;
      final setup = OwedSetup(
        preset: repicked == picked
            ? null
            : newChatPresetToApply(latest, repicked) ?? defaultPreset(newChatPresets(latest))?.id,
        permission: newChatPermissionToApply(
          ref.read(permissionStateProvider(null)).value,
          ref.read(pendingNewChatModesProvider).permission,
        ),
        model: ref.read(pendingModelProvider),
      );
      _draftKey = sessionId;
      _saveDraft();
      if (!ownsCreation() || _draftKey != sessionId) return null;
      ref.read(currentSessionProvider.notifier).select(sessionId);
      if (!ownsCreation() || _draftKey != sessionId || ref.read(currentSessionProvider) != sessionId) return null;
      onCreated?.call(sessionId);
      ref.read(composerQuoteProvider.notifier).move('new', sessionId);
      ref.read(generateModeProvider.notifier).move('new', sessionId);
      if (!ownsCreation() || _draftKey != sessionId) return null;
      _draftStore.clear('new');
      if (preset != null || !setup.isEmpty) {
        if (!ownsCreation()) return null;
        ref.read(pendingNewChatModesProvider.notifier).clear();
        ref.read(pendingModelProvider.notifier).select(null);
      }
      if (!setup.isEmpty) {
        ref.read(owedSetupsProvider.notifier).put(host, sessionId, setup);
        if (!ownsCreation()) return null;
        if (!await _applyOwedSetup(host, sessionId, setup, ownsCreation)) return null;
      }
      if (!ownsCreation() || _draftKey != sessionId || ref.read(currentSessionProvider) != sessionId) return null;
      return sessionId;
    } finally {
      if (mounted && identical(_creating, attempt)) setState(() => _creating = null);
    }
  }

  Future<bool> _applyOwedSetup(HostRef host, String sessionId, OwedSetup owed, bool Function() isCurrent) async {
    if (_applyingSetup != null) return false;
    final client = ref.read(activeConnectionProvider).value?.client;
    if (client == null) return false;
    final container = ProviderScope.containerOf(context, listen: false);
    final setups = ref.read(owedSetupsProvider.notifier);
    final attempt = Object();
    _applyingSetup = attempt;
    bool current() => identical(_applyingSetup, attempt) && mounted && isCurrent();
    try {
      if (owed.preset case final preset?) {
        await client.selectAgentPreset(sessionId, preset);
        setups.settled(host, sessionId, preset: preset);
        if (!current()) return false;
      }
      if (owed.permission case final permission?) {
        final CommandResult result;
        try {
          result = await client.setPermissionPreset(sessionId, permission);
        } finally {
          container.invalidate(permissionStateProvider(sessionId));
        }
        if (!result.success) throw DshRemoteException('permission', result.text ?? permission);
        setups.settled(host, sessionId, permission: permission);
        if (!current()) return false;
      }
      if (owed.model case final model?) {
        if (!await ref.read(chatProvider(sessionId).notifier).setModel(model)) return false;
        setups.settled(host, sessionId, model: model);
        if (!current()) return false;
      }
      return true;
    } catch (e) {
      if (current()) _toast(chatErrorText(e, action: appL10n.viewNewChatModesFailed));
      return false;
    } finally {
      if (identical(_applyingSetup, attempt)) _applyingSetup = null;
    }
  }

  Future<void> _send({SendMode mode = SendMode.now}) async {
    _dismissSendToolbar();
    if (_mentions.pickHighlighted()) return;
    final typed = _input.text.trim();
    final drafts = _drafts;
    if ((typed.isEmpty && drafts.isEmpty) || _creating != null || _syncWait != null) return;
    final generate = ref.read(generateModeProvider).byKey[_draftKey];
    if (generate != null && !_generateReady(generate, typed, drafts)) return;
    final client = ref.read(activeConnectionProvider).value?.client;
    if (client == null) return;
    final generation = client.mux.generation;
    final scope = _draftScope;
    bool ownsDraft() => identical(_draftScope, scope) && _sameConnection(client, generation);
    final quote = ref.read(composerQuoteProvider)[_draftKey];
    final asked = quote == null ? typed : withQuote(quote, typed);
    final written = generate?.tryMessage(asked);
    if (written != null && written.text == null) {
      _toast(switch (written.code) {
        GenerateHeaderCode.missingPrompt => appL10n.mediaNoDescription,
        GenerateHeaderCode.tooLong => appL10n.mediaDescriptionTooLong,
        _ => appL10n.mediaErrorGeneric,
      });
      return;
    }
    final text = written?.text ?? asked;

    if (drafts.isEmpty && quote == null && generate == null) {
      final input = parseSlashInput(text);
      if (input != null && !input.hasArgs && input.token.isEmpty) return;
      final slash = _slashFor(text);
      if (slash != null) {
        final (command, line, picked) = slash;
        if (picked) {
          _pick(command, atCaret: false);
        } else {
          await _runSlash(command, line);
        }
        return;
      }
    }

    final sessionId = await _ensureSession(isCurrent: ownsDraft);
    if (sessionId == null || !ownsDraft() || _draftKey != sessionId) return;
    final chat = ref.read(chatProvider(sessionId).notifier);
    if (!ref.read(chatProvider(sessionId)).controlReady) {
      if (mode == SendMode.interrupt) return;
      final wait = Object();
      bool current() => identical(_syncWait, wait) && _draftKey == sessionId && ownsDraft();
      setState(() => _syncWait = wait);
      try {
        final ready = await chat.waitForSync(isCurrent: current);
        if (!ready ||
            !current() ||
            _input.text.trim() != typed ||
            !identical(_drafts, drafts) ||
            ref.read(composerQuoteProvider)[sessionId] != quote) {
          return;
        }
      } finally {
        if (mounted && identical(_syncWait, wait)) setState(() => _syncWait = null);
      }
    }
    if (!ownsDraft() ||
        _draftKey != sessionId ||
        _input.text.trim() != typed ||
        !identical(_drafts, drafts) ||
        ref.read(composerQuoteProvider)[sessionId] != quote) {
      return;
    }
    setState(() => _drafts = const []);
    ref.read(readAloudProvider.notifier).stop();
    _input.clear();
    _saveDraft();
    ref.read(composerQuoteProvider.notifier).clear(sessionId);

    final current = ref.read(chatProvider(sessionId));
    final bool ok;
    if (current.singleQuestion case final request?
        when drafts.isEmpty &&
            quote == null &&
            generate == null &&
            mode == SendMode.now &&
            current.openApproval == null) {
      ok = await chat.answer(request, [QuestionAnswer(request.questions.single.id, custom: text)]);
    } else {
      ok = await _sendVersionPrompt(chat, sessionId, text, client, attachments: drafts, mode: mode);
      if (ok && generate != null && mounted) ref.read(usageStatsProvider.notifier).count(UsageCount.gen);
    }
    if (ok) Feel.cue(Cue.send);
    if (!ok && _sameHost(client)) _giveBack(sessionId, typed, drafts, quote: quote);
  }

  bool _sameConnection(DshClient client, MuxGeneration? generation) =>
      mounted &&
      identical(ref.read(activeConnectionProvider).value?.client, client) &&
      identical(client.mux.generation, generation);

  bool _sameHost(DshClient client) => mounted && identical(ref.read(activeConnectionProvider).value?.client, client);

  void _giveBack(String sessionId, String text, List<DraftAttachment> attachments, {String? quote}) {
    final quotes = ref.read(composerQuoteProvider.notifier);
    if (quote != null && ref.read(composerQuoteProvider)[sessionId] == null) {
      quotes.set(sessionId, quote);
    }
    if (_draftKey != sessionId) {
      if (ref.read(draftStoreProvider).drafts[sessionId] == null) {
        _draftStore.save(sessionId, text, attachments);
      }
      return;
    }
    if (_drafts.isEmpty) setState(() => _drafts = attachments);
    if (_input.text.isEmpty) {
      _input.value = TextEditingValue(
        text: text,
        selection: TextSelection.collapsed(offset: text.length),
      );
    }
    _saveDraft();
  }

  Future<bool> _sendVersionPrompt(
    ChatController chat,
    String sessionId,
    String text,
    DshClient client, {
    required List<DraftAttachment> attachments,
    SendMode mode = SendMode.now,
  }) async {
    final host = ref.read(activeHostProvider);
    final index = ref.read(replyVersionsProvider).value;
    if (index == null || index.host != host || !index.needsPrompt(sessionId)) {
      return SessionActions.native(chat).send(text, attachments: attachments, mode: mode);
    }
    final container = ProviderScope.containerOf(context, listen: false);
    final versions = ref.read(replyVersionsProvider.notifier);
    String? requestId;
    final sent = await chat.send(
      text,
      attachments: attachments,
      mode: mode,
      beforeDeliver: (id) async {
        requestId = id;
        return true;
      },
    );
    final dispatched = requestId;
    if (dispatched != null && (sent || chat.awaitingPromptOutcome(dispatched))) {
      unawaited(_bindVersionPrompt(container, versions, host, client, sessionId, dispatched));
    }
    return sent;
  }

  Future<void> _bindVersionPrompt(
    ProviderContainer container,
    ReplyVersionsController versions,
    HostRef host,
    DshClient client,
    String sessionId,
    String requestId,
  ) async {
    final seq = await waitForForkPrompt(container, sessionId: sessionId, requestId: requestId, client: client);
    if (seq == null) return;
    try {
      if (container.read(activeHostProvider) != host) return;
    } on StateError {
      return;
    }
    await versions.bindChildPrompt(host, sessionId, seq);
  }

  Future<void> _resend(String sessionId, String text, List<DraftAttachment> images, {bool send = true}) async {
    if (send) {
      final client = ref.read(activeConnectionProvider).value?.client;
      if (client == null) return;
      final chat = ref.read(chatProvider(sessionId).notifier);
      final ok = await _sendVersionPrompt(chat, sessionId, text, client, attachments: images);
      if (ok || !_sameHost(client)) return;
    }
    final (:quote, :body) = splitQuote(text);
    _giveBack(sessionId, quote == null ? text : body, images, quote: quote);
  }

  void _quote(String sessionId, String passage) {
    ref.read(composerQuoteProvider.notifier).set(sessionId, passage);
    _focus.requestFocus();
  }

  void _compose(String message, {bool quoteChip = true, bool restoreMode = true, bool focus = true}) {
    var text = message;
    if (quoteChip && restoreMode && _generationOn) {
      if (GenerateHeader.parse(text) case (:final header, :final description)) {
        _restoreGenerate(header);
        text = description;
      }
    }
    final (:quote, :body) = quoteChip ? splitQuote(text) : (quote: null, body: text);
    if (quote != null) {
      ref.read(composerQuoteProvider.notifier).set(_draftKey, quote);
    }
    final shown = quote == null ? text : body;
    _input.value = TextEditingValue(
      text: shown,
      selection: TextSelection.collapsed(offset: shown.length),
    );
    if (focus) _focus.requestFocus();
  }

  bool _takingCompose = false;

  void _takeCompose() {
    if (_takingCompose) return;
    _takingCompose = true;
    try {
      while (mounted && ref.read(draftStoreProvider).loaded) {
        final request = ref.read(composeInboxProvider.notifier).take();
        if (request == null) break;
        if (ref.read(currentSessionProvider) != null) {
          ref.read(currentSessionProvider.notifier).select(null);
        }
        _switchDraft(null);
        final merged = mergeIntoDraft(
          text: _input.text,
          attachments: _drafts,
          request: request,
          filesAllowed: canStageFiles(ref.read(activeConnectionProvider).value, ref.read(activeHostProvider)),
        );
        setState(() => _drafts = merged.attachments);
        _compose(merged.text, quoteChip: false, focus: !request.voice);
        _saveDraft();
        if (request.voice) {
          _fullscreenDraft = false;
          _focus.unfocus();
          unawaited(_voice.start());
        }
        if (merged.problem ?? request.note case final line?) {
          showComposerToast(context, line, composerHeight: _edges.veilHeight.value + ChatLayout.overlap);
        }
      }
    } finally {
      _takingCompose = false;
    }
  }

  _SendToolbarIntent _captureSendIntent(String sessionId) {
    final client = ref.read(activeConnectionProvider).value?.client;
    return _SendToolbarIntent(
      scope: _draftScope,
      sessionId: sessionId,
      client: client,
      generation: client?.mux.generation,
      readyNumber: client?.mux.lastReadyGenerationNumber,
      text: _input.text,
      drafts: _drafts,
      quote: ref.read(composerQuoteProvider)[sessionId],
    );
  }

  bool _matchesSendIntent(_SendToolbarIntent intent) =>
      mounted &&
      identical(_draftScope, intent.scope) &&
      _draftKey == intent.sessionId &&
      ref.read(currentSessionProvider) == intent.sessionId &&
      intent.client != null &&
      _sameConnection(intent.client!, intent.generation) &&
      intent.client!.mux.lastReadyGenerationNumber == intent.readyNumber &&
      _input.text == intent.text &&
      identical(_drafts, intent.drafts) &&
      ref.read(composerQuoteProvider)[intent.sessionId] == intent.quote;

  void _pickSendToolbarMode(SendMode mode) {
    final intent = _sendToolbar;
    if (intent == null) return;
    setState(() => _sendToolbar = null);
    if (!_matchesSendIntent(intent)) return;
    Feel.tick();
    unawaited(_send(mode: mode));
  }

  VoidCallback? get _dictateMore => !_voice.available || _voice.active
      ? null
      : () {
          _dismissSendToolbar();
          Feel.tick();
          _focus.unfocus();
          unawaited(_voice.start());
        };

  Future<void> _sendOptions() async {
    final sessionId = ref.read(currentSessionProvider);
    final running = sessionId != null && ref.read(chatProvider(sessionId)).running;
    if (!running) return (_dictateMore ?? _send)();
    final intent = _captureSendIntent(sessionId);
    if (AppMotion.dynamicToolbar(context)) {
      setState(() => _sendToolbar = intent);
      return;
    }
    final mode = await showSendModeSheet(context, onDictate: _dictateMore);
    if (mode == null || !_matchesSendIntent(intent)) {
      return;
    }
    await _send(mode: mode);
  }

  Future<void> _sendNow(PendingPrompt prompt) async {
    final sessionId = ref.read(currentSessionProvider);
    if (sessionId == null) return;
    final client = ref.read(activeConnectionProvider).value?.client;
    if (client == null) return;
    final generation = client.mux.generation;
    final lost = await ref.read(chatProvider(sessionId).notifier).sendNow(prompt);
    if (_sameConnection(client, generation)) _giveBackLost(sessionId, lost);
  }

  void _giveBackLost(String sessionId, List<PendingPrompt> lost) {
    final prompt = lost.firstOrNull;
    if (prompt == null) return;
    final (:quote, :body) = splitQuote(prompt.text);
    _giveBack(sessionId, quote == null ? prompt.text : body, prompt.attachments, quote: quote);
  }

  Future<void> _withdraw(PendingPrompt prompt) async {
    final sessionId = ref.read(currentSessionProvider);
    if (sessionId == null) return;
    final client = ref.read(activeConnectionProvider).value?.client;
    if (client == null) return;
    final generation = client.mux.generation;
    final readyNumber = client.mux.lastReadyGenerationNumber;
    final ok = await ref.read(chatProvider(sessionId).notifier).withdrawQueued(prompt);
    if (!ok ||
        !mounted ||
        !_sameConnection(client, generation) ||
        client.mux.lastReadyGenerationNumber != readyNumber) {
      return;
    }
    if (_draftKey != sessionId) {
      if (ref.read(draftStoreProvider).drafts[sessionId] == null) {
        _giveBackLost(sessionId, [prompt]);
      }
      return;
    }
    var restored = false;
    if (_input.text.trim().isEmpty && prompt.text.isNotEmpty) {
      final (:quote, :body) = splitQuote(prompt.text);
      if (quote != null && ref.read(composerQuoteProvider)[sessionId] == null) {
        ref.read(composerQuoteProvider.notifier).set(sessionId, quote);
      }
      _input.text = quote == null ? prompt.text : body;
      restored = true;
    }
    if (_drafts.isEmpty && prompt.attachments.isNotEmpty) {
      setState(() => _drafts = prompt.attachments);
      _saveDraft();
      restored = true;
    }
    if (restored) _focus.requestFocus();
    showBriefNotice(context, restored ? appL10n.chatWithdrawnEditable : appL10n.chatWithdrawn);
  }


  Future<void> _attach() async {
    final room = maxAttachments - _drafts.length;
    final client = ref.read(activeConnectionProvider).value?.client;
    final scope = _draftScope;
    final generation = client?.mux.generation;
    final readyNumber = client?.mux.lastReadyGenerationNumber;
    var hostRetired = false;
    bool ownsDraft() =>
        mounted &&
        !hostRetired &&
        identical(_draftScope, scope) &&
        identical(ref.read(activeConnectionProvider).value?.client, client) &&
        identical(client?.mux.generation, generation) &&
        client?.mux.lastReadyGenerationNumber == readyNumber;
    final hostChanges = ref.listenManual(activeHostProvider, (previous, next) {
      if (previous != next) hostRetired = true;
    });
    try {
      final sessionId = ref.read(currentSessionProvider);
      final usage = sessionId == null ? null : ref.read(sessionUsageProvider(sessionId));
      final choice = await showPlusPanel(
        context,
        files: canStageFiles(ref.read(activeConnectionProvider).value, ref.read(activeHostProvider)),
        sessionId: sessionId,
        contextUse: (fraction: usage?.contextFraction, used: usage?.contextTokens, window: usage?.contextWindow),
        generate: ref.read(mediaPluginProvider) != MediaPluginState.absent,
        call: !isDesktop,
      );
      if (choice is CallChoice) {
        if (ownsDraft() && mounted) await _startCall(ownsDraft);
        return;
      }
      if (choice is ContextChoice) {
        if (sessionId != null && ownsDraft()) _openUsage(sessionId, ref.read(chatProvider(sessionId)).model);
        return;
      }
      if (choice is GenerateChoice) {
        if (ownsDraft()) _enterGenerate();
        return;
      }
      if (choice is NativeToolChoice) {
        if (ownsDraft() && mounted) {
          final scope = DshGoScope(sessionId: ref.read(currentSessionProvider));
          unawaited(runNativeAction(context, ref, choice.action, scope: scope, composer: _nativeHost));
        }
        return;
      }
      if (choice is! AttachChoice || !ownsDraft()) return;
      if (room <= 0) {
        _toast(appL10n.chatAttachmentLimit(maxAttachments));
        return;
      }
      final source = choice.source;
      final picker = ref.read(attachmentPickerProvider);
      final PickedAttachments picked;
      try {
        picked = switch (source) {
          AttachSource.gallery => PickedAttachments(await picker.pickImages(limit: room)),
          AttachSource.camera => PickedAttachments([?await picker.takePhoto()]),
          AttachSource.files => await picker.pickFiles(limit: room, heldBytes: totalAttachmentBytes(_drafts)),
        };
      } on PlatformException catch (e) {
        if (!ownsDraft()) return;
        _toast(
          e.code.contains('denied') || e.code.contains('permission')
              ? appL10n.chatAttachmentPermission
              : chatErrorText(e, action: appL10n.chatOpenAttachmentFailed),
        );
        return;
      } catch (e) {
        if (!ownsDraft()) return;
        _toast(chatErrorText(e, action: appL10n.chatReadFailed));
        return;
      }
      if (!ownsDraft()) return;
      _addDrafts(picked.attachments, problem: picked.problem);
    } finally {
      hostChanges.close();
    }
  }

  void _pasteContent(KeyboardInsertedContent content) {
    final picture = keyboardPicture(content);
    if (picture == null) return _toast(appL10n.chatReadImageFailed);
    _addDrafts([picture]);
  }

  void _addDrafts(List<DraftAttachment> picked, {String? problem}) {
    final (:ok, problem: said) = admitDrafts(_drafts, picked, problem: problem);
    if (ok.isNotEmpty) {
      setState(() {
        _drafts = [..._drafts, ...ok];
        _sendToolbar = null;
      });
      _saveDraft();
    }
    if (said != null) _toast(said);
  }

  void _removeDraft(DraftAttachment a) {
    setState(() {
      _drafts = [
        for (final d in _drafts)
          if (d.id != a.id) d,
      ];
      _sendToolbar = null;
    });
    _saveDraft();
  }

  void _toast(String message) {
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(message)));
  }


  bool _editing = false;

  bool get _generationOn =>
      ref.read(mediaPluginProvider) == MediaPluginState.ready && ref.read(mediaCatalogProvider).configured;

  void _enterGenerate({GenerateKind? kind, bool edit = false}) {
    if (ref.read(mediaPluginProvider) != MediaPluginState.ready) {
      unawaited(showMediaInstallSheet(context));
      return;
    }
    final catalog = ref.read(mediaCatalogProvider);
    if (catalog.status == MediaCatalogStatus.loading) {
      _whenSettingsRead(() => _enterGenerate(kind: kind, edit: edit));
      return;
    }
    if (!catalog.usable) {
      unawaited(showMediaUnavailableSheet(context));
      return;
    }
    if (!catalog.configured) {
      unawaited(_configureMedia(kind: kind, edit: edit));
      return;
    }
    final modes = ref.read(generateModeProvider);
    final own = modes.byKey[_draftKey];
    var params = own ?? (kind == null ? modes.start : modes.startOf(kind)).startOn(catalog);
    if (kind != null && params.kind != kind) params = modes.startOf(kind).startOn(catalog);
    final kinds = catalog.kinds;
    if (!kinds.contains(params.kind)) params = modes.startOf(kinds.first).startOn(catalog);
    ref.read(generateModeProvider.notifier).set(_draftKey, params.fitTo(catalog));
    setState(() => _editing = edit);
    _focus.requestFocus();
  }

  void _whenSettingsRead(VoidCallback then) {
    final key = _draftKey;
    unawaited(
      ref.read(engineSettingsProvider.future).then<void>((_) {}, onError: (Object _) {}).whenComplete(() {
        if (!mounted || _draftKey != key) return;
        if (ref.read(mediaCatalogProvider).status == MediaCatalogStatus.loading) return;
        then();
      }),
    );
  }

  Future<void> _configureMedia({GenerateKind? kind, bool edit = false}) async {
    final key = _draftKey;
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const MediaSettingsPage()));
    if (!mounted || _draftKey != key || !ref.read(mediaCatalogProvider).configured) return;
    _enterGenerate(kind: kind, edit: edit);
  }

  void _restoreGenerate(GenerateHeader header) {
    ref
        .read(generateModeProvider.notifier)
        .set(_draftKey, GenerateParams.fromHeader(header, ref.read(mediaCatalogProvider)));
    setState(() => _editing = false);
  }

  void _exitGenerate() {
    ref.read(generateModeProvider.notifier).set(_draftKey, null);
    setState(() => _editing = false);
  }

  void _openGenerateSheet(GenerateParams params) {
    final key = _draftKey;
    unawaited(
      showGenerateSheet(
        context,
        params: params,
        onChanged: (next) {
          if (ref.read(generateModeProvider).byKey[key] != null) {
            ref.read(generateModeProvider.notifier).set(key, next);
          }
        },
      ),
    );
  }

  bool _generateReady(GenerateParams params, String typed, List<DraftAttachment> drafts) {
    if (typed.isEmpty) {
      _toast(appL10n.mediaNoDescription);
      return false;
    }
    final model = ref.read(mediaCatalogProvider).resolve(params.model, params.kind)?.model;
    if (model == null) {
      _toast(appL10n.mediaPickModelFirst);
      return false;
    }
    final pictures = drafts.where((d) => d.isImage).length;
    if (pictures > 0 && model.maxRefs == 0) {
      _toast(appL10n.mediaNoRefs);
      return false;
    }
    if (params.isVideo && pictures >= 2 && !model.lastFrame) {
      _toast(appL10n.mediaNoLastFrame);
      return false;
    }
    if (pictures > model.maxRefs) {
      _toast(appL10n.mediaRefLimit(model.maxRefs));
      return false;
    }
    return true;
  }

  Future<void> _regenerateMedia(String sessionId, MediaMeta meta) async {
    final prompt = meta.prompt ?? '';
    if (prompt.trim().isEmpty) return;
    if (_generationOn) {
      final catalog = ref.read(mediaCatalogProvider);
      final params = GenerateParams.fromMeta(meta, catalog);
      final text = catalog.resolve(params.model, params.kind) == null ? null : params.tryMessage(prompt).text;
      if (text != null) {
        Feel.tick();
        await ref.read(chatProvider(sessionId).notifier).send(text);
        return;
      }
    }
    _reviseMedia(meta);
  }

  void _reviseMedia(MediaMeta meta) {
    final prompt = meta.prompt ?? '';
    if (prompt.trim().isEmpty) return;
    if (_generationOn) {
      ref
          .read(generateModeProvider.notifier)
          .set(_draftKey, GenerateParams.fromMeta(meta, ref.read(mediaCatalogProvider)));
      setState(() => _editing = false);
    }
    _compose(prompt, restoreMode: false);
  }

  Future<void> _reuseMedia(String sessionId, MediaMeta meta, MediaItem item, {required bool video}) async {
    final scope = _draftScope;
    try {
      final bytes = await mediaItemBytes(ref, sessionId, item);
      if (!mounted || !identical(scope, _draftScope)) return;
      _addDrafts([DraftAttachment.sniff(item.name, bytes)]);
      _enterGenerate(kind: video ? GenerateKind.video : GenerateKind.image, edit: !video);
    } catch (e) {
      if (mounted) _toast(chatErrorText(e, action: appL10n.chatReadImageFailed));
    }
  }

  Future<void> _pickNewChatFolder() async {
    final scope = _draftScope;
    final host = ref.read(activeHostProvider);
    bool current() =>
        mounted &&
        identical(scope, _draftScope) &&
        ref.read(activeHostProvider) == host &&
        ref.read(currentSessionProvider) == null;
    final view = ref.read(drawerViewProvider);
    final selected = ref.read(pendingSessionFolderProvider);
    final pick = await showMoveToFolderSheet(
      context,
      folders: view.folders,
      counts: {for (final f in view.folders) f.id: f.sessionIds.length},
      currentFolder: selected,
      anyFiled: selected != null,
      title: context.l10n.shellFolders,
      allowCreate: false,
    );
    if (pick == null || !current()) return;
    final String? folderId;
    switch (pick) {
      case PickFolder(:final folderId):
        if (ref.read(drawerViewProvider).byId(folderId) == null) return;
        ref.read(pendingSessionFolderProvider.notifier).select(folderId);
        return;
      case PickNoFolder():
        folderId = null;
      case PickNewFolder():
        return;
    }
    ref.read(pendingSessionFolderProvider.notifier).select(folderId);
  }


  List<SlashCommand> get _commands => ref.read(slashCommandsProvider(ref.read(currentSessionProvider)));

  (SlashCommand, String, bool)? _slashFor(String text) {
    final input = parseSlashInput(text);
    if (input == null) return null;
    final commands = _commands;
    final exact = resolveSlashCommand(commands, input.token);
    if (exact?.kind == SlashCommandKind.skill) return null;
    if (exact != null) {
      return (exact, '/${exact.name}${input.rest ?? ''}', false);
    }
    if (input.hasArgs) return null;
    if (_handedSkills.contains(input.token)) return null;
    final matches = filterSlashCommands(commands, input.token);
    if (matches.isEmpty) return null;
    return (matches.first, '/${matches.first.name}', true);
  }

  void _pick(SlashCommand command, {bool atCaret = true}) {
    _dismissSlashPalette();
    final value = _input.value;
    final caret = atCaret && value.selection.isValid ? value.selection.end : value.text.length;
    final (:leading, :suffix) = slashCompletionContext(_commands, value.text, caret);
    if (slashPickInsertsText(command, hasSuffix: suffix.isNotEmpty)) {
      final prefix = '${value.text.substring(0, leading)}/${command.name}';
      final separator = suffix.isEmpty || !RegExp(r'^\s').hasMatch(suffix) ? ' ' : '';
      final text = '$prefix$separator$suffix';
      _input.value = TextEditingValue(
        text: text,
        selection: TextSelection.collapsed(offset: (prefix.length + 1).clamp(0, text.length)),
      );
      _focus.requestFocus();
      return;
    }
    _runSlash(command, '/${command.name}');
  }

  Future<void> _runSlash(SlashCommand command, String line) async {
    Feel.tick();
    switch (command.kind) {
      case SlashCommandKind.app:
        _input.clear();
        switch (command.name) {
          case 'new':
            ref.read(currentSessionProvider.notifier).select(null);
          case 'model':
            await _showModelSheet();
          case 'features':
            await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const AllFeaturesPage()));
          case 'terminal':
            await openTerminal(context, ref, sessionId: ref.read(currentSessionProvider));
          case 'export':
            final sessionId = ref.read(currentSessionProvider);
            if (sessionId == null) {
              _toast(appL10n.chatOpenChatFirst);
              return;
            }
            await Navigator.of(context)
                .push(MaterialPageRoute<void>(builder: (_) => SessionExportPage(sessionId: sessionId)));
        }
      case SlashCommandKind.skill:
        _pick(command);
      case SlashCommandKind.host:
        final client = ref.read(activeConnectionProvider).value?.client;
        if (client == null) return;
        final generation = client.mux.generation;
        final scope = _draftScope;
        final text = _input.text;
        final drafts = _drafts;
        final quote = ref.read(composerQuoteProvider)[_draftKey];
        bool ownsDraft() => identical(_draftScope, scope) && _sameConnection(client, generation);
        final sessionId = await _ensureSession(isCurrent: ownsDraft);
        if (sessionId == null ||
            !ownsDraft() ||
            _draftKey != sessionId ||
            _input.text != text ||
            !identical(_drafts, drafts) ||
            ref.read(composerQuoteProvider)[sessionId] != quote) {
          return;
        }
        _input.clear();
        await ref.read(chatProvider(sessionId).notifier).runCommand(line);
    }
  }

  void _openUsage(String sessionId, ModelSelection? model) {
    final turns = ref.read(chatProvider(sessionId)).turns;
    showUsageSheet(context, sessionId: sessionId, model: model, speed: speedFigure(tracesTokensPerSecond(turns)));
  }

  void _callFromHeader() {
    Feel.tick();
    final scope = _draftScope;
    unawaited(_startCall(() => mounted && identical(_draftScope, scope)));
  }

  Future<void> _startCall(bool Function() ownsDraft) async {
    final host = ref.read(activeHostProvider);
    await _voice.cancel();
    if (!mounted || !ownsDraft() || ref.read(activeHostProvider) != host) return;
    final sessionId = ref.read(currentSessionProvider);
    final listed = sessionId == null ? null : ref.read(chatProvider(sessionId)).title;
    final title = listed != null && listed.trim().isNotEmpty ? chatTitleShown(listed.trim()) : appL10n.commonNewChat;
    var pinned = sessionId;
    unawaited(
      openChatCall(
        context,
        title: title,
        session: () async {
          if (!mounted || ref.read(activeHostProvider) != host) return null;
          final id = pinned;
          if (id == null) {
            if (ref.read(currentSessionProvider) != null) return null;
            String? created;
            final made = await _ensureSession(isCurrent: () => mounted, onCreated: (id) => created = id);
            pinned = made ?? created;
            return made;
          }
          final owed = ref.read(owedSetupsProvider.notifier).of(host, id);
          if (owed != null && !await _applyOwedSetup(host, id, owed, () => mounted)) return null;
          return id;
        },
      ),
    );
  }

  Future<void> _stop() async {
    final sessionId = ref.read(currentSessionProvider);
    if (sessionId == null) return;
    final client = ref.read(activeConnectionProvider).value?.client;
    if (client == null) return;
    final generation = client.mux.generation;
    final lost = await SessionActions.native(ref.read(chatProvider(sessionId).notifier)).stop();
    if (_sameConnection(client, generation)) _giveBackLost(sessionId, lost);
  }

  void _reconnect() {
    final host = ref.read(activeHostProvider);
    if (host.kind == HostKind.local) {
      ref.invalidate(localConnectionProvider);
    } else {
      ref.read(remoteConnectionProvider(host).notifier).retry();
    }
  }

  void _onSuggestion(ChatSuggestion suggestion) {
    _input.value = TextEditingValue(
      text: suggestion.prompt,
      selection: TextSelection.collapsed(offset: suggestion.prompt.length),
    );
    _focus.requestFocus();
  }

  Future<void> _showModelSheet() {
    final sessionId = ref.read(currentSessionProvider);
    final selection = sessionId == null ? ref.read(pendingModelProvider) : ref.read(chatProvider(sessionId)).model;
    return showModelSheet(
      context,
      current: selection ?? ref.read(currentModelCatalogProvider)?.defaultSelection,
      onSelected: _modelTarget(),
    );
  }

  void _switchModel() {
    ref.invalidate(modelCatalogProvider);
    unawaited(_showModelSheet());
  }

  ValueChanged<ModelSelection> _modelTarget() {
    final scope = ref.read(modelSelectionScopeProvider);
    final client = ref.read(activeConnectionProvider).value?.client;
    final generation = client?.mux.generation;
    final sessionId = ref.read(currentSessionProvider);
    return (selection) {
      if (!mounted ||
          client == null ||
          !_sameConnection(client, generation) ||
          ref.read(activeConnectionProvider).isLoading ||
          ref.read(activeConnectionProvider).hasError ||
          !identical(ref.read(modelSelectionScopeProvider), scope) ||
          ref.read(currentSessionProvider) != sessionId) {
        return;
      }
      if (sessionId == null) {
        ref.read(pendingModelProvider.notifier).select(selection);
      } else {
        ref.read(owedSetupsProvider.notifier).dropModel(ref.read(activeHostProvider), sessionId);
        ref.read(chatProvider(sessionId).notifier).setModel(selection);
      }
    };
  }

  ChatIdleAction _chooseAgent() => ChatIdleAction(
    message: context.l10n.computerChooseAgent,
    label: context.l10n.agentsManage,
    onTap: () => Navigator.of(context).push(AgentsPage.route()),
  );

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final sessionId = ref.watch(currentSessionProvider);
    final connAsync = ref.watch(activeConnectionProvider);
    final conn = connAsync.value;
    final host = ref.watch(activeHostProvider);
    final connected = conn != null && conn.hasDsh;
    final local = host.isLocal;
    final starting = local && ref.watch(localRuntimeProvider.select((s) => s.status.phase == RuntimePhase.starting));
    final tidying = starting && ref.watch(localRuntimeProvider.select((s) => s.status.tidyingFiles));
    final failureCard = local && ref.watch(localRuntimeProvider.select((s) => EngineFailureCard.visibleFor(s.status)));
    final localMaintenance = local && ref.watch(localRuntimeProvider.select((s) => s.status.rootMaintenanceEnabled));
    final localIdle = local && !failureCard
        ? ref.watch(
            localRuntimeProvider.select(
              (s) => s.status.runtimeMissing
                  ? RuntimePhase.notInstalled
                  : s.status.phase == RuntimePhase.installed
                  ? RuntimePhase.installed
                  : null,
            ),
          )
        : null;
    final idle = localMaintenance
        ? ChatIdleAction(
            message: l10n.fileSharingBannerTitle,
            label: l10n.fileSharingBannerExitAndStart,
            onTap: () => unawaited(FileSharingActions.disableRootMaintenance(context, restart: true)),
          )
        : switch (localIdle) {
            RuntimePhase.notInstalled => switch (localMissingCopy(
              l10n,
              available: ref.watch(localRuntimeProvider.select((s) => s.available)),
            )) {
              final copy => ChatIdleAction(
                message: copy.title,
                label: copy.action,
                onTap: () => unawaited(openLocalInstall(context)),
              ),
            },
            RuntimePhase.installed => ChatIdleAction(
              message: l10n.shellEngineNotRunning,
              label: l10n.shellStartEngine,
              onTap: () => unawaited(EngineControl.ensureStarted(ProviderScope.containerOf(context, listen: false))),
            ),
            _ => null,
          };
    final idleBlank =
        idle != null && sessionId != null && ref.watch(chatProvider(sessionId).select((s) => s.items.isEmpty));

    final chat = sessionId == null
        ? null
        : ref.watch(
            chatProvider(sessionId).select(
              (s) => (
                title: s.title,
                running: s.running,
                stopping: s.stopping,
                streamLost: s.streamLost,
                syncing: s.syncing,
                resyncing: s.resyncing,
                controlReady: s.controlReady,
                connection: s.connection,
                approval: s.openApproval,
                question: s.questions.firstOrNull,
                singleQuestion: s.singleQuestion != null,
                model: s.model,
                error: s.error,
                errorDetail: s.errorDetail,
                syncError: s.syncError,
                defaultModelSaveFailed: s.defaultModelSaveFailed,
                notice: s.notice,
                autoApprove: s.autoApprove,
              ),
            ),
          );
    final listedTitle = sessionId == null
        ? null
        : ref.watch(
            sessionsProvider.select((async) => async.value?.where((s) => s.sessionId == sessionId).firstOrNull?.title),
          );
    final pendingModel = ref.watch(pendingModelProvider);
    final newFolder = sessionId == null
        ? ref.watch(drawerViewProvider).byId(ref.watch(pendingSessionFolderProvider))
        : null;
    final hasFolders = sessionId == null && ref.watch(drawerViewProvider).folders.isNotEmpty;
    final commands = ref.watch(slashCommandsProvider(sessionId));
    final contextFraction = sessionId == null
        ? null
        : ref.watch(sessionUsageProvider(sessionId).select((u) => u.contextFraction));
    ref.listen(repairDraftProvider, (_, next) {
      if (next != null) _takeRepairDraft();
    });
    ref.listen(composerInsertProvider, (_, next) {
      if (next != null) _takeComposerInsert();
    });
    ref.listen(readyComposeProvider, (_, next) {
      if (next != null) scheduleMicrotask(_takeCompose);
    });
    if (sessionId != null) {
      ref.listen(chatProvider(sessionId).select((s) => s.running), (previous, running) {
        if (running) {
          _spoken = null;
        } else if (previous == true) {
          _dismissSendToolbar();
          final last = ref.read(chatProvider(sessionId)).turns.lastOrNull;
          final end = turnEndOf(last);
          _spoken = switch (end) {
            AlertKind.stopped => l10n.commonStopped,
            AlertKind.done => l10n.chatTurnCompleted,
            _ => l10n.chatTurnError,
          };
          if (ModalRoute.isCurrentOf(context) ?? true) feelTurnEnd(end, last?.duration);
          ref.read(balanceProvider.notifier).refresh();
        }
      });
      bool viewed() => isViewedChat(ref.read(viewedChatProvider), host, sessionId);
      ref.listen(chatProvider(sessionId).select((s) => s.openApproval?.eventId), (previous, next) {
        if (next != null && next != previous && viewed()) AlertKind.approval.feel();
      });
      ref.listen(chatProvider(sessionId).select((s) => s.questions.lastOrNull?.eventId), (previous, next) {
        if (next != null && next != previous && viewed()) AlertKind.question.feel();
      });
      bool inFront() => ModalRoute.isCurrentOf(context) ?? true;
      ref.listen(chatProvider(sessionId).select((s) => streamingReplyText(s.items)), (previous, next) {
        if (next == null) return _texture.reset();
        final beat = _texture.next(next);
        if (beat != null && inFront()) Feel.stream(beat);
      });
      ref.listen(chatProvider(sessionId).select((s) => toolBeats(s.items)), (previous, next) {
        if (previous == null || !ref.read(chatProvider(sessionId)).running || !inFront()) return;
        feelToolBeats(previous, next);
      });
    }

    final title = switch (chat?.title ?? listedTitle) {
      final t? when t.trim().isNotEmpty => chatTitleShown(t.trim()),
      _ => l10n.commonNewChat,
    };
    final approval = chat?.approval;
    final question = chat?.question;
    final remoteStatus = local ? null : watchHostStatus(ref, host, showRelayPath: true);
    final linkReady = remoteStatus?.tone == StatusTone.ok;
    final spoken = approval != null
        ? approvalText(approval)
        : question != null
        ? questionText(question)
        : _spoken;
    final sessionStatus = connected && (local || linkReady)
        ? _sessionStatus(
            remote: !local,
            streamLost: chat?.streamLost ?? false,
            syncing: chat?.syncing ?? false,
            connection: chat?.connection,
            running: chat?.running ?? false,
            stopping: chat?.stopping ?? false,
            waiting: approval != null
                ? l10n.commonWaitingApproval
                : question != null
                ? l10n.commonWaitingAnswer
                : null,
            spoken: spoken,
          )
        : null;
    final status = switch (remoteStatus) {
      final remote? => HeaderStatus(
        remote.tone,
        remote.label,
        spoken: linkReady && sessionStatus == null ? spoken : null,
      ),
      null when sessionStatus != null => sessionStatus,
      null when conn != null => HeaderStatus(StatusTone.ok, conn.label, spoken: spoken),
      _ => _localOfflineStatus(
        starting: starting,
        connecting: connAsync.isLoading,
        idleLabel: localMaintenance
            ? l10n.fileSharingEngineLocked
            : switch (localIdle) {
                RuntimePhase.notInstalled => l10n.phoneEngineNotInstalled,
                RuntimePhase.installed => l10n.commonStopped,
                _ => null,
              },
      ),
    };
    final viewport = ChatViewport.of(context);
    final narrow = viewport.narrow;
    final newChat = sessionId == null;
    final workspace =
        ref.watch(selectedWorkspaceProvider) ?? (newChat ? ref.watch(recentWorkspaceForNewChatProvider) : null);
    final inHostDefault = newChat && workspace == null && ref.watch(newChatInHostDefaultProvider);
    final readOnly =
        sessionId != null &&
        ref.watch(subagentParentProvider(sessionId).select((p) => p?.address.mode == SubagentMode.oneShot));
    final isChild = sessionId != null && ref.watch(subagentParentProvider(sessionId).select((p) => p != null));
    final liveJobs = sessionId == null
        ? 0
        : ref.watch(jobsProvider(sessionId).select((jobs) => jobs.value?.where((job) => job.live).length ?? 0));
    final canRunElsewhere = local && ref.watch(hostsProvider.select((hosts) => hosts.ssh.isNotEmpty));
    final execHost = sessionId == null || !canRunElsewhere ? null : ref.watch(execHostStateProvider(sessionId)).value;
    final headerDetails = [
      if (!local) hostLabel(host.kind, ref.watch(hostNameProvider(host))),
      if (liveJobs > 0) l10n.chatHeaderJobs(liveJobs),
      if (execHost != null && execHost.selection != null)
        execHostLabel(l10n, execHost, phone: local)
      else if (narrow && !isChild)
        ?folderLabel(
          ref.watch(
            sessionsProvider.select(
              (s) => s.value?.where((session) => session.sessionId == sessionId).firstOrNull?.cwd,
            ),
          ),
        ),
    ];
    final generate = ref.watch(generateModeProvider.select((m) => m.byKey[_draftKey]));
    final mediaReady = ref.watch(mediaPluginProvider) == MediaPluginState.ready;
    final mediaEdit =
        mediaReady &&
        ref.watch(
          mediaCatalogProvider.select((c) => c.of(GenerateKind.image).any((e) => e.model.edit || e.model.maxRefs > 0)),
        );
    final mediaVideo =
        mediaReady &&
        ref.watch(
          mediaCatalogProvider.select(
            (c) => c.of(GenerateKind.video).any((e) => e.model.firstFrame || e.model.maxRefs > 0),
          ),
        );
    final generateModel = generate == null
        ? null
        : ref.watch(mediaCatalogProvider.select((c) => c.resolve(generate.model, generate.kind)?.model));
    final quote = ref.watch(composerQuoteProvider.select((quotes) => quotes[_draftKey]));
    final answerInComposer =
        (chat?.singleQuestion ?? false) && approval == null && _drafts.isEmpty && quote == null && generate == null;
    final modelDefaultWarning = sessionId != null && chat?.error == null && (chat?.defaultModelSaveFailed ?? false);
    final error = sessionId == null
        ? _localError?.text
        : chat?.error ?? (modelDefaultWarning ? l10n.engineModelDefaultSaveFailed : null);
    final errorDetail = sessionId == null ? _localError?.detail : chat?.errorDetail;
    final notice = error == null && sessionId != null ? chat?.notice : null;
    final typing = ChatChrome.typingOf(context);
    final running = chat?.running ?? false;
    final pillsBesideStrip = sessionId != null && running && !typing;
    final pillsInCapsules = !readOnly && !running && !typing;
    final composerPills = _composerPills(
      sessionId,
      autoApprove: chat?.autoApprove ?? false,
      generate: readOnly ? null : generate,
      risk: !pillsBesideStrip,
    );
    final headerHeight = ChatChrome.headerHeightOf(context, typing: typing);

    Widget backdrop(Widget child) {
      final framed = widget.backdrop ? WallpaperBackdrop(child: child) : child;
      return _toTop == null ? framed : PrimaryScrollController(controller: _toTop, child: framed);
    }

    final screen = AnnotatedRegion<SystemUiOverlayStyle>(
      value: dshSystemOverlay(Theme.of(context).brightness),
      child: backdrop(
        Scaffold(
          backgroundColor: Colors.transparent,
          resizeToAvoidBottomInset: true,
          body: NativeComposerScope(
            host: _nativeHost,
            ref: ref,
            child: PetStage(
              sessionId: sessionId,
              aside: typing,
              child: ChatChrome(
                edges: _edges,
                veiled: sessionId != null && !idleBlank,
                aside: typing,
                body: sessionId == null || idleBlank
                    ? Padding(
                        padding: EdgeInsets.only(top: headerHeight, bottom: ChatLayout.overlap),
                        child: Align(
                          alignment: const Alignment(0, -0.25),
                          child: SingleChildScrollView(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                if (failureCard) const EngineFailureCard(padding: EdgeInsets.fromLTRB(16, 0, 16, 20)),
                                ChatEmptyState(
                                  connected: connected,
                                  suggestions: ref.watch(settingsProvider.select((s) => s.chatSuggestions))
                                      ? defaultSuggestions
                                      : const [],
                                  tips: defaultTips(hidden: ref.watch(slimModeProvider.select((s) => s.hidden))),
                                  connecting: connAsync.isLoading,
                                  starting: starting,
                                  tidying: tidying,
                                  idle: idle ?? (conn != null && !conn.hasDsh ? _chooseAgent() : null),
                                  onReconnect: connAsync.hasError && !connAsync.isLoading && !failureCard
                                      ? _reconnect
                                      : null,
                                  onSuggestion: _onSuggestion,
                                  options: NewChatOptions(
                                    folderLabel: !hasFolders
                                        ? null
                                        : newFolder == null
                                        ? context.l10n.shellFolders
                                        : context.l10n.shellFolderLabel(newFolder.name),
                                    onFolder: hasFolders ? _pickNewChatFolder : null,
                                  ),
                                  workspace: workspace != null
                                      ? workspaceTitle(workspace)
                                      : inHostDefault
                                      ? context.l10n.viewEmptyHostDefaultDirectory
                                      : null,
                                  onWorkspace: () => showWorkspaceSheet(
                                    context,
                                    onManage: () =>
                                        Navigator.of(context)
                                            .push(MaterialPageRoute<void>(builder: (_) => const WorkspacesPage())),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      )
                    : ChatTextScale(
                        child: MediaCardActions(
                          regenerate: readOnly ? null : (meta) => unawaited(_regenerateMedia(sessionId, meta)),
                          revise: readOnly || !mediaReady ? null : _reviseMedia,
                          edit: readOnly || !mediaEdit
                              ? null
                              : (meta, item) => unawaited(_reuseMedia(sessionId, meta, item, video: false)),
                          makeVideo: readOnly || !mediaVideo
                              ? null
                              : (meta, item) => unawaited(_reuseMedia(sessionId, meta, item, video: true)),
                          child: FluidFadeIn(
                            key: ValueKey(sessionId),
                            child: NotificationListener<ScrollMetricsNotification>(
                              onNotification: (n) {
                                if (n.depth == 0) _edges.reportBottom(n.metrics);
                                return false;
                              },
                              child: NotificationListener<ScrollNotification>(
                                onNotification: (n) {
                                  if (n.depth == 0) _edges.reportBottom(n.metrics);
                                  return false;
                                },
                                child: ChatList(
                                  key: ValueKey(sessionId),
                                  sessionId: sessionId,
                                  toTop: _toTop,
                                  topInset: headerHeight,
                                  bottomInset: ChatLayout.overlap,
                                  scrolledUnder: _edges.scrolledUnder,
                                  onWithdraw: _withdraw,
                                  onSendNow: _sendNow,
                                  onEditPrompt: _compose,
                                  onResend: _resend,
                                  onQuote: readOnly ? null : (passage) => _quote(sessionId, passage),
                                  onToast: _composerToast,
                                  onSwitchModel: readOnly ? null : _switchModel,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                pluginOverlay: _ZeroInsetPluginOverlay(sessionId: sessionId),
                header: ChatHeader(
                  scrolledUnder: sessionId == null ? null : _edges.scrolledUnder,
                  title: title,
                  status: status,
                  sessionStatus: local ? null : sessionStatus,
                  detail: headerDetails.isEmpty ? null : headerDetails.join(' · '),
                  onOpenDrawer: widget.onOpenDrawer,
                  back: widget.back,
                  onNewChat: sessionId == null || isChild || widget.back != null
                      ? null
                      : () {
                          Feel.tick();
                          ref.read(currentSessionProvider.notifier).select(null);
                        },
                  onCall: isChild || isDesktop ? null : _callFromHeader,
                  onTitleTap: sessionId == null ? null : () => SessionDetailPage.open(context, sessionId, toggle: true),
                  trailing: narrow && (sessionId != null || !connected)
                      ? null
                      : ModelChip(
                          selection: sessionId == null ? pendingModel : chat?.model,
                          onSelected: _modelTarget(),
                          grouped: true,
                        ),
                ),
                palette: ListenableBuilder(
                  listenable: Listenable.merge([_slashDraft, _mentions]),
                  builder: (context, _) {
                    final editing = _fullscreenDraft && !readOnly;
                    final live = connected && !readOnly && !editing;
                    final mention = live && _mentions.isOpen;
                    final content = live && !mention ? _slashContent(commands) : null;
                    final sendToolbarOpen =
                        _sendToolbar != null &&
                        !readOnly &&
                        connected &&
                        (chat?.running ?? false) &&
                        AppMotion.dynamicToolbar(context);
                    return PopScope<Object?>(
                      canPop: !editing && content == null && !sendToolbarOpen,
                      onPopInvokedWithResult: (didPop, _) {
                        if (!didPop) {
                          if (editing) {
                            _setDraftEditor(false);
                          } else if (sendToolbarOpen) {
                            _dismissSendToolbar();
                          } else {
                            _dismissSlashPalette();
                          }
                        }
                      },
                      child: PaletteSwitcher(
                        active: mention || content != null,
                        child: mention
                            ? MentionPicker(key: const ValueKey('mention'), controller: _mentions)
                            : content == null
                            ? const SizedBox(key: ValueKey('none'), width: double.infinity)
                            : TextFieldTapRegion(
                                key: ValueKey(content is PaletteHint),
                                groupId: _composerGroup,
                                onTapOutside: (_) => _dismissSlashPalette(),
                                child: SlashPalette(content: content, onPick: _pick),
                              ),
                      ),
                    );
                  },
                ),
                composer: [
                  PetPerch(
                    kind: PerchKind.banner,
                    child: SmoothSize(
                      duration: AppMotion.of(context, AppMotion.standard),
                      curve: AppMotion.std,
                      alignment: Alignment.bottomCenter,
                      child: connected && sessionId != null && !(chat?.controlReady ?? true)
                          ? Padding(
                              padding: const EdgeInsets.only(bottom: 8),
                              child: ErrorBanner(
                                maxLines: null,
                                info: !(chat?.streamLost ?? false),
                                message: chat?.streamLost ?? false
                                    ? chat?.syncError ?? l10n.stateChatSyncInterrupted
                                    : l10n.stateChatSynchronizing,
                                action: chat?.resyncing ?? false
                                    ? null
                                    : (
                                        label: l10n.stateChatSyncRetry,
                                        onPressed: () {
                                          unawaited(ref.read(chatProvider(sessionId).notifier).resync());
                                        },
                                      ),
                              ),
                            )
                          : error == null && notice == null
                          ? const SizedBox(width: double.infinity)
                          : notice != null
                          ? Padding(
                              padding: const EdgeInsets.only(bottom: 8),
                              child: ErrorBanner(
                                info: true,
                                message: notice,
                                onDismiss: () => ref.read(chatProvider(sessionId!).notifier).dismissNotice(),
                              ),
                            )
                          : Padding(
                              padding: const EdgeInsets.only(bottom: 8),
                              child: ErrorBanner(
                                message: error!,
                                details: errorDetail,
                                onDismiss: () {
                                  if (sessionId == null) {
                                    setState(() => _localError = null);
                                  } else if (modelDefaultWarning) {
                                    ref.read(chatProvider(sessionId).notifier).dismissDefaultModelSaveWarning();
                                  } else {
                                    ref.read(chatProvider(sessionId).notifier).dismissError();
                                  }
                                },
                              ),
                            ),
                    ),
                  ),
                  PetPerch(
                    kind: PerchKind.banner,
                    child: SmoothSize(
                      duration: AppMotion.of(context, AppMotion.standard),
                      curve: AppMotion.std,
                      alignment: Alignment.bottomCenter,
                      child: connected ? const _BalanceBannerSlot() : const SizedBox(width: double.infinity),
                    ),
                  ),
                  const PetPerch(
                    kind: PerchKind.banner,
                    child: SafeModeBanner(padding: EdgeInsets.only(bottom: 8)),
                  ),
                  const PetPerch(
                    kind: PerchKind.banner,
                    child: RootMaintenanceBanner(padding: EdgeInsets.only(bottom: 8)),
                  ),
                  PetPerch(
                    kind: PerchKind.banner,
                    child: SmoothSize(
                      duration: AppMotion.of(context, AppMotion.standard),
                      curve: AppMotion.std,
                      alignment: Alignment.bottomCenter,
                      child: connected && sessionId != null
                          ? UnknownResultsBanner(sessionId: sessionId, padding: const EdgeInsets.only(bottom: 8))
                          : const SizedBox(width: double.infinity),
                    ),
                  ),
                  SmoothSize(
                    duration: AppMotion.of(context, AppMotion.standard),
                    curve: AppMotion.std,
                    alignment: Alignment.bottomCenter,
                    child: sessionId != null && !readOnly
                        ? PhoneSkillBanner(sessionId: sessionId, padding: const EdgeInsets.only(bottom: 8))
                        : const SizedBox(width: double.infinity),
                  ),
                  SmoothSize(
                    duration: AppMotion.of(context, AppMotion.standard),
                    curve: AppMotion.std,
                    alignment: Alignment.bottomLeft,
                    child: switch (pillsInCapsules ? null : composerPills) {
                      final pill? => Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: PetPerch(kind: PerchKind.banner, child: pill),
                        ),
                      ),
                      null => const SizedBox(width: double.infinity),
                    },
                  ),
                  DockAside(
                    aside: typing,
                    child: BackdropGroup(
                      child: DockStack(
                        cards: [
                          if (sessionId != null) ...[
                            TimelineDockSlot(sessionId: sessionId),
                            TodoDockSlot(sessionId: sessionId),
                            GoalDockSlot(sessionId: sessionId),
                            ActivityStripSlot(
                              sessionId: sessionId,
                              onTap: () => _openRunningTrajectory(sessionId),
                              todoProgress: ref.watch(dockFoldedProvider),
                            ),
                          ],
                          if (!readOnly) ComposerStripSlot(sessionId: sessionId, visible: !running),
                        ],
                        accessory: pillsBesideStrip && (chat?.autoApprove ?? false)
                            ? StripRiskChip.autoApprove(
                                context,
                                onDisable: () => ref.read(chatProvider(sessionId).notifier).setAutoApprove(false),
                              )
                            : null,
                      ),
                    ),
                  ),
                  if (!readOnly)
                    DockAside(
                      aside: typing,
                      child: NativeComposerBar(
                        sessionId: sessionId,
                        visible: !running,
                        leading: pillsInCapsules ? composerPills : null,
                        strip: false,
                      ),
                    ),
                  if (_preparedPhoneSkill case final prepared?)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: GlassSurface(
                        tier: GlassTier.card,
                        borderRadius: AppShape.radiusLg,
                        padding: const EdgeInsets.all(14),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(l10n.phoneSkillReplayReview, style: Theme.of(context).textTheme.titleSmall),
                            const SizedBox(height: 6),
                            SelectableText(prepared.text, style: Theme.of(context).textTheme.bodyMedium),
                            const SizedBox(height: 10),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.end,
                              children: [
                                TextButton(
                                  onPressed: _phoneSkillSending ? null : () => setState(_dropPreparedPhoneSkill),
                                  child: Text(l10n.commonClose),
                                ),
                                const SizedBox(width: 8),
                                FilledButton(
                                  onPressed: _phoneSkillSending || readOnly || !connected ? null : _sendPhoneSkill,
                                  child: Text(l10n.phoneSkillReplayQueue),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                  if (readOnly)
                    const ReadOnlyBar()
                  else
                    PetCover(
                      active:
                          _sendToolbar != null &&
                          connected &&
                          (chat?.running ?? false) &&
                          AppMotion.dynamicToolbar(context),
                      child: ExpandableToolbar(
                        expanded:
                            _sendToolbar != null &&
                            connected &&
                            (chat?.running ?? false) &&
                            AppMotion.dynamicToolbar(context),
                        expandUpward: true,
                        gap: 8,
                        tapGroupId: _composerGroup,
                        decoratePanel: false,
                        deferEscapeToFocus: _focus,
                        onDismiss: _dismissSendToolbar,
                        panel: SendModeToolbar(onPick: _pickSendToolbarMode, onDictate: _dictateMore),
                        bar: Composer(
                          key: ValueKey((host, sessionId)),
                          fullscreen: _fullscreenDraft,
                          onFullscreenChanged: _setDraftEditor,
                          hardwareEnterSends: ref.watch(settingsProvider.select((s) => s.hardwareEnterSends)),
                          sendSound: false,
                          controller: _input,
                          groupId: _composerGroup,
                          maxLines: Composer.linesFor(context),
                          focusNode: _focus,
                          connected: connected,
                          running: chat?.running ?? false,
                          stopping: chat?.stopping ?? false,
                          sessionReady: chat?.controlReady ?? true,
                          busy: _creating != null || _syncWait != null,
                          waiting: approval != null || question != null,
                          modeLabel: question == null
                              ? null
                              : answerInComposer
                              ? l10n.chatAnswerMode
                              : l10n.chatMessageMode,
                          waitHint: approval != null
                              ? null
                              : answerInComposer
                              ? l10n.chatAnswerHint
                              : question != null
                              ? l10n.commonWaitingAnswer
                              : null,
                          placeholder: generate == null
                              ? null
                              : _editing && !generate.isVideo
                              ? l10n.mediaHintEdit
                              : generate.isVideo
                              ? l10n.mediaHintVideo
                              : l10n.mediaHintImage,
                          onSend: _send,
                          onSendOptions: chat?.controlReady ?? true ? _sendOptions : null,
                          voice: _voice,
                          onKeyEvent: _composerKey,
                          onContentInserted: connected ? _pasteContent : null,
                          onStop: _stop,
                          hasAttachments: _drafts.isNotEmpty,
                          leading: TextFieldTapRegion(
                            groupId: _composerGroup,
                            child: AttachButton(
                              onPressed: connected ? _attach : null,
                              onExpand: _creating == null && _syncWait == null ? () => _setDraftEditor(true) : null,
                              contextFraction: contextFraction,
                            ),
                          ),
                          keyboardInset: MediaQuery.viewInsetsOf(context).bottom,
                          footer: viewport.composerOpens && !isChild
                              ? ComposerModelPill(
                                  selection: sessionId == null ? pendingModel : chat?.model,
                                  onSelected: _modelTarget(),
                                )
                              : null,
                          tray: ComposerTrayStack.maybe(
                            quote: switch (quote) {
                              final quote? => QuoteChip(
                                quote: quote,
                                onRemove: () {
                                  _dismissSendToolbar();
                                  ref.read(composerQuoteProvider.notifier).clear(_draftKey);
                                },
                              ),
                              null => null,
                            },
                            attachments: _drafts.isEmpty
                                ? null
                                : ComposerTray(
                                    items: _drafts,
                                    onRemove: _removeDraft,
                                    labels: frameLabels(generate, generateModel, _drafts.length),
                                  ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    return UiTrace(scope: 'chat', child: screen);
  }

  Widget? _composerPills(String? sessionId, {required bool autoApprove, GenerateParams? generate, bool risk = true}) {
    final capsule = generate == null
        ? null
        : GenerateCapsule(params: generate, onTap: () => _openGenerateSheet(generate), onExit: _exitGenerate);
    if (!risk || sessionId == null || !autoApprove) return capsule;
    final pill = AutoApprovePill(onDisable: () => ref.read(chatProvider(sessionId).notifier).setAutoApprove(false));
    if (capsule == null) return pill;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        pill,
        const SizedBox(width: GenerateCapsuleMetrics.gap),
        Flexible(child: capsule),
      ],
    );
  }

  void _insertText(String text) {
    _input.value = insertComposerToken(_input.value, text);
    _focus.requestFocus();
  }

  void _openRunningTrajectory(String sessionId) {
    final turn = ref.read(chatProvider(sessionId)).runningTurn?.turn;
    if (turn == null) return;
    showTrajectorySheet(context, sessionId: sessionId, turn: turn);
  }

  static HeaderStatus _localOfflineStatus({required bool starting, required bool connecting, String? idleLabel}) {
    if (starting) return HeaderStatus(StatusTone.busy, appL10n.chatStarting);
    return connecting
        ? HeaderStatus(StatusTone.busy, appL10n.chatConnecting)
        : HeaderStatus(StatusTone.idle, idleLabel ?? appL10n.commonNotConnected);
  }

  static HeaderStatus? _sessionStatus({
    required bool remote,
    required bool streamLost,
    required bool syncing,
    required DshConnectionState? connection,
    required bool running,
    required bool stopping,
    required String? waiting,
    String? spoken,
  }) {
    final disconnected = remote ? appL10n.stateChatSyncInterrupted : appL10n.chatDisconnected;
    if (streamLost) return HeaderStatus(StatusTone.error, disconnected);
    switch (connection) {
      case DshConnectionState.reconnecting || DshConnectionState.connecting:
        return remote
            ? HeaderStatus(StatusTone.busy, appL10n.stateChatSynchronizing)
            : HeaderStatus(StatusTone.warn, appL10n.chatReconnecting);
      case DshConnectionState.unauthorized || DshConnectionState.closed:
        return HeaderStatus(StatusTone.error, disconnected);
      default:
        break;
    }
    if (syncing) return HeaderStatus(StatusTone.busy, appL10n.stateChatSynchronizing);
    if (stopping) return HeaderStatus(StatusTone.busy, appL10n.commonStopping);
    if (waiting != null) {
      return HeaderStatus(StatusTone.warn, waiting, spoken: spoken);
    }
    if (running) {
      return HeaderStatus(StatusTone.busy, appL10n.chatGenerating, spoken: spoken);
    }
    return null;
  }
}

class _ChatComposerHost implements NativeComposerHost {
  _ChatComposerHost(this._state);

  final _ChatScreenState _state;

  @override
  String? get sessionId => _state.ref.read(currentSessionProvider);

  @override
  Object get draftOwner => _state._draftScope;

  @override
  String get draft => _state._input.text;

  @override
  void insert(String text) => _state._insertText(text);

  @override
  BuildContext? get context => _state.mounted ? _state.context : null;
}

class _BalanceBannerSlot extends ConsumerWidget {
  const _BalanceBannerSlot();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final show = ref.watch(balanceProvider.select((b) => b.showBanner));
    if (!show) return const SizedBox(width: double.infinity);
    return const Padding(padding: EdgeInsets.only(bottom: 8), child: LowBalanceBanner());
  }
}

class _ZeroInsetPluginOverlay extends StatelessWidget {
  const _ZeroInsetPluginOverlay({required this.sessionId});

  final String? sessionId;

  @override
  Widget build(BuildContext context) => ClipRect(
    child: MediaQuery(
      data: MediaQuery.of(context).copyWith(padding: EdgeInsets.zero, viewInsets: EdgeInsets.zero),
      child: PluginOverlayLayer(sessionId: sessionId),
    ),
  );
}

class _SendToolbarIntent {
  const _SendToolbarIntent({
    required this.scope,
    required this.sessionId,
    required this.client,
    required this.generation,
    required this.readyNumber,
    required this.text,
    required this.drafts,
    required this.quote,
  });

  final Object scope;
  final String sessionId;
  final DshClient? client;
  final MuxGeneration? generation;
  final int? readyNumber;
  final String text;
  final List<DraftAttachment> drafts;
  final String? quote;
}
