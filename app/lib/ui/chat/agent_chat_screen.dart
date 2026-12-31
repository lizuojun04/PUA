import 'dart:async';
import 'dart:math' show min;

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../desktop/platform.dart';
import '../../feel/feel.dart';
import '../../l10n/l10n.dart';
import '../../notify/chat_alerts.dart' show AlertKind, approvalText, questionText;
import '../../speech/read_aloud.dart';
import '../../state/agent_backend_state.dart';
import '../../state/connection_state.dart' show hostNameProvider;
import '../../state/session_hub.dart';
import '../../state/workspaces_state.dart';
import '../shell/drawer/agent_session_list.dart' show agentSessionsProvider;
import 'render/markdown_image.dart';
import '../../state/agent_settings_state.dart' show agentChatDefaultsProvider;
import '../../state/engine_settings_state.dart' show FieldRef, engineSettingsProvider;
import '../../state/android_features.dart';
import '../../state/attachments.dart';
import '../../state/chat_error_text.dart';
import '../../state/chat_state.dart' show SendMode;
import '../../state/commands_state.dart';
import '../../state/composer_quote.dart';
import '../../state/compose_inbox.dart';
import '../../state/draft_store.dart';
import '../../state/hosts_state.dart' show activeHostProvider, hostLabel;
import '../../state/run_activity.dart';
import '../../state/session_search.dart' show folderLabel;
import '../../state/settings_state.dart';
import '../../state/voice_state.dart';
import '../agents/header_agents.dart' show HeaderBack;
import '../common/brief_notice.dart';
import '../common/expandable_toolbar.dart';
import '../common/fluid_bits.dart';
import '../common/smooth_size.dart';
import '../common/status_dot.dart';
import '../pets/pet_perch.dart';
import '../pets/pet_stage.dart';
import '../remote/agent_inventory_pages.dart';
import '../remote/agent_settings_page.dart';
import '../remote/agent_sign_in_page.dart';
import '../remote/channels/agent_channel_sheet.dart';
import '../remote/channels/channel_bits.dart' show agentHasChannels;
import '../session/agent_conversation_panel.dart' show AgentConversationPanel, openAgentDetail;
import '../terminal/terminal_open.dart';
import '../theme/theme.dart';
import '../share/share_entry.dart' show AgentShareScope;
import 'agent/agent_commands.dart';
import 'agent/artifact_review.dart';
import 'agent/interaction_panel.dart';
import 'agent/agent_docks.dart';
import 'agent/agent_empty_state.dart';
import 'agent/agent_history_sheet.dart';
import 'agent/agent_lane_page.dart';
import 'agent/agent_mode_sheet.dart';
import 'agent/agent_model_sheet.dart';
import 'agent/agent_usage_sheet.dart';
import 'agent_chat_list.dart';
import 'trajectory_sheet.dart';
import 'chat_chrome.dart';
import 'chat_header.dart';
import 'composer.dart';
import 'dock/dock_stack.dart' show dockFoldedProvider;
import 'reply_feel.dart';
import 'run_info.dart' show narrationOf, toolVerb;
import 'slash_palette.dart';
import 'tool_view.dart';
import 'voice/chat_voice.dart';
import 'voice/voice_controller.dart';
import 'widgets/activity_strip.dart';
import 'widgets/attachments.dart';
import 'widgets/notice_row.dart' show ErrorBanner;
import '../workspace/text_prompt.dart';
import 'widgets/plus_panel.dart' show AttachChoice, DirectoriesChoice, ContextChoice, showPlusPanel;
import '../common/app_dialog.dart';
import '../theme/app_icons.dart';
import 'agent/agent_cards.dart';
import 'widgets/quote_chip.dart';
import 'widgets/send_mode.dart';

final _busySendProvider = Provider.autoDispose<String?>((ref) {
  final value = ref.watch(
    engineSettingsProvider.select((s) => s.value?.valueOf(const FieldRef('ui-conversation', ['busyEnter']))),
  );
  return value is String ? value : null;
});

class AgentChatScreen extends ConsumerStatefulWidget {
  const AgentChatScreen({super.key, this.onOpenDrawer, this.back});

  final VoidCallback? onOpenDrawer;

  final HeaderBack? back;

  @override
  ConsumerState<AgentChatScreen> createState() => _AgentChatScreenState();
}

typedef _SendIntent = ({String key, String text, List<DraftAttachment> drafts});

class _AgentChatScreenState extends ConsumerState<AgentChatScreen> with WidgetsBindingObserver {
  final _toTop = null;
  final _input = TextEditingController();
  final _focus = FocusNode();
  StreamSubscription<String>? _toasts;
  StreamSubscription<AgentPanelSession>? _panels;
  StreamSubscription<AgentReviewSession>? _reviews;
  String? _dismissedSlash;
  double? _keyboardInset;

  final _edges = ChatScrollEdges();

  final _composerGroup = Object();

  var _conversation = 0;

  final _texture = StreamTexture();

  late final VoiceInputController _voice;
  late final VoiceInputActiveController _voiceFlag;

  List<DraftAttachment> _drafts = const [];

  bool _fullscreenDraft = false;

  _SendIntent? _sendToolbar;

  late final DraftStore _draftStore;
  late String _draftKey;

  bool _openingNew = false;

