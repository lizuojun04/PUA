import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';

enum WindowClass {
  compact,

  medium,

  expanded;

  static const mediumMin = 600.0;
  static const expandedMin = 840.0;

  static const compactHeight = 480.0;

  static WindowClass of(double width, [double height = double.infinity]) => height < compactHeight
      ? compact
      : width >= expandedMin
      ? expanded
      : width >= mediumMin
      ? medium
      : compact;

  static WindowClass ofSize(Size size) => of(size.width, size.height);
}

enum LeftPane {
  none,

  rail,

  sidebar,
}

enum MenuAction {
  overlay,

  expand,

  collapse,
}

enum DetailPresentation { page, sheet, panel }

abstract final class AdaptiveMetrics {
  static const key = 44.0;
  static const edge = 12.0;
  static const gap = 8.0;

  static const railWidth = edge + key + edge;

  static const sidebarWidth = 320.0;

  static const panelMin = 320.0;
  static const panelIdealMin = 360.0;
  static const panelMax = 420.0;
  static const panelFraction = 0.3;
  static const panelStep = 4.0;

  static const chatMin = 400.0;

  static const chatComfort = 600.0;

  static double panelIdeal(double windowWidth) {
    final raw = (windowWidth * panelFraction / panelStep).roundToDouble() * panelStep;
    return raw.clamp(panelIdealMin, panelMax);
  }
}

@immutable
class AdaptiveLayout {
  const AdaptiveLayout({
    required this.windowClass,
    required this.window,
    required this.padding,
    required this.left,
    required this.panelWidth,
    required this.panelAvailable,
    required this.panelShown,
    required this.sidebarFits,
  });

  const AdaptiveLayout.compact({
    this.window = Size.zero,
    this.padding = EdgeInsets.zero,
    this.windowClass = WindowClass.compact,
  }) : left = LeftPane.none,
       panelWidth = 0,
       panelAvailable = false,
       panelShown = false,
       sidebarFits = false;

  factory AdaptiveLayout.resolve({
    required Size window,
    EdgeInsets padding = EdgeInsets.zero,
    required bool hasSession,
    bool sidebarOpen = true,
    bool panelOpen = true,
  }) {
    final windowClass = WindowClass.ofSize(window);
    if (windowClass != WindowClass.expanded) {
      return AdaptiveLayout.compact(window: window, padding: padding, windowClass: windowClass);
    }
    final inner = window.width - padding.left - padding.right;
    final room = inner - AdaptiveMetrics.railWidth - AdaptiveMetrics.chatMin;
    final width = math.min(AdaptiveMetrics.panelIdeal(window.width), room);
    final available = hasSession && width >= AdaptiveMetrics.panelMin;
    final shown = available && panelOpen;
    final sidebarRoom = inner - AdaptiveMetrics.sidebarWidth - AdaptiveMetrics.chatComfort;
    final panelLowerBound = (window.width * AdaptiveMetrics.panelFraction - AdaptiveMetrics.panelStep / 2).clamp(
      AdaptiveMetrics.panelIdealMin,
      AdaptiveMetrics.panelMax,
    );
    final fits = sidebarRoom >= (shown ? panelLowerBound : 0.0);
    final fittedWidth = shown && fits
        ? math.min(width, (sidebarRoom / AdaptiveMetrics.panelStep).floorToDouble() * AdaptiveMetrics.panelStep)
        : width;
    return AdaptiveLayout(
      windowClass: windowClass,
      window: window,
      padding: padding,
      left: sidebarOpen && fits ? LeftPane.sidebar : LeftPane.rail,
      panelWidth: available ? fittedWidth : 0,
      panelAvailable: available,
      panelShown: shown,
      sidebarFits: fits,
    );
  }

  final WindowClass windowClass;
  final Size window;
  final EdgeInsets padding;
  final LeftPane left;

  final double panelWidth;

  final bool panelAvailable;

  final bool panelShown;

  final bool sidebarFits;

  bool get isExpanded => windowClass == WindowClass.expanded;

  double get leftWidth => switch (left) {
    LeftPane.none => 0,
    LeftPane.rail => AdaptiveMetrics.railWidth,
    LeftPane.sidebar => AdaptiveMetrics.sidebarWidth,
  };

  double get leftExtent => left == LeftPane.none ? 0 : leftWidth + padding.left;

  double get panelExtent => panelShown ? panelWidth + padding.right : 0;

  Rect get chatRect => Rect.fromLTRB(leftExtent, 0, window.width - panelExtent, window.height);

  MenuAction get menuAction => switch (left) {
    LeftPane.none => MenuAction.overlay,
    LeftPane.sidebar => MenuAction.collapse,
    LeftPane.rail => sidebarFits ? MenuAction.expand : MenuAction.overlay,
  };

  DetailPresentation get detail => panelAvailable
      ? DetailPresentation.panel
      : windowClass == WindowClass.compact
      ? DetailPresentation.page
      : DetailPresentation.sheet;

  @override
  bool operator ==(Object other) =>
      other is AdaptiveLayout &&
      other.windowClass == windowClass &&
      other.window == window &&
      other.padding == padding &&
      other.left == left &&
      other.panelWidth == panelWidth &&
      other.panelAvailable == panelAvailable &&
      other.panelShown == panelShown &&
      other.sidebarFits == sidebarFits;

  @override
  int get hashCode =>
      Object.hash(windowClass, window, padding, left, panelWidth, panelAvailable, panelShown, sidebarFits);

  @override
  String toString() =>
      'AdaptiveLayout(${windowClass.name}, ${window.width}×${window.height}, '
      'left: ${left.name}, panel: ${panelShown ? panelWidth : '—'})';
}
