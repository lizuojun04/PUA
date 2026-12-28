import 'dart:convert';
import 'dart:io';
import 'dart:ui' show Color;

import 'package:crypto/crypto.dart' show sha256;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

final clientPluginStoreProvider = Provider(
  (ref) => ClientPluginStore(() async {
    if (Platform.isLinux) {
      final home = Platform.environment['HOME'];
      if (home == null || home.isEmpty) throw const FileSystemException('Missing HOME');
      return Directory('$home/.pua');
    }
    return getApplicationSupportDirectory();
  }),
);

final clientPluginCatalogProvider = FutureProvider((ref) => ref.watch(clientPluginStoreProvider).load());

final clientPluginsProvider = Provider<ClientPlugins>(
  (ref) => ref.watch(clientPluginCatalogProvider).value ?? const ClientPlugins(),
);

class ClientPlugins {
  const ClientPlugins({
    this.installed = const {},
    this.pending = const {},
    this.removable = const {},
    this.disabledFences = const {},
    this.fences = const {},
    this.renderers = const {},
  });

  final Map<String, ClientPlugin> installed;
  final Map<String, ClientPlugin> pending;
  final Set<String> removable;
  final Set<String> disabledFences;
  final Map<String, String> fences;
  final Map<String, Map<String, String>> renderers;
}

typedef CodeIcon = ({String glyph, Color color});

class ClientPlugin {
  const ClientPlugin._(
    this.id,
    this.name,
    this.dependencies,
    this.base,
    this.colors,
    this.code,
    this.sessions,
    this.agents,
    this.fences,
    this.renderers,
  );

  final String id;
  final String name;
  final List<String> dependencies;
  final String base;
  final Map<String, Color> colors;
  final Map<String, CodeIcon> code;
  final Map<String, String> sessions;
  final Map<String, String> agents;
  final Map<String, String> fences;
  final Map<String, Map<String, String>> renderers;

  bool get hasIcons => code.isNotEmpty || sessions.isNotEmpty || agents.isNotEmpty;
  static const themePrefix = 'client:';
  String get themeId => '$themePrefix$id';
  bool get hasMarkdown => fences.isNotEmpty || renderers.isNotEmpty;
  bool get _empty => colors.isEmpty && !hasIcons && !hasMarkdown;

  static final _id = RegExp(r'^[a-z][a-z0-9_-]*$');
  static final _hex = RegExp(r'^#[0-9a-fA-F]{6}$');
  static final _control = RegExp(r'[\x00-\x1f\x7f-\x9f]');
  static final _language = RegExp(r'^[^\s\x00-\x1f\x7f-\x9f]+$');
  static const _bases = {'terminal', 'tide', 'night', 'plain'};
  static const _colors = {
    'h1',
    'h2',
    'h3',
    'h4',
    'h5',
    'h6',
    'bold',
    'code',
    'link',
    'path',
    'image',
    'text',
    'muted',
    'accent',
    'success',
    'error',
    'border',
    'background',
  };

  static Map<String, dynamic> _map(Object? value) => value is Map<String, dynamic> ? value : const {};

  static Color? _color(Object? value) =>
      value is String && _hex.hasMatch(value) ? Color(0xff000000 | int.parse(value.substring(1), radix: 16)) : null;

  static bool _visible(Object? value) => value is String && value.trim().isNotEmpty && !_control.hasMatch(value);

  static bool _target(String value) =>
      const {'mermaid', 'math', 'code', 'table'}.contains(value) ||
      (value.startsWith('code:') && _language.hasMatch(value.substring(5)));

  static Map<String, String>? _renderer(Object? value) {
    final spec = _map(value);
    final target = spec['target'];
    final line = spec['line'];
    if (target is! String || !_target(target) || line is! String || line.isEmpty) return null;
    final result = {'target': target, 'line': line};
    for (final key in ['header', 'footer', 'split']) {
      if (!spec.containsKey(key)) continue;
      final field = spec[key];
      if (field is! String || (key == 'split' && field.isEmpty)) return null;
      result[key] = field;
    }
    return result;
  }

  static ClientPlugin? parse(Object? data) {
    final plugin = _manifest(data);
    return plugin == null || plugin._empty ? null : plugin;
  }

