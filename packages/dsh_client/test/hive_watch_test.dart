import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dsh_client/dsh_client.dart';
import 'package:dsh_client/src/hive/node.dart';
import 'package:test/test.dart';

class _Socket extends StreamView<dynamic> implements WebSocket {
  _Socket(_Host host) : this._(host, StreamController<dynamic>());
  _Socket._(this.host, this.incoming) : super(incoming.stream);

  final _Host host;
  final StreamController<dynamic> incoming;
  HiveLink? link;

  void send(Object? message) {
    if (!incoming.isClosed) incoming.add(jsonEncode(message));
  }

  @override
  void add(dynamic data) {
    final message = jsonDecode(data as String);
    if (message is List<Object?>) return link!.receive(message);
    final request = message as Map<String, Object?>;
    void answer(Object? result) => send({'id': request['id'], 'ok': true, 'result': result});
    if (request['op'] == 'link') {
      answer({'v': 1, 'node': host.node.id});
      link = host.node.link(request['node']! as String, send);
    } else {
      host.asked.add(request);
      answer(host.replies[request['op']] ?? {'room': 'r2'});
    }
  }

  @override
  Future<void> close([int? code, String? reason]) async {
    link?.down();
    unawaited(incoming.close());
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Host {
  var node = HiveNode('host-1');
  final asked = <Map<String, Object?>>[];
  final replies = <Object?, Object?>{};
  _Socket? socket;

  void here(
    bool busy, {
    List<Map<String, Object?>>? asks,
    Map<String, Object?>? files,
    String? mode,
    bool syntheticBypass = false,
  }) => node.append(
    'hive',
    {
      'here': {
        'id': 'pc',
        'name': 'study',
        'files': ?files,
        'agents': [
          {'id': 'codex', 'label': 'Codex', 'state': busy ? 'Working' : 'Ready'},
        ],
        'sessions': [
          {
            'key': 'codex/1',
            'agent': 'codex',
            'label': 'Codex',
            'cwd': '/w',
            'busy': busy,
            'room': 'r1',
            'seat': 'codex',
            'mode': ?mode,
            if (syntheticBypass) 'syntheticBypass': true,
            if (asks != null) ...{'waiting': true, 'asks': asks},
          },
        ],
      },
    },
    {'k': 'here', 'x': 'here'},
  );
}

void main() {
  late _Host host;
  late HiveWatch watch;
  setUp(() {
    host = _Host();
    watch = HiveWatch(AgentChannel(() async => host.socket = _Socket(host)));
  });
  tearDown(() => watch.dispose());

  Future<HiveHostView> until(bool Function(HiveHostView) test) async =>
      test(watch.view) ? watch.view : await watch.changes.firstWhere(test).timeout(const Duration(seconds: 5));

  test('live status updates', () async {
    host.here(false);
    expect(await watch.start(), isTrue);
    final view = await until((v) => v.sessions.isNotEmpty);
    expect(view.sessions.single.busy, isFalse);
    expect(view.states['codex'], 'Ready');
    host.here(true);
    final working = await until((v) => v.sessions.single.busy);
    expect(working.states['codex'], 'Working');
  });
  test(
    'discovers reachable mesh neighbours behind the linked Host, follows live updates, and cleans up on disconnect',
    () async {
      void Function() linkNodes(HiveNode a, HiveNode b) {
        var up = true;
        late HiveLink linkA;
        late HiveLink linkB;
        void forward(HiveLink Function() target, List<Object?> frame) {
          final wire = jsonDecode(jsonEncode(frame)) as List<Object?>;
          scheduleMicrotask(() {
            if (up) target().receive(wire);
          });
        }

        linkA = a.link(b.id, (frame) => forward(() => linkB, frame));
        linkB = b.link(a.id, (frame) => forward(() => linkA, frame));
        return () {
          up = false;
          linkA.down();
          linkB.down();
        };
      }

      void publishPhone(HiveNode node, {required bool busy}) {
        node.append(
          'hive',
          {
            'here': {
              'id': 'phone-1',
              'name': 'Pixel',
              'phone': true,
              'agents': [
                {'id': 'dsh', 'label': 'DSH'},
              ],
              'sessions': [
                {
                  'key': 'dsh/1',
                  'agent': 'dsh',
                  'label': 'DSH',
                  'cwd': '/phone',
                  'busy': busy,
                  'room': 'r-cross',
                  'seat': 'dsh',
                },
              ],
            },
          },
          {'k': 'here', 'x': 'here'},
        );
      }

      host.here(false);
      final phoneBridge = HiveNode('phone-bridge-1');
      publishPhone(phoneBridge, busy: false);
      phoneBridge.append('s/dsh/1', {'type': 'user.message', 'text': 'private'});

      final relayAllowed = RegExp(r'^[^/]+/(hive$|talk$|t/|to/)');
      final phoneRelay = HiveNode('phone-relay-1', may: (_, feed) => relayAllowed.hasMatch(feed));
      final cutBridge = linkNodes(phoneBridge, phoneRelay);
      final cutDesktop = linkNodes(phoneRelay, host.node);

      expect(await watch.start(), isTrue);
      var view = await until((v) => v.neighbours.length == 1);
      final phone = view.neighbours.single;
      expect((phone.id, phone.name, phone.isPhone), ('phone-1', 'Pixel', true));
      expect(phone.agents.single, (id: 'dsh', label: 'DSH'));
      expect(phone.sessions.single.busy, isFalse);
      publishPhone(phoneBridge, busy: true);
      view = await until((v) => v.neighbours.length == 1 && v.neighbours.single.sessions.single.busy);
      expect(view.neighbours.single.sessions.single.busy, isTrue);

      cutDesktop();
      cutBridge();
      view = await until((v) => v.neighbours.isEmpty);
      expect(view.neighbours, isEmpty);

      final phoneBridge2 = HiveNode('phone-bridge-2');
      publishPhone(phoneBridge2, busy: false);
      final phoneRelay2 = HiveNode('phone-relay-2', may: (_, feed) => relayAllowed.hasMatch(feed));
      final cut2a = linkNodes(phoneBridge2, phoneRelay2);
      final cut2b = linkNodes(phoneRelay2, host.node);
      addTearDown(() {
        cut2b();
        cut2a();
      });
      view = await until((v) => v.neighbours.length == 1 && v.neighbours.single.id == 'phone-1');
      expect(view.neighbours.single.sessions.single.busy, isFalse);
    },
  );

  test('shared HiveNode only surfaces neighbours routed behind each watch\'s own Host', () async {
    void linkNodes(HiveNode a, HiveNode b) {
      late HiveLink linkA;
      late HiveLink linkB;
      void forward(HiveLink Function() target, List<Object?> frame) {
        final wire = jsonDecode(jsonEncode(frame)) as List<Object?>;
        scheduleMicrotask(() => target().receive(wire));
      }

      linkA = a.link(b.id, (frame) => forward(() => linkB, frame));
      linkB = b.link(a.id, (frame) => forward(() => linkA, frame));
    }

    final shared = HiveNode('app-shared', may: (_, feed) => RegExp(r'^[^/]+/(hive$|talk$|t/|to/)').hasMatch(feed));
    final hostA = _Host()..node = HiveNode('node-a');
    hostA.node.append(
      'hive',
      {
        'here': {'id': 'host-a', 'name': 'A', 'agents': <Object?>[], 'sessions': <Object?>[]},
      },
      {'k': 'here', 'x': 'here'},
    );
    final hostB = _Host()..node = HiveNode('node-b');
    hostB.node.append(
      'hive',
      {
        'here': {'id': 'host-b', 'name': 'B', 'agents': <Object?>[], 'sessions': <Object?>[]},
      },
      {'k': 'here', 'x': 'here'},
    );
    final hostC = HiveNode('node-c');
    hostC.append(
      'hive',
      {
        'here': {'id': 'host-c', 'name': 'C', 'agents': <Object?>[], 'sessions': <Object?>[]},
      },
      {'k': 'here', 'x': 'here'},
    );
    linkNodes(hostB.node, hostC);

    final watchA = HiveWatch(AgentChannel(() async => hostA.socket = _Socket(hostA), node: shared));
    final watchB = HiveWatch(AgentChannel(() async => hostB.socket = _Socket(hostB), node: shared));
    addTearDown(() async {
      await watchA.dispose();
      await watchB.dispose();
    });

    await watchA.start();
    await watchB.start();
    final viewB = await (watchB.view.neighbours.isNotEmpty
        ? Future.value(watchB.view)
        : watchB.changes.firstWhere((v) => v.neighbours.length == 1).timeout(const Duration(seconds: 5)));
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(viewB.neighbours.map((n) => n.id), ['host-c']);
    expect(watchA.view.neighbours, isEmpty);
  });
}
