import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../runtime/runtime_bridge.dart';
import '../runtime/runtime_state.dart';
import '../state/connection_state.dart';
import 'diagnostics_bundle.dart';
import 'diagnostics_markdown.dart';
import 'diagnostics_sections.dart';

class PublishedDiagnostics {
  const PublishedDiagnostics({required this.bytes, this.hostPath, this.manual = false});

  final int bytes;
  final bool manual;

  final String? hostPath;
}

class DiagnosticsPublisher {
  DiagnosticsPublisher({required this.collect, this.collectManual});

  static const channel = MethodChannel('dsh/runtime');

  final Future<DiagnosticsSnapshot> Function(DateTime at) collect;
  final Future<DiagnosticsSnapshot> Function(DateTime at)? collectManual;
  Completer<PublishedDiagnostics?>? _pending;
  bool Function()? _pendingOwner;
  bool _pendingIncludeSystemIme = false;
  bool _publishing = false;
  bool _disposed = false;

  Future<PublishedDiagnostics?> publish({bool Function()? isCurrent, bool includeSystemIme = false}) {
    if (_disposed || isCurrent?.call() == false) return Future.value(null);
    if (_pending case final pending?) {
      if (_pendingOwner != null) _pendingOwner = isCurrent;
      _pendingIncludeSystemIme |= includeSystemIme;
      return pending.future;
    }
    final pending = _pending = Completer<PublishedDiagnostics?>();
    _pendingOwner = isCurrent;
    _pendingIncludeSystemIme = includeSystemIme;
    unawaited(_drain());
    return pending.future;
  }

  Future<void> _drain() async {
    if (_publishing) return;
    _publishing = true;
    try {
      while (_pending != null) {
        final pending = _pending!;
        final owner = _pendingOwner;
        final includeSystemIme = _pendingIncludeSystemIme;
        _pending = null;
        _pendingOwner = null;
        _pendingIncludeSystemIme = false;
        try {
          pending.complete(_disposed ? null : await _publish(owner, includeSystemIme));
        } catch (error, stack) {
          pending.completeError(error, stack);
        }
      }
    } finally {
      _publishing = false;
    }
  }

  void dispose() => _disposed = true;

  Future<PublishedDiagnostics?> _publish(bool Function()? isCurrent, bool includeSystemIme) async {
    if (isCurrent?.call() == false) return null;
    final read = includeSystemIme ? collectManual ?? collect : collect;
    final snapshot = await read(DateTime.now());
    if (_disposed || isCurrent?.call() == false) return null;
    final markdown = diagnosticsMarkdown(snapshot);
    try {
      final reply = await channel.invokeMapMethod<Object?, Object?>('publishDiagnostics', {
        'markdown': markdown,
        'manual': includeSystemIme,
        if (!includeSystemIme) ...{
          'sections': diagnosticsSections(snapshot),
          'collectedAt': snapshot.at.toUtc().toIso8601String(),
        },
      });
      if (reply == null) return null;
      final bytes = reply['bytes'];
      return PublishedDiagnostics(
        bytes: bytes is num ? bytes.toInt() : markdown.length,
        manual: includeSystemIme,
        hostPath: reply['path'] is String ? reply['path'] as String : null,
      );
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }
}

final diagnosticsPublisherProvider = Provider<DiagnosticsPublisher>((ref) {
  final connection = ref.watch(connectionDiagnosticsProvider);
  (Object?, Object?) key() {
    final snapshot = connection.snapshot;
    return (snapshot['host'], snapshot['state']);
  }

  (Object?, Object?)? requested;
  var engineRun = Object();
  ref.listen(localRuntimeProvider.select((runtime) => runtime.status.phase), (previous, next) {
    if (previous != next) engineRun = Object();
  });
  Future<DiagnosticsSnapshot> collect(DateTime at, {bool includeSystemIme = false}) {
    requested = key();
    return collectDiagnostics(ref, at, includeSystemIme: includeSystemIme);
  }

  final publisher = DiagnosticsPublisher(
    collect: (at) => collect(at),
    collectManual: (at) => collect(at, includeSystemIme: true),
  );
  DiagnosticsPublisher.channel.setMethodCallHandler((call) async {
    if (call.method != 'refreshDiagnostics') throw MissingPluginException();
    if (!ref.mounted || ref.read(localRuntimeProvider).status.phase != RuntimePhase.running) return false;
    var result = await publisher.publish();
    if (result?.manual == true && ref.mounted) result = await publisher.publish();
    return result != null && !result.manual;
  });
  Timer? refresh;
  void refreshObserved() {
    refresh = null;
    if (!ref.mounted || requested == null || ref.read(localRuntimeProvider).status.phase != RuntimePhase.running) {
      return;
    }
    final next = key();
    if (next == requested) return;
    requested = next;
    final owner = engineRun;
    publisher
        .publish(
          isCurrent: () =>
              ref.mounted &&
              identical(owner, engineRun) &&
              ref.read(localRuntimeProvider).status.phase == RuntimePhase.running,
        )
        .ignore();
  }

  final changes = connection.changes.listen((_) {
    refresh ??= Timer(Duration.zero, refreshObserved);
  });
  ref.onDispose(() {
    refresh?.cancel();
    unawaited(changes.cancel());
    DiagnosticsPublisher.channel.setMethodCallHandler(null);
    publisher.dispose();
  });
  return publisher;
});
