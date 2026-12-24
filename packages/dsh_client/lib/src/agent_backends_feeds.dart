part of 'agent_backends_api.dart';

class _AgentFeeds {
  _AgentFeeds(this._push, HiveNode? node) : node = node ?? HiveNode(newHiveId());

  static const _keep = 4;

  final void Function(AgentChannelPush push) _push;
  final HiveNode node;
  HiveLink? _link;

  String? host;
  final _early = <List<Object?>>[];
  final _sessions = <String, _SessionFeed>{};

  void linked(String host, void Function(List<Object?> frame) write) {
    this.host = host;
    _link = node.link(host, write);
    _early
      ..forEach(_link!.receive)
      ..clear();
  }

  void receive(List<Object?> frame) => _link == null ? _early.add(frame) : _link!.receive(frame);

  void down() {
    _early.clear();
    _link?.down();
    _link = null;
    for (final session in _sessions.values) {
      session.pause();
    }
  }

  Future<AgentAttachment> follow(JsonMap view, Duration timeout) async {
    final key = asString(view['key']) ?? '', feed = asString(view['feed']) ?? '';
    var session = _sessions.remove(key);
    if (session?.feed != feed) {
      session?.leave();
      session = _SessionFeed(node, key, feed, _push);
    }
    _sessions[key] = session!;
    for (final old in _sessions.values.where((s) => !s.followed).take(math.max(0, _sessions.length - _keep)).toList()) {
      _sessions.remove(old.key);
    }
    await session.follow().timeout(
      timeout,
      onTimeout: () => throw const DshTransportException('agent session did not answer'),
    );
    return session.attachment(view);
  }

  void leave(String key) => _sessions[key]?.leave();

  void dispose() {
    for (final session in _sessions.values) {
      session.leave();
    }
    _sessions.clear();
    _link?.down();
  }
}

class _SessionFeed {
  _SessionFeed(this._node, this.key, this.feed, this._push);

  final HiveNode _node;
  final String key;
  final String feed;
  final void Function(AgentChannelPush push) _push;
  final _copy = Feed(epoch: '', maxEntries: 20000);
  FeedSubscription? _sub;
  Completer<void>? _ready;

  int? _aim;

  int? _told;
  JsonMap? _state;

  bool get followed => _sub != null;

  Future<void> follow() {
    _sub ??= _node.subscribe(
      feed,
      _take,
      from: FeedPosition(epoch: _copy.epoch.isEmpty ? null : _copy.epoch, after: _copy.head),
      onGone: _gone,
    );
    final ready = _ready ??= Completer<void>()..future.ignore();
    _settle();
    return ready.future;
  }

  void pause() {
    _told = _aim = null;
    if (_ready?.isCompleted ?? false) _ready = null;
  }

  void leave() {
    pause();
    _sub?.close();
    _sub = null;
  }

  void _take(List<FeedEntry> entries, FeedChange change) {
    if (change.reset) {
      _copy.restart(change.epoch, change.floor ?? 0);
      _state = null;
    }
    _copy.accept(entries);
    _aim ??= change.head;
    for (final entry in entries) {
      if (asMap(entry.body) case final event? when event['type'] == 'host.state') _state = event;
    }
    _settle();
    if (_told != null) _tell(reset: change.reset);
  }

  void _settle() {
    final aim = _aim, ready = _ready;
    if (aim != null && _copy.head >= aim && ready != null && !ready.isCompleted) ready.complete();
  }

  void _gone() {
    const gone = DshRemoteException('agent-backends/not-live', 'this session is no longer running on the Host');
    if (_ready case final ready? when !ready.isCompleted) ready.completeError(gone);
    if (_told != null) _push(AgentClosedPush(key, 'ended'));
    _told = null;
    _sub = null;
  }

  List<JsonMap> _eventsAfter(int pos) => [
    if (pos == 0) ...asListOrEmpty(_state?['recovery']).map(asMapOrEmpty),
    for (final entry in _copy.after(pos))
      if (asMap(entry.body) case final event? when !(asString(event['type']) ?? '').startsWith('host.')) event,
  ];

  AgentAttachment attachment(JsonMap view) {
    final at = _copy.head;
    Timer.run(() {
      if (_sub == null || _aim == null) return;
      _told = at;
      _tell();
    });
    return AgentAttachment.fromJson({...view, ...?_state, 'events': _eventsAfter(0)});
  }

  void _tell({bool reset = false}) {
    final from = reset ? 0 : _told!;
    if (!reset && from >= _copy.head) return;
    final closed = _copy
        .after(from)
        .map((entry) => asMap(entry.body))
        .where((event) => event?['type'] == 'host.closed')
        .firstOrNull;
    _told = _copy.head;
    final state = _state ?? const {};
    _push(
      AgentEventsPush(
        key,
        _eventsAfter(from),
        turn: _turnOf(state),
        activity: asMap(state['activity']),
        cost: AgentSessionCost.fromJson(state['cost']),
        reset: reset,
      ),
    );
    if (closed != null) {
      _push(AgentClosedPush(key, asString(closed['reason']) ?? 'closed'));
      leave();
    }
  }
}