  static ClientPlugin? _manifest(Object? data) {
    final json = _map(data);
    final id = json['id'];
    final name = json['name'];
    if (json['apiVersion'] != 1 ||
        id is! String ||
        !_id.hasMatch(id) ||
        name is! String ||
        !_visible(name) ||
        _bases.contains(id)) {
      return null;
    }
    final deps = json['dependencies'] ?? const [];
    const kinds = ['theme', 'icons', 'markdown', 'harness', 'provider', 'panels', 'directory'];
    final declared = kinds.where(json.containsKey).toSet();
    final caps = json['capabilities'] ?? declared.toList();
    if (deps is! List ||
        deps.any((v) => v is! String || !_id.hasMatch(v)) ||
        deps.toSet().length != deps.length ||
        caps is! List ||
        caps.length != declared.length ||
        !caps.toSet().containsAll(declared)) {
      return null;
    }
    final theme = _map(json['theme']);
    final colors = <String, Color>{
      for (final e in _map(theme['colors']).entries)
        if (_colors.contains(e.key)) e.key: ?_color(e.value),
    };
    final icons = _map(json['icons']);
    final code = <String, CodeIcon>{};
    for (final e in _map(icons['code']).entries) {
      final icon = _map(e.value);
      final color = _color(icon['color']);
      final key = e.key.toLowerCase();
      if (_language.hasMatch(key) && _visible(icon['glyph']) && color != null) {
        code[key] = (glyph: icon['glyph'] as String, color: color);
      }
    }
    Map<String, String> glyphs(String group) => {
      for (final e in _map(icons[group]).entries)
        if (_visible(e.key) &&
            _visible(e.value) &&
            (group == 'agents' || const {'active', 'running', 'idle'}.contains(e.key)))
          e.key: e.value as String,
    };
    final markdown = _map(json['markdown']);
    final renderers = {
      for (final e in _map(markdown['renderers']).entries)
        if (_id.hasMatch(e.key)) e.key: ?_renderer(e.value),
    };
    final fences = <String, String>{};
    for (final e in _map(markdown['fences']).entries) {
      final key = e.key.toLowerCase();
      final renderer = e.value;
      if (!_language.hasMatch(key) || renderer is! String) continue;
      if (_target(renderer) || (renderer.startsWith('render:') && _id.hasMatch(renderer.substring(7)))) {
        fences[key] = renderer;
      }
    }
    return ClientPlugin._(
      id,
      name.trim(),
      deps.cast<String>(),
      _bases.contains(theme['base']) ? theme['base'] : 'tide',
      colors,
      code,
      glyphs('sessions'),
      glyphs('agents'),
      fences,
      renderers,
    );
  }

  // Persist only fields understood by this client, even for mixed manifests.
  Map<String, Object> toJson() {
    String hex(Color c) => '#${c.toARGB32().toRadixString(16).substring(2)}';
    return {
      'apiVersion': 1,
      'id': id,
      'name': name,
      'dependencies': dependencies,
      'capabilities': [if (colors.isNotEmpty) 'theme', if (hasIcons) 'icons', if (hasMarkdown) 'markdown'],
      if (colors.isNotEmpty)
        'theme': {
          'base': base,
          'colors': {for (final e in colors.entries) e.key: hex(e.value)},
        },
      if (hasIcons)
        'icons': {
          if (code.isNotEmpty)
            'code': {
              for (final e in code.entries) e.key: {'glyph': e.value.glyph, 'color': hex(e.value.color)},
            },
          if (sessions.isNotEmpty) 'sessions': sessions,
          if (agents.isNotEmpty) 'agents': agents,
        },
      if (hasMarkdown)
        'markdown': {if (fences.isNotEmpty) 'fences': fences, if (renderers.isNotEmpty) 'renderers': renderers},
    };
  }
}

enum ClientPluginProblem { invalid, duplicate, changed }

typedef _LocalPlugin = ({ClientPlugin plugin, File file, bool imported});

class ClientPluginStore {
  const ClientPluginStore(this._parent);

  final Future<Directory> Function() _parent;
  static const _disabledKey = 'client_plugins.disabled_fences';

  static String _receiptKey(String id) => 'client_plugins.import.$id';

  // The receipt is a comparison value only. Never use preferences as a filesystem path.
  static String _receipt(File file, List<int> bytes) => '${file.parent.path.split('/').last}:${sha256.convert(bytes)}';

  Future<Directory> _root({bool create = false}) async {
    final parent = await _parent();
    final root = Directory('${parent.path}/plugins');
    for (final dir in [parent, root]) {
      final type = await FileSystemEntity.type(dir.path, followLinks: false);
      if (type == FileSystemEntityType.notFound) {
        if (create) await dir.create();
      } else if (type != FileSystemEntityType.directory) {
        throw const FileSystemException('Invalid plugin directory');
      }
    }
    return root;
  }

