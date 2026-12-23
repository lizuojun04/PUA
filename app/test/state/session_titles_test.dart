import 'dart:async';

import 'package:dsh_app/state/bots_state.dart';
import 'package:dsh_app/state/connection_state.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:dsh_app/state/read_list_identity.dart';
import 'package:dsh_app/state/sessions_state.dart';
import 'package:dsh_app/state/workspaces_state.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../plugins/support/fake_plugin_host.dart';

class _Host extends ActiveHostController {
  _Host(this.id);
  final String id;
  @override
  HostRef build() => HostRef.ssh(id);
}

class _Workspaces extends WorkspacesController {
  @override
  WorkspacesState build() => const WorkspacesState(status: WorkspacesStatus.ready);
}

class _WorkspacePrefs extends WorkspacePrefsController {
  @override
  WorkspacePrefs build() => const WorkspacePrefs(loaded: true);
}

Map<String, Object?> _row(String id, {String? title, bool cold = false, int updatedAt = 1793000000000}) => {
  'sessionId': id,
  'updatedAt': updatedAt,
  'running': false,
  'blank': false,
  'agentAvailable': !cold,
  if (!cold)
    'projections': {
      'kind': 'sequenced',
      'asOfSeq': 7,
      'values': {'title': title},
    },
};

Map<String, Object?> _folded({String? title, bool blank = false}) => {
  'kind': 'sequenced',
  'asOfSeq': 12,
  'values': {
    'title': title,
    'sessionListMetadata': {'blank': blank},
  },
};

class _SshHost {
  _SshHost([this.id = 'studio']) {
    carrier.handlers['session/list'] = (_) {
      final reply = {'items': rows};
      if (holdLists) {
        final held = Completer<Object?>();
        lists.add(held);
        return held.future;
      }
      return reply;
    };
    carrier.handlers['session/projections'] = (args) {
      final id = (args['request'] as Map)['sessionId'] as String;
      reads.add(id);
      if (failReads.isNotEmpty) throw failReads.removeAt(0);
      if (holdReads) {
        final held = Completer<Object?>();
        heldReads.add((id, held));
        return held.future;
      }
      return folded[id];
    };
    client = DshClient.withCarrier(carrier);
  }

  final String id;
  final carrier = FakePluginCarrier();
  late final DshClient client;
  List<Map<String, Object?>> rows = [];
  final folded = <String, Object?>{};
  final reads = <String>[];

  final failReads = <Object>[];

  bool holdLists = false;
  final lists = <Completer<Object?>>[];
  bool holdReads = false;
  final heldReads = <(String, Completer<Object?>)>[];

  int get listCalls => carrier.argsOf('session/list').length;

  Iterable<String> get opened => carrier.calls
      .map((c) => c.$1)
      .where((e) => e == 'session/follow' || e == 'session/create' || e == 'session/prompt');
}

var _clock = DateTime(2026, 10, 30, 9);

ProviderContainer _container(_SshHost host) => ProviderContainer(
  overrides: [
    sessionTitleClockProvider.overrideWithValue(() => _clock),
    activeHostProvider.overrideWith(() => _Host(host.id)),
    activeConnectionProvider.overrideWithValue(
      AsyncData(HostConnection(client: host.client, isLocal: false, kind: HostKind.ssh, hostId: host.id)),
    ),
    readListIdentityProvider.overrideWithValue(ReadListIdentity.of(['ssh-a'])),
    workspacesProvider.overrideWith(_Workspaces.new),
    workspacePrefsProvider.overrideWith(_WorkspacePrefs.new),
    dsBotOwnedSessionsProvider.overrideWithValue(const {}),
  ],
);

