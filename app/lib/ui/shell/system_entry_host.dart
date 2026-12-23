import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../companion/companion_state.dart' show companionSessionFilterProvider, companionSessionsProvider;
import '../../l10n/l10n.dart';
import '../../links/app_links.dart';
import '../../links/launcher_entries.dart';
import '../../links/share_intake.dart';
import '../../state/android_features.dart';
import '../../state/attachments.dart';
import '../../state/compose_inbox.dart';
import '../../state/draft_store.dart';
import '../../state/hosts_state.dart';
import '../../state/phone_skill_draft_target.dart';
import '../../state/sessions_state.dart';
import '../common/discard_guard.dart';

class SystemEntryHost extends ConsumerStatefulWidget {
  const SystemEntryHost({super.key, this.onReveal});

  final ValueChanged<bool>? onReveal;

  @override
  ConsumerState<SystemEntryHost> createState() => _SystemEntryHostState();
}

class _SystemEntryHostState extends ConsumerState<SystemEntryHost> {
  StreamSubscription<IncomingShare>? _shares;
  StreamSubscription<LauncherEntry>? _entries;
  VoidCallback? _offFiles;
  int _entryGeneration = 0;
  int _lastDraftEntry = 0;

  @override
  void initState() {
    super.initState();
    _shares = ref.read(shareIntakeProvider).shares.listen((share) => unawaited(_onShare(share)));
    _entries = ref.read(launcherBridgeProvider).entries.listen((entry) => unawaited(_onEntry(entry)));
    _offFiles = ref.read(linkRouterProvider).registerFileFallback(_onFile);
    ref.listenManual(recentShortcutsProvider, (_, recents) {
      if (recents != null) {
        unawaited(ref.read(launcherBridgeProvider).setRecent(recents));
      }
    }, fireImmediately: true);
  }

  @override
  void dispose() {
    unawaited(_shares?.cancel());
    unawaited(_entries?.cancel());
    _offFiles?.call();
    super.dispose();
  }

  Future<void> _onShare(IncomingShare share) async {
    if (share.shareCodeFile case final file?) {
      ref.read(appLinksProvider).add(Uri.file(file.path));
      return;
    }
    if (share.hostedLink case final link?) {
      ref.read(appLinksProvider).add(link);
      return;
    }
    if (share.shareLink case final link?) {
      ref.read(appLinksProvider).add(link.appLink);
      return;
    }
    final os = ref.read(operatingSystemProvider);
    if (os != 'ohos' && os != 'ios') {
      final request = await ComposeRequest.fromShare(share, heldBytes: _heldDraftBytes);
      if (mounted) await _compose(request);
      return;
    }
    await _showChat();
    if (!mounted) return ComposeRequest.discardShare(share);
    final request = await ComposeRequest.fromShare(share, heldBytes: _heldDraftBytes);
    if (mounted) ref.read(composeInboxProvider.notifier).push(request);
  }

  int get _heldDraftBytes {
    final key = ref.read(operatingSystemProvider) == 'ios' ? 'new' : ref.read(currentSessionProvider) ?? 'new';
    final draft = ref.read(draftStoreProvider).drafts[key];
    return totalAttachmentBytes(draft?.attachments ?? const []);
  }

  Future<void> _onEntry(LauncherEntry entry) async {
    final generation = ++_entryGeneration;
    var selection = entry is OpenChatEntry && entry.draftId != null
        ? ref.read(currentSessionProvider.notifier).selectionRevision
        : null;
    if (selection != null) _lastDraftEntry = generation;
    bool current() => mounted && generation >= _lastDraftEntry &&
        (selection == null ||
            (generation == _entryGeneration && ref.read(currentSessionProvider.notifier).selectionRevision == selection));
    if (entry is OpenChatEntry) {
      await ref.read(companionSessionsProvider.future);
      if (!current()) return;
      if (ref.read(companionSessionFilterProvider)(entry.host, entry.sessionId)) return;
    }
    switch (entry) {
      case NewChatEntry(:final voice, :final text):
        if (voice) await _untilResumed();
        if (mounted) await _compose(ComposeRequest(text: text, voice: voice));
      case ScreenshotEntry(:final path):
        final draft = ref.read(draftStoreProvider).drafts['new'];
        final request = await ComposeRequest.fromShare(
          IncomingShare(
            files: [SharedFile(path: path, name: path.split('/').last)],
          ),
          heldBytes: totalAttachmentBytes(draft?.attachments ?? const []),
        );
        await _untilResumed();
        if (mounted) await _compose(request);
      case OpenChatEntry(:final host, :final sessionId, :final draftId):
        if (!await _showChat(current: current) || !current()) return;
        if (host.kind == HostKind.ssh) {
          final selection = ref.read(currentSessionProvider.notifier).selectionRevision;
          await ref.read(hostsProvider.notifier).ready;
          if (!mounted || generation != _entryGeneration) return;
          if (ref.read(currentSessionProvider.notifier).selectionRevision != selection) return;
          final hosts = ref.read(hostsProvider);
          if (hosts.sshById(host.id) == null) {
            final problem = hosts.loaded ? appL10n.shellChatGone : appL10n.commonFailedTryAgain;
            ref.read(composeInboxProvider.notifier).push(ComposeRequest(problems: [problem]));
            return;
          }
        }
        if (draftId != null && !ref.read(activeHostProvider).isLocal && ref.read(currentSessionProvider) != null) {
          final previousHost = ref.read(activeHostProvider);
          final session = ref.read(currentSessionProvider.notifier)..select(null);
          selection = session.selectionRevision;
          await WidgetsBinding.instance.endOfFrame;
          if (!mounted) return;
          if (!current() || ModalRoute.isCurrentOf(context) == false || ref.read(activeHostProvider) != previousHost) return;
        }
        ref.read(activeHostProvider.notifier).select(host);
        ref.read(currentSessionProvider.notifier).select(sessionId);
        if (draftId != null || ref.exists(phoneSkillDraftTargetProvider)) {
          ref.read(phoneSkillDraftTargetProvider.notifier).open(sessionId, draftId);
        }
    }
  }

  static Future<void> _untilResumed() async {
    final state = WidgetsBinding.instance.lifecycleState;
    if (state == null || state == AppLifecycleState.resumed) return;
    final resumed = Completer<void>();
    final listener = AppLifecycleListener(
      onResume: () {
        if (!resumed.isCompleted) resumed.complete();
      },
    );
    try {
      await resumed.future.timeout(const Duration(seconds: 3), onTimeout: () {});
    } finally {
      listener.dispose();
    }
  }

  Future<bool> _onFile(Uri uri) async {
    if (uri.scheme != 'file') return false;
    final request = await ComposeRequest.fromFile(uri.toFilePath(), heldBytes: _heldDraftBytes);
    if (!mounted) return false;
    await _compose(request);
    return true;
  }

  Future<void> _compose(ComposeRequest request) async {
    final revealed = await _showChat();
    if (!mounted) return;
    if (!revealed && request.voice && ref.read(operatingSystemProvider) == 'ios') return;
    ref.read(composeInboxProvider.notifier).push(request);
  }

  Future<bool> _showChat({bool Function()? current}) async {
    if (!mounted || !await DiscardGuard.confirmLeave(context) || !mounted || current?.call() == false) {
      return false;
    }
    widget.onReveal?.call(false);
    Navigator.of(context, rootNavigator: true).popUntil((route) => route.isFirst);
    return true;
  }

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}
