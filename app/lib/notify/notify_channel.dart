import 'dart:async';
import 'dart:io' show Platform;

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../state/hosts_state.dart';
import 'live_activity.dart';

class NotifySystemStatus {
  const NotifySystemStatus({
    this.native = true,
    this.enabled = true,
    this.done = true,
    this.failed = true,
    this.attention = true,
  });

  const NotifySystemStatus.unavailable() : this(native: false);

  factory NotifySystemStatus.fromMap(Map<Object?, Object?> m) => NotifySystemStatus(
    enabled: m['enabled'] != false,
    done: m['done'] != false,
    failed: m['failed'] != false,
    attention: m['attention'] != false,
  );

  final bool native;

  final bool enabled;

  final bool done;

  final bool failed;

  final bool attention;

  bool get allOpen => enabled && done && failed && attention;

  @override
  bool operator ==(Object other) =>
      other is NotifySystemStatus &&
      other.native == native &&
      other.enabled == enabled &&
      other.done == done &&
      other.failed == failed &&
      other.attention == attention;

  @override
  int get hashCode => Object.hash(native, enabled, done, failed, attention);
}

class NotifyPost {
  const NotifyPost({
    required this.group,
    required this.key,
    required this.attention,
    required this.title,
    required this.text,
    required this.publicText,
    required this.sessionId,
    required this.host,
    required this.kind,
    this.eventId,
    this.canApprove = false,
    this.fullText,
    this.requestToken,
    this.reAlert,
  });

  final String group;

  final String key;
  final bool attention;
  final String title;
  final String text;

  final String publicText;
  final String sessionId;
  final HostRef host;
  final String kind;
  final String? eventId;
  final bool canApprove;
  final String? fullText;

  final int? requestToken;

  final bool? reAlert;

  Map<String, Object?> toMap({bool ohos = false}) => {
    'group': group,
    'key': key,
    'attention': attention,
    'title': title,
    'text': text,
    'publicText': publicText,
    'sessionId': sessionId,
    'host': host.encode(),
    'kind': kind,
    'eventId': ?eventId,
    if (canApprove) 'canApprove': true,
    'fullText': ?fullText,
    if (ohos && requestToken != null) 'requestToken': requestToken,
    'reAlert': ?reAlert,
  };
}

class NotifyTap {
  const NotifyTap({required this.host, required this.sessionId, this.kind, this.eventId});

  static NotifyTap? fromMap(Object? raw) {
    if (raw is! Map) return null;
    final session = raw['sessionId'];
    if (session is! String || session.isEmpty || session.length > 200) return null;
    final host = raw['host'];
    final kind = raw['kind'];
    final event = raw['eventId'];
    return NotifyTap(
      host: HostRef.decode(host is String ? host : null),
      sessionId: session,
      kind: kind is String ? kind : null,
      eventId: event is String ? event : null,
    );
  }

  final HostRef host;
  final String sessionId;
  final String? kind;
  final String? eventId;

  @override
  bool operator ==(Object other) =>
      other is NotifyTap &&
      other.host == host &&
      other.sessionId == sessionId &&
      other.kind == kind &&
      other.eventId == eventId;

  @override
  int get hashCode => Object.hash(host, sessionId, kind, eventId);
}

enum NotifyActionResult { handled, gone, failed }

class NotifyAction {
  const NotifyAction({
    required this.host,
    required this.group,
    required this.key,
    required this.eventId,
    required this.decision,
    this.sessionId,
    this.requestToken,
    this.actionId,
  });

