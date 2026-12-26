import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../companion/companion_state.dart' show companionSessionFilterProvider, companionSessionsProvider;
import '../../l10n/l10n.dart';
import '../../links/app_links.dart';
import '../../links/launcher_entries.dart';
import '../../links/share_intake.dart';
import '../../pets/overlay_channel.dart' show petOverlayChannelProvider;
import '../../pets/pet_overlay_bridge.dart';
import '../../state/android_features.dart';
import '../../state/compose_inbox.dart';
import '../../state/hosts_state.dart';
import '../../state/sessions_state.dart';
import '../../state/settings_state.dart';
import '../../state/ui_mode_state.dart';
import '../bots/bot_alerts.dart';
import '../common/discard_guard.dart';
import '../common/empty_view.dart';
import '../forum/forum_link_host.dart';
import '../notify/chat_alert_host.dart';
import '../pets/pet_settings_page.dart';
import '../remote/remote_web/remote_web_page.dart';
import '../shell/page_frame.dart';
import '../theme/app_icons.dart';
import 'dsh_web_launcher.dart';
import 'local_web_screen.dart';
import 'web_handle.dart';
import 'web_target.dart';
import 'web_view_page.dart';

const maxWebComposeBytes = 16 * 1024 * 1024;

class WebHome extends ConsumerStatefulWidget {
  const WebHome({super.key, this.initial});

  final DshWebTarget? initial;

  @override
  ConsumerState<WebHome> createState() => _WebHomeState();
}

class _WebHomeState extends ConsumerState<WebHome> {
  var _link = DshWebLink();

  bool get _scripted => ref.read(activeHostProvider).kind != HostKind.relay;

  String? _webSession;

  @override
  void initState() {
    super.initState();
    if (widget.initial case final target?) {
      _webSession = target.sessionId;
      if (_scripted) unawaited(_link.open(target));
    }
    ref.listenManual(activeHostProvider, (previous, next) {
      if (previous == next) return;
      setState(() {
        _webSession = null;
        _link.retire();
        _link = DshWebLink();
      });
    });
    ref.listenManual(currentSessionProvider, (_, next) {
      if (next == _webSession) return;
      _webSession = next;
      if (next == null || !_scripted) return;
      final link = _link;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        // A host restore and an explicit selection can arrive in the same frame.
        if (!mounted || !identical(link, _link) || next != _webSession) return;
        unawaited(link.open(DshWebTarget(sessionId: next)));
      });
    });
    ref.listenManual(webOpenProvider, (_, request) {
      if (request != null) _take(request);
    }, fireImmediately: true);
  }

  void _onSession(DshWebLink link, String? id) {
    if (!identical(link, _link) || id == _webSession) return;
    _webSession = id;
    ref.read(currentSessionProvider.notifier).select(id);
  }

  void _take(WebOpenRequest request) {
    final link = _link;
    ref.read(webOpenProvider.notifier).taken(request);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (identical(link, _link)) Navigator.of(context, rootNavigator: true).popUntil((route) => route.isFirst);
      unawaited(_open(request, link));
    });
  }

  Future<void> _open(WebOpenRequest request, DshWebLink link) async {
    final scripted = identical(link, _link) && _scripted;
    if (scripted) await link.open(request.target);
    final compose = request.compose;
    if (compose == null) return;
    final problems = [...compose.problems];
    final files = <({String name, String? type, String base64})>[];
    var bytes = 0;
    for (final a in compose.attachments) {
      bytes += a.bytes.length;
      if (bytes > maxWebComposeBytes) {
        problems.add(appL10n.webAttachmentTooLarge);
        break;
      }
      files.add((name: a.name, type: a.mediaType, base64: base64Encode(a.bytes)));
    }
    final text = compose.text.trim();
    if (text.isEmpty && files.isEmpty) return _tell(problems);
    final result = scripted && identical(link, _link)
        ? await link.compose(text, files: files)
        : const WebComposeResult();
    if (text.isNotEmpty && !result.text) {
      await Clipboard.setData(ClipboardData(text: text));
      problems.insert(0, appL10n.webTextCopied);
    }
    if (files.length > result.files) problems.add(appL10n.webAttachmentFailed);
    _tell(problems);
  }

  void _tell(List<String> problems) {
    if (problems.isEmpty || !mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(problems.first)));
  }

  Future<void> _toNative() async {
    final id = _webSession;
    if (id != null && ref.read(currentSessionProvider) != id) {
      ref.read(currentSessionProvider.notifier).select(id);
    }
    await ref.read(uiModeProvider.notifier).set(UiMode.native);
  }

  Widget _handle(double size) => WebHandleButton(size: size, onNative: _toNative);

  @override
  Widget build(BuildContext context) {
    final access = ref.watch(dshWebAccessProvider);
    final phoneLayout = ref.watch(settingsProvider.select((s) => s.webPhoneLayout));
    final link = _link;
    void onSession(String? id) => _onSession(link, id);
    final Widget page = switch (access) {
      LocalDshWeb() => LocalWebScreen(key: ObjectKey(link), handle: _handle, link: link, onSession: onSession),
      SshDshWeb(:final url, :final hostName) => WebViewPage(
        key: ValueKey((link, url, phoneLayout)),
        url: url,
        title: context.l10n.webTitle,
        subtitle: hostName,
        externalDisabledReason: context.l10n.webSshAppOnly,
        reloadAfterBackground: const Duration(seconds: 60),
        dshWeb: true,
        phoneLayout: phoneLayout,
        leading: _handle,
        root: true,
        link: link,
        onSession: onSession,
      ),
      RelayDshWeb(:final carrier, :final session) => RemoteWebPage(
        key: ObjectKey(session),
        carrier: carrier,
        session: session,
        leading: _handle(44),
      ),
      NoDshWeb(:final reason) => _NoWeb(reason: reason, handle: _handle),
    };
    return ChatAlertHost(
      child: Stack(
        fit: StackFit.expand,
        children: [
          page,
          const BotAlertsHost(),
          const LinkHost(),
          const WebEntryHost(),
          const ForumLinkHost(),
          const _PetHost(),
        ],
      ),
    );
  }
}

