// SPDX-FileCopyrightText: 2026 CikeSeven
// SPDX-License-Identifier: MIT

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../desktop/platform.dart';
import '../../desktop/ui/desktop_frame.dart';
import '../../links/app_links.dart';
import '../../pets/overlay_channel.dart' show petOverlayChannelProvider;
import '../../pets/pet_overlay_bridge.dart';
import '../../state/adaptive_layout_state.dart';
import '../../state/android_features.dart';
import '../../state/drawer_view_state.dart' show drawerSelectionProvider;
import '../../state/hive_state.dart' show hiveAcrossBridgeProvider;
import '../../state/quick_panel_state.dart';
import '../../state/agent_backend_state.dart';
import '../../state/mobile_runtime.dart';
import '../../state/sessions_state.dart' show currentSessionProvider;
import '../bots/bot_alerts.dart';
import '../common/fluid_bits.dart' show FluidFadeIn;
import '../chat/agent_chat_screen.dart';
import '../remote/agents_page.dart';
import '../chat/chat_screen.dart';
import '../chat/composer_toast.dart' show composerToastGap;
import '../engine/engine_screen.dart';
import '../engine/reset_outcome.dart';
import '../features/all_features_page.dart';
import '../forum/forum_link_host.dart';
import '../notify/background_net_host.dart';
import '../notify/background_pause_host.dart';
import '../notify/chat_alert_host.dart';
import '../notify/voice_model_host.dart';
import '../plugins/plugins_screen.dart';
import '../pets/pet_settings_page.dart';
import '../phone/phone_stop_watcher.dart';
import '../phone/system_actions_host.dart';
import '../remote/host_switcher.dart' show showHostSheet;
import '../remote/remote_screen.dart';
import '../safe_mode/safe_mode_notice_listener.dart';
import '../session/agent_conversation_panel.dart' show AgentDetailPanel;
import '../session/session_detail_page.dart';
import '../settings/search/settings_search_page.dart';
import '../settings/settings_screen.dart';
import '../share_code/share_code_host.dart';
import '../theme/theme.dart';
import '../update/update_launch_check.dart';
import '../wallpaper/wallpaper_backdrop.dart';
import '../web/dsh_web_launcher.dart';
import 'adaptive/adaptive_layout.dart';
import 'adaptive/adaptive_rail.dart';
import 'adaptive/adaptive_scaffold.dart';
import 'drawer_drag.dart';
import 'quick_panel.dart';
import 'session_search_page.dart' show showSessionSearch;
import 'sessions_drawer.dart';
import 'system_entry_host.dart';

class HomeShell extends ConsumerStatefulWidget {
  const HomeShell({super.key, this.chatBuilder, this.initiallyOpen = false});

  @visibleForTesting
  final Widget Function(VoidCallback openDrawer)? chatBuilder;

  @visibleForTesting
  final bool initiallyOpen;

