import 'dart:convert';
import 'dart:io';

import 'package:dsh_app/app.dart';
import 'package:dsh_app/desktop/platform.dart';
import 'package:dsh_app/plugins/client_plugins.dart';
import 'package:dsh_app/state/appearance_state.dart';
import 'package:dsh_app/state/settings_state.dart';
import 'package:dsh_app/ui/chat/agent/agent_mark.dart';
import 'package:dsh_app/ui/chat/render/markdown_body.dart';
import 'package:dsh_app/ui/settings/appearance/client_plugins_section.dart';
import 'package:dsh_app/ui/shell/drawer/agent_session_list.dart';
import 'package:dsh_app/ui/shell/drawer/session_tile.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:dsh_client/dsh_client.dart' show AgentSessionSummary;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../shell/golden_harness.dart' show FakeSettings;

const manifest = {
  'apiVersion': 1,
  'id': 'juniper-2',
  'name': 'Juniper',
  'theme': {
    'base': 'tide',
    'colors': {
      'accent': '#159380',
      'text': '#f0f0f0',
      'background': '#141821',
      'muted': '#bbbbbb',
      'border': '#677788',
      'success': '#00b300',
      'error': '#e53a21',
      'h1': '#eac123',
      'bold': '#dabc23',
      'code': '#33ddbb',
      'link': '#82deea',
      'path': '#45dcca',
      'image': '#ad65f4',
      'h6': 'not a color',
    },
  },
  'icons': {
    'agents': {'acp:xyz': '★', 'codex': '△', 'bad': '\u001b'},
    'code': {
      'BASH': {'glyph': '⚡', 'color': '#ff6677'},
    },
    'sessions': {'active': 'ⓐ', 'running': 'ⓡ', 'idle': 'ⓘ'},
  },
  'markdown': {
    'fences': {'csv': 'table', 'py3': 'code:python', 'unsafe': 'javascript', 'bad': 'code: a'},
  },
  'harness': {'command': 'never-copy'},
};

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('closing settings during a theme load retires the pending state update', () async {
    final container = ProviderContainer();
    container.read(appearanceProvider);
    container.dispose();
    await Future<void>.delayed(Duration.zero);
  });

  group('Local manifest store', () {
    late Directory sandbox;
    late Directory parent;
    late ClientPluginStore store;

    setUp(() async {
      sandbox = await Directory.systemTemp.createTemp('pua-client-test');
      parent = Directory('${sandbox.path}/.pua');
      store = ClientPluginStore(() async => parent);
    });
    tearDown(() => sandbox.delete(recursive: true));

    test('only active dependencies contribute and capabilities must match the manifest', () async {
      String pack(String id, List<String> dependencies) =>
          jsonEncode({...manifest, 'id': id, 'dependencies': dependencies});
      await store.install(pack('child', ['root']));
      await store.install(pack('a', ['b']));
      await store.install(pack('b', ['a']));
      expect((await store.load()).installed, isEmpty);
      await store.install(pack('root', []));
      final plugins = await store.load();
      expect(plugins.installed.keys, ['root', 'child']);
      expect(plugins.pending.keys, ['a', 'b']);
      expect(plugins.removable, containsAll(plugins.pending.keys));
      await store.remove(plugins.pending['b']!);
      expect((await store.load()).pending.keys, ['a']);
      expect(
        ClientPlugin.parse({
          ...manifest,
          'capabilities': ['icons'],
        }),
        isNull,
      );
      await store.remove(plugins.installed['root']!);
      expect((await store.load()).installed, isEmpty);
    });

    Future<File> write(String folder, String source) async {
      final file = File('${parent.path}/plugins/$folder/plugin.json');
      await file.create(recursive: true);
      return file.writeAsString(source);
    }

    test('v1 import saves only supported data and never replaces an installed ID', () async {
      expect((await store.load()).installed, isEmpty);
      final plugin = await store.install(jsonEncode(manifest));
      final file = Directory('${parent.path}/plugins').listSync().single;
      final source = await File('${file.path}/plugin.json').readAsString();
      expect(source, isNot(contains('harness')));
      expect(source, isNot(contains('never-copy')));
      expect(plugin.colors, isNot(contains('h6')));
      expect(plugin.agents, isNot(contains('bad')));
      expect(plugin.code['bash'], (glyph: '⚡', color: const Color(0xffff6677)));
      expect((await store.load()).fences, {'csv': 'table', 'py3': 'code:python'});
      await store.setFencesEnabled(plugin.id, false);
      expect((await store.load()).fences, isEmpty);
      await store.setFencesEnabled(plugin.id, true);
      expect((await store.load()).fences, plugin.fences);
      await expectLater(store.install(source), throwsA(ClientPluginProblem.duplicate));
    });

    test('receipts survive restart, remove only the imported file and permit an updated import', () async {
      final plugin = await store.install(jsonEncode(manifest));
      final folder = Directory('${parent.path}/plugins').listSync().single;
      final keep = await File('${folder.path}/notes.txt').writeAsString('keep');
      await store.setFencesEnabled(plugin.id, false);
      final restarted = ClientPluginStore(() async => parent);
      final catalog = await restarted.load();
      expect(catalog.removable, {plugin.id});
      await restarted.remove(catalog.installed[plugin.id]!);
      expect(await keep.readAsString(), 'keep');
      expect(await File('${folder.path}/plugin.json').exists(), isFalse);
      expect((await store.load()).disabledFences, isEmpty);
      final update = await store.install(jsonEncode({...manifest, 'name': 'New Juniper'}));
      expect((await store.load()).installed[plugin.id]?.name, 'New Juniper');
      await expectLater(store.remove(plugin), throwsA(ClientPluginProblem.changed));
      await store.remove(update);
      expect(Directory('${parent.path}/plugins').listSync().single.path, folder.path);
    });

    test('never removes a manual copy, moved import, duplicate or modified manifest', () async {
      final plugin = await store.install(jsonEncode(manifest));
      final folder = Directory('${parent.path}/plugins').listSync().single;
      final file = File('${folder.path}/plugin.json');
      final original = await file.readAsString();
      final copy = await write('manual', original);
      expect((await store.load()).removable, isEmpty);
      await expectLater(store.remove(plugin), throwsA(ClientPluginProblem.changed));
      await copy.delete();
      await file.writeAsString('$original\n');
      expect((await store.load()).removable, isEmpty);
      await expectLater(store.remove(plugin), throwsA(ClientPluginProblem.changed));
      expect(await file.readAsString(), '$original\n');
      await file.writeAsString(original);
      await file.rename(copy.path);
      final catalog = await store.load();
      expect(catalog.installed.keys, [plugin.id]);
      expect(catalog.removable, isEmpty);
      await expectLater(store.remove(plugin), throwsA(ClientPluginProblem.changed));
      expect(await copy.readAsString(), original);
    });

    test('rechecks linked files and directories at removal time', () async {
      final plugin = await store.install(jsonEncode(manifest));
      final folder = Directory('${parent.path}/plugins').listSync().single as Directory;
      final file = File('${folder.path}/plugin.json');
      final original = await file.readAsString();
      final outside = await file.rename('${sandbox.path}/plugin.json');
      final link = await Link(file.path).create(outside.path);
      await expectLater(store.remove(plugin), throwsA(ClientPluginProblem.changed));
      await link.delete();
      await folder.delete();
      await Link(folder.path).create(sandbox.path);
      await expectLater(store.remove(plugin), throwsA(ClientPluginProblem.changed));
      expect(await outside.readAsString(), original);
    });

    test('removal clears only matching selections and refreshes active renderer definitions', () async {
      final plugin = await store.install(jsonEncode(manifest));
      final other = await store.install(jsonEncode({...manifest, 'id': 'other', 'markdown': {}}));
      final container = ProviderContainer(overrides: [clientPluginStoreProvider.overrideWithValue(store)]);
      addTearDown(container.dispose);
      final controller = container.read(appearanceProvider.notifier);
      await controller.selectThemePack(plugin.themeId);
      await controller.selectIconPlugin(other.id);
      await container.read(clientPluginCatalogProvider.future);
      expect(container.read(clientPluginsProvider).fences['csv'], 'table');
      await controller.removeClientPlugin(plugin);
      await container.read(clientPluginCatalogProvider.future);
      expect(container.read(clientPluginsProvider).fences, isEmpty);
      expect(container.read(appearanceProvider).themePackId, isNull);
      expect(container.read(appearanceProvider).iconPluginId, other.id);
      await controller.removeClientPlugin(other);
      expect(container.read(appearanceProvider).iconPluginId, isNull);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.containsKey('appearance.theme_pack'), isFalse);
      expect(prefs.containsKey('appearance.icon_plugin'), isFalse);
    });

    test('renderers survive import, resolve across plugins and only dispatch to built-in targets', () async {
      const renderer = {
        'target': 'table',
        'split': '=',
        'header': 'Metric\tValue',
        'line': '\$1\t\$2',
        'footer': r'$$ $0',
      };
      String source(String id, Map<String, Object> markdown) =>
          jsonEncode({'apiVersion': 1, 'id': id, 'name': id, 'markdown': markdown});
      await store.install(
        source('aliases', {
          'fences': {'BenchLog': 'render:bench', 'bad': 'render:missing', 'loop': 'render:loop'},
        }),
      );
      expect((await store.load()).fences, isEmpty);
      await store.install(
        source('renderer', {
          'renderers': {
            'bench': {...renderer, 'command': 'unsafe'},
            'bad-name!': renderer,
            'loop': {...renderer, 'target': 'render:loop'},
            'empty': {...renderer, 'line': ''},
            'split': {...renderer, 'split': ''},
            'header': {...renderer, 'header': 4},
            'footer': {...renderer, 'footer': false},
            'alias': {...renderer, 'target': 'code:'},
            'unsafe': {...renderer, 'target': 'html'},
            'py': {'target': 'code:python', 'line': r'$0'},
          },
        }),
      );
      final plugins = await store.load();
      expect(plugins.renderers.keys, unorderedEquals(['bench', 'py']));
      expect(plugins.renderers['bench'], renderer);
      expect(plugins.fences, {'benchlog': 'render:bench'});
      await store.setFencesEnabled('renderer', false);
      expect((await store.load()).fences, isEmpty);
    });

    test('both duplicate IDs are ignored and malformed siblings do not stop discovery', () async {
      await write('first', jsonEncode(manifest));
      await write('other', jsonEncode(manifest));
      await write('broken', '{');
      await write('valid', jsonEncode({...manifest, 'id': 'independent'}));
      final container = ProviderContainer(overrides: [clientPluginStoreProvider.overrideWithValue(store)]);
      addTearDown(container.dispose);
      expect(container.read(clientPluginsProvider).fences, isEmpty);
      await container.read(clientPluginCatalogProvider.future);
      final plugins = container.read(clientPluginsProvider);
      expect(plugins.installed.keys, ['independent']);
      expect(plugins.fences['csv'], 'table');
      await expectLater(store.install(jsonEncode(manifest)), throwsA(ClientPluginProblem.duplicate));
    });

    test('rejects reserved, malformed and escaping identities before storage', () async {
      for (final id in ['night', 'tide', 'terminal', 'plain', 'A', '0bad', '../outside', 'a/b', 'foo\n']) {
        await expectLater(store.install(jsonEncode({...manifest, 'id': id})), throwsA(ClientPluginProblem.invalid));
      }
      for (final invalid in [
        {'apiVersion': 2},
        {'name': ' '},
        {'name': 2},
      ]) {
        expect(ClientPlugin.parse({...manifest, ...invalid}), isNull);
      }
      expect(await parent.exists(), isFalse);
    });

    test('refuses linked roots, skips linked folders and files and never writes through them', () async {
      final outside = await sandbox.createTemp('outside');
      final target = await File('${outside.path}/plugin.json').writeAsString(jsonEncode(manifest));
      final link = await Link(parent.path).create(outside.path);
      await expectLater(store.install(jsonEncode(manifest)), throwsA(isA<FileSystemException>()));
      await link.delete();
      await parent.create();
      final root = await Link('${parent.path}/plugins').create(outside.path);
      await expectLater(store.install(jsonEncode(manifest)), throwsA(isA<FileSystemException>()));
      await root.delete();
      await Directory(root.path).create();
      await Link('${root.path}/juniper-2').create(outside.path);
      await Link('${root.path}/linked/plugin.json').create(target.path, recursive: true);
      expect((await store.load()).installed, isEmpty);
      await store.install(jsonEncode(manifest));
      expect(await target.readAsString(), jsonEncode(manifest));
      expect(outside.listSync(), hasLength(1));
    });
  });

  testWidgets('importing from the picker updates local contributions and Markdown can be disabled', (tester) async {
    final store = _PickerStore();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          clientPluginStoreProvider.overrideWithValue(store),
          clientPluginPickerProvider.overrideWithValue(() async => jsonEncode(manifest)),
        ],
        child: MaterialApp(
          theme: buildLightTheme(),
          home: const Scaffold(body: ClientPluginsSection()),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Juniper'), findsNothing);
    await tester.tap(find.textContaining('plugin.json'));
    await tester.pumpAndSettle();
    expect(find.text('Juniper'), findsOneWidget);
    expect(find.byType(FilterChip), findsNWidgets(3));
    final toggle = find.byKey(const ValueKey('client-markdown-juniper-2'));
    expect(tester.widget<FilterChip>(toggle).selected, isTrue);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(tester.widget<FilterChip>(toggle).selected, isFalse);
  });

  testWidgets('refresh discovers manual packs, only imports have a confirmed removal action', (tester) async {
    final store = _PickerStore();
    final plugin = await store.install(jsonEncode(manifest));
    await tester.pumpWidget(
      ProviderScope(
        overrides: [clientPluginStoreProvider.overrideWithValue(store)],
        child: MaterialApp(
          theme: buildLightTheme(),
          home: const Scaffold(body: SingleChildScrollView(child: ClientPluginsSection())),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final manual = ClientPlugin.parse({...manifest, 'id': 'manual', 'name': 'Manual'})!;
    store.installed[manual.id] = manual;
    expect(find.text('Manual'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('client-plugins-refresh')));
    await tester.pumpAndSettle();
    expect(find.text('Manual'), findsOneWidget);
    expect(find.byKey(const ValueKey('client-remove-manual')), findsNothing);
    final remove = find.byKey(ValueKey('client-remove-${plugin.id}'));
    await tester.tap(remove);
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    await tester.tap(find.descendant(of: find.byType(AlertDialog), matching: find.byType(TextButton)).first);
    await tester.pumpAndSettle();
    expect(find.text('Juniper'), findsOneWidget);
    await tester.tap(remove);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('client-remove-confirm')));
    await tester.pumpAndSettle();
    expect(find.text('Juniper'), findsNothing);
    expect(find.text('Manual'), findsOneWidget);
  });

  testWidgets('theme and icons select independently, update live and persist', (tester) async {
    final plugin = ClientPlugin.parse(manifest)!;
    final plugins = ClientPlugins(installed: {plugin.id: plugin}, fences: plugin.fences);
    ProviderContainer container() {
      final c = ProviderContainer(
        overrides: [
          clientPluginCatalogProvider.overrideWith((ref) async => plugins),
          settingsProvider.overrideWith(() => FakeSettings(const AppSettings(loaded: true))),
        ],
      );
      addTearDown(c.dispose);
      return c;
    }

    final c = container();
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: c,
        child: const DshApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: Column(
                children: [
                  ClientPluginsSection(),
                  AgentMark(id: 'acp:xyz', label: 'XYZ'),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    ThemeData theme() => Theme.of(tester.element(find.byType(AgentMark)));
    Future<void> toggle(String group) async {
      await tester.tap(find.byKey(ValueKey('client-$group-juniper-2')));
      await tester.pumpAndSettle();
    }

    expect(find.text('★'), findsNothing);
    await toggle('icons');
    expect(find.text('★'), findsOneWidget);
    expect(theme().colorScheme.primary, AppAccent.mist.seed);
    await toggle('theme');
    expect(theme().colorScheme.primary, plugin.colors['accent']);
    expect(theme().colorScheme.surface, plugin.colors['background']);
    expect(theme().brightness, Brightness.dark);
    expect(theme().extension<DshColors>()!.success, plugin.colors['success']);
    expect(theme().extension<DshSurfaces>()!.backdropTop, plugin.colors['background']);
    final restored = container();
    restored.read(appearanceProvider);
    await restored.read(clientPluginCatalogProvider.future);
    await tester.pump();
    expect(restored.read(activeClientStyleProvider).icons, plugin);
    expect(restored.read(activeClientStyleProvider).theme, plugin);
    await toggle('theme');
    expect(theme().colorScheme.primary, AppAccent.mist.seed);
    expect(find.text('★'), findsOneWidget);
    await toggle('icons');
    expect(find.text('★'), findsNothing);
  });

  testWidgets('Markdown, code header, agent and both session lists use selected contributions', (tester) async {
    final plugin = ClientPlugin.parse(manifest)!;
    debugDesktop = defaultTargetPlatform == TargetPlatform.linux;
    addTearDown(() => debugDesktop = false);
    final style = ClientStyle(theme: plugin, icons: plugin);
    await tester.pumpWidget(
      MaterialApp(
        theme: buildDarkTheme(clientStyle: style),
        home: Scaffold(
          body: SingleChildScrollView(
            child: Column(
              children: [
                const AgentGlyph(id: 'codex', label: 'Codex'),
                SessionTile(title: 'Active', running: true, current: true, onTap: () {}, onLongPress: null),
                SessionTile(title: 'Idle', running: false, current: false, onTap: () {}, onLongPress: null),
                AgentSessionTile(
                  row: (
                    session: const AgentSessionSummary(id: '1', title: 'Working', cwd: '/'),
                    current: false,
                    running: true,
                  ),
                  onTap: () {},
                ),
                const MarkdownBody(
                  text: '# Heading\n\n**Strong** [Web](https://example.org) [File](/user/a.txt)\n\n```bash\nls\n```',
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    for (final glyph in ['△', 'ⓡ', 'ⓘ', 'ⓐ', '⚡']) {
      expect(find.text(glyph), findsOneWidget);
    }
    expect(tester.widget<Text>(find.text('⚡')).style?.color, plugin.code['bash']!.color);
    final colors = <String, Color?>{};
    for (final widget in tester.widgetList<RichText>(find.byWidgetPredicate((w) => w is RichText))) {
      widget.text.visitChildren((span) {
        if (span is TextSpan && span.text != null) colors[span.text!.trim()] = span.style?.color;
        return true;
      });
    }
    for (final e in {'Heading': 'h1', 'Strong': 'bold', 'Web': 'link', 'File': 'path'}.entries) {
      expect(colors[e.key], plugin.colors[e.value], reason: e.key);
    }
  }, variant: const TargetPlatformVariant({TargetPlatform.android, TargetPlatform.linux}));
}

class _PickerStore implements ClientPluginStore {
  final installed = <String, ClientPlugin>{};
  final imported = <String>{};
  final disabled = <String>{};

  @override
  Future<ClientPlugin> install(String source) async {
    final plugin = ClientPlugin.parse(jsonDecode(source))!;
    imported.add(plugin.id);
    return installed[plugin.id] = plugin;
  }

  @override
  Future<ClientPlugins> load() async =>
      ClientPlugins(installed: Map.of(installed), removable: Set.of(imported), disabledFences: Set.of(disabled));

  @override
  Future<void> remove(ClientPlugin plugin) async {
    installed.remove(plugin.id);
    imported.remove(plugin.id);
    disabled.remove(plugin.id);
  }

  @override
  Future<void> setFencesEnabled(String id, bool enabled) async {
    enabled ? disabled.remove(id) : disabled.add(id);
  }
}
