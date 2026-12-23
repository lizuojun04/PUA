import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../state/app_info.dart';
import 'usage_ledger.dart';

/// `--dart-define=DSH_USAGE_ENDPOINT=https://…` points a build elsewhere
const _endpointOverride = String.fromEnvironment('DSH_USAGE_ENDPOINT');

final defaultUsageEndpoint = Uri.parse('https://go.chimneys.ai/api/usage/v1');

Uri get usageEndpoint => usageEndpointFrom(_endpointOverride) ?? defaultUsageEndpoint;

Uri? get usageV4Endpoint {
  final endpoint = usageEndpoint;
  return endpoint.path.endsWith('/v1')
      ? endpoint.replace(path: '${endpoint.path.substring(0, endpoint.path.length - 1)}4')
      : null;
}

Uri? usageEndpointFrom(String text) {
  final uri = Uri.tryParse(text.trim());
  if (uri == null || uri.host.isEmpty) return null;
  final loopback = uri.host == 'localhost' || uri.host == '127.0.0.1';
  return uri.scheme == 'https' || (uri.scheme == 'http' && loopback) ? uri : null;
}

abstract final class UsageBuild {
  static bool active = kReleaseMode || usageEndpointFrom(_endpointOverride) != null;
}

abstract interface class UsageHttp {
  Future<int> post(Uri url, String json, {Duration timeout});
}

class IoUsageHttp implements UsageHttp {
  const IoUsageHttp();

  @override
  Future<int> post(Uri url, String json, {Duration timeout = const Duration(seconds: 10)}) async {
    final client = HttpClient()
      ..connectionTimeout = timeout
      ..idleTimeout = const Duration(seconds: 1)
      ..userAgent = 'pua';
    try {
      return await () async {
        final request = await client.postUrl(url);
        request.followRedirects = false;
        request.persistentConnection = false;
        final body = utf8.encode(json);
        request.headers.set(HttpHeaders.contentTypeHeader, 'application/json');
        request.contentLength = body.length;
        request.add(body);
        final response = await request.close();
        await response.drain<void>();
        return response.statusCode;
      }().timeout(timeout);
    } finally {
      client.close(force: true);
    }
  }
}

class UsageDeviceChannel {
  const UsageDeviceChannel([this.channel = const MethodChannel('dsh/usage')]);

  final MethodChannel channel;

  Future<UsageDevice> read() async {
    final fallback = AppInfo.version.split('+').first;
    try {
      final map = await channel.invokeMapMethod<String, Object?>('device') ?? const {};
      String text(String key) => map[key] is String ? map[key]! as String : '';
      int number(String key) => map[key] is num ? (map[key]! as num).toInt() : 0;
      final app = text('versionName');
      return UsageDevice(
        app: app.isEmpty ? fallback : app,
        build: number('versionCode'),
        sdk: number('sdk'),
        abi: text('abi'),
        maker: usageMaker(text('maker')),
        model: text('model').isEmpty ? '' : usageMaker(text('model')),
        rom: text('rom').isEmpty ? '' : usageMaker(text('rom')),
      );
    } on MissingPluginException {
      return UsageDevice(app: fallback);
    } on PlatformException {
      return UsageDevice(app: fallback);
    }
  }
}