  Future<Map<String, _LocalPlugin?>> _scan(Directory root, SharedPreferences prefs) async {
    final byId = <String, _LocalPlugin?>{};
    if (!await root.exists()) return byId;
    final folders = await root
        .list(followLinks: false)
        .where((e) => e is Directory && !e.path.split('/').last.startsWith('.'))
        .toList();
    for (final folder in folders) {
      final file = File('${folder.path}/plugin.json');
      try {
        if (await FileSystemEntity.type(file.path, followLinks: false) != FileSystemEntityType.file) continue;
        // Even a manifest without client contributions reserves its ID.
        final bytes = await file.readAsBytes();
        final plugin = ClientPlugin._manifest(jsonDecode(utf8.decode(bytes)));
        if (plugin == null) continue;
        final receipt = prefs.getString(_receiptKey(plugin.id));
        final imported = receipt != null && receipt == _receipt(file, bytes);
        byId[plugin.id] = byId.containsKey(plugin.id) || plugin._empty
            ? null
            : (plugin: plugin, file: file, imported: imported);
      } on FormatException {
        continue;
      } on FileSystemException {
        continue;
      }
    }
    return byId;
  }

  Future<ClientPlugins> load() async {
    final prefs = await SharedPreferences.getInstance();
    final byId = await _scan(await _root(), prefs);
    final ids = byId.keys.toList()..sort();
    final installed = <String, ClientPlugin>{};
    final pending = {for (final id in ids) id: ?byId[id]?.plugin};
    while (pending.isNotEmpty) {
      final count = pending.length;
      pending.removeWhere((id, plugin) {
        if (!plugin.dependencies.every(installed.containsKey)) return false;
        installed[id] = plugin;
        return true;
      });
      if (count == pending.length) break;
    }
    final disabled = prefs.getStringList(_disabledKey)?.toSet() ?? <String>{};
    final enabled = installed.values.where((p) => !disabled.contains(p.id));
    final renderers = {for (final plugin in enabled) ...plugin.renderers};
    return ClientPlugins(
      installed: installed,
      pending: pending,
      removable: {
        for (final id in ids)
          if (byId[id]?.imported == true) id,
      },
      disabledFences: disabled,
      renderers: renderers,
      fences: {
        for (final plugin in enabled)
          for (final e in plugin.fences.entries)
            if (!e.value.startsWith('render:') || renderers.containsKey(e.value.substring(7))) e.key: e.value,
      },
    );
  }

  Future<void> setFencesEnabled(String id, bool enabled) async {
    final prefs = await SharedPreferences.getInstance();
    final disabled = prefs.getStringList(_disabledKey)?.toSet() ?? <String>{};
    enabled ? disabled.remove(id) : disabled.add(id);
    await prefs.setStringList(_disabledKey, disabled.toList());
  }

  Future<ClientPlugin> install(String source) async {
    final plugin = ClientPlugin.parse(jsonDecode(source));
    if (plugin == null) throw ClientPluginProblem.invalid;
    final root = await _root(create: true);
    final prefs = await SharedPreferences.getInstance();
    if ((await _scan(root, prefs)).containsKey(plugin.id)) throw ClientPluginProblem.duplicate;
    // A fresh directory avoids following or replacing an existing folder or manifest.
    final folder = await root.createTemp('${plugin.id}-');
    final file = File('${folder.path}/plugin.json');
    final bytes = utf8.encode(jsonEncode(plugin));
    if (!await prefs.setString(_receiptKey(plugin.id), _receipt(file, bytes))) {
      throw const FileSystemException('Could not save plugin receipt');
    }
    await file.create(exclusive: true);
    await file.writeAsBytes(bytes);
    return plugin;
  }

  Future<void> remove(ClientPlugin plugin) async {
    final prefs = await SharedPreferences.getInstance();
    final root = await _root();
    final local = (await _scan(root, prefs))[plugin.id];
    if (local == null || !local.imported || jsonEncode(local.plugin) != jsonEncode(plugin)) {
      throw ClientPluginProblem.changed;
    }
    final file = local.file;
    final folder = file.parent;
    // Recheck the exact file after the confirmation dialog. Siblings are never ours.
    if (FileSystemEntity.typeSync(folder.path, followLinks: false) != FileSystemEntityType.directory ||
        FileSystemEntity.typeSync(file.path, followLinks: false) != FileSystemEntityType.file ||
        prefs.getString(_receiptKey(plugin.id)) != _receipt(file, file.readAsBytesSync())) {
      throw ClientPluginProblem.changed;
    }
    file.deleteSync();
    await prefs.remove(_receiptKey(plugin.id));
    await setFencesEnabled(plugin.id, true);
    if (await folder.list(followLinks: false).isEmpty) await folder.delete();
  }
}
