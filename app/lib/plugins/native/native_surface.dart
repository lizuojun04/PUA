import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/foundation.dart' show immutable;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../state/hosts_state.dart';
import 'native_model.dart';
import 'native_state.dart';

@immutable
class NativeSurfaceKey {
  const NativeSurfaceKey({
    required this.package,
    required this.surface,
    required this.id,
    this.scope = DshGoScope.none,
    this.live = true,
  });

  final String package;

  final NativeSurface surface;
  final String id;
  final DshGoScope scope;

  final bool live;

  String get pointer => '/runtime/$id';

  @override
  bool operator ==(Object other) =>
      other is NativeSurfaceKey &&
      other.package == package &&
      other.surface == surface &&
      other.id == id &&
      other.scope == scope &&
      other.live == live;

  @override
  int get hashCode => Object.hash(package, surface, id, scope, live);

  @override
  String toString() => 'NativeSurfaceKey($package/$id, $scope)';
}

final nativeTurnNoteProvider = Provider.autoDispose.family<NativeTurnNotes?, (String, int)>((ref, key) {
  final (sessionId, turn) = key;
  final plugins = ref.watch(nativeContributionsProvider).plugins;
  final notes = <NativeTurnNote>[];
  var followed = 0;
  for (final p in plugins) {
    if (notes.length >= NativeLimits.turnNotesShown || followed >= NativeLimits.turnNoteFeeds) break;
    if (p.turnNotes.isEmpty || !ref.watch(nativeSurfaceOnProvider((p.package, NativeSurface.turnNote)))) continue;
    followed++;
    for (final id in p.turnNotes) {
      final data = ref.watch(
        nativeSurfaceProvider(
          NativeSurfaceKey(
            package: p.package,
            surface: NativeSurface.turnNote,
            id: id,
            scope: DshGoScope(sessionId: sessionId),
          ),
        ).select((s) => s.data),
      );
      final note = data is Map ? data['$turn'] : null;
      if (note case {'text': final String text} when text.isNotEmpty) {
        notes.add((text: text, tone: note['tone'] is String ? note['tone'] as String : null));
      }
    }
  }
  return notes.isEmpty ? null : NativeTurnNotes(notes);
});

@immutable
class NativeSurfaceState {
  const NativeSurfaceState({this.view, this.data, this.title, this.loading = true, this.offline = false, this.failure});

  final Object? view;

  final Object? data;

  final String? title;

  final bool loading;

  final bool offline;

  final String? failure;

  bool get hasView => view != null;

  NativeSurfaceState copyWith({
    Object? view,
    Object? data,
    bool clearData = false,
    String? title,
    bool? loading,
    bool? offline,
    String? failure,
    bool clearFailure = false,
  }) => NativeSurfaceState(
    view: view ?? this.view,
    data: clearData ? null : (data ?? this.data),
    title: title ?? this.title,
    loading: loading ?? this.loading,
    offline: offline ?? this.offline,
    failure: clearFailure ? null : (failure ?? this.failure),
  );
}

class NativeSurfaceController extends Notifier<NativeSurfaceState> {
  NativeSurfaceController(this.key);

  final NativeSurfaceKey key;

  StreamSubscription<DshGoEvent>? _sub;
  StreamSubscription<DshGoLink>? _links;
  String? _rev;

  Object? _data;
  int _reads = 0;

  int get generation => _reads;
  HostRef? _host;
  NativeSurfaceState? _retained;

  bool get _panel => key.surface == NativeSurface.panel;

  @override
  NativeSurfaceState build() {
    final host = ref.watch(activeHostProvider);
    if (host != _host) {
      _host = host;
      _retained = null;
      _rev = null;
      _data = null;
    }
    final client = ref.watch(nativeBridgeProvider);
    ref.onDispose(_stop);
    if (client == null) {
      return _retained?.copyWith(loading: false, offline: true) ??
          const NativeSurfaceState(loading: false, offline: true);
    }
    final known = ref.watch(nativeRawContributionsProvider.select((raw) => raw.value != null));
    final available = ref.watch(
      nativeContributionsProvider.select((contributions) {
        final plugin = contributions.plugin(key.package);
        if (plugin == null || !plugin.native) return false;
        return switch (key.surface) {
          NativeSurface.panel => plugin.panels.any((panel) => panel.id == key.id),
          NativeSurface.turnNote => plugin.turnNotes.contains(key.id),
          _ => plugin.strips.any((strip) => strip.id == key.id),
        };
      }),
    );
    if (known && !available) {
      _retained = null;
      _rev = null;
      _data = null;
      return const NativeSurfaceState(loading: false, failure: 'not-found');
    }
    final stream = ref.watch(nativeStreamProvider);
    if (_panel) {
      unawaited(Future.microtask(_read));
    } else if (key.live && stream != null) {
      _follow(stream, data: _data);
    } else {
      return const NativeSurfaceState(loading: false);
    }
    final retained = _retained?.copyWith(loading: false, offline: true);
    if (retained != null) return retained;
    return _panel || _rev == null ? const NativeSurfaceState() : NativeSurfaceState(data: _data, loading: false);
  }

