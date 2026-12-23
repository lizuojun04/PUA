import 'dart:convert';
import 'dart:io';

import 'release.dart';
import 'update_config.dart';
import 'update_http.dart';

enum CheckFailure {
  network,

  rateLimited,

  noRelease,

  badResponse,
}

sealed class CheckResult {
  const CheckResult();
}

final class CheckFound extends CheckResult {
  const CheckFound(this.release, this.endpoint);

  final ReleaseInfo release;

  final UpdateEndpoint endpoint;
}

final class CheckFailed extends CheckResult {
  const CheckFailed(this.failure, {this.attempts = const []});

  final CheckFailure failure;

  final List<(String, CheckFailure)> attempts;
}

class UpdateChecker {
  const UpdateChecker({required this.http, required this.sources, this.userAgent});

  final UpdateHttp http;
  final UpdateSources sources;

  final String? userAgent;

  static const _timeout = Duration(seconds: 12);

  Future<CheckResult> check({String? preferred}) async {
    final endpoints = sources.metadataEndpoints(preferred: preferred);
    final attempts = <(String, CheckFailure)>[];
    CheckFound? latest;

    void collect(UpdateEndpoint endpoint, Object outcome) {
      switch (outcome) {
        case ReleaseInfo release:
          if (latest == null || release.version.isNewerThan(latest!.release.version)) {
            latest = CheckFound(release, endpoint);
          }
        case CheckFailure failure:
          attempts.add((endpoint.id, failure));
      }
    }

    final official = endpoints.where((e) => e.kind == EndpointKind.manifest && !e.isAccelerator).toList();
    final results = await Future.wait(official.map(_try));
    for (var i = 0; i < official.length; i++) {
      collect(official[i], results[i]);
    }
    final githubAnswered = official.indexWhere((e) => e.mirrorId == UpdateMirror.github.id);
    if (githubAnswered < 0 || results[githubAnswered] is! ReleaseInfo) {
      for (final endpoint in endpoints.where((e) => e.kind == EndpointKind.githubApi)) {
        collect(endpoint, await _try(endpoint));
      }
    }
    if (latest == null) {
      final mirrors = endpoints.where((e) => e.isAccelerator).toList();
      final results = await Future.wait(mirrors.map(_try));
      for (var i = 0; i < mirrors.length; i++) {
        collect(mirrors[i], results[i]);
      }
    }
    return latest ?? CheckFailed(_summarize(attempts.map((a) => a.$2)), attempts: attempts);
  }

  static CheckFailure _summarize(Iterable<CheckFailure> failures) {
    final all = failures.toSet();
    if (all.contains(CheckFailure.rateLimited)) return CheckFailure.rateLimited;
    if (all.length == 1 && all.single == CheckFailure.noRelease) return CheckFailure.noRelease;
    if (all.contains(CheckFailure.badResponse)) return CheckFailure.badResponse;
    if (all.isEmpty) return CheckFailure.noRelease;
    return CheckFailure.network;
  }

  Future<Object> _try(UpdateEndpoint endpoint) async {
    final UpdateHttpResponse response;
    try {
      response = await http.get(
        endpoint.url,
        headers: {
          ...endpoint.kind == EndpointKind.githubApi
              ? const {'accept': 'application/vnd.github+json', 'x-github-api-version': '2022-11-28'}
              : const {'accept': 'application/json'},
          'cache-control': 'no-cache',
          ...endpoint.headers,
          if (userAgent case final agent? when endpoint.id == UpdateChannel.endpointId) 'user-agent': agent,
        },
        timeout: _timeout,
      );
    } on Object {
      return CheckFailure.network;
    }
    if (response.status != HttpStatus.ok) {
      await response.discard();
      return switch (response.status) {
        403 ||
        429 when response.headers['x-ratelimit-remaining'] == '0' || response.status == 429 => CheckFailure.rateLimited,
        404 => CheckFailure.noRelease,
        >= 500 => CheckFailure.network,
        _ => CheckFailure.badResponse,
      };
    }
    final String body;
    try {
      body = await response.text(timeout: _timeout);
    } on Object {
      return CheckFailure.network;
    }
    try {
      final json = jsonDecode(body);
      return switch (endpoint.kind) {
        EndpointKind.githubApi => parseGithubRelease(json),
        EndpointKind.manifest => parseUpdateManifest(json, base: endpoint.url),
      };
    } on Object {
      return CheckFailure.badResponse;
    }
  }
}
