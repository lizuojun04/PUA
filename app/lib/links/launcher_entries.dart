import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../l10n/l10n.dart';
import '../state/connection_state.dart';
import '../state/hosts_state.dart';
import '../state/sessions_state.dart';
import 'native_inbox.dart';

sealed class LauncherEntry {
  const LauncherEntry();

  static LauncherEntry? parse(Object? raw) {
    if (raw is! Map) return null;
    final sessionId = raw['sessionId'];
    final host = raw['host'];
    final text = raw['text'] is String ? raw['text'] as String : '';
    final path = raw['path'];
    final draftId = raw['draftId'];
    return switch (raw['kind']) {
      'new' => NewChatEntry(text: text),
      'voice' => NewChatEntry(voice: true, text: text),
      'screenshot' when path is String && path.startsWith('/') && !path.contains('\u0000') => ScreenshotEntry(path),
      'chat' when sessionId is String && sessionId.startsWith('companion:') => null,
      'chat' when draftId != null && ((host != null && host != HostRef.local.encode()) ||
          draftId is! String || !_draftUuid.hasMatch(draftId)) => null,
      'chat' when sessionId is String && sessionId.isNotEmpty => OpenChatEntry(
        HostRef.decode(host is String ? host : null),
        sessionId,
        draftId: draftId as String?,
      ),
      _ => null,
    };
  }

  static final _draftUuid = RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$');

}

class NewChatEntry extends LauncherEntry {
  const NewChatEntry({this.voice = false, this.text = ''});

  final String text;

  final bool voice;
}

class ScreenshotEntry extends LauncherEntry {
  const ScreenshotEntry(this.path);

  final String path;
}

class OpenChatEntry extends LauncherEntry {
  const OpenChatEntry(this.host, this.sessionId, {this.draftId});

  final HostRef host;
  final String sessionId;
  final String? draftId;
}

class RecentShortcut {
  const RecentShortcut({required this.sessionId, required this.title, required this.host});

  final String sessionId;
  final String title;
  final HostRef host;

  Map<String, Object?> toJson() => {'id': sessionId, 'title': title, 'host': host.encode()};

  @override
  bool operator ==(Object other) =>
      other is RecentShortcut &&
      other.sessionId == sessionId &&
      other.title == title &&
      other.host == host &&
      other.host.name == host.name;

  @override
  int get hashCode => Object.hash(sessionId, title, host);
}

class LauncherBridge extends NativeInbox<LauncherEntry> {
  LauncherBridge({MethodChannel? channel})
    : super(channel ?? const MethodChannel('dsh/shortcuts'), method: 'entry', parse: LauncherEntry.parse);

  Stream<LauncherEntry> get entries => stream;

  List<RecentShortcut>? _published;

  int _sending = 0;

  Future<bool> setRecent(List<RecentShortcut> recents) async {
    if (_sending == 0 && _published != null && listEquals(_published, recents)) return true;
    _sending++;
    try {
      final ok = await channel.invokeMethod<bool>('setRecent', {
        'items': [for (final r in recents) r.toJson()],
      });
      if (ok ?? false) _published = List.unmodifiable(recents);
      return ok ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    } finally {
      _sending--;
    }
  }
}

final launcherBridgeProvider = Provider<LauncherBridge>((ref) {
  final bridge = LauncherBridge();
  ref.onDispose(bridge.dispose);
  return bridge;
});

const maxRecentShortcuts = 3;

final recentShortcutsProvider = Provider<List<RecentShortcut>?>((ref) {
  final connected = ref.watch(activeConnectionProvider.select((c) => c.value != null));
  if (!connected) return null;
  final sessions = ref.watch(sessionsProvider);
  if (sessions.isLoading || !sessions.hasValue || sessions.hasError) {
    return null;
  }
  final host = ref.watch(activeHostProvider);
  return [
    for (final s in sessions.value!.take(maxRecentShortcuts))
      RecentShortcut(
        sessionId: s.sessionId,
        title: switch (s.title?.trim()) {
          final t? when t.isNotEmpty => t,
          _ => appL10n.commonUntitledChat,
        },
        host: host,
      ),
  ];
});
