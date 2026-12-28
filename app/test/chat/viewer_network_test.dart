import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dsh_app/runtime/runtime_bridge.dart';
import 'package:dsh_app/runtime/runtime_state.dart';
import 'package:dsh_app/state/connection_state.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:dsh_app/state/viewer_network.dart';
import 'package:dsh_app/ui/chat/render/picture_companion.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _Phone extends LocalConnectionController {
  _Phone(this.local);
  final HostConnection? local;
  @override
  Future<HostConnection?> build() async => local;
}

class _Runtime extends LocalRuntimeController {
  _Runtime(this.phase);
  final RuntimePhase phase;
  @override
  LocalRuntimeState build() => LocalRuntimeState(loaded: true, status: RuntimeStatus(phase: phase));
}

class _Desktop extends RemoteConnectionController {
  _Desktop(this.local) : super(HostRef.thisComputer);
  final HostConnection local;
  @override
  Future<HostConnection> build() async => local;
}

Future<HttpServer> serve(void Function(HttpRequest) handle) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  server.listen(handle);
  addTearDown(() => server.close(force: true));
  return server;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;

  test('only an unconfigured phone can use Auto without its local daemon', () async {
    for (final phase in [RuntimePhase.notInstalled, RuntimePhase.starting, RuntimePhase.installed]) {
      final container = ProviderContainer.test(
        overrides: [
          localConnectionProvider.overrideWith(() => _Phone(null)),
          localRuntimeProvider.overrideWith(() => _Runtime(phase)),
        ],
      );
      final route = container.read(viewerNetworkProvider.future);
      if (phase == RuntimePhase.notInstalled) {
        expect(await route, isA<ViewerNetwork>());
      } else {
        await expectLater(route, throwsA(isA<DshTransportException>()));
      }
    }
  });

  test('Auto respects environment, HTTPS fallback, bypass rules and loopback', () {
    const proxy = 'http://127.0.0.1:7890';
    final route = ViewerNetwork.auto({
      'HTTP_PROXY': 'http://invalid.local',
      'http_proxy': proxy,
      'NO_PROXY': '.dev.test, *.example.org, files:8123, 192.0.2.3-192.0.2.7',
    });
    for (final host in [
      'dev.test',
      'a.dev.test',
      'cdn.example.org',
      'files:8123',
      'localhost',
      '127.0.0.1',
      '[::1]',
      '192.0.2.6',
    ]) {
      expect(route.proxyFor(Uri.parse('https://$host/image.png')), isNull, reason: host);
    }
    for (final host in ['notdev.test', 'example.org', 'files:8888', '192.0.2.8']) {
      expect(route.proxyFor(Uri.parse('https://$host/image.png')), Uri.parse(proxy), reason: host);
    }
    final url = Uri.parse('https://public.test/');
    expect(ViewerNetwork.auto({'ALL_PROXY': proxy}).proxyFor(url), Uri.parse(proxy));
    expect(ViewerNetwork.auto({'ALL_PROXY': 'socks5://localhost:1234'}).proxyFor(url), isNull);
    expect(ViewerNetwork.auto({'ALL_PROXY': proxy, 'no_proxy': '*'}).proxyFor(url), isNull);
    expect(const ViewerNetwork.direct().proxyFor(url), isNull);
  });

  for (final desktop in [false, true]) {
    test(
      '${desktop ? "desktop" : "phone"} downloads over the viewer proxy while viewing an SSH session and follows changes',
      () async {
        const url = 'http://public.invalid/test.png';
        final requests = <String>[];
        Future<String> proxy(int id) async {
          final server = await serve((req) {
            requests.add('$id ${req.method} ${req.uri}');
            expect(req.headers.value('authorization'), isNull);
            if (req.method == 'CONNECT') {
              req.response.statusCode = 403;
            } else if (req.uri.path == '/missing') {
              req.response.statusCode = 404;
            } else {
              req.response.add([id]);
            }
            req.response.close();
          });
          return 'http://127.0.0.1:${server.port}';
        }

        final first = await proxy(1), second = await proxy(2);
        var settings = {'mode': 'manual', 'httpProxy': first, 'httpsProxy': second};
        var revision = 1;
        late WebSocket watcher;
        void notify() => watcher.add(
          jsonEncode({
            'op': 'host-state',
            'boot': 'test',
            'network': {'revision': revision, 'mode': settings['mode']},
          }),
        );
        final host = await serve((req) async {
          final socket = await WebSocketTransformer.upgrade(req);
          await for (final data in socket) {
            final message = jsonDecode(data as String) as Map;
            if (message['op'] == 'host-watch') {
              watcher = socket;
              notify();
            } else {
              expect(message['op'], 'network');
              expect(message['action'], 'read');
            }
            socket.add(
              jsonEncode({
                'id': message['id'],
                'ok': true,
                'result': {'settings': settings},
              }),
            );
          }
        });
        final client = DshClient(DshConnection(Uri.parse('http://127.0.0.1:${host.port}')));
        addTearDown(client.close);
        final local = HostConnection(client: client, isLocal: !desktop);
        final container = ProviderContainer.test(
          overrides: [
            activeConnectionProvider.overrideWith((ref) => throw StateError('Never query the selected SSH host')),
            if (desktop) ...[
              thisHostPlaceProvider.overrideWithValue(() => throw StateError('Existing connection must be reused')),
              remoteConnectionProvider(HostRef.thisComputer).overrideWith(() => _Desktop(local)),
            ] else
              localConnectionProvider.overrideWith(() => _Phone(local)),
          ],
        );
        Future<void> expectFailure(String source, Matcher error) async {
          final sub = container.listen(pictureDownloadProvider(source).future, (_, _) {});
          await expectLater(sub.read(), throwsA(error));
          sub.close();
        }

        final image = pictureDownloadProvider(url);
        final switched = Completer<void>();
        final visible = container.listen(image, (_, next) {
          if (next.asData?.value.first == 2 && !switched.isCompleted) switched.complete();
        });
        expect(await container.read(image.future), [1]);
        expect(requests, ['1 GET $url']);
        await expectFailure(
          'http://public.invalid/missing',
          isA<NetworkImageLoadException>().having((e) => e.statusCode, 'status', 404),
        );
        await expectFailure('https://public.invalid/image.png', isA<IOException>());
        expect(requests.last, startsWith('2 CONNECT '));
        settings = {'mode': 'manual', 'httpProxy': second};
        revision++;
        notify();
        await switched.future.timeout(const Duration(seconds: 5));
        expect(requests.last, '2 GET $url');
        expect(requests.where((s) => s.endsWith('GET $url')), hasLength(2));
        final direct = Completer<void>();
        container.listen(viewerNetworkProvider, (_, next) {
          if (next is AsyncData<ViewerNetwork> && next.value.proxyFor(Uri.parse(url)) == null && !direct.isCompleted) {
            direct.complete();
          }
        });
        visible.close();
        await container.pump();
        settings = {'mode': 'direct'};
        revision++;
        notify();
        await direct.future.timeout(const Duration(seconds: 5));
        final origin = await serve((req) {
          req.response.add([3]);
          req.response.close();
        });
        final localImage = pictureDownloadProvider('http://127.0.0.1:${origin.port}/local.png');
        final sub = container.listen(localImage.future, (_, _) {});
        expect(await sub.read(), [3]);
        sub.close();
        expect(requests.where((s) => s.endsWith('GET $url')), hasLength(2));
      },
    );
  }
}
