import 'dart:async';
import 'dart:convert';
import 'dart:io';

abstract interface class UpdateHttp {
  Future<UpdateHttpResponse> get(
    Uri url, {
    Map<String, String> headers = const {},
    Duration timeout = const Duration(seconds: 15),
  });
}

class UpdateHttpResponse {
  UpdateHttpResponse({required this.status, required this.body, this.headers = const {}, this.contentLength});

  final int status;

  final Map<String, String> headers;

  final int? contentLength;
  final Stream<List<int>> body;

  Future<String> text({int maxBytes = 2 * 1024 * 1024, Duration timeout = const Duration(seconds: 20)}) async {
    final bytes = <int>[];
    await for (final chunk in body.timeout(timeout)) {
      bytes.addAll(chunk);
      if (bytes.length > maxBytes) throw const HttpException('response too large');
    }
    return utf8.decode(bytes, allowMalformed: true);
  }

  Future<void> discard() async {
    try {
      final subscription = body.listen(null, cancelOnError: true);
      await subscription.asFuture<void>().timeout(
        const Duration(seconds: 5),
        onTimeout: () {
          unawaited(subscription.cancel().catchError((Object _) {}));
        },
      );
    } catch (_) {}
  }
}

const updaterAgent = 'dsh-app-updater';

String updaterUserAgent({String? version, int? build, String? abi}) {
  final v = version?.trim() ?? '';
  if (!RegExp(r'^[0-9][0-9A-Za-z.-]{0,29}$').hasMatch(v)) return updaterAgent;
  final b = build != null && build > 0 ? '+$build' : '';
  final a = abi != null && RegExp(r'^[a-z0-9_-]{1,16}$').hasMatch(abi) ? ' ($abi)' : '';
  return '$updaterAgent/$v$b$a';
}

class IoUpdateHttp implements UpdateHttp {
  @override
  Future<UpdateHttpResponse> get(
    Uri url, {
    Map<String, String> headers = const {},
    Duration timeout = const Duration(seconds: 15),
  }) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 10)
      ..idleTimeout = const Duration(seconds: 5)
      ..userAgent = updaterAgent;
    try {
      final request = await client.getUrl(url).timeout(timeout);
      headers.forEach(request.headers.set);
      final response = await request.close().timeout(
        timeout,
        onTimeout: () {
          request.abort();
          throw TimeoutException('Update response headers timed out', timeout);
        },
      );
      final names = <String, String>{};
      response.headers.forEach((name, values) => names[name.toLowerCase()] = values.join(', '));
      client.close();
      return UpdateHttpResponse(
        status: response.statusCode,
        headers: names,
        contentLength: response.contentLength >= 0 ? response.contentLength : null,
        body: response,
      );
    } catch (_) {
      client.close(force: true);
      rethrow;
    }
  }
}
