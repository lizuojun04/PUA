import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../../../l10n/l10n.dart';
import '../../../plugins/seams/seat_models.dart';
import '../../common/app_dialog.dart';
import '../../common/smooth_size.dart';
import '../../theme/theme.dart';
import 'island_gate.dart';
import 'island_handle.dart';
import 'island_host.dart';
import 'island_messages.dart';
import 'island_skeleton.dart';
import 'island_theme.dart';

double get _hiddenOpacity => defaultTargetPlatform == TargetPlatform.iOS ? 0.01 : 0;

abstract final class IslandProbeMetrics {
  static const width = 360.0;
  static const height = 640.0;
}

abstract final class IslandPanelMetrics {
  static const minHeight = 72.0;
  static const maxHeight = 360.0;
}

class IslandView extends ConsumerStatefulWidget {
  const IslandView({
    super.key,
    required this.spec,
    required this.fallback,
    this.labels = const [],
    this.panelMaxHeight = IslandPanelMetrics.maxHeight,
    this.insets = EdgeInsets.zero,
    this.onOpenSession,
    this.onReady,
  });

  final IslandSpec spec;
  final WidgetBuilder fallback;

  final List<String> labels;

  final double panelMaxHeight;

  final EdgeInsets insets;

  final Future<bool> Function(String sessionId)? onOpenSession;

  final ValueChanged<IslandHandle>? onReady;

  @override
  ConsumerState<IslandView> createState() => _IslandViewState();
}

class _IslandViewState extends ConsumerState<IslandView> {
  late final IslandHost _host;
  IslandHandle? _handle;
  StreamSubscription<IslandMessage>? _requests;
  bool _acquiring = false;

  bool _none = false;

  bool _noRoom = false;

  bool _closed = false;
  Uri? _url;
  int _generation = 0;
  bool _readyReported = false;

  static final _gestures = <Factory<OneSequenceGestureRecognizer>>{
    Factory<OneSequenceGestureRecognizer>(EagerGestureRecognizer.new),
  };

  IslandTheme _theme(BuildContext context) =>
      IslandTheme.fromTheme(Theme.of(context), textScale: MediaQuery.textScalerOf(context).scale(16) / 16);

  bool _visible(BuildContext context) =>
      TickerMode.valuesOf(context).enabled && (ModalRoute.isCurrentOf(context) ?? true);

  @override
  void initState() {
    super.initState();
    _host = ref.read(islandHostProvider)..addListener(_onHost);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final handle = _handle;
    if (handle != null) {
      handle.setTheme(_theme(context));
      _host.setVisible(handle, _visible(context));
    }
  }

  @override
  void didUpdateWidget(IslandView old) {
    super.didUpdateWidget(old);
    if (old.spec != widget.spec) {
      _release();
      _none = false;
      _noRoom = false;
    }
    if (old.insets != widget.insets) unawaited(_handle?.setInsets(widget.insets));
  }

  Future<void> _acquire(Uri url) async {
    if (_acquiring) return;
    _acquiring = true;
    final generation = ++_generation;
    final handle = await _host.acquire(
      widget.spec,
      url: url,
      theme: _theme(context),
      labels: widget.labels,
      visible: _visible(context),
    );
    _acquiring = false;
    if (!mounted || generation != _generation) {
      if (handle != null) _host.detachView(handle);
      return;
    }
    if (handle == null) {
      setState(() {
        if (_host.hasRoomFor(widget.spec)) {
          _none = true;
        } else {
          _noRoom = true;
        }
      });
      return;
    }
    _handle = handle;
    _url = url;
    _host.setVisible(handle, _visible(context));
    handle.addListener(_onHandle);
    _requests = handle.requests.listen(_onRequest);
    unawaited(handle.setInsets(widget.insets));
    _onHandle();
  }

  void _release() {
    _generation++;
    final handle = _handle;
    _handle = null;
    _url = null;
    _readyReported = false;
    unawaited(_requests?.cancel());
    _requests = null;
    if (handle != null) {
      handle.removeListener(_onHandle);
      _host.detachView(handle);
    }
  }

