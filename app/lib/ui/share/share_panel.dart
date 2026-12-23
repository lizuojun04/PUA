import 'dart:async';
import 'dart:convert';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../feel/feel.dart';
import '../../l10n/l10n.dart';
import '../../share_code/conversation_export.dart';
import '../../share_code/conversation_html.dart';
import '../../share_code/conversation_redact.dart' show markdownWithoutImages, redactText;
import '../../share_code/conversation_share.dart';
import '../../share_code/share_codec.dart' show maxConversationBodyBytes;
import '../../share_hosted/hosted_client.dart' show HostedShareException;
import '../../share_hosted/hosted_links_state.dart' show HostedStorageException;
import '../../state/app_info.dart';
import '../../state/android_features.dart';
import '../../state/artifact_files.dart';
import '../../state/artifacts.dart';
import '../../state/chat_state.dart';
import '../../state/regenerate.dart' show sessionImageBytes;
import '../../state/sessions_state.dart';
import '../../usage/usage_stats.dart';
import '../chat/dsh_ui/dsh_ui.dart' show dshUiPlainText;
import '../common/app_sheet.dart';
import '../common/sheet_navigator.dart';
import '../replay/continue_chat.dart' show conversationMarkdown;
import '../replay/conversation_out.dart';
import 'share_content.dart';
import 'share_image_page.dart';
import 'share_panel_pages.dart';

enum ShareScope {
  reply,

  picked,

  whole;

  String get label => switch (this) {
    ShareScope.reply => appL10n.viewShareScopeReply,
    ShareScope.picked => appL10n.viewShareScopePicked,
    ShareScope.whole => appL10n.viewShareWhole,
  };
}

@immutable
class SharePrivacy {
  const SharePrivacy({this.thinking = true, this.tools = true, this.images = true});

  final bool thinking;

  final bool tools;

  final bool images;

  SharePrivacy copyWith({bool? thinking, bool? tools, bool? images}) =>
      SharePrivacy(thinking: thinking ?? this.thinking, tools: tools ?? this.tools, images: images ?? this.images);

  @override
  bool operator ==(Object other) =>
      other is SharePrivacy && other.thinking == thinking && other.tools == tools && other.images == images;

  @override
  int get hashCode => Object.hash(thinking, tools, images);
}

@immutable
sealed class ShareSubject {
  const ShareSubject();
}

final class ConversationSubject extends ShareSubject {
  const ConversationSubject({this.sessionId, this.replay, this.reply}) : assert(sessionId != null || replay != null);

  final String? sessionId;
  final ReplaySource? replay;
  final AssistantChatItem? reply;
}

@immutable
class ReplaySource {
  const ReplaySource({required this.share, required this.state, this.assets = const {}, this.container});

  final ConversationShare share;

  final ChatState state;

  final Map<String, ConversationAsset> assets;

  final ProviderContainer? container;
}

final class ArtifactSubject extends ShareSubject {
  const ArtifactSubject({required this.sessionId, required this.artifact, required this.card, this.refine});

  final String sessionId;
  final Artifact artifact;
  final ShareContent card;
  final Future<ShareContent?>? refine;
}

Future<void> showSharePanel(BuildContext context, ShareSubject subject, {ShareScope? scope}) {
  Feel.tick();
  final replay = switch (subject) {
    ConversationSubject(:final replay?) => replay.container,
    _ => null,
  };
  return showAppSheet<void>(
    context,
    dismissal: SheetDismissal.drag,
    heightFactor: 0.92,
    builder: (_) {
      final panel = SharePanel(subject: subject, scope: scope);
      return replay == null ? panel : UncontrolledProviderScope(container: replay, child: panel);
    },
  );
}

class SharePanel extends ConsumerStatefulWidget {
  const SharePanel({super.key, required this.subject, this.scope, this.clock, this.loadImage});

  final ShareSubject subject;
  final ShareScope? scope;

  final DateTime Function()? clock;

  final ExportImageLoader? loadImage;

  @override
  ConsumerState<SharePanel> createState() => _SharePanelState();
}

class _SharePanelState extends ConsumerState<SharePanel> {
  late final SharePanelModel _model;
  ProviderSubscription<ChatState>? _chat;