  static NotifyAction? fromMap(Object? raw) {
    if (raw is! Map) return null;
    final group = raw['group'];
    final key = raw['key'];
    final rawEventId = raw['eventId'];
    final rawRequestId = raw['requestId'];
    final eventId = (rawEventId is String && rawEventId.isNotEmpty)
        ? rawEventId
        : (rawRequestId is String && rawRequestId.isNotEmpty ? rawRequestId : null);
    final host = raw['host'];
    final decision = switch (raw['decision']) {
      'allowed-once' => ApprovalDecision.allowOnce,
      'rejected' => ApprovalDecision.reject,
      _ => null,
    };
    if (eventId == null || host is! String || decision == null) return null;
    final hostRef = HostRef.decode(host);
    final actionId = raw['actionId'];
    final token = raw['requestToken'];
    final session = raw['sessionId'];
    if (actionId != null || token != null) {
      if (group is! String ||
          key is! String ||
          actionId is! String ||
          !RegExp(r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$')
              .hasMatch(actionId) ||
          token is! int ||
          token <= 0 ||
          token > 9007199254740991 ||
          session is! String ||
          session.isEmpty ||
          session.length > 200) {
        return null;
      }
      return NotifyAction(
        host: hostRef,
        group: group,
        key: key,
        eventId: eventId,
        decision: decision,
        sessionId: session,
        requestToken: token,
        actionId: actionId,
      );
    }
    final resolvedSession = session is String && session.isNotEmpty && session.length <= 200 ? session : null;
    final resolvedGroup = group is String && group.isNotEmpty
        ? group
        : (resolvedSession != null ? notifyGroup(hostRef, resolvedSession) : null);
    if (resolvedGroup == null) return null;
    final resolvedKey = key is String && key.isNotEmpty ? key : eventId;
    return NotifyAction(
      host: hostRef,
      group: resolvedGroup,
      key: resolvedKey,
      eventId: eventId,
      decision: decision,
      sessionId: resolvedSession,
    );
  }

  final HostRef host;
  final String group;
  final String key;
  final String eventId;
  final ApprovalDecision decision;
  final String? sessionId;
  final int? requestToken;
  final String? actionId;
}

@immutable
class LivePush {
  const LivePush({
    required this.enabled,
    this.packId,
    this.activity,
    this.focusChip,
    this.requestId,
    this.approveLabel,
    this.declineLabel,
    this.hasActiveRuns,
    this.canStop,
    this.accentArgb,
    this.badgeCount,
    this.locale,
    this.forceRefresh,
  });

  final bool enabled;
  final String? packId;
  final LiveActivity? activity;
  final String? focusChip;
  final String? requestId;
  final String? approveLabel;
  final String? declineLabel;
  final bool? hasActiveRuns;
  final bool? canStop;
  final int? accentArgb;
  final int? badgeCount;
  final String? locale;
  final bool? forceRefresh;

  Map<String, Object?> toMap() => {
    'enabled': enabled,
    'packId': ?packId,
    'activity': ?activity?.toMap(),
    'focusChip': ?focusChip,
    'requestId': ?requestId,
    'approveLabel': ?approveLabel,
    'declineLabel': ?declineLabel,
    'hasActiveRuns': ?hasActiveRuns,
    'canStop': ?canStop,
    'accentArgb': ?accentArgb,
    'badgeCount': ?badgeCount,
    'locale': ?locale,
    'forceRefresh': ?forceRefresh,
  };

  @override
  bool operator ==(Object other) =>
      other is LivePush &&
      other.enabled == enabled &&
      other.packId == packId &&
      other.activity == activity &&
      other.focusChip == focusChip &&
      other.requestId == requestId &&
      other.approveLabel == approveLabel &&
      other.declineLabel == declineLabel &&
      other.hasActiveRuns == hasActiveRuns &&
      other.canStop == canStop &&
      other.accentArgb == accentArgb &&
      other.badgeCount == badgeCount &&
      other.locale == locale &&
      other.forceRefresh == forceRefresh;

  @override
  int get hashCode => Object.hash(
    enabled,
    packId,
    activity,
    focusChip,
    requestId,
    approveLabel,
    declineLabel,
    hasActiveRuns,
    canStop,
    accentArgb,
    badgeCount,
    locale,
    forceRefresh,
  );
}

class LiveSystemStatus {
  const LiveSystemStatus({
    this.native = true,
    this.supported = false,
    this.allowed = false,
    this.settings = false,
    this.xiaomiFocus = false,
    this.ordinaryFallback = false,
    this.ordinaryAllowed = false,
    this.backend = 'none',
    this.readFailed = false,
    this.channelBlocked = false,
    this.canPromote = false,
    this.focusAllowed = false,
    this.focusNeedsEnable = false,
    this.promotable,
    this.vendor,
    this.sdk,
  });