  void _onHost() {
    if (!mounted) return;
    var changed = false;
    if (_host.rendererLost && !_closed) {
      _release();
      _closed = true;
      changed = true;
    } else if (_noRoom && _host.hasRoomFor(widget.spec)) {
      _noRoom = false;
      changed = true;
    }
    if (!changed) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(() {});
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  void _onHandle() {
    final handle = _handle;
    if (handle == null || !mounted) return;
    if (handle.phase == IslandPhase.ready && !_readyReported) {
      _readyReported = true;
      widget.onReady?.call(handle);
    }
    if (handle.phase == IslandPhase.closed || handle.phase == IslandPhase.failed) {
      final failure = handle.failure;
      _release();
      if (failure == IslandFailure.renderer) {
        _closed = true;
      } else if (failure != IslandFailure.evicted) {
        _none = true;
      }
    }
    setState(() {});
  }

  void _reopen() {
    _host.reopen();
    setState(() {
      _closed = false;
      _none = false;
    });
  }

  Future<void> _onRequest(IslandMessage message) async {
    if (!mounted) return;
    switch (message) {
      case IslandLink(:final url):
        if (await _confirmLink(context, url)) {
          await launchUrl(url, mode: LaunchMode.externalApplication).catchError((_) => false);
        }
      case IslandOpenSession(:final sessionId):
        await widget.onOpenSession?.call(sessionId);
      default:
        break;
    }
  }

  @override
  void dispose() {
    _release();
    _host.removeListener(_onHost);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final url = ref.watch(islandHostUrlProvider(widget.spec.host));
    if (url == null) return widget.fallback(context);
    if (_url != null && url != _url) {
      _release();
      _none = false;
    }
    if (_closed) {
      return widget.spec.form == IslandForm.overlay ? widget.fallback(context) : _Closed(onReopen: _reopen);
    }
    if (_none || _noRoom) return widget.fallback(context);
    final handle = _handle;
    if (handle == null) {
      if (!_acquiring && _visible(context)) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && _handle == null && !_none && !_closed) unawaited(_acquire(url));
        });
      }
      return _loading();
    }
    final ready = handle.phase == IslandPhase.ready;
    final web = WebViewWidget(key: ObjectKey(handle), controller: handle.controller, gestureRecognizers: _gestures);
    return switch (widget.spec.form) {
      IslandForm.page => _stack(web, ready),
      IslandForm.panel => SmoothSize(
        duration: AppMotion.of(context, AppMotion.standard),
        curve: AppMotion.std,
        alignment: Alignment.topCenter,
        child: SizedBox(
          height: ready
              ? (handle.contentHeight ?? IslandPanelMetrics.minHeight).clamp(
                  IslandPanelMetrics.minHeight,
                  widget.panelMaxHeight,
                )
              : IslandPanelMetrics.minHeight * 2,
          child: _stack(web, ready, skeletonRows: 2),
        ),
      ),
      IslandForm.overlay => IgnorePointer(
        ignoring: !ready,
        child: Opacity(
          opacity: ready ? 1 : _hiddenOpacity,
          child: IslandHitRegion(rects: handle.hitRects, child: web),
        ),
      ),
      IslandForm.probe => SizedBox.square(
        dimension: 1,
        child: ClipRect(
          child: OverflowBox(
            alignment: Alignment.topLeft,
            minWidth: IslandProbeMetrics.width,
            maxWidth: IslandProbeMetrics.width,
            minHeight: IslandProbeMetrics.height,
            maxHeight: IslandProbeMetrics.height,
            child: Opacity(
              opacity: _hiddenOpacity,
              child: IgnorePointer(child: web),
            ),
          ),
        ),
      ),
    };
  }

  Widget _loading() => switch (widget.spec.form) {
    IslandForm.page => const IslandSkeleton(),
    IslandForm.panel => const SizedBox(height: IslandPanelMetrics.minHeight * 2, child: IslandSkeleton(rows: 2)),
    IslandForm.overlay || IslandForm.probe => const SizedBox.shrink(),
  };

  Widget _stack(Widget web, bool ready, {int skeletonRows = 6}) => Stack(
    fit: StackFit.expand,
    children: [
      IgnorePointer(
        ignoring: !ready,
        child: Opacity(opacity: ready ? 1 : _hiddenOpacity, child: web),
      ),
      IgnorePointer(
        child: AnimatedOpacity(
          opacity: ready ? 0 : 1,
          duration: AppMotion.of(context, AppMotion.standard),
          curve: AppMotion.std,
          child: Align(
            alignment: Alignment.topCenter,
            child: IslandSkeleton(rows: skeletonRows),
          ),
        ),
      ),
    ],
  );
}

class _Closed extends StatelessWidget {
  const _Closed({required this.onReopen});

  final VoidCallback onReopen;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final colors = DshColors.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(l10n.pluginsIslandClosed, style: theme.textTheme.bodyMedium?.copyWith(color: colors.textTertiary)),
            const SizedBox(height: 8),
            TextButton(onPressed: onReopen, child: Text(l10n.pluginsReopen)),
          ],
        ),
      ),
    );
  }
}

Future<bool> _confirmLink(BuildContext context, Uri url) async {
  final l10n = context.l10n;
  final ok = await showAppDialog<bool>(
    context: context,
    builder: (dialog) => AlertDialog(
      title: Text(l10n.pluginsOpenBrowserHost(url.host)),
      actions: [
        TextButton(onPressed: () => Navigator.pop(dialog, false), child: Text(l10n.commonCancel)),
        FilledButton(onPressed: () => Navigator.pop(dialog, true), child: Text(l10n.commonOpen)),
      ],
    ),
  );
  return ok == true;
}

class IslandHitRegion extends SingleChildRenderObjectWidget {
  const IslandHitRegion({super.key, required this.rects, super.child});

  final List<Rect> rects;

  @override
  RenderIslandHitRegion createRenderObject(BuildContext context) => RenderIslandHitRegion(rects);

  @override
  void updateRenderObject(BuildContext context, RenderIslandHitRegion renderObject) => renderObject.rects = rects;
}

class RenderIslandHitRegion extends RenderProxyBox {
  RenderIslandHitRegion(this.rects);

  List<Rect> rects;

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) {
    if (!rects.any((r) => r.contains(position))) return false;
    return super.hitTest(result, position: position);
  }
}