  @override
  void initState() {
    super.initState();
    _model = SharePanelModel(
      subject: widget.subject,
      ref: ref,
      scope: widget.scope,
      clock: widget.clock ?? DateTime.now,
      loadImage: widget.loadImage,
    );
    if (widget.subject case ConversationSubject(:final sessionId?, replay: null)) {
      _chat = ref.listenManual(chatProvider(sessionId), (_, _) => _model.chatChanged());
    }
    _model.start();
  }

  @override
  void dispose() {
    _chat?.close();
    _model.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SharePanelScope(
    model: _model,
    child: SheetNavigator(root: (_) => const SharePanelHome()),
  );
}

class SharePanelScope extends InheritedNotifier<SharePanelModel> {
  const SharePanelScope({super.key, required SharePanelModel model, required super.child}) : super(notifier: model);

  static SharePanelModel of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<SharePanelScope>()!.notifier!;
}

typedef ShareFileText = ({String text, int bytes});

class ShareBuild {
  ShareBuild(this.share, this.file, {this.assets = const {}})
    : _bodyBytes = utf8.encode(jsonEncode(share.toJson())).length;

  final ConversationShare share;
  final int _bodyBytes;

  final Map<String, ConversationAsset> assets;

  final ShareFileText file;

  ShareFileText? _page;
  ShareFileText? _markdown;

  ShareFileText of(ConversationFormat format) => switch (format) {
    ConversationFormat.file => file,
    ConversationFormat.page => _page ??= _sized(conversationHtml(file.text, title: share.title)),
    ConversationFormat.markdown => _markdown ??= _sized(conversationMarkdown(share)),
  };

  bool get tooLarge => _bodyBytes > maxConversationBodyBytes || file.bytes > maxConversationFileBytes;

  int get sizeLimit => _bodyBytes > maxConversationBodyBytes ? maxConversationBodyBytes : maxConversationFileBytes;

  static ShareFileText _sized(String text) => (text: text, bytes: utf8.encode(text).length);
}

enum ShareWork { text, link, saving, sharing }

class SharePanelModel extends ChangeNotifier {
  SharePanelModel({
    required this.subject,
    required this._ref,
    ShareScope? scope,
    required this._clock,
    this._loadImage,
  }) {
    final conversation = this.conversation;
    _scope = conversation == null
        ? ShareScope.whole
        : (scope ?? (conversation.reply != null ? ShareScope.reply : ShareScope.whole));
    if (!scopes.contains(_scope)) _scope = scopes.last;
  }

  final ShareSubject subject;
  final WidgetRef _ref;
  final DateTime Function() _clock;
  final ExportImageLoader? _loadImage;

  final style = ShareCardStyle();

  DateTime now() => _clock();

  bool _disposed = false;