  void _set(NativeSurfaceState next) {
    state = next;
    _retained = next.view is Map && (next.view as Map)['v'] == 2 ? next : null;
  }

  NativeDiagnosticsController get _diagnostics => ref.read(nativeDiagnosticsProvider.notifier);

  void _issue(String code) =>
      _diagnostics.report(key.package, key.pointer, [NativeIssue('', nativeIssueText(code), code: code)]);

  Future<void> _read() async {
    if (!ref.mounted) return;
    final client = ref.read(nativeBridgeProvider);
    if (client == null) return;
    final read = ++_reads;
    try {
      final view = await client.view(key.package, key.id, scope: key.scope, caps: ref.read(nativeCapsProvider));
      if (!ref.mounted || read != _reads) return;
      _diagnostics.view(key.package, view.bytes);
      _diagnostics.report(key.package, '', [for (final i in view.issues) NativeIssue.fromBridge(i)]);
      _rev = view.rev;
      _data = view.data;
      _set(NativeSurfaceState(view: view.view, data: view.data, title: view.title, loading: false));
      final stream = ref.read(nativeStreamProvider);
      if ((view.live || key.live) && stream != null && _sub == null) _follow(stream, data: view.data);
    } on DshException catch (e) {
      if (!ref.mounted || read != _reads) return;
      final code = e is DshRemoteException && e.code.startsWith('pua/') && !e.code.startsWith('pua/http-')
          ? e.code.substring('pua/'.length)
          : null;
      if (code != null) _issue(code);
      _set(state.copyWith(loading: false, offline: code == null, failure: code));
    }
  }

  void _follow(DshGoStream stream, {Object? data}) {
    _sub = stream.subscribe(pkg: key.package, id: key.id, scope: key.scope, rev: _rev, data: data).listen(_onEvent);
    _links = stream.links.listen((link) {
      if (!ref.mounted) return;
      final offline = link == DshGoLink.backoff;
      if (offline != state.offline) _set(state.copyWith(offline: offline));
    });
  }

  void _stop() {
    _reads++;
    unawaited(_sub?.cancel());
    unawaited(_links?.cancel());
    _sub = null;
    _links = null;
  }

  void _onEvent(DshGoEvent event) {
    if (!ref.mounted) return;
    switch (event) {
      case DshGoData(:final data, :final rev):
        _rev = rev;
        _data = data;
        _set(
          data == null
              ? state.copyWith(clearData: true, loading: false, clearFailure: true)
              : state.copyWith(data: data, loading: false, clearFailure: true),
        );
      case DshGoStale():
        if (_panel) unawaited(_read());
      case DshGoEnded(:final reason):
        _stop();
        _issue(reason);
        _set(state.copyWith(loading: false, failure: reason));
    }
  }

  void patch(Object? data) {
    _data = mergePatch(state.data, data);
    _set(state.copyWith(data: _data, loading: false));
  }

  void refresh() {
    if (!ref.mounted) return;
    if (ref.read(nativeBridgeProvider) == null) {
      _set(state.copyWith(loading: false, offline: true));
      return;
    }
    _set(state.copyWith(loading: !state.hasView, offline: false, clearFailure: true));
    if (_panel) {
      unawaited(_read());
      return;
    }
    final stream = ref.read(nativeStreamProvider);
    if (stream == null) return;
    _stop();
    _follow(stream, data: _data);
    stream.foreground();
  }
}

final nativeSurfaceProvider = NotifierProvider.autoDispose
    .family<NativeSurfaceController, NativeSurfaceState, NativeSurfaceKey>(NativeSurfaceController.new);