  @override
  ConsumerState<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends ConsumerState<HomeShell> with TickerProviderStateMixin {
  late final AnimationController _drawer = AnimationController(
    vsync: this,
    duration: AppMotion.emphasized,
    value: widget.initiallyOpen ? 1 : 0,
  );

  late final AnimationController _quickPanel = AnimationController(vsync: this, duration: AppMotion.emphasized);

  late final _drawerOpen = ValueNotifier<bool>(widget.initiallyOpen);

  final _quickPanelOpen = ValueNotifier<bool>(false);

  late final _openSignals = Listenable.merge([_drawerOpen, _quickPanelOpen]);

  final _identityBar = ValueNotifier<double>(0);

  StreamSubscription<void>? _petSettings;

  @override
  void initState() {
    super.initState();
    _drawer.addListener(() => _drawerOpen.value = _drawer.value > 0);
    _quickPanel.addListener(() => _quickPanelOpen.value = _quickPanel.value > 0);
    _petSettings = ref.read(petOverlayChannelProvider).settingsRequests.listen((_) {
      if (mounted) unawaited(PetSettingsPage.open(context));
    });
  }

  @override
  void dispose() {
    unawaited(_petSettings?.cancel());
    _drawer.dispose();
    _quickPanel.dispose();
    _drawerOpen.dispose();
    _quickPanelOpen.dispose();
    _identityBar.dispose();
    super.dispose();
  }

  double _drawerWidth(BuildContext context) => math.min(
    AdaptiveMetrics.sidebarWidth + MediaQuery.paddingOf(context).left,
    MediaQuery.sizeOf(context).width - 56,
  );

  double _quickPanelWidth(BuildContext context) => math.min(
    QuickPanel.conversationWidth + MediaQuery.paddingOf(context).right,
    MediaQuery.sizeOf(context).width - 56,
  );

  void _slideOpen(AnimationController side) {
    FocusManager.instance.primaryFocus?.unfocus();
    side.animateTo(1, curve: AppMotion.glide, duration: AppMotion.of(context, AppMotion.emphasized));
  }

  void _slideClosed(AnimationController side) {
    FocusManager.instance.primaryFocus?.unfocus();
    side.animateBack(0, curve: AppMotion.glide, duration: AppMotion.of(context, AppMotion.standard));
  }

  void _openDrawer() => _slideOpen(_drawer);

  void _closeDrawer() => _slideClosed(_drawer);

  void _openQuickPanel() => _slideOpen(_quickPanel);

  void _closeQuickPanel() => _slideClosed(_quickPanel);

  void _revealChat(bool animate) {
    for (final side in [_drawer, _quickPanel]) {
      if (side.value == 0) continue;
      if (animate) {
        _slideClosed(side);
      } else {
        side.value = 0;
      }
    }
  }

  AdaptiveLayout _layout = const AdaptiveLayout.compact();

  void _onMenu() {
    final prefs = ref.read(layoutPrefsProvider.notifier);
    switch (_layout.menuAction) {
      case MenuAction.overlay:
        _openDrawer();
      case MenuAction.expand:
        prefs.setSidebarOpen(true);
      case MenuAction.collapse:
        prefs.setSidebarOpen(false);
    }
  }

  Future<void> _search() async {
    final sessionId = await showSessionSearch(context);
    if (sessionId == null || !mounted) return;
    ref.read(currentSessionProvider.notifier).select(sessionId);
  }

  void _onDragStart(AnimationController side) {
    side.stop();
    FocusManager.instance.primaryFocus?.unfocus();
  }

  void _onDragDelta(AnimationController side, double width, double opening) {
    if (width <= 0) return;
    side.value = (side.value + opening / width).clamp(0.0, 1.0);
  }

  void _onDragEnd(AnimationController side, double width, double velocity) {
    if (velocity.abs() >= kMinFlingVelocity && width > 0) {
      final target = velocity > 0 ? 1.0 : 0.0;
      if (AppMotion.reduced(context)) {
        side.value = target;
        return;
      }
      final spring = AppMotion.settle(AppMotion.flingSpring, side.value, target, velocity / width, landing: false);
      if (velocity > 0) {
        side.animateWith(spring);
      } else {
        side.animateBackWith(spring);
      }
      return;
    }
    if (side.value >= 0.5) {
      _slideOpen(side);
    } else {
      _slideClosed(side);
    }
  }

  void _openDestination(DrawerDestination destination) {
    final page = switch (destination) {
      DrawerDestination.web => null,
      DrawerDestination.remote => const RemoteScreen(),
      DrawerDestination.plugins => const PluginsScreen(),
      DrawerDestination.engine => const EngineScreen(),
      DrawerDestination.settings => const SettingsScreen(),
      DrawerDestination.settingsSearch => const SettingsSearchPage(),
      DrawerDestination.features => const AllFeaturesPage(),
    };
    if (page == null) {
      openDshWeb(context, ref);
    } else {
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));
    }
    Future<void>.delayed(AppMotion.slow, () {
      if (!mounted) return;
      _drawer.value = 0;
      _quickPanel.value = 0;
    });
  }

  Map<Type, GestureRecognizerFactory> get _drawerGestures {
    final settings = MediaQuery.maybeGestureSettingsOf(context);
    return {
      DrawerDragRecognizer: GestureRecognizerFactoryWithHandlers<DrawerDragRecognizer>(
        () => DrawerDragRecognizer(
          isOpen: () => _drawer.value > 0,
          onStart: () => _onDragStart(_drawer),
          onDelta: (dx) => _onDragDelta(_drawer, _drawerWidth(context), dx),
          onEnd: (velocity) => _onDragEnd(_drawer, _drawerWidth(context), velocity),
          debugOwner: this,
        ),
        (recognizer) => recognizer.gestureSettings = settings,
      ),
    };
  }

  Map<Type, GestureRecognizerFactory> get _quickPanelGestures {
    final settings = MediaQuery.maybeGestureSettingsOf(context);
    return {
      QuickPanelDragRecognizer: GestureRecognizerFactoryWithHandlers<QuickPanelDragRecognizer>(
        () => QuickPanelDragRecognizer(
          isOpen: () => _quickPanel.value > 0,
          onStart: () => _onDragStart(_quickPanel),
          onDelta: (dx) => _onDragDelta(_quickPanel, _quickPanelWidth(context), -dx),
          onEnd: (velocity) => _onDragEnd(_quickPanel, _quickPanelWidth(context), -velocity),
          debugOwner: this,
        ),
        (recognizer) => recognizer.gestureSettings = settings,
      ),
    };
  }

  List<Widget> _backgroundHosts() => [
    ChatAlertHost(onReveal: _revealChat),
    if (ref.watch(androidSystemFeaturesProvider))
      const BackgroundNetHost()
    else ...[
      const BackgroundPauseHost(),
      if (ref.watch(operatingSystemProvider) == 'ohos') ...[
        const SystemActionsHost(),
        const ResetReceiptHost(),
      ],
    ],
    const UpdateLaunchCheck(),
    const VoiceModelHost(),
    const LinkHost(),
    const ShareCodeHost(),
    SystemEntryHost(onReveal: _revealChat),
    const ForumLinkHost(),
    const BotAlertsHost(),
  ];

  @override
  Widget build(BuildContext context) {
    final desktop = isDesktop;
    final sessionId = ref.watch(currentSessionProvider);
    final engine = ref.watch(activeAgentBackendProvider);
    final external = engine != null;
    ref.listen(currentSessionProvider, (previous, next) {
      if (ref.read(applicationRuntimeProvider) != null) return;
      if (next != null && next != previous && ref.read(activeAgentBackendProvider) != null) {
        unawaited(ref.read(agentBackendChoiceProvider.notifier).select(null));
      }
    });
    final chat =
        widget.chatBuilder?.call(_onMenu) ??
        KeyedSubtree(
          key: ValueKey(engine ?? ''),
          child: external
              ? FluidFadeIn(child: AgentChatScreen(onOpenDrawer: _onMenu))
              : ref.watch(applicationRuntimeProvider) != null
              ? const AgentsPage()
              : ChatScreen(onOpenDrawer: _onMenu, backdrop: false),
        );
    ref.listen<void>(petOverlayBridgeProvider, (_, _) {});
    ref.listen<void>(hiveAcrossBridgeProvider, (_, _) {});

    if (desktop) {
      return SafeModeNoticeListener(
        child: PhoneStopWatcher(
          child: AnnotatedRegion<SystemUiOverlayStyle>(
            value: dshSystemOverlay(Theme.of(context).brightness),
            child: WallpaperBackdrop(
              child: Scaffold(
                backgroundColor: Colors.transparent,
                resizeToAvoidBottomInset: false,
                body: Stack(
                  fit: StackFit.expand,
                  children: [
                    ..._backgroundHosts(),
                    DesktopFrame(
                      chat: chat,
                      panel: external
                          ? const AgentDetailPanel(key: ValueKey('agent-detail-panel'))
                          : sessionId == null
                          ? null
                          : SessionDetailPage.panel(key: ValueKey(sessionId), sessionId: sessionId),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    }

    final width = _drawerWidth(context);
    final prefs = ref.watch(layoutPrefsProvider);
    final selecting = ref.watch(drawerSelectionProvider.select((s) => s != null));
    final layout = _layout = AdaptiveLayout.resolve(
      window: MediaQuery.sizeOf(context),
      padding: MediaQuery.paddingOf(context),
      hasSession: sessionId != null || external,
      sidebarOpen: prefs.sidebarOpen,
      panelOpen: prefs.panelOpen,
    );
    final sidebar = layout.left == LeftPane.sidebar;
    final panel = ref.watch(quickPanelProvider);
    final hasQuickPanel = !sidebar;
    final swipePanel = hasQuickPanel && panel.swipe;
    ref.listen(quickPanelProvider.select((p) => p.swipe), (_, enabled) {
      if (!enabled && _quickPanel.value > 0) _quickPanel.value = 0;
    });
    if (!hasQuickPanel && _quickPanel.value > 0) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _quickPanel.value = 0;
      });
    }
    return SafeModeNoticeListener(
      child: PhoneStopWatcher(
        child: ListenableBuilder(
          listenable: _openSignals,
          builder: (context, child) => PopScope(
            canPop: !_drawerOpen.value && !_quickPanelOpen.value && !(selecting && sidebar),
            onPopInvokedWithResult: (didPop, _) {
              if (didPop) return;
              final selection = ref.read(drawerSelectionProvider.notifier);
              if (_quickPanelOpen.value) {
                _closeQuickPanel();
              } else if (selection.active) {
                selection.end();
              } else {
                _closeDrawer();
              }
            },
            child: child!,
          ),
          child: AnnotatedRegion<SystemUiOverlayStyle>(
            value: dshSystemOverlay(Theme.of(context).brightness),
            child: WallpaperBackdrop(
              child: _DrawerNoticeTheme(
                drawer: _drawer,
                identityBar: _identityBar,
                width: width,
                child: Scaffold(
                  backgroundColor: Colors.transparent,
                  resizeToAvoidBottomInset: false,
                  body: Stack(
                    fit: StackFit.expand,
                    children: [
                      ..._backgroundHosts(),
                      ListenableBuilder(
                        listenable: _openSignals,
                        builder: (context, child) =>
                            ExcludeSemantics(excluding: _drawerOpen.value || _quickPanelOpen.value, child: child!),
                        child: _SideParallax(
                          drawer: _drawer,
                          drawerWidth: width,
                          quickPanel: _quickPanel,
                          quickPanelWidth: _quickPanelWidth(context),
                          child: AdaptiveScaffold(
                            layout: layout,
                            onOpenQuickPanel: hasQuickPanel && !layout.panelAvailable ? _openQuickPanel : null,
                            animate: prefs.loaded,
                            body: RawGestureDetector(
                              behavior: HitTestBehavior.translucent,
                              gestures: {if (!sidebar) ..._drawerGestures, if (swipePanel) ..._quickPanelGestures},
                              child: chat,
                            ),
                            sidebar: SessionsDrawer(
                              key: const ValueKey('persistent-sidebar'),
                              onClose: () {},
                              onOpen: _openDestination,
                            ),
                            rail: AdaptiveRail(
                              onMenu: _onMenu,
                              menuTooltip: AdaptiveChrome.menuTooltipFor(layout),
                              onSearch: _search,
                              onHost: () =>
                                  showHostSheet(context, onManage: () => _openDestination(DrawerDestination.remote)),
                              onWeb: () => _openDestination(DrawerDestination.web),
                              onSettings: () => _openDestination(DrawerDestination.settings),
                            ),
                            panel: !layout.panelAvailable
                                ? null
                                : external
                                ? const AgentDetailPanel(key: ValueKey('agent-detail-panel'))
                                : sessionId == null
                                ? null
                                : SessionDetailPage.panel(key: ValueKey(sessionId), sessionId: sessionId),
                          ),
                        ),
                      ),
                      Positioned.fill(
                        child: RawGestureDetector(
                          behavior: HitTestBehavior.deferToChild,
                          gestures: _drawerGestures,
                          child: _DrawerOverlay(
                            animation: _drawer,
                            width: width,
                            drawer: SessionsDrawer(
                              onClose: _closeDrawer,
                              onOpen: _openDestination,
                              identityBarHeight: _identityBar,
                              drawerMotion: _drawer,
                            ),
                            onClose: _closeDrawer,
                          ),
                        ),
                      ),
                      Positioned.fill(
                        child: RawGestureDetector(
                          behavior: HitTestBehavior.deferToChild,
                          gestures: swipePanel ? _quickPanelGestures : const {},
                          child: _DrawerOverlay(
                            animation: _quickPanel,
                            width: _quickPanelWidth(context),
                            fromRight: true,
                            drawer: ValueListenableBuilder<bool>(
                              valueListenable: _quickPanelOpen,
                              builder: (context, open, _) => !open
                                  ? const SizedBox.shrink()
                                  : QuickPanel(
                                      motion: _quickPanel,
                                      onOpen: _openDestination,
                                      onClose: _closeQuickPanel,
                                      sessionId: external ? null : sessionId,
                                      agent: external,
                                    ),
                            ),
                            onClose: _closeQuickPanel,
                          ),
                        ),
                      ),
                    ],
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

class _DrawerNoticeTheme extends StatelessWidget {
  const _DrawerNoticeTheme({required this.drawer, required this.identityBar, required this.width, required this.child});

  final Animation<double> drawer;
  final ValueListenable<double> identityBar;

  final double width;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final base = SnackBarTheme.of(context);
    final closed = base.insetPadding;
    final screen = MediaQuery.sizeOf(context).width;
    final padding = MediaQuery.paddingOf(context);
    return AnimatedBuilder(
      animation: Listenable.merge([drawer, identityBar]),
      child: child,
      builder: (context, child) {
        final progress = drawer.value;
        var data = base;
        if (closed != null && progress > 0 && identityBar.value > 0) {
          final open = EdgeInsets.fromLTRB(
            SessionsDrawer.contentEdge,
            closed.top,
            math.max(0.0, screen - padding.right - width + SessionsDrawer.contentEdge),
            identityBar.value + composerToastGap,
          );
          data = base.copyWith(insetPadding: EdgeInsets.lerp(closed, open, progress));
        }
        return SnackBarTheme(data: data, child: child!);
      },
    );
  }
}

class _SideParallax extends StatelessWidget {
  const _SideParallax({
    required this.drawer,
    required this.drawerWidth,
    required this.quickPanel,
    required this.quickPanelWidth,
    required this.child,
  });

  final Animation<double> drawer;
  final double drawerWidth;
  final Animation<double> quickPanel;
  final double quickPanelWidth;
  final Widget child;

  static const _share = 0.14;
  static const _still = AlwaysStoppedAnimation<double>(0);

  @override
  Widget build(BuildContext context) {
    final fluid = AppMotion.fluid(context);
    return AnimatedBuilder(
      animation: fluid ? Listenable.merge([drawer, quickPanel]) : _still,
      child: child,
      builder: (context, child) => Transform.translate(
        offset: fluid
            ? Offset(_share * (drawer.value * drawerWidth - quickPanel.value * quickPanelWidth), 0)
            : Offset.zero,
        child: child,
      ),
    );
  }
}

class _DrawerOverlay extends StatelessWidget {
  const _DrawerOverlay({
    required this.animation,
    required this.width,
    required this.drawer,
    required this.onClose,
    this.fromRight = false,
  });

  final Animation<double> animation;
  final double width;
  final Widget drawer;
  final VoidCallback onClose;
  final bool fromRight;

  @override
  Widget build(BuildContext context) {
    final scrim = DshSurfaces.of(context).scrim;
    return AnimatedBuilder(
      animation: animation,
      child: RepaintBoundary(child: drawer),
      builder: (context, drawer) {
        final progress = animation.value;
        return Stack(
          fit: StackFit.expand,
          children: [
            Positioned.fill(
              child: IgnorePointer(
                ignoring: progress == 0,
                child: GestureDetector(
                  onTap: onClose,
                  child: ColoredBox(color: scrim.withValues(alpha: scrim.a * progress)),
                ),
              ),
            ),
            Positioned(
              left: fromRight ? null : 0,
              right: fromRight ? 0 : null,
              top: 0,
              bottom: 0,
              width: width,
              child: Visibility(
                visible: progress > 0,
                maintainState: true,
                child: Transform.translate(
                  offset: Offset((progress - 1) * (width + 24) * (fromRight ? -1 : 1), 0),
                  child: drawer!,
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}