  @override
  void dispose() {
    _disposed = true;
    _stopTimer?.cancel();
    _doneTimer?.cancel();
    style.dispose();
    super.dispose();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  void start() {
    if (_scope == ShareScope.whole) unawaited(_loadHistory());
    artifact?.refine?.then((card) {
      if (card == null || _disposed) return;
      _artifactCard = card;
      _notify();
    }, onError: (Object _) {});
  }

  ShareContent? _artifactCard;


  ConversationSubject? get conversation => switch (subject) {
    final ConversationSubject c => c,
    _ => null,
  };

  ArtifactSubject? get artifact => switch (subject) {
    final ArtifactSubject a => a,
    _ => null,
  };

  String? get _sessionId => conversation?.sessionId;
  ReplaySource? get _replay => conversation?.replay;

  ChatState get chat {
    if (_replay case final replay?) return replay.state;
    return _ref.read(chatProvider(_sessionId!));
  }

  AssistantChatItem? get anchor {
    final reply = conversation?.reply;
    if (reply == null) return null;
    return chat.items.whereType<AssistantChatItem>().where((i) => i.key == reply.key).firstOrNull ?? reply;
  }

  bool get loading => conversation != null && chat.loading && chat.items.isEmpty;

  List<ChatItem> get shareable => shareableItems(chat.items);

  bool get isEmpty => conversation != null && !loading && shareable.isEmpty;

  bool get _harmony => _ref.read(operatingSystemProvider) == 'ohos';

  ConversationLinkMaker? get linkMaker => conversation == null ? null : _ref.read(conversationLinkMakerProvider);

  void chatChanged() {
    _card = null;
    _notify();
  }


  late ShareScope _scope;
  Set<String>? _picked;
  SharePrivacy _privacy = const SharePrivacy();

  ShareScope get scope => _scope;
  SharePrivacy get privacy => _privacy;

  List<ShareScope> get scopes => [
    if (conversation?.reply != null) ShareScope.reply,
    ShareScope.picked,
    ShareScope.whole,
  ];

  Set<String> get pickStart {
    if (_picked case final picked?) return picked;
    final reply = anchor ?? shareable.whereType<AssistantChatItem>().lastOrNull;
    return reply == null ? const {} : initialSelection(chat.items, reply);
  }

  Set<String> get keys => switch (_scope) {
    ShareScope.reply => initialSelection(chat.items, anchor!),
    ShareScope.picked => _picked ?? pickStart,
    ShareScope.whole => {for (final item in shareable) item.key},
  };

  void setScope(ShareScope scope) {
    if (scope == _scope) return;
    _scope = scope;
    _export = null;
    _changed();
    if (scope == ShareScope.whole) unawaited(_loadHistory());
  }

  void pick(Set<String> keys) {
    if (keys.isEmpty) return;
    _picked = {...keys};
    _scope = ShareScope.picked;
    _export = null;
    _changed();
  }

  void setPrivacy(SharePrivacy privacy) {
    if (privacy == _privacy) return;
    _privacy = privacy;
    _changed();
  }

  void _changed() {
    _card = null;
    _built = null;
    _building = null;
    _error = null;
    _fileSaved = false;
    _notify();
  }

  Object get _contentKey => (_scope, (keys.toList()..sort()).join('\n'), _privacy);


  ShareContent? _card;

  ShareContent? get card {
    if (artifact case final a?) return _artifactCard ?? a.card;
    if (loading || isEmpty) return null;
    return _card ??= _makeCard();
  }

  ShareContent _makeCard() {
    final state = chat;
    final reply = anchor;
    if (_scope == ShareScope.reply && reply != null) {
      return shareContentForReply(state, reply, sessionId: _sessionId, images: _privacy.images, tools: _privacy.tools);
    }
    return shareContentForItems(state, keys, sessionId: _sessionId, images: _privacy.images, tools: _privacy.tools);
  }

  ({int messages, int tools, int images}) get counts {
    final state = chat;
    final keys = this.keys;
    final picked = [
      for (final item in shareable)
        if (keys.contains(item.key)) item,
    ];
    final whole = _scope == ShareScope.whole;
    late final turns = {for (final reply in picked.whereType<AssistantChatItem>()) ?turnOf(state.turns, reply.seq)};
    var tools = 0;
    if (_privacy.tools) {
      for (final item in state.items) {
        if (item is ToolChatItem && (whole || turns.contains(turnOf(state.turns, item.seq)))) tools++;
      }
    }
    var images = 0;
    if (_privacy.images) {
      for (final prompt in picked.whereType<UserChatItem>()) {
        images += prompt.images.length;
      }
    }
    return (messages: picked.length, tools: tools, images: images);
  }


  Future<void>? _history;

  bool get historyLoading => _historyLoading;
  bool _historyLoading = false;

  Future<void> _loadHistory() => _history ??= _readHistory();

  Future<void> _readHistory() async {
    final sessionId = _sessionId;
    if (sessionId == null || _replay != null) return;
    _historyLoading = true;
    _notify();
    try {
      final provider = chatProvider(sessionId);
      for (var i = 0; i < 40 && _ref.read(provider).loading; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 200));
        if (_disposed) return;
      }
      final notifier = _ref.read(provider.notifier);
      for (var page = 0; page < 60 && _ref.read(provider).hasMoreHistory; page++) {
        final before = _ref.read(provider).items.length;
        await notifier.loadOlder();
        if (_disposed) return;
        if (_ref.read(provider).items.length == before) break;
      }
    } catch (_) {
    } finally {
      _historyLoading = false;
      _card = null;
      _notify();
    }
  }


  Future<ConversationExport>? _export;
  ShareBuild? _built;
  Future<ShareBuild>? _building;

  ShareBuild? get built => _built;

  Future<ShareBuild> prepare() => _building ??= _build();

