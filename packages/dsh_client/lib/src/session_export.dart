library;

import 'dart:typed_data';

import 'carrier.dart';
import 'errors.dart';
import 'session_api.dart';

String sessionLogZipName(String sessionId) => 'dsh-session-${sessionId.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_')}.zip';

extension DshSessionExport on DshClient {
  bool get canExportSessionLog => carrier is DshHttpCarrier;

  Future<Uint8List> exportSessionLog(String sessionId) async {
    final carrier = this.carrier;
    if (carrier is! DshHttpCarrier) {
      throw DshRemoteException(
        'session-export/unsupported',
        'The session-log download is an HTTP route; this connection cannot fetch it.',
        {'sessionId': sessionId},
      );
    }
    final response = await carrier.connection.get(
      '/api/session.export',
      query: {'sessionId': sessionId, 'includeDescendants': 'true'},
      timeout: const Duration(minutes: 5),
    );
    if (response.statusCode == 200) return response.body;
    throw DshRemoteException(
      'session-export/http-${response.statusCode}',
      'session.export: HTTP ${response.statusCode} ${response.text}'.trim(),
      {'sessionId': sessionId},
    );
  }
}