  const LiveSystemStatus.unavailable() : this(native: false);

  static const _knownBackends = {'ordinary', 'activitykit', 'android16', 'xiaomi_focus', 'android16+xiaomi_focus'};

  factory LiveSystemStatus.fromMap(Map<Object?, Object?> m) {
    final rawBackend = m['backend'];
    final rawVendor = m['vendor'];
    final rawSdk = m['sdk'];
    return LiveSystemStatus(
      supported: m['supported'] == true,
      allowed: m['allowed'] == true,
      settings: m['settings'] == true,
      xiaomiFocus: m['xiaomiFocus'] == true,
      ordinaryFallback: m['ordinaryFallback'] == true,
      ordinaryAllowed: m['ordinaryAllowed'] == true,
      backend: rawBackend is String && _knownBackends.contains(rawBackend) ? rawBackend : 'none',
      channelBlocked: m['channelBlocked'] == true,
      canPromote: m['canPromote'] == true,
      focusAllowed: m['focusAllowed'] == true,
      focusNeedsEnable: m['focusNeedsEnable'] == true,
      promotable: m['promotable'] is bool ? m['promotable']! as bool : null,
      vendor: rawVendor is String && rawVendor.isNotEmpty ? rawVendor : null,
      sdk: rawSdk is int ? rawSdk : null,
    );
  }

  final bool native;

  final bool supported;

  final bool allowed;

  final bool settings;

  final bool xiaomiFocus;

  final bool ordinaryFallback;

  final bool ordinaryAllowed;

  final String backend;

  final bool readFailed;

  final bool channelBlocked;

  final bool canPromote;

  final bool focusAllowed;

  final bool focusNeedsEnable;

  final bool? promotable;

  final String? vendor;

  final int? sdk;

  @override
  bool operator ==(Object other) =>
      other is LiveSystemStatus &&
      other.native == native &&
      other.supported == supported &&
      other.allowed == allowed &&
      other.settings == settings &&
      other.xiaomiFocus == xiaomiFocus &&
      other.ordinaryFallback == ordinaryFallback &&
      other.ordinaryAllowed == ordinaryAllowed &&
      other.backend == backend &&
      other.readFailed == readFailed &&
      other.channelBlocked == channelBlocked &&
      other.canPromote == canPromote &&
      other.focusAllowed == focusAllowed &&
      other.focusNeedsEnable == focusNeedsEnable &&
      other.promotable == promotable &&
      other.vendor == vendor &&
      other.sdk == sdk;

  @override
  int get hashCode => Object.hash(
    native,
    supported,
    allowed,
    settings,
    xiaomiFocus,
    ordinaryFallback,
    ordinaryAllowed,
    backend,
    readFailed,
    channelBlocked,
    canPromote,
    focusAllowed,
    focusNeedsEnable,
    promotable,
    vendor,
    sdk,
  );
}

String notifyGroup(HostRef host, String sessionId) => '${host.kind.name}:${host.id}|$sessionId';

class NotifyChannel {
  NotifyChannel({MethodChannel? methods, EventChannel? taps})
    : _methods = methods ?? const MethodChannel('dsh/notify'),
      _taps = taps ?? const EventChannel('dsh/notify/taps');

  final MethodChannel _methods;
  final EventChannel _taps;
  final EventChannel _actions = const EventChannel('dsh/notify/actions');

  Future<NotifySystemStatus> status() async {
    try {
      final raw = await _methods.invokeMethod<Object?>('status');
      return raw is Map ? NotifySystemStatus.fromMap(raw) : const NotifySystemStatus();
    } on MissingPluginException {
      return const NotifySystemStatus.unavailable();
    } on PlatformException {
      return Platform.operatingSystem == 'ohos' || Platform.isIOS
          ? const NotifySystemStatus.unavailable()
          : const NotifySystemStatus();
    }
  }

