import 'dart:convert';
import 'dart:ffi' show Abi;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

enum McpSource { registry, npm }

typedef McpPage = ({List<McpListing> entries, String? next});
typedef McpQuery = ({McpSource source, String search, String? cursor});

const _pageSize = 30;

final mcpDirectoryProvider = FutureProvider.autoDispose.family<McpPage, McpQuery>((ref, query) async {
  final client = http.Client();
  ref.onDispose(client.close);
  final response = await client.get(mcpDirectoryUrl(query)).timeout(const Duration(seconds: 20));
  if (response.statusCode != 200) throw StateError('mcp-directory-${response.statusCode}');
  return parseMcpPage(query, jsonDecode(utf8.decode(response.bodyBytes)) as Map);
}, retry: (_, _) => null);

// npm search includes libraries and platform-specific binaries as well as MCP
// servers. Check the exact release only when its detail sheet is opened.
bool npmSupportsGuest(Map metadata, String cpu) {
  bool accepts(Object? spec, String target) {
    final names = spec is List ? spec.whereType<String>() : [if (spec is String) spec];
    if (names.contains('!$target')) return false;
    return names.every((s) => s.startsWith('!')) || names.contains('any') || names.contains(target);
  }

  final bin = metadata['bin'];
  return ((bin is Map && bin.isNotEmpty) || (bin is String && bin.isNotEmpty)) &&
      accepts(metadata['os'], 'linux') &&
      accepts(metadata['cpu'], cpu) &&
      accepts(metadata['libc'], 'glibc');
}

final npmMcpSupportProvider = FutureProvider.autoDispose.family<bool, McpVariant>((ref, variant) async {
  final client = http.Client();
  ref.onDispose(client.close);
  final url = Uri(scheme: 'https', host: 'registry.npmjs.org', pathSegments: [variant.package, variant.version]);
  final response = await client.get(url).timeout(const Duration(seconds: 20));
  if (response.statusCode == 404) return false;
  if (response.statusCode != 200) throw StateError('npm-metadata-${response.statusCode}');
  final metadata = jsonDecode(utf8.decode(response.bodyBytes)) as Map;
  final cpu = switch (Abi.current()) {
    Abi.androidArm64 || Abi.linuxArm64 => 'arm64',
    Abi.androidArm => 'arm',
    _ => 'x64',
  };
  return npmSupportsGuest(metadata, cpu);
}, retry: (_, _) => null);

Uri mcpDirectoryUrl(McpQuery query) {
  final term =
      const {'小红书': 'xiaohongshu', '飞书': 'feishu', '微信': 'wechat', '钉钉': 'dingtalk'}[query.search] ?? query.search;
  if (query.source == McpSource.npm) {
    return Uri.https('registry.npmjs.org', '/-/v1/search', {
      'text': term.isEmpty ? 'keywords:mcp' : '$term mcp',
      'size': '$_pageSize',
      'from': query.cursor ?? '0',
    });
  }
  return Uri.https('registry.modelcontextprotocol.io', '/v0.1/servers', {
    'limit': '$_pageSize',
    'version': 'latest',
    if (term.isNotEmpty) 'search': term,
    if (query.cursor != null) 'cursor': query.cursor!,
  });
}

List<Map> _rows(Object? value) => value is List ? value.whereType<Map>().toList() : const [];
String _text(Object? value) => value is String ? value.trim() : '';

McpPage parseMcpPage(McpQuery query, Map data) {
  if (query.source == McpSource.npm) {
    final objects = _rows(data['objects']);
    final next = int.parse(query.cursor ?? '0') + objects.length;
    return (
      entries: [
        for (final item in objects)
          if (item['package'] case final Map p)
            McpListing(
              _text(p['name']),
              _text(p['name']),
              _text(p['description']),
              [
                McpVariant('npm', {...p, 'identifier': p['name']}),
              ],
              homepage: _text(p['links']?['homepage']),
              repository: _text(p['links']?['repository']),
            ),
      ],
      next: objects.isNotEmpty && next < (data['total'] as num) ? '$next' : null,
    );
  }
  final cursor = _text(data['metadata']?['nextCursor']);
  return (
    entries: [
      for (final row in _rows(data['servers']))
        if (row['server'] case final Map s when _text(s['name']).isNotEmpty) McpListing.fromRegistry(s),
    ],
    next: cursor.isEmpty || cursor == query.cursor ? null : cursor,
  );
}

// Keep Registry configuration (headers, arguments, other transports) when
// npm returns the same release. Interleave so neither source buries the other.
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

  factory McpListing.fromRegistry(Map server) {
    final id = _text(server['name']);
    return McpListing(
      id,
      _text(server['title']).isEmpty ? id.split('/').last : _text(server['title']),
      _text(server['description']),
      [
        for (final remote in _rows(server['remotes'])) McpVariant(_text(remote['type']), remote),
        for (final package in _rows(server['packages'])) McpVariant(_text(package['registryType']), package),
      ],
      icons: _rows(server['icons']).toList(),
      homepage: _text(server['websiteUrl']),
      repository: _text(server['repository']?['url']),
    );
  }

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