  Future<ShareBuild> _build() async {
    await _loadHistory();
    final key = _contentKey;
    final export = await (_export ??= _makeExport());
    final whole = _scope == ShareScope.whole;
    final share = export.build(
      only: whole ? null : keys,
      thinking: _privacy.thinking,
      tools: _privacy.tools,
      images: _privacy.images,
      now: _clock(),
      app: 'pua ${AppInfo.version.split('+').first}',
    );
    final built = ShareBuild(share, export.file(share), assets: {for (final a in export.assets) a.id: a});
    if (key == _contentKey && !_disposed) {
      _built = built;
      _notify();
    }
    return built;
  }

  Future<ConversationExport> _makeExport() async {
    final source = await _source();
    final export = ConversationExport(source);
    final load = _loadImage ?? _defaultLoader();
    if (load != null) await export.loadImages(load);
    return export;
  }

  ExportImageLoader? _defaultLoader() {
    if (_replay case final replay?) return (image) async => replay.assets[image.attachmentId]?.bytes;
    final sessionId = _sessionId;
    if (sessionId == null) return null;
    return (image) => sessionImageBytes(_ref, sessionId, image);
  }

  Future<ConversationSource> _source() async {
    if (_replay case final replay?) {
      final end = replay.state;
      return ConversationSource(
        title: replay.share.title,
        items: end.items,
        turns: end.turns,
        commands: end.commands,
        model: replay.share.model,
      );
    }
    await _loadHistory();
    final sessionId = _sessionId!;
    final state = chat;
    final notifier = _ref.read(chatProvider(sessionId).notifier);
    final listed = _ref.exists(sessionsProvider) ? _ref.read(sessionsProvider).value : null;
    final title =
        state.title ??
        listed?.where((s) => s.sessionId == sessionId).firstOrNull?.projections.title ??
        appL10n.viewShareChat;
    return ConversationSource(
      title: title,
      items: state.items,
      turns: state.turns,
      commands: state.commands,
      events: List.of(notifier.events),
      model: state.model?.model,
    );
  }


  ShareWork? _work;
  String? _error;
  double? _progress;

  ShareWork? get work => _work;
  String? get error => _error;

  double? get progress => _progress;

  void clearError() {
    if (_error == null) return;
    _error = null;
    _notify();
  }

  Future<void> _busy(ShareWork work, Future<void> Function() body) async {
    if (_work != null) return;
    _work = work;
    _error = null;
    _progress = null;
    _notify();
    try {
      await body();
    } finally {
      _work = null;
      _progress = null;
      _notify();
    }
  }


  Future<String> shareTextContent() async {
    final reply = anchor;
    if (_scope == ShareScope.reply && reply != null) {
      final text = redactText(dshUiPlainText(reply.text).trim());
      return _privacy.images ? text : markdownWithoutImages(text);
    }
    return (await prepare()).of(ConversationFormat.markdown).text;
  }

  void _shared() {
    if (!_disposed) _ref.read(usageStatsProvider.notifier).count(UsageCount.share);
  }

  Future<void> shareText() => _busy(ShareWork.text, () async {
    try {
      final text = await shareTextContent();
      await _ref.read(conversationOutProvider).shareText(text);
      _shared();
    } catch (_) {
      _error = appL10n.viewShareOpenFailed;
    }
  });


  LinkExpiry _expiry = LinkExpiry.month;
  ConversationLink? _link;
  Object? _linkFor;
  ({ConversationLink link, Object key})? _stopped;
  Timer? _stopTimer;

  LinkExpiry get expiry => _expiry;

  set expiry(LinkExpiry value) {
    if (value == _expiry) return;
    _expiry = value;
    _error = null;
    _notify();
  }

  ConversationLink? get link => _linkFor == (_contentKey, _expiry) ? _link : null;

  ConversationLink? get stopped => _stopped?.link;

  Future<void> makeLink() => _busy(ShareWork.link, () async {
    final maker = linkMaker;
    if (maker == null) return;
    final key = (_contentKey, _expiry);
    try {
      final built = await prepare();
      if (built.tooLarge) return;
      final link = await maker.upload(conversationFileBytes(built.file.text), _expiry, title: built.share.title);
      _shared();
      Feel.tap();
      _link = link;
      if (_harmony) _error = link.locallySaved ? null : appL10n.remoteHostedCreatedUnsaved;
      _linkFor = key;
      _stopped = null;
      _stopTimer?.cancel();
    } catch (e) {
      _error = _harmony && e is HostedStorageException
          ? appL10n.remoteHostedLoadFailed
          : e is HostedShareException
          ? e.message
          : appL10n.viewShareLinkFailed;
    }
  });

