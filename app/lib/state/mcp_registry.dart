import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'mobile_runtime.dart';

enum McpSource { registry, npm }

typedef McpPage = ({List<McpListing> entries, String? next});
typedef McpQuery = ({McpSource source, String search, String? cursor});

final mcpDirectoryProvider = FutureProvider.autoDispose.family<McpPage, McpQuery>((ref, query) async {
  final runtime = ref.watch(applicationRuntimeProvider)!;
  final data = await runtime.request('mcp-directory', {
    'source': query.source.name,
    'search': query.search,
    'cursor': ?query.cursor,
  });
  return (entries: _rows(data['entries']).map(McpListing.fromHost).toList(), next: data['next'] as String?);
}, retry: (_, _) => null);

final npmMcpSupportProvider = FutureProvider.autoDispose.family<bool, McpVariant>((ref, variant) async {
  final runtime = ref.watch(applicationRuntimeProvider)!;
  final data = await runtime.request('mcp-npm-support', {
    'identifier': variant.spec['identifier'],
    'version': variant.spec['version'],
  });
  return data['supported'] == true;
}, retry: (_, _) => null);

List<Map> _rows(Object? value) => value is List ? value.whereType<Map>().toList() : const [];
String _text(Object? value) => value is String ? value.trim() : '';

List<McpListing> mergeMcpListings(Map<McpSource, McpPage> pages) {
  final registry = pages[McpSource.registry]?.entries ?? const <McpListing>[];
  final known = {
    for (final entry in registry)
      for (final variant in entry.variants)
        if (variant.kind == 'npm' && variant.supported) variant.label,
  };
  final npm = (pages[McpSource.npm]?.entries ?? const <McpListing>[])
      .where((entry) => !known.contains(entry.variants.single.label))
      .toList();
  return [
    for (var i = 0; i < registry.length || i < npm.length; i++) ...[
      if (i < registry.length) registry[i],
      if (i < npm.length) npm[i],
    ],
  ];
}

class McpListing {
  const McpListing(
    this.id,
    this.title,
    this.description,
    this.variants, {
    this.icons = const [],
    this.homepage = '',
    this.repository = '',
  });
  final List<Map> icons;
  final String homepage;
  final String repository;

  ({String url, bool svg})? icon({required bool dark}) {
    Uri? secure(String raw) {
      final uri = Uri.tryParse(raw);
      if (uri == null ||
          uri.scheme != 'https' ||
          uri.userInfo.isNotEmpty ||
          uri.hasPort ||
          !uri.host.contains('.') ||
          uri.host.endsWith('.local') ||
          RegExp(r'^[\d.]+$').hasMatch(uri.host)) {
        return null;
      }
      return uri;
    }

    for (final theme in [dark ? 'dark' : 'light', '', dark ? 'light' : 'dark']) {
      for (final icon in icons) {
        if (_text(icon['theme']) != theme) continue;
        final uri = secure(_text(icon['src']));
        if (uri != null) {
          return (
            url: uri.toString(),
            svg: icon['mimeType'] == 'image/svg+xml' || uri.path.toLowerCase().endsWith('.svg'),
          );
        }
      }
    }
    for (final raw in [homepage, repository]) {
      final uri = secure(raw.replaceFirst('git+https://', 'https://'));
      if (uri == null) continue;
      if (uri.host == 'github.com') {
        final owner = uri.pathSegments.firstOrNull;
        if (owner != null && RegExp(r'^[a-zA-Z0-9-]+$').hasMatch(owner)) {
          return (url: 'https://github.com/$owner.png?size=96', svg: false);
        }
      } else if (raw == homepage) {
        return (url: '${uri.origin}/favicon.ico', svg: false);
      }
    }
    return null;
  }

  final String id;
  final String title;
  final String description;
  final List<McpVariant> variants;

  factory McpListing.fromHost(Map server) => McpListing(
    server['id'] as String,
    server['title'] as String,
    _text(server['description']),
    _rows(server['variants']).map(McpVariant.fromHost).toList(),
    icons: _rows(server['icons']),
    homepage: _text(server['homepage']),
    repository: _text(server['repository']),
  );

  String suggestedName(Set<String> existing) {
    var name = id.split('/').last.replaceAll(RegExp('[^A-Za-z0-9_-]'), '-');
    if (name.isEmpty) name = 'mcp';
    for (var n = 1; ; n++) {
      final suffix = n == 1 ? '' : '-$n';
      final candidate = name.substring(0, name.length.clamp(0, 32 - suffix.length)) + suffix;
      if (!existing.contains(candidate)) return candidate;
    }
  }
}

class McpVariant {
  McpVariant.fromHost(Map data)
    : kind = data['kind'] as String,
      spec = data['spec'] as Map,
      label = data['label'] as String,
      supported = data['supported'] == true,
      fields = (data['fields'] as Map? ?? const {}).cast<String, Map>(),
      preview = (data['preview'] as Map? ?? const {}).cast<String, dynamic>();

  final String kind;
  final String label;
  final Map spec;
  final bool supported;
  final Map<String, Map> fields;
  final Map<String, dynamic> preview;

  bool get isRemote => kind == 'streamable-http';
  Map<String, Object> get reference => {'kind': kind, 'spec': spec};
}
