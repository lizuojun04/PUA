part of 'engine.dart';

class _DirectorWatcher {
  _DirectorWatcher(this.owner, this.chatId) {
    _controller = StreamController<TavernDirectorSnapshot>(
      onListen: _listen,
      onPause: () {
        _paused = true;
      },
      onResume: () {
        _paused = false;
        if (!_ended) _hub?.refresh();
      },
      onCancel: _cancel,
    );
  }

  final _DirectorCoordinator owner;
  final String chatId;
  late final StreamController<TavernDirectorSnapshot> _controller;
  _DirectorWatchHub? _hub;
  bool _paused = false;
  bool _ended = false;
  Stream<TavernDirectorSnapshot> get stream => _controller.stream;
  bool get active => !_ended && !_paused && !_controller.isPaused;

  void _listen() {
    if (owner._closed || owner.engine._closing || owner.engine._closed) {
      finish();
      return;
    }
    final hub = owner._watchHubs.putIfAbsent(chatId, () => _DirectorWatchHub(owner, chatId));
    _hub = hub;
    hub.add(this);
  }

  Future<void>? _cancel() {
    _ended = true;
    final hub = _hub;
    _hub = null;
    return hub?.remove(this);
  }

  void finish() {
    if (_ended) return;
    _ended = true;
    _hub = null;
    unawaited(_controller.close());
  }
}

class _DirectorWatchHub {
  _DirectorWatchHub(this.owner, this.chatId) {
    _subscription = owner.changes
        .where((id) => id == chatId)
        .listen(
          (_) => refresh(),
          onDone: () {
            unawaited(close());
          },
        );
  }

  final _DirectorCoordinator owner;
  final String chatId;
  final _clients = <_DirectorWatcher>{};
  late final StreamSubscription<String> _subscription;
  Future<void>? _cancelled;
  bool _dirty = false;
  bool _scheduled = false;
  bool _pumping = false;
  bool _ended = false;
  bool get _open => !_ended && !owner._closed && !owner.engine._closing && !owner.engine._closed;
  bool get _active => _clients.any((client) => client.active);

  void add(_DirectorWatcher client) {
    _clients.add(client);
    refresh();
  }

  Future<void>? remove(_DirectorWatcher client) {
    _clients.remove(client);
    return _clients.isEmpty ? close() : null;
  }

  void refresh() {
    if (!_open) return;
    _dirty = true;
    _schedule();
  }

  void _schedule() {
    if (!_open || !_dirty || !_active || _scheduled || _pumping) return;
    _scheduled = true;
    scheduleMicrotask(() {
      _scheduled = false;
      if (_open && _dirty && _active && !_pumping) unawaited(_pump());
    });
  }

  Future<void> _pump() async {
    _pumping = true;
    try {
      while (_open && _dirty && _active) {
        final captureDone = owner.engine._backupCaptureDone;
        if (captureDone != null) {
          await captureDone.future;
          continue;
        }
        _dirty = false;
        try {
          final value = await owner.engine._trackOperation(
            Future<TavernDirectorSnapshot>.sync(() => owner.read(chatId)),
          );
          if (_open && !_dirty) {
            for (final client in _clients.toList()) {
              if (client.active) client._controller.add(value);
            }
          }
        } catch (error, stack) {
          if (_open && !_dirty) {
            for (final client in _clients.toList()) {
              if (client.active) client._controller.addError(error, stack);
            }
          }
        }
      }
    } finally {
      _pumping = false;
      _schedule();
    }
  }

  Future<void> close() {
    if (_ended) return _cancelled ?? Future<void>.value();
    _ended = true;
    if (identical(owner._watchHubs[chatId], this)) owner._watchHubs.remove(chatId);
    for (final client in _clients.toList()) {
      client.finish();
    }
    _clients.clear();
    return _cancelled = _subscription.cancel();
  }
}