  Future<void> stopLink() async {
    final maker = linkMaker;
    final link = this.link;
    if (maker == null || link == null) return;
    final key = _linkFor!;
    if (_harmony) {
      try {
        await maker.revoke(link);
      } catch (_) {
        _error = appL10n.remoteHostedStopFailed;
        _notify();
        return;
      }
      _error = null;
    } else {
      await maker.revoke(link);
    }
    _link = null;
    _linkFor = null;
    _stopped = (link: link, key: key);
    _stopTimer?.cancel();
    _stopTimer = Timer(maker.undoWindow, () {
      _stopped = null;
      _notify();
    });
    _notify();
  }

  Future<void> restoreLink() async {
    final maker = linkMaker;
    final stopped = _stopped;
    if (maker == null || stopped == null) return;
    if (_harmony) {
      try {
        await maker.restore(stopped.link);
        _error = null;
      } on ConversationLinkRestoreUnsaved {
        _error = appL10n.remoteHostedUndoUnsaved;
      } catch (_) {
        _error = appL10n.remoteHostedUndoFailed;
        _notify();
        return;
      }
      _stopTimer?.cancel();
    } else {
      _stopTimer?.cancel();
      await maker.restore(stopped.link);
    }
    _stopped = null;
    _link = stopped.link;
    _linkFor = stopped.key;
    _notify();
  }

  Future<void> copyLink() async {
    final link = this.link;
    if (link == null) return;
    await Clipboard.setData(ClipboardData(text: link.url.toString()));
  }

  Future<void> shareLink() async {
    final link = this.link;
    final built = _built;
    if (link == null || built == null) return;
    try {
      await _ref.read(conversationOutProvider).shareText(appL10n.viewShareLinkText(built.share.title, '${link.url}'));
    } catch (_) {
      _error = appL10n.viewShareOpenFailed;
      _notify();
    }
  }


  ConversationFormat _format = ConversationFormat.file;
  bool _fileSaved = false;
  Timer? _doneTimer;

  ConversationFormat get format => _format;

  set format(ConversationFormat value) {
    if (value == _format) return;
    _format = value;
    _error = null;
    _fileSaved = false;
    _notify();
  }

  bool get fileSaved => _fileSaved;

  bool get fileTooLarge => _format.carriesFile && (_built?.tooLarge ?? false);

  Future<void> saveFile() => _busy(ShareWork.saving, () async {
    try {
      if (artifact case final a?) {
        await _ref.read(artifactFilesProvider).saveToDownloads(a.sessionId, a.artifact, onProgress: _onProgress);
      } else {
        final out = _ref.read(conversationOutProvider);
        final built = await prepare();
        if (_format.carriesFile && built.tooLarge) return;
        final content = built.of(_format).text;
        await out.save(ConversationOut.fileName(built.share.title, _format), content, _format);
      }
      _shared();
      Feel.finished();
      _fileSaved = true;
      _doneTimer?.cancel();
      _doneTimer = Timer(const Duration(milliseconds: 2400), () {
        _fileSaved = false;
        _notify();
      });
    } on PlatformException catch (e) {
      if (saveWindowDismissed(e)) return;
      _error = e.code == 'permission' ? appL10n.viewShareNoPermission : appL10n.commonSaveFailedRetry;
    } catch (e) {
      _error = artifact != null ? artifactErrorText(e) : appL10n.commonSaveFailedRetry;
    }
  });

  Future<void> shareFile() => _busy(ShareWork.sharing, () async {
    try {
      if (artifact case final a?) {
        await _ref.read(artifactFilesProvider).share(a.sessionId, a.artifact, onProgress: _onProgress);
      } else {
        final out = _ref.read(conversationOutProvider);
        final built = await prepare();
        if (_format.carriesFile && built.tooLarge) return;
        final content = built.of(_format).text;
        final file = await out.write(ConversationOut.fileName(built.share.title, _format), content);
        await out.shareFile(file, _format);
      }
      _shared();
    } catch (e) {
      _error = artifact != null && e is! PlatformException ? artifactErrorText(e) : appL10n.viewShareOpenFailed;
    }
  });

  void _onProgress(double? progress) {
    _progress = progress;
    _notify();
  }
}