  Future<void> show(NotifyPost post) => _call('show', post.toMap(ohos: Platform.operatingSystem == 'ohos'));

  Future<bool> tryShow(NotifyPost post, {bool Function()? stillCurrent}) async {
    try {
      if (stillCurrent?.call() == false) return false;
      final system = await status().timeout(const Duration(seconds: 2));
      if (stillCurrent?.call() == false) return false;
      final channelOpen = post.attention
          ? system.attention
          : (post.kind == 'failed' ? system.failed : system.done);
      if (!system.native || !system.enabled || !channelOpen) return false;
      await _methods
          .invokeMethod<void>('show', post.toMap(ohos: Platform.operatingSystem == 'ohos'))
          .timeout(const Duration(seconds: 3));
      return true;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    } on TimeoutException {
      return false;
    }
  }

  Future<void> cancel(String group, String key) => _call('cancel', {'group': group, 'key': key});

  Future<void> cancelGroup(String group) => _call('cancelGroup', {'group': group});

  Future<void> cancelAll() => _call('cancelAll');

  Future<bool> requestPermission() async {
    try {
      return await _methods.invokeMethod<bool>('requestPermission') ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  Future<bool> openSettings({String? channel}) async {
    try {
      return await _methods.invokeMethod<bool>('openSettings', {'channel': ?channel}) ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  Future<void> live(LivePush push) => _call('live', push.toMap());

  Future<void> refreshLive(LivePush push) => _call('live', {...push.toMap(), 'forceRefresh': true});

  Future<void> refreshChannels({String? locale}) => _call('updateChannels', {'locale': ?locale});

  Future<void> liveWith(LivePush push, Map<String, Object?> extras) => _call('live', {...push.toMap(), ...extras});

  void onLiveStop(Future<bool> Function(String? host, String? sessionId) stop) {
    _methods.setMethodCallHandler((call) async {
      if (call.method != 'liveStop') return null;
      final args = call.arguments;
      if (args == null) return stop(null, null);
      if (args is! Map) return false;
      final rawHost = args['host'];
      final rawSession = args['sessionId'];
      if (rawHost != null && rawHost is! String) return false;
      if (rawSession != null && (rawSession is! String || rawSession.isEmpty)) return false;
      return stop(rawHost as String?, rawSession as String?);
    });
  }

  Future<LiveSystemStatus> liveStatus({bool fresh = false}) async {
    try {
      final raw = fresh
          ? await _methods.invokeMethod<Object?>('liveStatus', const {'fresh': true})
          : await _methods.invokeMethod<Object?>('liveStatus');
      return raw is Map ? LiveSystemStatus.fromMap(raw) : const LiveSystemStatus();
    } on MissingPluginException {
      return const LiveSystemStatus.unavailable();
    } on PlatformException {
      return const LiveSystemStatus(readFailed: true);
    }
  }

  Future<bool> openLiveSettings() async {
    try {
      return await _methods.invokeMethod<bool>('openLiveSettings') ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  Stream<NotifyTap> get taps => _taps
      .receiveBroadcastStream()
      .map(NotifyTap.fromMap)
      .where((t) => t != null)
      .cast<NotifyTap>()
      .handleError((Object _) {}, test: (e) => e is MissingPluginException || e is PlatformException);

  Stream<NotifyAction> get actions => _actions
      .receiveBroadcastStream()
      .map(NotifyAction.fromMap)
      .where((a) => a != null)
      .cast<NotifyAction>()
      .handleError((Object _) {}, test: (e) => e is MissingPluginException || e is PlatformException);

  Future<void> completeAction(NotifyAction action, NotifyActionResult result) => _call('actionResult', {
    'group': action.group,
    'key': action.key,
    'result': result.name,
    'actionId': ?action.actionId,
  });

  Future<void> _call(String method, [Map<String, Object?>? args]) async {
    try {
      await _methods.invokeMethod<void>(method, args);
    } on MissingPluginException catch (_) {} on PlatformException catch (_) {}
  }
}
