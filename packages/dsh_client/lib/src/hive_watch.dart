part of 'agent_backends_api.dart';

typedef HiveSession = ({String agent, bool busy, bool waiting});

class HiveHostView {
  const HiveHostView({
    required this.id,
    required this.name,
    required this.agents,
    required this.sessions,
    this.states = const {},
    this.isPhone = false,
    this.neighbours = const [],
  });
  static const empty = HiveHostView(id: '', name: '', agents: [], sessions: []);
  final String id;
  final String name;
  final bool isPhone;
  final Map<String, String> states;
  final List<({String id, String label})> agents;
  final List<HiveSession> sessions;
  final List<HiveHostView> neighbours;
}

class _NeighbourWatch {
  _NeighbourWatch(this.nodeId);

  final String nodeId;
  final feeds = <String, FeedSubscription>{};
  JsonMap here = const {};
  bool gone = false;

  void close() {
    for (final feed in feeds.values) {
      feed.close();
    }
    feeds.clear();
  }
}

class HiveWatch {
  HiveWatch(this._channel);

  final AgentChannel _channel;
  final _changes = StreamController<HiveHostView>.broadcast();
  final _feeds = <String, FeedSubscription>{};
  final _neighbours = <String, _NeighbourWatch>{};
  JsonMap _here = const {};
  String? _host;
  void Function()? _stopNodes;
  StreamSubscription<AgentChannelPush>? _pushes;
  Timer? _again, _soon;
  bool _closed = false;

  HiveHostView view = HiveHostView.empty;

  Stream<HiveHostView> get changes => _changes.stream;

  Future<bool> start() async {
    _pushes ??= _channel.pushes.listen((push) {
      if (push is AgentChannelDown) _retry();
    });
    return _join();
  }

  void _retry() {
    if (_closed) return;
    _again ??= Timer(const Duration(seconds: 2), () async {
      _again = null;
      try {
        await _join();
      } on DshException {
        _retry();
      }
    });
  }

  Future<bool> _join() async {
    if (!await (_channel._linked ??= _channel._link()) || _closed) return false;
    final host = _channel._feeds.host!;
    _stopNodes ??= _channel._feeds.node.listenNodes((_) => _syncNeighbours());
    if (host == _host) {
      _syncNeighbours();
      return true;
    }
    for (final feed in _feeds.values) {
      feed.close();
    }
    _feeds.clear();
    for (final neighbour in _neighbours.values) {
      neighbour.close();
    }
    _neighbours.clear();
    _host = host;
    final supported = Completer<bool>();
    _follow(
      'hive',
      (entries, change) {
        if (!supported.isCompleted) supported.complete(true);
        for (final entry in entries) {
          final body = asMapOrEmpty(entry.body);
          if (asMap(body['here']) case final here?) _here = here;
        }
      },
      onGone: () {
        if (!supported.isCompleted) supported.complete(false);
      },
    );
    _syncNeighbours();
    return supported.future.timeout(const Duration(seconds: 20), onTimeout: () => true);
  }

  void _syncNeighbours() {
    final host = _host;
    if (_closed || host == null) return;
    final node = _channel._feeds.node;
    var changed = false;
    for (final id in _neighbours.keys.toList(growable: false)) {
      if (node.nextHop(id) == host) continue;
      final dropped = _neighbours.remove(id)!;
      final hadHost = (asString(dropped.here['id']) ?? '').isNotEmpty;
      dropped.close();
      if (hadHost) changed = true;
    }
    for (final id in node.cards.keys.toList(growable: false)) {
      if (id == node.id || id == host || _neighbours.containsKey(id)) continue;
      if (node.nextHop(id) != host) continue;
      final neighbour = _neighbours[id] = _NeighbourWatch(id);
      _followNeighbour(neighbour);
    }
    if (changed) _tell();
  }

  void _followNeighbour(_NeighbourWatch neighbour) {
    final node = _channel._feeds.node;
    neighbour.feeds['hive'] = node.subscribe(
      '${neighbour.nodeId}/hive',
      (entries, _) {
        for (final entry in entries) {
          final body = asMapOrEmpty(entry.body);
          if (asMap(body['here']) case final here?) {
            neighbour.here = here;
          }
        }
        _tell();
      },
      onGone: () {
        final hadHost = (asString(neighbour.here['id']) ?? '').isNotEmpty;
        neighbour.gone = true;
        neighbour.here = const {};
        neighbour.close();
        if (hadHost) _tell();
      },
    );
  }

  void _follow(String name, void Function(List<FeedEntry>, FeedChange) take, {required void Function() onGone}) {
    _feeds[name] = _channel._feeds.node.subscribe('$_host/$name', (entries, change) {
      take(entries, change);
      _tell();
    }, onGone: onGone);
  }

  static HiveHostView _viewOf(JsonMap here, {List<HiveHostView> neighbours = const []}) => HiveHostView(
    id: asString(here['id']) ?? '',
    name: asString(here['name']) ?? '',
    isPhone: here['phone'] == true,
    agents: [
      for (final item in asListOrEmpty(here['agents']))
        if (asMap(item) case {'id': final String id, 'label': final String label}) (id: id, label: label),
    ],
    states: {
      for (final item in asListOrEmpty(here['agents']))
        if (asMap(item) case {'id': final String id, 'state': final String state}) id: state,
    },
    sessions: [
      for (final item in asListOrEmpty(here['sessions']))
        if (asMap(item) case final s? when s['agent'] is String)
          (agent: s['agent'] as String, busy: s['busy'] == true, waiting: s['waiting'] == true),
    ],
    neighbours: neighbours,
  );

  void _tell() => _soon ??= Timer(const Duration(milliseconds: 32), () {
    _soon = null;
    if (_closed) return;
    final ownId = asString(_here['id']) ?? '';
    final seenHosts = <String>{if (ownId.isNotEmpty) ownId};
    final neighbours = <HiveHostView>[];
    for (final neighbour in _neighbours.values) {
      if (neighbour.gone) continue;
      final id = asString(neighbour.here['id']) ?? '';
      if (id.isEmpty || !seenHosts.add(id)) continue;
      neighbours.add(_viewOf(neighbour.here));
    }
    view = _viewOf(_here, neighbours: neighbours);
    _changes.add(view);
  });

  Future<void> dispose() async {
    _closed = true;
    _again?.cancel();
    _soon?.cancel();
    _stopNodes?.call();
    _stopNodes = null;
    for (final feed in _feeds.values) {
      feed.close();
    }
    for (final neighbour in _neighbours.values) {
      neighbour.close();
    }
    _neighbours.clear();
    await _pushes?.cancel();
    await _changes.close();
    await _channel.dispose();
  }
}