Future<void> _settle() async {
  for (var i = 0; i < 5; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

Map<String, String?> _titles(ProviderContainer c) => {
  for (final s in c.read(sessionsProvider).value!) s.sessionId: s.title,
};

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  late _SshHost host;
  late ProviderContainer c;
  setUp(() {
    _clock = DateTime(2026, 10, 30, 9);
    host = _SshHost();
    c = ProviderContainer(overrides: const []);
  });
  tearDown(() async {
    c.dispose();
    await host.client.close();
  });

  ProviderContainer start() {
    c.dispose();
    return c = _container(host);
  }

  test('a conversation another DSH process wrote gets its title read, without being opened', () async {
    host.rows = [_row('own', title: 'Release notes'), _row('desktop', cold: true)];
    host.folded['desktop'] = _folded(title: 'Plan the garden party');
    start();
    await c.read(sessionsProvider.future);
    await _settle();
    expect(_titles(c), {'own': 'Release notes', 'desktop': 'Plan the garden party'});
    expect(host.reads, ['desktop']);
    expect(host.opened, isEmpty);
    expect(c.read(sessionsProvider.notifier).allSessions.map((s) => s.title), contains('Plan the garden party'));
  });

  test('each row is read once, again only when it changed', () async {
    host.rows = [_row('desktop', cold: true)];
    host.folded['desktop'] = _folded(title: 'Plan the garden party');
    start();
    await c.read(sessionsProvider.future);
    await _settle();
    await c.read(sessionsProvider.notifier).refresh();
    await _settle();
    expect(host.reads, ['desktop']);
    host.rows = [_row('desktop', cold: true, updatedAt: 1793000050000)];
    host.folded['desktop'] = _folded(title: 'Garden party, Saturday 3 pm');
    host.holdReads = true;
    await c.read(sessionsProvider.notifier).refresh();
    expect(_titles(c), {'desktop': 'Plan the garden party'});
    host.heldReads.single.$2.complete(host.folded['desktop']);
    await _settle();
    expect(host.reads, ['desktop', 'desktop']);
    expect(_titles(c), {'desktop': 'Garden party, Saturday 3 pm'});
  });

  test('a cold conversation that turns out blank (a TUI that opened and left) stays out of the list', () async {
    host.rows = [_row('own', title: 'Release notes'), _row('tui', cold: true)];
    host.folded['tui'] = _folded(blank: true);
    start();
    await c.read(sessionsProvider.future);
    await _settle();
    expect(_titles(c).keys, ['own']);
  });

  test('a conversation that really has no title yet is read once and stays untitled', () async {
    host.rows = [_row('image-only', cold: true)];
    host.folded['image-only'] = _folded();
    start();
    await c.read(sessionsProvider.future);
    await _settle();
    await c.read(sessionsProvider.notifier).refresh();
    await _settle();
    expect(_titles(c), {'image-only': null});
    expect(host.reads, ['image-only']);
  });

  test('a Host that can\'t read titles this way isn\'t asked again, and the list stands as served', () async {
    host.carrier.handlers.remove('session/projections');
    host.rows = [for (var i = 0; i < 6; i++) _row('s$i', cold: true, updatedAt: 1793000000000 - i)];
    start();
    await c.read(sessionsProvider.future);
    await _settle();
    final first = host.carrier.argsOf('session/projections').length;
    expect(first, lessThanOrEqualTo(SessionsController.titleReadsAtOnce));
    host.rows = [_row('s0', cold: true, updatedAt: 1793000090000), _row('c', cold: true)];
    await c.read(sessionsProvider.notifier).refresh();
    await _settle();
    expect(host.carrier.argsOf('session/projections'), hasLength(first));
    expect(_titles(c), {'s0': null, 'c': null});
  });

  test('a read the connection dropped is asked again by the next list', () async {
    host.rows = [_row('desktop', cold: true)];
    host.holdReads = true;
    start();
    await c.read(sessionsProvider.future);
    await _settle();
    host.heldReads.single.$2.completeError(const DshCarrierLostException('tunnel closed'));
    await _settle();
    host.holdReads = false;
    host.folded['desktop'] = _folded(title: 'Plan the garden party');
    await c.read(sessionsProvider.notifier).refresh();
    await _settle();
    expect(_titles(c), {'desktop': 'Plan the garden party'});
  });

  group('a read that failed just then is asked again by the next list', () {
    for (final (name, failure) in [
      ('gateway/internal', const DshRemoteException('gateway/internal', 'EIO reading the conversation log')),
      ('HTTP 502', const DshHttpException(502, 'HTTP 502 from /api/rpc')),
    ]) {
      test(name, () async {
        host.rows = [_row('desktop', cold: true)];
        host.folded['desktop'] = _folded(title: 'Plan the garden party');
        host.failReads.add(failure);
        start();
        await c.read(sessionsProvider.future);
        await _settle();
        expect(_titles(c), {'desktop': null});
        await c.read(sessionsProvider.notifier).refresh();
        await _settle();
        expect(host.reads, ['desktop', 'desktop']);
        expect(_titles(c), {'desktop': 'Plan the garden party'});
      });
    }
  });

  test('a row that keeps failing is asked less and less often, at once when it changed', () async {
    host.rows = [_row('desktop', cold: true)];
    host.folded['desktop'] = _folded(title: 'Plan the garden party');
    const internal = DshRemoteException('gateway/internal', 'EIO reading the conversation log');
    host.failReads.addAll([internal, internal, internal]);
    start();
    await c.read(sessionsProvider.future);
    await _settle();
    Future<void> list() async {
      await c.read(sessionsProvider.notifier).refresh();
      await _settle();
    }

    await list();
    expect(host.reads, hasLength(2));
    await list();
    expect(host.reads, hasLength(2));
    _clock = _clock.add(SessionsController.titleRetryAfter);
    await list();
    expect(host.reads, hasLength(3));
    _clock = _clock.add(SessionsController.titleRetryAfter);
    await list();
    expect(host.reads, hasLength(3));
    host.rows = [_row('desktop', cold: true, updatedAt: 1793000050000)];
    await list();
    expect(host.reads, hasLength(4));
    expect(_titles(c), {'desktop': 'Plan the garden party'});
  });

  test('a title already read stays while reading the changed row fails just then', () async {
    host.rows = [_row('desktop', cold: true)];
    host.folded['desktop'] = _folded(title: 'Plan the garden party');
    start();
    await c.read(sessionsProvider.future);
    await _settle();
    host.rows = [_row('desktop', cold: true, updatedAt: 1793000050000)];
    host.folded['desktop'] = _folded(title: 'Garden party, Saturday 3 pm');
    host.failReads.add(const DshRemoteException('gateway/internal', 'EIO reading the conversation log'));
    await c.read(sessionsProvider.notifier).refresh();
    await _settle();
    expect(_titles(c), {'desktop': 'Plan the garden party'});
    await c.read(sessionsProvider.notifier).refresh();
    await _settle();
    expect(host.reads, ['desktop', 'desktop', 'desktop']);
    expect(_titles(c), {'desktop': 'Garden party, Saturday 3 pm'});
  });

  test('newest first, two at a time, a bounded number per list', () async {
    const many = SessionsController.titleReadsPerList + 5;
    host.rows = [for (var i = 0; i < many; i++) _row('s$i', cold: true, updatedAt: 1793000000000 - i * 1000)];
    host.holdReads = true;
    start();
    await c.read(sessionsProvider.future);
    await _settle();
    expect(host.reads, ['s0', 's1']);
    for (var done = 0; done < SessionsController.titleReadsPerList; done++) {
      final (id, held) = host.heldReads[done];
      expect(host.heldReads.length - done, lessThanOrEqualTo(SessionsController.titleReadsAtOnce));
      held.complete(_folded(title: 'Title $id'));
      await _settle();
    }
    expect(host.reads, hasLength(SessionsController.titleReadsPerList));
    expect(host.reads.first, 's0');
    host.holdReads = false;
    for (var i = SessionsController.titleReadsPerList; i < many; i++) {
      host.folded['s$i'] = _folded(title: 'Title s$i');
    }
    await c.read(sessionsProvider.notifier).refresh();
    await _settle();
    expect(host.reads, hasLength(many));
    expect(_titles(c).values.where((t) => t == null), isEmpty);
  });

  test('lists landing while titles are read share the two readers: two reads at a time in all', () async {
    const many = 2 * SessionsController.titleReadsPerList + 5;
    host.rows = [for (var i = 0; i < many; i++) _row('s$i', cold: true, updatedAt: 1793000000000 - i * 1000)];
    host.holdReads = true;
    start();
    await c.read(sessionsProvider.future);
    await _settle();
    expect(host.reads, ['s0', 's1']);
    int out() => host.heldReads.where((h) => !h.$2.isCompleted).length;
    await c.read(sessionsProvider.notifier).refresh();
    await _settle();
    await c.read(sessionsProvider.notifier).refresh();
    await _settle();
    expect(host.reads, ['s0', 's1']);
    for (var done = 0; done < host.heldReads.length; done++) {
      expect(out(), lessThanOrEqualTo(SessionsController.titleReadsAtOnce));
      final (id, held) = host.heldReads[done];
      held.complete(_folded(title: 'Title $id'));
      await _settle();
    }
    expect(out(), 0);
    expect(host.reads.toSet(), hasLength(host.reads.length));
    expect(host.reads.take(3), ['s0', 's1', 's2']);
    expect(_titles(c)['s2'], 'Title s2');
  });

  test('the connection going drops what it had queued; reads out land nowhere', () async {
    host.rows = [for (var i = 0; i < 6; i++) _row('s$i', cold: true, updatedAt: 1793000000000 - i * 1000)];
    host.holdReads = true;
    start();
    await c.read(sessionsProvider.future);
    await _settle();
    expect(host.reads, ['s0', 's1']);
    c.read(activeHostProvider.notifier).select(HostRef.ssh('laptop'));
    await c.read(sessionsProvider.future);
    for (final (id, held) in host.heldReads) {
      held.complete(_folded(title: 'Title $id'));
    }
    await _settle();
    expect(host.reads, ['s0', 's1']);
    host.holdReads = false;
    for (var i = 0; i < 6; i++) {
      host.folded['s$i'] = _folded(title: 'Title s$i');
    }
    c.read(activeHostProvider.notifier).select(HostRef.ssh(host.id));
    await c.read(sessionsProvider.future);
    await _settle();
    expect(host.reads.skip(2), ['s0', 's1', 's2', 's3', 's4', 's5']);
    expect(_titles(c).values, everyElement(startsWith('Title ')));
  });

  test('a refresh asked for while the first list is read reads once more after it', () async {
    host.holdLists = true;
    host.rows = [_row('old', title: 'Release notes')];
    start();
    final first = c.read(sessionsProvider.future);
    await _settle();
    expect(host.lists, hasLength(1));
    final refresh = c.read(sessionsProvider.notifier).refresh();
    final refreshAgain = c.read(sessionsProvider.notifier).refresh();
    host.lists.single.complete({
      'items': [_row('old', title: 'Release notes')],
    });
    await first;
    await _settle();
    expect(host.lists, hasLength(2));
    host.lists.last.complete({
      'items': [
        _row('old', title: 'Release notes'),
        _row('new', title: 'Plan the garden party', updatedAt: 1793000060000),
      ],
    });
    await Future.wait([refresh, refreshAgain]);
    expect(_titles(c), {'new': 'Plan the garden party', 'old': 'Release notes'});
    expect(host.listCalls, 2);
  });

  group('host events while the first list is read', () {
    Future<void> debounce() => Future<void>.delayed(const Duration(milliseconds: 500));

    Future<Future<List<SessionSummary>>> connect() async {
      host.holdLists = true;
      host.rows = [_row('old', title: 'Release notes')];
      start();
      final first = c.read(sessionsProvider.future);
      for (var i = 0; i < 20 && host.carrier.link == null; i++) {
        await _settle();
      }
      await _settle();
      expect(host.lists, hasLength(1));
      return first;
    }

    test('a conversation started meanwhile is read once more, title and all', () async {
      final first = await connect();
      host.carrier.link!.push({
        'type': 'emit',
        'event': 'api-session/status',
        'args': ['new', true],
      });
      await debounce();
      host.lists.single.complete({
        'items': [_row('old', title: 'Release notes')],
      });
      await first;
      await _settle();
      expect(host.lists, hasLength(2));
      host.lists.last.complete({
        'items': [
          _row('old', title: 'Release notes'),
          _row('new', title: 'Plan the garden party', updatedAt: 1793000060000),
        ],
      });
      await _settle();
      expect(_titles(c), {'new': 'Plan the garden party', 'old': 'Release notes'});
    });

    test('ready alone changes no conversation: no second read', () async {
      final first = await connect();
      await debounce();
      host.lists.single.complete({
        'items': [_row('old', title: 'Release notes')],
      });
      await first;
      await debounce();
      expect(host.lists, hasLength(1));
    });
  });

  test('switching hosts drops the titles read on the previous one', () async {
    host.rows = [_row('desktop', cold: true)];
    host.folded['desktop'] = _folded(title: 'Plan the garden party');
    start();
    await c.read(sessionsProvider.future);
    await _settle();
    expect(_titles(c), {'desktop': 'Plan the garden party'});
    final other = _SshHost('laptop')..rows = [_row('desktop', cold: true)];
    addTearDown(other.client.close);
    c.dispose();
    c = _container(other);
    await c.read(sessionsProvider.future);
    expect(_titles(c), {'desktop': null});
  });
}