final _npmName = RegExp(r'^(?:@[a-z0-9][a-z0-9_.-]*/)?[a-z0-9][a-z0-9_.-]*$');
final _pythonName = RegExp(r'^[a-zA-Z0-9][a-zA-Z0-9_.-]*$');
final _version = RegExp(r'^[0-9][0-9a-zA-Z.+_-]*$');
final _placeholder = RegExp(r'\{([A-Za-z0-9_.-]+)\}');

class McpVariant {
  McpVariant(this.kind, this.spec);
  final String kind;
  final Map spec;

  String get url => _text(spec['url']);
  String get package => _text(spec['identifier']);
  String get version => _text(spec['version']);
  String get label => url.isNotEmpty ? url : '$package@$version';
  List<Map> get _params => _rows(spec[isRemote ? 'headers' : 'environmentVariables']);
  List<Map> get _args => _rows(spec['packageArguments']);
  bool get isRemote => kind == 'streamable-http';

  // Never accept commands, shell fragments, registry overrides or runtime
  // options from the directory. Only fixed launchers receive reviewed argv.
  bool get supported {
    if (isRemote) return url.startsWith('https://') && Uri.tryParse(url)?.host.isNotEmpty == true;
    if (spec['transport'] case final Map transport when transport['type'] != 'stdio') return false;
    for (final variable in _params) {
      final name = _text(variable['name']);
      if (!RegExp(r'^[A-Za-z_][A-Za-z0-9_]*$').hasMatch(name) ||
          RegExp(r'^(PATH$|HOME$|LD_|NODE_|PYTHON|NPM_|BASH_ENV$|ENV$)', caseSensitive: false).hasMatch(name)) {
        return false;
      }
    }
    if (_rows(spec['runtimeArguments']).isNotEmpty || !_version.hasMatch(version)) return false;
    final registry = Uri.tryParse(_text(spec['registryBaseUrl']))?.host;
    return switch (kind) {
      'npm' => _npmName.hasMatch(package) && (registry == '' || registry == 'registry.npmjs.org'),
      'pypi' => _pythonName.hasMatch(package) && (registry == '' || registry == 'pypi.org'),
      _ => false,
    };
  }

  String _key(Map item, int i) => _text(item['name']).isNotEmpty ? _text(item['name']) : 'arg-${i + 1}';

  Map<String, Map> get fields {
    final fields = <String, Map>{};
    void variables(String value, Map item) {
      for (final match in _placeholder.allMatches(value)) {
        final name = match[1]!;
        final variable = item['variables'] is Map ? item['variables'][name] : null;
        fields[name] = {...item, if (variable is Map) ...variable, 'isRequired': true};
      }
    }

    variables(url, spec);
    for (final (i, item) in [..._args, ..._params].indexed) {
      final value = _text(item['value']);
      if (value.isNotEmpty) {
        variables(value, item);
      } else if (item['type'] != 'named' ||
          item['isRequired'] != true ||
          item.containsKey('placeholder') ||
          item.containsKey('format') ||
          item.containsKey('default')) {
        fields[_key(item, i)] = item;
      }
    }
    return fields;
  }

  Map<String, Object?> settings(Map<String, String> values) {
    if (!supported) throw const FormatException('mcp-unsupported');
    String expand(String value) => value.replaceAllMapped(_placeholder, (m) => values[m[1]] ?? '');
    String value(Map item, int index) =>
        _text(item['value']).isEmpty ? values[_key(item, index)] ?? '' : expand(_text(item['value']));
    final params = <String, String>{};
    for (final (i, item) in _params.indexed) {
      final name = _text(item['name']);
      final text = value(item, _args.length + i);
      if (name.isNotEmpty && text.isNotEmpty) params[name] = text;
    }
    if (isRemote) {
      final target = url.replaceAllMapped(_placeholder, (m) => Uri.encodeComponent(values[m[1]] ?? ''));
      return {'transport': 'streamable-http', 'url': target, 'headers': params};
    }
    final args = <String>[];
    for (final (i, item) in _args.indexed) {
      final text = value(item, i);
      if (text.isEmpty && item['isRequired'] != true) continue;
      if (item['type'] == 'named') args.add(_text(item['name']));
      if (text.isNotEmpty) args.add(text);
    }
    return {
      'transport': 'stdio',
      'command': kind == 'npm' ? 'npm' : 'python3',
      'args': [
        if (kind == 'npm') ...[
          'exec',
          '--yes',
          '--ignore-scripts',
          '--',
          '$package@$version',
        ] else ...[
          '-I',
          '/opt/dsh-go/dsh-go-bridge/lib/mobile/pypi_mcp.py',
          package,
          version,
        ],
        ...args,
      ],
      'env': params,
      'startupTimeoutMs': 120000,
    };
  }
}
