import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/foundation.dart';

import '../../l10n/l10n.dart';
import '../engine_settings_state.dart' show credentialRefsOf, describeSettingsError, schemaAt;

@immutable
class PluginConfigForm {
  const PluginConfigForm(
    this.view, {
    this.allLive = false,
    this.failed = false,
    this.error,
    this._revision,
    this.secretBindings = const {},
  });

  final SettingsNamespaceView view;

  final bool allLive;

  final bool failed;
  final String? error;

  final Object? _revision;

  Object get revision => _revision ?? view.revision;

  final Map<String, String?> secretBindings;

  String get ns => view.ns;

  Set<String> get credentialRefs => {
    ...credentialRefsOf({ns: view}),
    ...secretBindings.values.nonNulls,
  };

  bool get prefersOwnPage => !view.autoGenerate;

  bool isLive(List<String> path) {
    if (allLive) return true;
    if (view.schema.meta.volatile || view.schema.effective.meta.volatile) return true;
    for (var length = 1; length <= path.length; length++) {
      final node = schemaAt(view.schema, path.sublist(0, length));
      if (node == null) return false;
      if (node.meta.volatile || node.effective.meta.volatile) return true;
    }
    return false;
  }

  bool get hasReloadFields {
    if (allLive) return false;
    final fields = view.schema.fields;
    if (fields == null) return !isLive(const []);
    return fields.keys.any((key) => !isLive([key]));
  }

  PluginConfigForm withView(SettingsNamespaceView next) => PluginConfigForm(
    next,
    allLive: allLive,
    failed: failed,
    error: error,
    revision: _revision,
    secretBindings: secretBindings,
  );
}

@immutable
class PluginConfigEntry {
  const PluginConfigEntry(
    this.entryId, {
    this.package,
    this.label,
    this.state = 'active',
    this.configurable = true,
    this.reason,
    this.owner,
    this.bundle,
    this.kind,
    this.source,
    this.writable,
  });

  factory PluginConfigEntry.listed(PluginConfigEntrySummary e) => PluginConfigEntry(
    e.entryId,
    package: e.package,
    label: e.label,
    state: e.state,
    configurable: e.configurable,
    reason: e.reason,
    owner: e.owner,
    bundle: e.bundle,
    kind: e.kind,
    source: e.source,
    writable: e.writable,
  );

  final String entryId;
  final String? package;

  final LocalizedText? label;

  final String state;

  final bool configurable;

  final String? reason;

  final String? owner;

  final String? bundle;

  final String? kind;

  final String? source;

  final bool? writable;

  bool get readOnly => configurable && writable == false;

  bool get fixedByFile => readOnly && (reason == null || reason == 'overridden');
}

@immutable
class PluginConfigCatalog {
  PluginConfigCatalog({
    required this.forms,
    Map<String, PluginConfigEntry>? entries,
    this.writable = true,
    this.complete = false,
    this.lazy = false,
  }) : entries = entries ?? {for (final ns in forms.keys) ns: PluginConfigEntry(ns)};

  final Map<String, PluginConfigForm> forms;

  final Map<String, PluginConfigEntry> entries;

  final bool lazy;

  final bool writable;

  final bool complete;
}

enum PluginConfigStep {
  saving,

  reloading,
}

@immutable
sealed class PluginConfigEvent {
  const PluginConfigEvent();
}

final class PluginConfigProgress extends PluginConfigEvent {
  const PluginConfigProgress(this.step);
  final PluginConfigStep step;
}

final class PluginConfigApplied extends PluginConfigEvent {
  const PluginConfigApplied(this.form, {this.reloaded = false});
  final PluginConfigForm form;
  final bool reloaded;
}

enum PluginConfigFailureKind {
  rejected,

  conflict,

  reloadFailed,

  gone,

  unreachable,

  unknown,
}

class PluginConfigFailure implements Exception {
  const PluginConfigFailure(this.kind, this.message, {this.rolledBack = true, this.path});

  final PluginConfigFailureKind kind;
  final String message;

  final List<String>? path;

  final bool rolledBack;

  bool get settled => kind != PluginConfigFailureKind.reloadFailed || rolledBack;

  @override
  String toString() => message;
}

abstract interface class PluginConfigApi {
  Future<PluginConfigCatalog?> describe();

  Future<PluginConfigForm?> read(String ns);

  Stream<PluginConfigEvent> apply(String ns, List<SettingsOp> ops, {Object? revision});

  Future<Map<String, CredentialStatus>> describeCredentials(Set<String> refs);
  Future<void> setCredential(String ref, String value);
  Future<void> clearCredential(String ref);

  Stream<void> get changes;
}

PluginConfigFailure pluginConfigFailureOf(Object error) {
  if (error is PluginConfigFailure) return error;
  if (error is DshRemoteException && error.code.startsWith('plugin-config/')) {
    final path = switch (error.details['path']) {
      final List<Object?> p when p.isNotEmpty => [for (final s in p) '$s'],
      _ => null,
    };
    PluginConfigFailure failure(PluginConfigFailureKind kind, String message, {bool rolledBack = true}) =>
        PluginConfigFailure(kind, message, rolledBack: rolledBack, path: path);
    return switch (error.code.substring('plugin-config/'.length)) {
      'invalid-operation' => failure(PluginConfigFailureKind.rejected, appL10n.pluginConfigInvalidOperation),
      'entry-unavailable' => failure(PluginConfigFailureKind.gone, appL10n.pluginConfigGone),
      'conflict' => failure(PluginConfigFailureKind.conflict, appL10n.stateSettingsRefreshed),
      'overridden' => failure(PluginConfigFailureKind.rejected, appL10n.stateSettingsFromFile),
      'apply-failed' => failure(PluginConfigFailureKind.reloadFailed, appL10n.pluginConfigRestored),
      'invalid-config' => failure(PluginConfigFailureKind.rejected, appL10n.stateSettingsInvalidValue),
      'host-unavailable' => failure(PluginConfigFailureKind.unreachable, appL10n.commonEngineUnreachable),
      'recovery-failed' => failure(PluginConfigFailureKind.reloadFailed, appL10n.pluginConfigStopped, rolledBack: false),
      _ => failure(PluginConfigFailureKind.rejected, appL10n.stateSettingsRejected),
    };
  }
  if (error is DshTransportException || error is TimeoutException) {
    return PluginConfigFailure(PluginConfigFailureKind.unknown, appL10n.pluginConfigUnknown);
  }
  final message = describeSettingsError(error);
  if (error is DshRemoteException) {
    if (error.code == 'settings/conflict') return PluginConfigFailure(PluginConfigFailureKind.conflict, message);
    if (error.code == 'settings/apply-failed') {
      return PluginConfigFailure(
        PluginConfigFailureKind.reloadFailed,
        message,
        rolledBack: error.details['rolledBack'] != false,
      );
    }
    return PluginConfigFailure(PluginConfigFailureKind.rejected, message);
  }
  return PluginConfigFailure(PluginConfigFailureKind.unreachable, message);
}
