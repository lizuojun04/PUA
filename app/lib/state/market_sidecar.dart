import 'dart:convert';

import 'package:dsh_client/dsh_client.dart';

import '../update/version.dart';

enum MarketTier { official, community }

enum MarketRisk { low, medium, high }

const marketRiskFlagLevels = <String, MarketRisk>{
  'install-scripts': MarketRisk.high,
  'native-code': MarketRisk.high,
  'shell': MarketRisk.medium,
  'filesystem': MarketRisk.medium,
  'obfuscated': MarketRisk.medium,
  'network': MarketRisk.low,
  'not-adapted': MarketRisk.low,
};

const maxMarketScreenshots = 4;

class DshGoListing {
  const DshGoListing({
    required this.name,
    required this.version,
    required this.tier,
    this.title,
    this.summary,
    this.screenshots = const [],
    this.adapted = false,
    this.minApp,
    this.features = const [],
    this.risk = MarketRisk.low,
    this.flags = const [],
    this.integrity,
    this.checkedAt,
    this.blockedVersions = const {},
  });

  final String name;

  final String version;
  final MarketTier tier;
  final LocalizedText? title;
  final LocalizedText? summary;

  final List<Uri> screenshots;

  final bool adapted;

  final AppVersion? minApp;
  final List<String> features;

  final MarketRisk risk;
  final List<String> flags;

  final String? integrity;
  final DateTime? checkedAt;

  final Set<String> blockedVersions;

  bool get isAdapted => adapted && !flags.contains('not-adapted');

  bool get needsConfirm => risk != MarketRisk.low;
}

class MarketSidecar {
  const MarketSidecar({this.generatedAt, this.plugins = const {}, this.issues = const []});

  static const empty = MarketSidecar();

  final DateTime? generatedAt;
  final Map<String, DshGoListing> plugins;

  final List<MarketIndexIssue> issues;
}

final _integrity = RegExp(r'^sha(?:256|384|512)-[A-Za-z0-9+/]+={0,2}$');

MarketSidecar parseMarketSidecar(Object? json) {
  if (json is! Map) throw const MarketIndexException(r'$', 'must be an object');
  if (json['schema'] != 1) throw const MarketIndexException(r'$.schema', 'must be 1');
  final raw = json['plugins'];
  if (raw is! Map) throw const MarketIndexException(r'$.plugins', 'must be an object');
  final issues = <MarketIndexIssue>[];
  final plugins = <String, DshGoListing>{};
  for (final MapEntry(:key, :value) in raw.entries) {
    final path = '\$.plugins.$key';
    final listing = key is String ? _listing(key, value) : null;
    if (listing == null) {
      issues.add(MarketIndexIssue(path, 'is not a valid entry'));
    } else {
      plugins[key as String] = listing;
    }
  }
  return MarketSidecar(generatedAt: _time(json['generatedAt']), plugins: plugins, issues: issues);
}

MarketSidecar parseMarketSidecarText(String text) {
  final Object? json;
  try {
    json = jsonDecode(text);
  } on FormatException catch (error) {
    throw MarketIndexException(r'$', 'is not JSON (${error.message})');
  }
  return parseMarketSidecar(json);
}

DshGoListing? _listing(String name, Object? value) {
  if (value is! Map) return null;
  final version = value['version'];
  if (version is! String || !isExactSemver(version)) return null;
  final tier = switch (value['tier']) {
    'official' => MarketTier.official,
    'community' => MarketTier.community,
    _ => null,
  };
  if (tier == null) return null;
  final risk = value['risk'];
  if (risk is! Map) return null;
  final declared = MarketRisk.values.where((r) => r.name == risk['level']).firstOrNull;
  if (declared == null) return null;
  final rawFlags = risk['flags'];
  if (rawFlags is! List || rawFlags.any((flag) => flag is! String || flag.isEmpty)) return null;
  final flags = _strings(rawFlags);
  final dshGo = value['dshGo'] is Map ? value['dshGo'] as Map : const {};
  final minAppText = dshGo['minApp'];
  final minApp = minAppText is String ? AppVersion.tryParse(minAppText) : null;
  if (minAppText != null && minApp == null) return null;
  final integrity = value['integrity'];
  return DshGoListing(
    name: name,
    version: version,
    tier: tier,
    title: LocalizedText.fromJson(value['title']),
    summary: LocalizedText.fromJson(value['summary']),
    screenshots: [
      for (final text in _strings(value['screenshots']))
        if (Uri.tryParse(text) case final uri? when uri.scheme == 'https' && uri.host.isNotEmpty) uri,
    ].take(maxMarketScreenshots).toList(growable: false),
    adapted: dshGo['adapted'] == true,
    minApp: minApp,
    features: _strings(dshGo['features']),
    risk: [
      declared,
      for (final flag in flags) ?marketRiskFlagLevels[flag],
    ].reduce((a, b) => a.index >= b.index ? a : b),
    flags: flags,
    integrity: integrity is String && _integrity.hasMatch(integrity) ? integrity : null,
    checkedAt: _time(value['checkedAt']),
    blockedVersions: _strings(value['blockedVersions']).toSet(),
  );
}

List<String> _strings(Object? value) =>
    value is List ? value.whereType<String>().where((s) => s.isNotEmpty).toList(growable: false) : const [];

DateTime? _time(Object? value) => value is String ? DateTime.tryParse(value) : null;
