import 'endpoint_compat.dart';
import 'json.dart';
import 'mcp_stream.dart';
import 'plugins_api.dart';
import 'session_api.dart';

class OfficialConnector {
  const OfficialConnector({required this.id, this.bundle});
  final String id;
  String get packageName => '@deepseek-ai/dsh-$id';
  final PluginBundle? bundle;
  bool get installed => bundle?.installed == true;
  bool get enabled => bundle?.enabled == true;
}

const _officialIds = ['feishu', 'wecom', 'dingtalk', 'tencent-meeting', 'notion', 'tencent-docs', 'linear'];

class ConnectorAccount {
  const ConnectorAccount({
    required this.key,
    required this.copy,
    required this.display,
    this.packageName,
    this.operationId,
    this.authorizationUrl,
    this.resultId,
    this.resultNotice,
  });

  factory ConnectorAccount.fromJson(Object? value) {
    final map = asMap(value);
    if (map case {
      'key': final String key,
      'copy': final Map<String, Object?> copy,
      'display': final Map<String, Object?> display,
    }) {
      final operation = asMap(map['operation']);
      final result = asMap(map['result']);
      return ConnectorAccount(
        key: key,
        packageName: asString(map['packageName']),
        copy: Map.unmodifiable(copy),
        display: Map.unmodifiable(display),
        operationId: asString(operation?['id']),
        authorizationUrl: asString(operation?['authorizationUrl']),
        resultId: asString(result?['id']),
        resultNotice: LocalizedText.fromJson(result?['notice']),
      );
    }
    throw const FormatException('connectorAccounts/watch: invalid account');
  }

  final String key;
  final String? packageName;

  final Map<String, Object?> copy;

  final Map<String, Object?> display;
  final String? operationId;

  final String? authorizationUrl;
  final String? resultId;
  final LocalizedText? resultNotice;
  String? get phase => asString(display['phase']);
  LocalizedText? get status => LocalizedText.fromJson(display['status']);
}

extension ConnectorsApi on DshClient {
  Future<List<OfficialConnector>?> listOfficialConnectors() async {
    const endpoint = 'pluginManager/listBundles';
    if (!supportsEndpoint(endpoint)) return null;
    try {
      final bundles = {for (final bundle in await listBundles()) bundle.name: bundle};
      return [for (final id in _officialIds) OfficialConnector(id: id, bundle: bundles['@deepseek-ai/dsh-$id'])];
    } on Object catch (error) {
      if (isRemoteEndpointAbsent(error, endpoint)) return null;
      rethrow;
    }
  }

  Stream<List<ConnectorAccount>?> watchConnectorAccounts() => watchMcpRemote(this, 'connectorAccounts/watch', (value) {
    if (asMap(value) case {'accounts': final List<Object?> accounts}) {
      return accounts.map(ConnectorAccount.fromJson).toList(growable: false);
    }
    throw const FormatException('connectorAccounts/watch: invalid snapshot');
  });

  Future<List<ConnectorAccount>?> listConnectorAccounts() => watchConnectorAccounts().first;

  Future<String> startConnectorAccountOperation(String key, String operation) async {
    final id = await rpc.call('connectorAccounts/start', {'key': key, 'operation': operation});
    if (id is! String) throw const FormatException('connectorAccounts/start: invalid operation id');
    return id;
  }

  Future<void> cancelConnectorAccountOperation(String key, String id) async {
    await rpc.call('connectorAccounts/cancel', {'key': key, 'id': id});
  }
}