  String? _spoken;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (isDesktop) HardwareKeyboard.instance.addHandler(_questionShortcut);
    _panels = ref.read(agentChatProvider.notifier).panels.listen((panel) async {
      if (!mounted || ModalRoute.of(context)?.isCurrent == false) return panel.close();
      final notice = await Navigator.of(context)
          .push<String>(MaterialPageRoute(builder: (_) => InteractionPanel(session: panel), fullscreenDialog: true));
      if (notice != null && notice.isNotEmpty && mounted) showBriefNotice(context, notice);
    });
    _reviews = ref.read(agentChatProvider.notifier).reviews.listen((review) async {
      if (!mounted || ModalRoute.of(context)?.isCurrent == false) return;
      final sent = await Navigator.of(context)
          .push<bool>(MaterialPageRoute(builder: (_) => ArtifactReviewPage(session: review), fullscreenDialog: true));
      if (sent == true && mounted) showBriefNotice(context, context.l10n.reviewSent);
    });
    _toasts = ref.read(agentChatProvider.notifier).toasts.listen((text) {
      if (mounted) showBriefNotice(context, text);
    });
    _voice = chatVoiceInput(ref, _input, () => mounted);
    _voiceFlag = ref.read(voiceInputActiveProvider.notifier);
    _voice.addListener(_reportVoice);
    _draftStore = ref.read(draftStoreProvider.notifier);
    final view = ref.read(agentChatProvider);
    _draftKey = _keyOf(view.backendId, view.conversationKey);
    _showDraft(ref.read(draftStoreProvider).drafts[_draftKey]);
    _input.addListener(_onInput);
    ref.listenManual(draftStoreProvider.select((s) => s.loaded), (_, loaded) {
      if (loaded && _input.text.isEmpty) setState(() => _showDraft(ref.read(draftStoreProvider).drafts[_draftKey]));
    });
    _takeDraft(ref.read(agentDraftProvider));
    ref.listenManual(readyComposeProvider, (_, request) {
      if (request != null) scheduleMicrotask(_takeCompose);
    }, fireImmediately: true);
  }

  void _takeCompose() {
    if (!mounted || ref.read(readyComposeProvider) == null) return;
    final request = ref.read(composeInboxProvider.notifier).take();
    if (request == null) return;
    final view = ref.read(agentChatProvider);
    if (view.conversationKey != null) unawaited(_controller.newChat());
    _switchDraft(_keyOf(view.backendId, null));
    final merged = mergeIntoDraft(
      text: _input.text,
      attachments: _drafts,
      request: request,
      filesAllowed: canStageFiles(ref.read(chatConnectionProvider), ref.read(activeHostProvider)),
    );
    setState(() => _drafts = merged.attachments);
    _suggest(merged.text);
    _saveDraft();
    if (request.voice) {
      _focus.unfocus();
      unawaited(_voice.start());
    }
    if (merged.problem ?? request.note case final line?) _toast(line);
  }

  void _takeDraft(String? text) {
    if (text == null) return;
    _input.text = text;
    _focus.requestFocus();
    Future.microtask(() => ref.read(agentDraftProvider.notifier).put(null));
  }

  void _suggest(String prompt) {
    _input.value = TextEditingValue(
      text: prompt,
      selection: TextSelection.collapsed(offset: prompt.length),
    );
    _focus.requestFocus();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    if (isDesktop) HardwareKeyboard.instance.removeHandler(_questionShortcut);
    unawaited(_toasts?.cancel());
    unawaited(_panels?.cancel());
    unawaited(_reviews?.cancel());
    _voice.removeListener(_reportVoice);
    _voice.dispose();
    final flag = _voiceFlag;
    scheduleMicrotask(() => flag.set(false));
    _input.dispose();
    _focus.dispose();
    _edges.dispose();
    _toTop?.dispose();
    super.dispose();
  }

  @override
  void didChangeMetrics() {
    final inset = View.of(context).viewInsets.bottom;
    final hidden = (_keyboardInset ?? 0) > 0 && inset == 0;
    _keyboardInset = inset;
    if (hidden && (ModalRoute.isCurrentOf(context) ?? true) && _input.text.trimLeft().startsWith('/')) {
      _dismissPalette();
    }
  }

  void _reportVoice() => _voiceFlag.set(_voice.active);

  void _onInput() {
    if (_dismissedSlash != null && _dismissedSlash != _input.text) _dismissedSlash = null;
    if (_sendToolbar != null && _sendToolbar!.text != _input.text) _sendToolbar = null;
    _saveDraft();
    setState(() {});
  }

  void _dismissPalette() => setState(() => _dismissedSlash = _input.text);

  String _keyOf(String backend, String? session) {
    return agentDraftKey(ref.read(activeHostProvider), backend, session);
  }

  void _saveDraft() => _draftStore.save(_draftKey, _input.text, _drafts);

  void _showDraft(ChatDraft? draft) {
    _drafts = draft?.attachments ?? const [];
    final text = draft?.text ?? '';
    _input.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
  }

  bool _onListScroll(int depth, ScrollMetrics metrics) {
    if (depth == 0) {
      _edges.reportTop(metrics);
      _edges.reportBottom(metrics);
    }
    return false;
  }

  void _onConversation((String, String?, int)? previous, (String, String?, int) next) {
    if (previous == null) return;
    final key = _keyOf(next.$1, next.$2);
    final sameChat = previous.$1 == next.$1 && previous.$3 == next.$3;
    if (sameChat && key != _draftKey && (previous.$2 != null || _openingNew)) {
      final from = _draftKey;
      _draftStore.clear(from);
      ref.read(composerQuoteProvider.notifier).move(from, key);
      _draftKey = key;
      _saveDraft();
    } else {
      _switchDraft(key);
    }
    if (sameChat) return;
    _conversation++;
    _edges.resetTop();
    _edges.resetBottom();
  }

  void _switchDraft(String key) {
    if (key == _draftKey) return;
    ref.read(readAloudProvider.notifier).stop();
    _saveDraft();
    if (_voice.active) unawaited(_voice.cancel());
    _draftKey = key;
    _spoken = null;
    setState(() {
      _fullscreenDraft = false;
      _sendToolbar = null;
      _dismissedSlash = null;
      _showDraft(ref.read(draftStoreProvider).drafts[key]);
    });
  }

  AgentChatController get _controller => ref.read(agentChatProvider.notifier);

  static UserQuestionRequest? _composerQuestion(AgentChatView view) => switch (view.questions) {
    [final request] when request.questions.length == 1 && !request.isPlanReview && !request.isSignIn =>
      view.approvals.isEmpty ? request : null,
    _ => null,
  };

  bool _questionShortcut(KeyEvent event) {
    if (event is! KeyDownEvent ||
        event.logicalKey != LogicalKeyboardKey.arrowLeft ||
        !HardwareKeyboard.instance.isShiftPressed ||
        ModalRoute.isCurrentOf(context) == false ||
        !TickerMode.valuesOf(context).enabled ||
        _input.text.isNotEmpty ||
        _fullscreenDraft) {
      return false;
    }
    final view = ref.read(agentChatProvider);
    final request = view.questions.firstOrNull;
    if (request == null || request.isSignIn) return false;
    final controller = _controller;
    unawaited(
      showAppDialog<void>(
        context: context,
        builder: (dialog) => Consumer(
          builder: (_, ref, _) {
            ref.listen(
              agentChatProvider.select(
                (s) =>
                    s.conversationKey == view.conversationKey && s.questions.any((q) => q.eventId == request.eventId),
              ),
              (_, waiting) {
                if (!waiting && dialog.mounted) Navigator.pop(dialog);
              },
            );
            return Dialog(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 520),
                child: SingleChildScrollView(
                  child: agentQuestionCard(
                    request: request,
                    onAnswer: controller.answer,
                    onDismiss: controller.dismissQuestion,
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
    return true;
  }

  Future<void> _send([SendMode mode = SendMode.now]) async {
    _dismissSendToolbar();
    final typed = _input.text.trim();
    final drafts = _drafts;
    final quoteKey = _draftKey;
    final quote = ref.read(composerQuoteProvider)[quoteKey];
    if (typed.isEmpty && drafts.isEmpty) return;
    if (typed.startsWith('/') && drafts.isEmpty && quote == null) {
      final pending = _controller.catalogRequest;
      if (pending != null) {
        final session = ref.read(agentChatProvider).session;
        await pending;
        if (!mounted ||
            !identical(ref.read(agentChatProvider).session, session) ||
            _input.text.trim() != typed ||
            _drafts.isNotEmpty ||
            ref.read(composerQuoteProvider)[quoteKey] != null) {
          return;
        }
      }
    }
    final view = ref.read(agentChatProvider);
    final question = drafts.isEmpty && quote == null && mode == SendMode.now ? _composerQuestion(view) : null;
    if (question == null && quote == null && view.hostCommand(typed)) {
      mode = SendMode.now;
    } else if (view.running && question == null && mode == SendMode.now) {
      mode = _busyMode(view);
    }
    if (view.running && question == null && mode == SendMode.queue && !view.queuesWhileRunning) {
      showBriefNotice(context, context.l10n.agentBackendBusy);
      return;
    }
    if (question == null && drafts.isEmpty && quote == null) {
      final commands = _commandsOf(view);
      final slash = parseSlashInput(typed);
      if (slash != null &&
          commands.any(
            (c) =>
                c.name == slash.token &&
                c.kind == SlashCommandKind.app &&
                agentSlashAction(c.name.replaceFirst(RegExp('^pua:'), '')) == AgentSlashAction.goal,
          )) {
        _input.clear();
        await editAgentGoal(context, ref, argument: slash.rest?.trim() ?? '');
        return;
      }
      final palette = _palette(commands);
      if (palette case PaletteMatches(:final commands, typed: true) when commands.isNotEmpty) {
        return _pick(commands.first);
      }
    }
    _input.clear();
    if (question != null) {
      Feel.cue(Cue.send);
      await _controller.answer(question, [QuestionAnswer(question.questions.single.id, custom: typed)]);
      return;
    }
    setState(() => _drafts = const []);
    _saveDraft();
    ref.read(composerQuoteProvider.notifier).clear(quoteKey);
    ref.read(readAloudProvider.notifier).stop();
    final text = quote == null ? typed : withQuote(quote, typed);
    _openingNew = view.conversationKey == null;
    final bool ok;
    try {
      ok = await SessionActions.agent(_controller).send(text, attachments: drafts, mode: mode);
    } finally {
      _openingNew = false;
    }
    if (ok) {
      Feel.cue(Cue.send);
    } else if (mounted) {
      _giveBack(typed, drafts, quote);
    }
  }

  void _giveBack(String text, List<DraftAttachment> drafts, String? quote) {
    if (quote != null && ref.read(composerQuoteProvider)[_draftKey] == null) {
      ref.read(composerQuoteProvider.notifier).set(_draftKey, quote);
    }
    if (_drafts.isEmpty && drafts.isNotEmpty) setState(() => _drafts = drafts);
    if (_input.text.isEmpty) {
      _input.value = TextEditingValue(
        text: text,
        selection: TextSelection.collapsed(offset: text.length),
      );
    }
    _saveDraft();
  }

  _SendIntent _intent() => (key: _draftKey, text: _input.text, drafts: _drafts);

  bool _matches(_SendIntent intent) =>
      mounted && intent.key == _draftKey && intent.text == _input.text && identical(intent.drafts, _drafts);

  void _dismissSendToolbar() {
    if (_sendToolbar != null) setState(() => _sendToolbar = null);
  }

  void _pickSendToolbarMode(SendMode mode) {
    final intent = _sendToolbar;
    if (intent == null) return;
    setState(() => _sendToolbar = null);
    if (!_matches(intent)) return;
    Feel.tick();
    unawaited(_send(mode));
  }

  bool _canSteer(AgentChatView view) =>
      _drafts.any((d) => d.isImage) ? view.capabilities.steerImages : view.steersWhileRunning;

  SendMode _busyMode(AgentChatView view) => switch (ref.read(_busySendProvider)) {
    'queue' => SendMode.queue,
    _ when _canSteer(view) => SendMode.steer,
    _ => SendMode.queue,
  };

  Set<SendMode> _sendModes(AgentChatView view) => {
    if (_canSteer(view)) SendMode.steer,
    SendMode.interrupt,
    if (view.queuesWhileRunning) SendMode.queue,
  };

  VoidCallback? get _dictateMore => !_voice.available || _voice.active
      ? null
      : () {
          _dismissSendToolbar();
          Feel.tick();
          _focus.unfocus();
          unawaited(_voice.start());
        };

  Future<void> _sendOptions() async {
    final view = ref.read(agentChatProvider);
    if (!view.running) return (_dictateMore ?? _send)();
    final intent = _intent();
    if (AppMotion.dynamicToolbar(context)) {
      setState(() => _sendToolbar = intent);
      return;
    }
    final mode = await showSendModeSheet(context, modes: _sendModes(view), onDictate: _dictateMore);
    if (mode != null && _matches(intent)) await _send(mode);
  }

  KeyEventResult _composerKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent || event.logicalKey != LogicalKeyboardKey.escape) return KeyEventResult.ignored;
    final composing = _input.value.composing;
    if (composing.isValid && !composing.isCollapsed) return KeyEventResult.ignored;
    if (_sendToolbar != null) {
      _dismissSendToolbar();
      return KeyEventResult.handled;
    }
    if (_palette(_commandsOf(ref.read(agentChatProvider))) == null) return KeyEventResult.ignored;
    _dismissPalette();
    return KeyEventResult.handled;
  }

  void _setDraftEditor(bool open) {
    if (open && _voice.active) return;
    setState(() {
      _sendToolbar = null;
      _fullscreenDraft = open;
    });
    if (open) _focus.requestFocus();
  }

  int _maxPictures(AgentChatView view) => min(
    maxAttachments,
    view.capabilities.imageLimits?.maxImagesPerMessage ?? (view.session == null ? maxAttachments : 0),
  );

  Future<void> _attach() async {
    final key = _draftKey;
    final view = ref.read(agentChatProvider);
    final choice = await showPlusPanel(
      context,
      contextUse: (
        fraction: view.contextFraction,
        used: view.transcript.contextUsed,
        window: view.transcript.contextMax,
      ),
      dsh: false,
    );
    if (choice is DirectoriesChoice && mounted && key == _draftKey) {
      final paths = await showTextPrompt(
        context,
        title: appL10n.agentExtraDirectories,
        caption: appL10n.agentExtraPaths,
        mono: true,
      );
      if (paths == null || !mounted || key != _draftKey) return;
      final directories = paths.split(':').map((e) => e.trim()).where((e) => e.isNotEmpty).toList();
      if (directories.isNotEmpty) await ref.read(agentChatProvider.notifier).newChatWithDirectories(directories);
      return;
    }
    if (choice is ContextChoice && mounted && key == _draftKey) return showAgentUsageSheet(context);
    if (choice is! AttachChoice || !mounted || key != _draftKey) return;
    final room = maxAttachments - _drafts.length;
    if (room <= 0) {
      _toast(appL10n.chatAttachmentLimit(maxAttachments));
      return;
    }
    final picker = ref.read(attachmentPickerProvider);
    final PickedAttachments picked;
    try {
      picked = switch (choice.source) {
        AttachSource.gallery => PickedAttachments(await picker.pickImages(limit: room)),
        AttachSource.camera => PickedAttachments([?await picker.takePhoto()]),
        AttachSource.files => await picker.pickFiles(limit: room, heldBytes: totalAttachmentBytes(_drafts)),
      };
    } on PlatformException catch (e) {
      if (!mounted) return;
      _toast(
        e.code.contains('denied') || e.code.contains('permission')
            ? appL10n.chatAttachmentPermission
            : chatErrorText(e, action: appL10n.chatOpenAttachmentFailed),
      );
      return;
    } catch (e) {
      if (mounted) _toast(chatErrorText(e, action: appL10n.chatReadFailed));
      return;
    }
    if (mounted && key == _draftKey) _addDrafts(picked.attachments, problem: picked.problem);
  }

  void _pasteContent(KeyboardInsertedContent content) {
    final picture = keyboardPicture(content);
    if (picture == null) return _toast(appL10n.chatReadImageFailed);
    _addDrafts([picture]);
  }

  void _addDrafts(List<DraftAttachment> picked, {String? problem}) {
    final view = ref.read(agentChatProvider);
    var pictureRoom = _maxPictures(view) - _drafts.where((d) => d.isImage).length;
    final wanted = <DraftAttachment>[];
    for (final draft in picked) {
      if (!draft.isImage) {
        wanted.add(draft);
      } else if (pictureRoom-- > 0) {
        wanted.add(draft);
      } else {
        problem ??= appL10n.chatAttachmentLimit(_maxPictures(view));
      }
    }
    final (:ok, problem: said) = admitDrafts(_drafts, wanted, problem: problem);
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

  bool _forking = false;
  Future<void> _fork(AssistantChatItem item) async {
    if (_forking) return;
    _forking = true;
    try {
      await ref.read(agentChatProvider.notifier).forkConversation(through: item);
      if (mounted) {
        final cwd = ref.read(selectedWorkspaceProvider)?.path;
        await ref.read(agentSessionsProvider(cwd).notifier).afterChange();
      }
    } catch (_) {
      if (mounted) _toast(appL10n.agentForkFailed);
    } finally {
      _forking = false;
    }
  }

  void _quote(String passage) {
    ref.read(composerQuoteProvider.notifier).set(_draftKey, passage);
    _focus.requestFocus();
  }

  String _label(String backendId) =>
      ref.read(agentBackendsProvider).value?.backends.where((b) => b.id == backendId).firstOrNull?.label ?? backendId;

  List<SlashCommand> _commandsOf(AgentChatView view) {
    final caps = view.capabilities;
    final shown = view.started || caps.commands.isNotEmpty
        ? view
        : view.withCapabilities(caps.copyWith(commands: ref.read(agentChatDefaultsProvider(view.backendId)).commands));
    return agentSlashCommands(
      context.l10n,
      shown,
      agent: _label(view.backendId),
      channels: agentHasChannels(_backendInfo(view.backendId)),
    );
  }

  AgentBackendInfo? _backendInfo(String backendId) =>
      ref.read(agentBackendsProvider).value?.backends.where((b) => b.id == backendId).firstOrNull;

  bool _signsInInSession(AgentChatView view) =>
      view.capabilities.login ||
      (view.session == null &&
          (ref
                  .read(agentBackendsProvider)
                  .value
                  ?.backends
                  .where((b) => b.id == view.backendId)
                  .firstOrNull
                  ?.loginInSession ??
              false));

  void _runOwn(String name) {
    final view = ref.read(agentChatProvider);
    final backend = view.backendId;
    void push(Route<void> route) => unawaited(Navigator.of(context).push(route));
    switch (agentSlashAction(name.replaceFirst(RegExp('^pua:'), ''))) {
      case AgentSlashAction.configure:
        unawaited(showAgentConfigSheet(context));
      case AgentSlashAction.login when _signsInInSession(view):
        unawaited(_controller.send('/login'));
      case AgentSlashAction.login:
        push(AgentSignInPage.route(backend));
      case AgentSlashAction.channel:
        unawaited(showAgentChannelSheet(context, ref, backend));
      case AgentSlashAction.model:
        unawaited(showAgentModelSheet(context));
      case AgentSlashAction.mode:
        unawaited(showAgentModeSheet(context));
      case AgentSlashAction.usage:
        unawaited(showAgentUsageSheet(context));
      case AgentSlashAction.goal:
        unawaited(editAgentGoal(context, ref));
      case AgentSlashAction.compact:
        unawaited(_controller.compact());
      case AgentSlashAction.init:
        unawaited(_controller.init());
      case AgentSlashAction.details:
        openAgentDetail(context);
      case AgentSlashAction.subagents:
        openAgentDetail(context, pane: AgentConversationPanel.subagents);
      case AgentSlashAction.history:
        unawaited(showAgentHistorySheet(context, label: _label(backend)));
      case AgentSlashAction.settings:
        push(AgentSettingsPage.route(backend));
      case AgentSlashAction.mcp:
        push(AgentInventoryPage.route(backend, AgentInventoryPart.mcp));
      case AgentSlashAction.terminal:
        final view = ref.read(agentChatProvider);
        unawaited(openTerminal(context, ref, cwd: view.transcript.cwd ?? view.session?.cwd));
      case AgentSlashAction.newChat || null:
        unawaited(_controller.newChat());
    }
  }

  PaletteContent? _palette(List<SlashCommand> commands) =>
      _dismissedSlash == null ? agentPalette(commands, _input.value) : null;

  void _pick(SlashCommand command) {
    Feel.tick();
    if (command.kind == SlashCommandKind.skill) {
      _input.value = insertAgentSkill(_input.value, command.name);
      _dismissPalette();
      _focus.requestFocus();
      return;
    }
    if (_drafts.isNotEmpty || (command.kind != SlashCommandKind.app && command.takesInput)) {
      final text = '/${command.name} ';
      _input.value = TextEditingValue(
        text: text,
        selection: TextSelection.collapsed(offset: text.length),
      );
      _focus.requestFocus();
      return;
    }
    _input.clear();
    if (command.kind == SlashCommandKind.app) {
      _runOwn(command.name);
      return;
    }
    unawaited(_controller.send('/${command.name}'));
  }

  bool _openLane(String callId) {
    if (ref.read(agentChatProvider).transcript.lanes[callId] == null) return false;
    unawaited(Navigator.of(context).push(AgentLanePage.route(callId)));
    return true;
  }

  void _openTurn(int turn) {
    final id = ref.read(agentSessionIdProvider);
    if (id != null) unawaited(showTrajectorySheet(context, sessionId: id, turn: turn));
  }

  void _listenFeel() {
    bool inFront() => ModalRoute.isCurrentOf(context) ?? true;
    ref.listen(agentChatProvider.select((v) => v.running), (previous, running) {
      if (running) _spoken = null;
      if (running || previous != true) return;
      _dismissSendToolbar();
      final last = ref.read(agentChatProvider).turns.lastOrNull;
      final end = turnEndOf(last);
      _spoken = switch (end) {
        AlertKind.stopped => context.l10n.commonStopped,
        AlertKind.done => context.l10n.chatTurnCompleted,
        _ => context.l10n.chatTurnError,
      };
      if (inFront()) feelTurnEnd(end, last?.duration);
    });
    ref.listen(agentChatProvider.select((v) => v.approvals.lastOrNull?.eventId), (previous, next) {
      if (next != null && next != previous && inFront()) AlertKind.approval.feel();
    });
    ref.listen(agentChatProvider.select((v) => v.questions.lastOrNull?.eventId), (previous, next) {
      if (next != null && next != previous && inFront()) AlertKind.question.feel();
    });
    ref.listen(agentChatProvider.select((v) => streamingReplyText(v.items)), (previous, next) {
      if (next == null) return _texture.reset();
      final beat = _texture.next(next);
      if (beat != null && inFront()) Feel.stream(beat);
    });
    ref.listen(agentChatProvider.select((v) => toolBeats(v.items)), (previous, next) {
      if (previous == null || !ref.read(agentChatProvider).running || !inFront()) return;
      feelToolBeats(previous, next);
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final view = ref.watch(agentChatProvider);
    ref.listen(agentDraftProvider, (_, text) => _takeDraft(text));
    ref.listen(agentChatProvider.select((v) => (v.backendId, v.conversationKey, v.conversation)), _onConversation);
    ref.listen(activeHostProvider, (_, _) {
      final view = ref.read(agentChatProvider);
      _switchDraft(_keyOf(view.backendId, view.conversationKey));
    });
    _listenFeel();
    final connection = ref.watch(chatConnectionProvider);
    final host = ref.watch(activeHostProvider);
    final sessionId = ref.watch(agentSessionIdProvider);
    Widget scoped(Widget child) => sessionId == null || view.cwd == null
        ? child
        : MarkdownImageScope(sessionId: sessionId, baseDir: view.cwd, child: child);
    final label = ref.watch(
      agentBackendsProvider.select(
        (s) => s.value?.backends.where((b) => b.id == view.backendId).firstOrNull?.label ?? view.backendId,
      ),
    );
    final controller = _controller;
    final started = view.started || view.saved != null || view.items.isNotEmpty;
    final connected = view.connected && connection != null;
    final viewport = ChatViewport.of(context);
    final narrow = viewport.narrow;
    final composerOpens = viewport.composerOpens;
    final approval = view.approvals.firstOrNull;
    final question = view.questions.firstOrNull;
    final spoken = approval != null
        ? approvalText(approval)
        : question != null
        ? questionText(question)
        : _spoken;
    final starting = !view.opening
        ? (view.pending != null && view.session != null && !view.running ? l10n.agentSendingMessage : null)
        : view.waking
        ? l10n.agentWaking
        : view.saved == null
        ? l10n.agentCreatingSession
        : view.loading
        ? l10n.agentOpeningSession
        : null;
    final status = !view.connected
        ? HeaderStatus(StatusTone.warn, l10n.chatReconnecting)
        : starting != null
        ? HeaderStatus(StatusTone.busy, starting)
        : view.session == null && view.saved != null
        ? HeaderStatus(StatusTone.idle, l10n.agentAsleep)
        : view.stopping
        ? HeaderStatus(StatusTone.busy, l10n.commonStopping)
        : approval != null || question != null
        ? HeaderStatus(
            StatusTone.warn,
            approval != null ? l10n.commonWaitingApproval : l10n.commonWaitingAnswer,
            spoken: spoken,
          )
        : view.running
        ? HeaderStatus(StatusTone.busy, l10n.agentBackendRunning, spoken: spoken)
        : HeaderStatus(StatusTone.ok, label, spoken: spoken);
    final liveTasks = view.transcript.tasks.where((t) => t.background && t.live).length;
    final channel = ref.watch(
      agentBackendsProvider.select(
        (s) => s.value?.backends.where((b) => b.id == view.backendId).firstOrNull?.activeChannel?.name,
      ),
    );
    final headerDetails = [
      if (!host.isLocal) hostLabel(host.kind, ref.watch(hostNameProvider(host))),
      ?channel,
      if (liveTasks > 0) l10n.chatHeaderJobs(liveTasks),
      if (narrow && started) ?folderLabel(view.cwd),
    ];
    final typing = ChatChrome.typingOf(context);
    final headerHeight = ChatChrome.headerHeightOf(context, typing: typing);
    final empty = view.items.isEmpty && view.pending == null;
    final awaited = empty && (view.loading || view.saved != null);
    ref.watch(agentChatDefaultsProvider(view.backendId).select((defaults) => defaults.commands));
    ref.watch(_busySendProvider);
    final commands = _commandsOf(view);
    final palette = _fullscreenDraft || !connected ? null : _palette(commands);
    final activity = _activityOf(view);
    final fraction = view.contextFraction;
    final quote = ref.watch(composerQuoteProvider.select((quotes) => quotes[_draftKey]));
    final answerInComposer = _composerQuestion(view) != null && _drafts.isEmpty && quote == null;
    final toolbarOpen = _sendToolbar != null && connected && view.running && AppMotion.dynamicToolbar(context);

    final scaffold = Scaffold(
      backgroundColor: Colors.transparent,
      resizeToAvoidBottomInset: true,
      body: PetStage(
        aside: typing,
        child: ChatChrome(
          edges: _edges,
          veiled: !empty,
          aside: typing,
          body: awaited
              ? _ConversationLoading(top: headerHeight, loading: view.loading)
              : empty
              ? Padding(
                  padding: EdgeInsets.only(top: headerHeight, bottom: ChatLayout.overlap),
                  child: AgentEmptyState(
                    backendId: view.backendId,
                    label: label,
                    opening: view.opening,
                    onSuggestion: _suggest,
                  ),
                )
              : ChatTextScale(
                  child: FluidFadeIn(
                    key: ValueKey(_conversation),
                    child: NotificationListener<ScrollMetricsNotification>(
                      onNotification: (n) => _onListScroll(n.depth, n.metrics),
                      child: NotificationListener<ScrollNotification>(
                        onNotification: (n) => _onListScroll(n.depth, n.metrics),
                        child: scoped(
                          AgentChatList(
                            earlier: !_controller.hasOlder
                                ? null
                                : TextButton.icon(
                                    onPressed: _controller.loadingOlder ? null : _controller.loadOlder,
                                    icon: _controller.loadingOlder
                                        ? const SizedBox.square(
                                            dimension: 16,
                                            child: CircularProgressIndicator(strokeWidth: 2),
                                          )
                                        : const Icon(AppIcons.scrollToTop),
                                    label: Text(context.l10n.hubSessionLoadEarlier),
                                  ),
                            items: view.items,
                            turns: view.turns,
                            running: view.running,
                            transcript: view.transcript,
                            approvals: view.approvals,
                            questions: view.questions,
                            pending: view.pending,
                            onRespond: controller.respond,
                            onOption: controller.respondOption,
                            onAnswer: controller.answer,
                            onDismissQuestion: controller.dismissQuestion,
                            onOpenSubagent: _openLane,
                            onQuote: _quote,
                            onFork: view.capabilities.fork ? (item) => unawaited(_fork(item)) : null,
                            onOpenTurn: _openTurn,
                            toTop: _toTop,
                            topPadding: headerHeight,
                            bottomPadding: ChatLayout.overlap,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
          header: ChatHeader(
            scrolledUnder: empty ? null : _edges.scrolledUnder,
            title: view.title?.isNotEmpty == true ? view.title! : l10n.commonNewChat,
            status: status,
            detail: headerDetails.isEmpty ? null : headerDetails.join(' · '),
            onOpenDrawer: widget.onOpenDrawer,
            back: widget.back,
            onNewChat: started
                ? () {
                    Feel.tick();
                    unawaited(controller.newChat());
                  }
                : null,
            onTitleTap: () => openAgentDetail(context, toggle: true),
            trailing: narrow && (started || !connected) ? null : const AgentModelChip(),
            dshSession: false,
          ),
          palette: PopScope<Object?>(
            canPop: !_fullscreenDraft && palette == null && !toolbarOpen,
            onPopInvokedWithResult: (didPop, _) {
              if (didPop) return;
              if (_fullscreenDraft) {
                _setDraftEditor(false);
              } else if (toolbarOpen) {
                _dismissSendToolbar();
              } else {
                _dismissPalette();
              }
            },
            child: PaletteSwitcher(
              active: palette != null,
              child: palette == null
                  ? const SizedBox(key: ValueKey('none'), width: double.infinity)
                  : TextFieldTapRegion(
                      key: ValueKey(palette is PaletteHint),
                      groupId: _composerGroup,
                      onTapOutside: (_) => _dismissPalette(),
                      child: SlashPalette(content: palette, onPick: _pick, iconOf: agentSlashIcon),
                    ),
            ),
          ),
          composer: [
            PetPerch(
              kind: PerchKind.banner,
              child: SmoothSize(
                duration: AppMotion.of(context, AppMotion.standard),
                curve: AppMotion.std,
                alignment: Alignment.bottomCenter,
                child: view.error == null
                    ? const SizedBox(width: double.infinity)
                    : Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: ErrorBanner(
                          message: view.error!,
                          onDismiss: controller.dismissError,
                          action: view.retryable
                              ? (label: l10n.commonRetry, onPressed: () => unawaited(controller.retry()))
                              : null,
                        ),
                      ),
              ),
            ),
            DockAside(
              aside: typing,
              child: BackdropGroup(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    PetPerch(
                      kind: PerchKind.banner,
                      child: AgentQueuedSlot(view: view),
                    ),
                    AgentDocks(
                      view: view,
                      strip: ActivityStripRise(
                        activity: activity,
                        speedLevel: activity == null || activity.waiting || activity.kind == ActivityKind.stopping
                            ? 0
                            : 1,
                        onTap: () {
                          final turn = view.turns.lastOrNull;
                          if (turn != null) {
                            _openTurn(turn.turn);
                          } else {
                            openAgentDetail(context, pane: AgentConversationPanel.progress);
                          }
                        },
                        todoProgress: ref.watch(dockFoldedProvider),
                        operatingSystem: ref.watch(operatingSystemProvider),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            PetCover(
              active: toolbarOpen,
              child: ExpandableToolbar(
                expanded: toolbarOpen,
                expandUpward: true,
                gap: 8,
                tapGroupId: _composerGroup,
                decoratePanel: false,
                deferEscapeToFocus: _focus,
                onDismiss: _dismissSendToolbar,
                panel: SendModeToolbar(onPick: _pickSendToolbarMode, modes: _sendModes(view), onDictate: _dictateMore),
                bar: Composer(
                  key: ValueKey(_draftKey),
                  fullscreen: _fullscreenDraft,
                  onFullscreenChanged: _setDraftEditor,
                  controller: _input,
                  focusNode: _focus,
                  groupId: _composerGroup,
                  hardwareEnterSends: ref.watch(settingsProvider.select((s) => s.hardwareEnterSends)),
                  sendSound: false,
                  connected: connected,
                  running: view.running,
                  stopping: view.stopping,
                  busy: view.opening || (view.pending != null && !view.running),
                  waiting: approval != null || question != null,
                  accessory: view.running && (approval != null || question != null)
                      ? ValueListenableBuilder(
                          valueListenable: _input,
                          builder: (_, value, _) => value.text.trim().isEmpty
                              ? const SizedBox.shrink()
                              : IconButton(
                                  icon: const Icon(AppIcons.stopGenerating, size: 18),
                                  tooltip: l10n.commonStop,
                                  onPressed: view.stopping ? null : controller.stop,
                                ),
                        )
                      : null,
                  modeLabel: question == null
                      ? null
                      : answerInComposer
                      ? l10n.chatAnswerMode
                      : view.queuesWhileRunning
                      ? l10n.chatMessageMode
                      : null,
                  waitHint: approval != null
                      ? null
                      : answerInComposer
                      ? l10n.chatAnswerHint
                      : question != null
                      ? l10n.commonWaitingAnswer
                      : null,
                  runningHint: switch (_busyMode(view)) {
                    SendMode.steer => null,
                    SendMode.interrupt => l10n.agentRunningHintInterrupt,
                    _ when view.queuesWhileRunning => l10n.agentRunningHintQueue,
                    _ => isDesktop ? l10n.desktopAgentRunningHintBusy : l10n.agentRunningHintBusy,
                  },
                  placeholder: l10n.agentBackendPlaceholder(label),
                  maxLines: Composer.linesFor(context),
                  onSend: () => unawaited(_send()),
                  onSendOptions: _sendOptions,
                  onStop: () => unawaited(SessionActions.agent(controller).stop()),
                  voice: _voice,
                  onKeyEvent: _composerKey,
                  onContentInserted: connected ? _pasteContent : null,
                  hasAttachments: _drafts.isNotEmpty,
                  leading: TextFieldTapRegion(
                    groupId: _composerGroup,
                    child: AttachButton(
                      onPressed: connected ? _attach : null,
                      onExpand: view.opening ? null : () => _setDraftEditor(true),
                      contextFraction: fraction,
                    ),
                  ),
                  keyboardInset: MediaQuery.viewInsetsOf(context).bottom,
                  footer: composerOpens ? const AgentComposerModelPill() : null,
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
                    attachments: _drafts.isEmpty ? null : ComposerTray(items: _drafts, onRemove: _removeDraft),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );

    return AgentShareScope(
      title: view.title?.isNotEmpty == true ? view.title! : label,
      items: view.items,
      turns: view.turns,
      model: view.model,
      child: _toTop == null ? scaffold : PrimaryScrollController(controller: _toTop, child: scaffold),
    );
  }
}

class _ConversationLoading extends StatelessWidget {
  const _ConversationLoading({required this.top, required this.loading});

  final double top;
  final bool loading;

  @override
  Widget build(BuildContext context) {
    final primary = Theme.of(context).colorScheme.primary;
    return Align(
      alignment: Alignment.topCenter,
      child: Padding(
        padding: EdgeInsets.only(top: top + AppSpace.sm),
        child: SizedBox(
          height: 48,
          child: Center(
            child: AnimatedSwitcher(
              duration: AppMotion.of(context, AppMotion.quick),
              child: !loading
                  ? const SizedBox.shrink(key: ValueKey('idle'))
                  : Semantics(
                      key: const ValueKey('loading'),
                      label: context.l10n.agentOpeningSession,
                      child: TweenAnimationBuilder<double>(
                        tween: Tween(begin: 0, end: 1),
                        duration: AppMotion.of(context, AppMotion.slow),
                        curve: const Interval(0.5, 1),
                        builder: (context, opacity, child) => Opacity(opacity: opacity, child: child),
                        child: AppMotion.fluid(context)
                            ? QuietArc(size: 16, color: primary)
                            : SizedBox.square(
                                dimension: 16,
                                child: CircularProgressIndicator(strokeWidth: 1.8, color: primary),
                              ),
                      ),
                    ),
            ),
          ),
        ),
      ),
    );
  }
}

RunActivity? _activityOf(AgentChatView view) {
  final activity = view.transcript.activity;
  final phase = activity?['kind'];
  if (!view.running && view.transcript.compacting == null && phase == null) return null;
  final trace = view.turns.where((t) => t.end == null).lastOrNull;
  final spans = trace?.spans ?? const <TraceSpan>[];
  final todos = view.transcript.activeTodos;
  RunActivity make(
    ActivityKind kind,
    String title, {
    String detail = '',
    bool code = false,
    String? tool,
    DateTime? since,
  }) => RunActivity(
    kind: kind,
    title: title,
    detail: detail,
    detailIsCode: code,
    toolName: tool,
    since: since ?? trace?.start,
    todoDone: todos.where((t) => t.status == 'completed').length,
    todoTotal: todos.length,
    turnStart: trace?.start,
    narration: kind == ActivityKind.writing ? narrationOf(view.items) : null,
    firstStep: spans.where((s) => s.kind == TraceKind.model).length <= 1,
    toolsDone: spans.where((s) => s.kind == TraceKind.tool && !s.open).length,
  );
  if (view.stopping) return make(ActivityKind.stopping, appL10n.commonStopping);
  if (phase == 'compaction' || view.transcript.compacting != null) {
    return make(ActivityKind.compaction, appL10n.activityCompacting);
  }
  if (view.questions.isNotEmpty) {
    final question = view.questions.first.questions.firstOrNull?.question ?? '';
    return make(
      ActivityKind.question,
      appL10n.commonWaitingAnswer,
      detail: question.trim().replaceAll(RegExp(r'\s+'), ' '),
    );
  }
  if (view.approvals.isNotEmpty) {
    final request = view.approvals.first;
    final tool = view.items.whereType<ToolChatItem>().where((t) => t.callId == request.callId).lastOrNull;
    final detail = tool == null
        ? request.toolName
        : '${toolVerb(tool, ToolView.of(tool))} ${ToolView.of(tool).summary}';
    return make(ActivityKind.approval, appL10n.commonWaitingApproval, detail: detail.trim(), tool: request.toolName);
  }
  if (phase == 'planning') return make(ActivityKind.tool, appL10n.activityVerbTodo);
  if (phase == 'subagent') return make(ActivityKind.tool, appL10n.activityVerbSubagent);
  if (phase == 'thinking') return make(ActivityKind.thinking, appL10n.activityThinkingNow);
  if (phase == 'writing') return make(ActivityKind.writing, appL10n.activityWriting);
  for (final item in view.items.reversed) {
    switch (item) {
      case ToolChatItem(:final status) when status == ToolStatus.running || status == ToolStatus.streaming:
        if (phase == 'tool' && item.callId != activity?['callId']) continue;
        final tool = ToolView.of(item);
        final meta = item.meta;
        final progress = activity?['message'] ?? (meta is Map ? meta['progress'] : null);
        final elapsed = activity?['elapsedMs'] ?? (meta is Map ? meta['elapsedMs'] : null);
        final since = spans.where((s) => s.callId == item.callId).lastOrNull?.start;
        return make(
          ActivityKind.tool,
          toolVerb(item, tool),
          detail: [
            if (elapsed is num) '${elapsed ~/ 1000}s',
            if (progress is String && progress.isNotEmpty) progress else if (tool.summary.isNotEmpty) tool.summary,
          ].join(' · '),
          code: progress == null && tool.summaryIsCode,
          tool: item.name,
          since: since,
        );
      case AssistantChatItem(:final streaming, :final text, :final reasoning) when streaming:
        if (phase == 'tool') continue;
        final writing = text.trimLeft().isNotEmpty;
        return make(
          writing
              ? ActivityKind.writing
              : reasoning.trimLeft().isNotEmpty
              ? ActivityKind.thinking
              : ActivityKind.waiting,
          writing ? appL10n.activityWriting : appL10n.activityThinkingNow,
        );
      case UserChatItem():
        break;
      default:
        continue;
    }
    break;
  }
  if (phase == 'tool') {
    return make(ActivityKind.tool, activity!['name'] as String, detail: activity['message'] as String? ?? '');
  }
  return make(ActivityKind.waiting, appL10n.activityThinkingNow);
}