class _PetHost extends ConsumerStatefulWidget {
  const _PetHost();

  @override
  ConsumerState<_PetHost> createState() => _PetHostState();
}

class _PetHostState extends ConsumerState<_PetHost> {
  StreamSubscription<void>? _settings;

  @override
  void initState() {
    super.initState();
    _settings = ref.read(petOverlayChannelProvider).settingsRequests.listen((_) {
      if (mounted) unawaited(PetSettingsPage.open(context));
    });
  }

  @override
  void dispose() {
    unawaited(_settings?.cancel());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<void>(petOverlayBridgeProvider, (_, _) {});
    return const SizedBox.shrink();
  }
}

class _NoWeb extends StatelessWidget {
  const _NoWeb({required this.reason, required this.handle});

  final String reason;
  final Widget Function(double size) handle;

  @override
  Widget build(BuildContext context) {
    return AppPage(
      title: context.l10n.commonWeb,
      showLargeTitle: false,
      actions: [handle(44)],
      slivers: [
        SliverFillRemaining(
          hasScrollBody: false,
          child: Padding(
            padding: const EdgeInsets.only(bottom: 80),
            child: Center(
              child: EmptyView(icon: AppIcons.webApp, title: context.l10n.webHostUnavailable, message: reason),
            ),
          ),
        ),
      ],
    );
  }
}

class WebEntryHost extends ConsumerStatefulWidget {
  const WebEntryHost({super.key});

  @override
  ConsumerState<WebEntryHost> createState() => _WebEntryHostState();
}

class _WebEntryHostState extends ConsumerState<WebEntryHost> {
  StreamSubscription<IncomingShare>? _shares;
  StreamSubscription<LauncherEntry>? _entries;
  VoidCallback? _offFiles;
  int _entryGeneration = 0;

  @override
  void initState() {
    super.initState();
    _shares = ref.read(shareIntakeProvider).shares.listen((share) => unawaited(_onShare(share)));
    _entries = ref.read(launcherBridgeProvider).entries.listen((entry) => unawaited(_onEntry(entry)));
    _offFiles = ref.read(linkRouterProvider).registerFileFallback(_onFile);
    ref.listenManual(recentShortcutsProvider, (_, recents) {
      if (recents != null) unawaited(ref.read(launcherBridgeProvider).setRecent(recents));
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
    if (ref.read(operatingSystemProvider) != 'ohos') {
      final request = await ComposeRequest.fromShare(share, maxBytes: maxWebComposeBytes);
      if (mounted) await _compose(request);
      return;
    }
    if (!mounted || !await DiscardGuard.confirmLeave(context) || !mounted) {
      return ComposeRequest.discardShare(share);
    }
    final request = await ComposeRequest.fromShare(share, maxBytes: maxWebComposeBytes);
    if (mounted) _open(request);
  }

  Future<void> _onEntry(LauncherEntry entry) async {
    final generation = ++_entryGeneration;
    if (entry is OpenChatEntry) {
      await ref.read(companionSessionsProvider.future);
      if (!mounted) return;
      if (ref.read(companionSessionFilterProvider)(entry.host, entry.sessionId)) return;
    }
    switch (entry) {
      case NewChatEntry(:final text):
        if (mounted) {
          final request = ref.read(operatingSystemProvider) == 'ios' && text.isNotEmpty
              ? ComposeRequest(text: text)
              : null;
          await _compose(request);
        }
      case ScreenshotEntry(:final path):
        await _onShare(
          IncomingShare(
            files: [SharedFile(path: path, name: path.split('/').last)],
          ),
        );
      case OpenChatEntry(:final host, :final sessionId):
        if (!mounted || !await DiscardGuard.confirmLeave(context) || !mounted) return;
        if (host.kind == HostKind.ssh) {
          final selection = ref.read(currentSessionProvider.notifier).selectionRevision;
          await ref.read(hostsProvider.notifier).ready;
          if (!mounted || generation != _entryGeneration) return;
          if (ref.read(currentSessionProvider.notifier).selectionRevision != selection) return;
          final hosts = ref.read(hostsProvider);
          if (hosts.sshById(host.id) == null) {
            final problem = hosts.loaded ? context.l10n.webChatGone : context.l10n.commonFailedTryAgain;
            ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(problem)));
            return;
          }
        }
        Navigator.of(context, rootNavigator: true).popUntil((route) => route.isFirst);
        ref.read(activeHostProvider.notifier).select(host);
        ref.read(currentSessionProvider.notifier).select(sessionId);
    }
  }

  Future<bool> _onFile(Uri uri) async {
    if (uri.scheme != 'file') return false;
    final request = await ComposeRequest.fromFile(uri.toFilePath(), maxBytes: maxWebComposeBytes);
    if (!mounted) return false;
    await _compose(request);
    return true;
  }

  Future<void> _compose(ComposeRequest? request) async {
    if (!mounted || !await DiscardGuard.confirmLeave(context) || !mounted) return;
    _open(request);
  }

  void _open(ComposeRequest? request) =>
      ref.read(webOpenProvider.notifier).request(const DshWebTarget(newSession: true), compose: request);

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}
