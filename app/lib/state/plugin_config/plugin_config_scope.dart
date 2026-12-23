import 'package:dsh_client/dsh_client.dart' show PluginBundle;
import 'package:flutter/foundation.dart';

import '../../l10n/l10n.dart';
import 'plugin_config_api.dart' show PluginConfigEntry, PluginConfigFailure, PluginConfigFailureKind;

enum PluginScopeStatus {
  confirmed,

  pending,

  failed,

  offline,
}

typedef PluginConfigRow = ({String? package, String bundle});

@immutable
class PluginConfigScope {
  const PluginConfigScope._(this._rows, this.status);

  static const none = PluginConfigScope._({}, PluginScopeStatus.pending);

  static const failed = PluginConfigScope._({}, PluginScopeStatus.failed);

  static const offline = PluginConfigScope._({}, PluginScopeStatus.offline);

  factory PluginConfigScope.of(Iterable<PluginBundle>? bundles) {
    if (bundles == null) return none;
    final declared = <String, int>{};
    for (final bundle in bundles) {
      if (!bundle.enabled) continue;
      for (final row in bundle.rows) {
        declared[row.rowId] = (declared[row.rowId] ?? 0) + 1;
      }
    }
    final rows = <String, PluginConfigRow>{};
    for (final bundle in bundles) {
      if (!owns(bundle)) continue;
      for (final row in bundle.rows) {
        if (row.rowId.isEmpty || declared[row.rowId] != 1) continue;
        rows[row.rowId] = (package: modulePackage(row.moduleName), bundle: bundle.name);
      }
    }
    return PluginConfigScope._(Map.unmodifiable(rows), PluginScopeStatus.confirmed);
  }

  static bool owns(PluginBundle bundle) =>
      bundle.enabled &&
      bundle.error == null &&
      ((bundle.official && bundle.optional) || (bundle.installed && bundle.source != null));

  static const pluginOwners = {'optional', 'installed'};

  static bool hostAllows({String? owner, String? kind}) =>
      (owner == null || pluginOwners.contains(owner)) && (kind == null || kind == 'plugin');

  final Map<String, PluginConfigRow> _rows;

  final PluginScopeStatus status;

  bool get confirmed => status == PluginScopeStatus.confirmed;

  bool get isEmpty => _rows.isEmpty;

  Iterable<String> get entryIds => _rows.keys;

  String? bundleOf(String entryId) => _rows[entryId]?.bundle;

  bool allows(String entryId, {String? package, String? bundle, String? owner, String? kind}) {
    final row = _rows[entryId];
    if (!confirmed || row == null) return false;
    if (package != null && row.package != package) return false;
    if (bundle != null && row.bundle != bundle) return false;
    return hostAllows(owner: owner, kind: kind);
  }

  bool admits(String entryId, PluginConfigEntry? listed) => allows(
    entryId,
    package: listed?.package,
    bundle: listed?.bundle,
    owner: listed?.owner,
    kind: listed?.kind,
  );

  PluginConfigFailure refusal() => switch (status) {
    PluginScopeStatus.confirmed => PluginConfigFailure(
      PluginConfigFailureKind.rejected,
      appL10n.pluginConfigUnsupported,
    ),
    PluginScopeStatus.pending => PluginConfigFailure(
      PluginConfigFailureKind.rejected,
      appL10n.pluginConfigListUpdating,
    ),
    PluginScopeStatus.failed => PluginConfigFailure(PluginConfigFailureKind.rejected, appL10n.pluginConfigListFailed),
    PluginScopeStatus.offline => PluginConfigFailure(
      PluginConfigFailureKind.unreachable,
      appL10n.commonEngineUnreachable,
    ),
  };

  @override
  bool operator ==(Object other) =>
      other is PluginConfigScope && other.status == status && mapEquals(other._rows, _rows);

  @override
  int get hashCode =>
      Object.hash(status, Object.hashAllUnordered(_rows.entries.map((e) => Object.hash(e.key, e.value))));
}

String? modulePackage(String specifier) {
  if (specifier.isEmpty || RegExp(r'^(\.|/|file:|cordis:|[A-Za-z]:)').hasMatch(specifier)) return null;
  final parts = specifier.split('/');
  return parts.take(specifier.startsWith('@') ? 2 : 1).join('/');
}
