library;

import 'dart:async';
import 'dart:math';

import 'carrier.dart';
import 'connection.dart';
import 'errors.dart';
import 'json.dart';
import 'models.dart';

final _eventClock = Stopwatch()..start();

const String remoteMuxPath = '/api/remote.mux';
const String hostEventsEndpoint = r'$events';

class MuxGeneration {
  const MuxGeneration(this.number, this.clientId, this.home);

  final int number;

  final String clientId;
  final String home;
}

class MuxReadyWait {
  MuxReadyWait._(this.future, this._cancel);

  final Future<MuxGeneration?> future;
  final void Function() _cancel;

  void cancel() => _cancel();
}

final class MuxEventProvenance {
  MuxEventProvenance._(this.mux, this.generation)
    : observedAt = DateTime.now().toUtc(),
      receivedMonotonicMs = _eventClock.elapsedMilliseconds;
  final DshMux mux;
  final MuxGeneration generation;
  final DateTime observedAt;
  final int receivedMonotonicMs;
  int get ageMs => _eventClock.elapsedMilliseconds - receivedMonotonicMs;
  bool get current => identical(mux.generation, generation);
}

final class MuxEventReceipt {
  MuxEventReceipt._(this.event, this.provenance);
  final HostEvent event;
  final MuxEventProvenance provenance;
}

class MuxOptions {
  const MuxOptions({
    this.readyTimeout = const Duration(seconds: 15),
    this.pingInterval = const Duration(seconds: 15),
    this.loopbackPingInterval,
    this.retryCaps = const [
      Duration(milliseconds: 500),
      Duration(seconds: 1),
      Duration(seconds: 2),
      Duration(seconds: 4),
      Duration(seconds: 8),
      Duration(seconds: 10),
    ],
    this.autoReconnect = true,
  });

  final Duration readyTimeout;

  final Duration? pingInterval;

  final Duration? loopbackPingInterval;

  final List<Duration> retryCaps;
  final bool autoReconnect;
}

class DshMux {
  DshMux(this.carrier, {this.options = const MuxOptions()});

  final DshCarrier carrier;
  final MuxOptions options;

  final StreamController<DshConnectionState> _states = StreamController.broadcast();
  final StreamController<HostEvent> _hostEvents = StreamController.broadcast();
  final StreamController<MuxEventReceipt> _hostReceipts = StreamController.broadcast();
  final Expando<MuxEventProvenance> _provenance = Expando();
  final StreamController<MuxGeneration> _generations = StreamController.broadcast();
  final Map<String, MuxStream> _streams = {};
  final Set<MuxStream> _pendingOpens = {};
  final List<Completer<MuxGeneration?>> _readyWaiters = [];
  final Map<String, HostEvent> _pendingRequests = {};
  final Random _random = Random();

  DshConnectionState _state = DshConnectionState.idle;
  DshMuxLink? _link;
  String? _eventsStreamId;
  MuxGeneration? _generation;
  int _generationCounter = 0;
  int _attempt = 0;
  bool _running = false;
  bool _closed = false;
  bool _everConnected = false;
  Future<void>? _connecting;
  Timer? _retryTimer;
  Timer? _readyTimer;
  Object? _lastError;

  DshConnectionState get state => _state;
  Stream<DshConnectionState> get states => _states.stream;

  Stream<HostEvent> get hostEvents => _hostEvents.stream;
  Stream<MuxEventReceipt> get hostEventReceipts => _hostReceipts.stream;
  MuxEventProvenance? provenanceFor(HostEvent event) => _provenance[event];

  void _publishHostEvent(HostEvent event) {
    final current = generation;
    if (current != null) {
      final proof = MuxEventProvenance._(this, current);
      _provenance[event] = proof;
      if (!_hostReceipts.isClosed) _hostReceipts.add(MuxEventReceipt._(event, proof));
    }
    if (!_hostEvents.isClosed) _hostEvents.add(event);
  }

  Stream<MuxGeneration> get generations => _generations.stream;
  MuxGeneration? get generation => _state == DshConnectionState.connected ? _generation : null;

  int get lastReadyGenerationNumber => _generationCounter;

  Object? get lastError => _lastError;

  List<HostEvent> get pendingRequests => List.unmodifiable(_pendingRequests.values);

  Future<MuxGeneration> start({Duration? timeout}) => ready(timeout: timeout);

  Future<MuxGeneration> ready({Duration? timeout}) {
    final waiter = Completer<MuxGeneration>();
    _registerReady(waiter);
    if (timeout == null || waiter.isCompleted) return waiter.future;
    return waiter.future.timeout(
      timeout,
      onTimeout: () {
        _readyWaiters.remove(waiter);
        throw DshTransportException('no ready Host generation within $timeout', _lastError);
      },
    );
  }

  MuxReadyWait waitReady() {
    final waiter = Completer<MuxGeneration?>();
    _registerReady(waiter);
    return MuxReadyWait._(waiter.future, () {
      if (waiter.isCompleted) return;
      _readyWaiters.remove(waiter);
      waiter.complete(null);
    });
  }

  void _registerReady(Completer<MuxGeneration?> waiter) {
    if (_closed) {
      waiter.completeError(const DshClosedException('mux closed'));
      return;
    }
    final current = generation;
    if (current != null) {
      waiter.complete(current);
      return;
    }
    if (_state == DshConnectionState.unauthorized && _lastError != null) {
      waiter.completeError(_lastError!);
      return;
    }
    _running = true;
    _readyWaiters.add(waiter);
    _ensureConnecting();
  }

  void reconnect() {
    if (_closed) return;
    _running = true;
    final link = _link;
    if (link != null) {
      _handleLoss(link, const DshCarrierLostException('reconnect requested'));
      unawaited(link.close(4000, 'reconnect requested'));
    }
    _attempt = 0;
    if (_connecting == null) _retryTimer?.cancel();
    _ensureConnecting();
  }

  MuxStream open(String endpoint, Map<String, Object?> args) {
    if (_closed) throw const DshClosedException('mux closed');
    final stream = MuxStream._(this, uuidV4(), endpoint, {'args': args});
    final link = _link;
    if (link != null && _state == DshConnectionState.connected) {
      _sendOpen(link, stream);
    } else {
      _pendingOpens.add(stream);
      _running = true;
      _ensureConnecting();
    }
    return stream;
  }

  void resolvePendingRequest(String eventId) {
    _pendingRequests.remove(eventId);
    _publishHostEvent(HostRequestCancelledEvent(eventId));
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _running = false;
    _retryTimer?.cancel();
    _readyTimer?.cancel();
    const error = DshClosedException('mux closed');
    for (final stream in [..._streams.values, ..._pendingOpens]) {
      stream._fail(error);
    }
    _streams.clear();
    _pendingOpens.clear();
    for (final waiter in _readyWaiters) {
      if (!waiter.isCompleted) waiter.completeError(error);
    }
    _readyWaiters.clear();
    final link = _link;
    _link = null;
    _generation = null;
    if (link != null) await link.close(1000, 'client closed');
    _setState(DshConnectionState.closed);
    unawaited(_states.close());
    unawaited(_hostEvents.close());
    unawaited(_hostReceipts.close());
    unawaited(_generations.close());
  }


  void _setState(DshConnectionState state) {
    if (_state == state || _states.isClosed) return;
    _state = state;
    _states.add(state);
  }

  void _ensureConnecting() {
    if (_closed || _connecting != null || _link != null) return;
    if (_retryTimer?.isActive ?? false) return;
    _connecting = _connectOnce().whenComplete(() => _connecting = null);
  }

  Future<void> _connectOnce() async {
    _setState(_everConnected ? DshConnectionState.reconnecting : DshConnectionState.connecting);
    final DshMuxLink link;
    try {
      link = await carrier.openLink(options);
    } on DshHttpException catch (error) {
      _lastError = error;
      if (error.isUnauthorized || error.isForbidden) {
        _refuse(error);
        return;
      }
      _scheduleRetry();
      return;
    } on DshCarrierRefusedException catch (error) {
      _lastError = error;
      _refuse(error);
      return;
    } on DshException catch (error) {
      _lastError = error;
      _scheduleRetry();
      return;
    }
    if (_closed) {
      unawaited(link.close(1000, 'client closed'));
      return;
    }
    _link = link;
    link.start(
      onFrame: (frame) => _onFrame(link, frame),
      onLost: (failure, cause) {
        if (link != _link) return;
        if (cause != null) _lastError = cause;
        _handleLoss(link, failure);
      },
    );
    if (_link != link) return;
    final eventsId = uuidV4();
    _eventsStreamId = eventsId;
    _trace({
      'type': 'open',
      'streamId': eventsId,
      'endpoint': hostEventsEndpoint,
      'payload': {'args': <String, Object?>{}},
    });
    link.open(eventsId, hostEventsEndpoint, {'args': <String, Object?>{}});
    _readyTimer?.cancel();
    _readyTimer = Timer(options.readyTimeout, () {
      if (_link == link && _generation == null) {
        _lastError = const DshTransportException('Host did not send ready on \$events in time');
        _handleLoss(link, const DshCarrierLostException('ready timeout'));
        unawaited(link.close(4001, 'ready timeout'));
      }
    });
  }

  void _refuse(DshException error) {
    _running = false;
    _setState(DshConnectionState.unauthorized);
    _failWaiters(error);
  }

  void _onFrame(DshMuxLink link, Map<String, Object?> frame) {
    if (link != _link) return;
    final streamId = asString(frame['streamId']);
    if (streamId == _eventsStreamId) {
      _onEventsFrame(link, frame);
      return;
    }
    _streams[streamId]?._deliver(frame);
  }

  void _onEventsFrame(DshMuxLink link, Map<String, Object?> frame) {
    final type = frame['type'];
    if (type != 'item') {
      final failure = type == 'error'
          ? DshRemoteException.fromJson(frame['error'])
          : const DshCarrierLostException(r'$events ended');
      _lastError = failure;
      _handleLoss(
        link,
        DshCarrierLostException(
          r'$events stream closed: '
          '$failure',
        ),
      );
      unawaited(link.close(4003, r'$events closed'));
      return;
    }
    final event = HostEvent.fromFrame(frame['value']);
    if (_generation == null) {
      if (event is! HostReadyEvent) {
        _protocolFailure(link, r'$events opened without ready');
        return;
      }
      _readyTimer?.cancel();
      _attempt = 0;
      _everConnected = true;
      _pendingRequests.clear();
      final generation = MuxGeneration(++_generationCounter, event.clientId, event.home);
      _generation = generation;
      _setState(DshConnectionState.connected);
      for (final waiter in _readyWaiters) {
        if (!waiter.isCompleted) waiter.complete(generation);
      }
      _readyWaiters.clear();
      final pending = [..._pendingOpens];
      _pendingOpens.clear();
      for (final stream in pending) {
        if (!stream.isClosed) _sendOpen(link, stream);
      }
      if (!_generations.isClosed) _generations.add(generation);
      _publishHostEvent(event);
      return;
    }
    switch (event) {
      case ApprovalRequestedEvent(:final request):
        _pendingRequests[request.eventId] = event;
      case UserQuestionRequestedEvent(:final request):
        _pendingRequests[request.eventId] = event;
      case UnknownHostEvent(:final eventId?):
        _pendingRequests[eventId] = event;
      case HostRequestCancelledEvent(:final eventId):
        _pendingRequests.remove(eventId);
      default:
        break;
    }
    _publishHostEvent(event);
  }

  void _protocolFailure(DshMuxLink link, String reason) {
    _lastError = DshProtocolException(reason);
    _handleLoss(link, DshCarrierLostException('protocol failure: $reason'));
    unawaited(link.close(4002, 'invalid Remote stream frame'));
  }

  void _handleLoss(DshMuxLink link, DshException failure) {
    if (link != _link) return;
    _link = null;
    _eventsStreamId = null;
    _generation = null;
    _readyTimer?.cancel();
    _pendingRequests.clear();
    final streams = [..._streams.values];
    _streams.clear();
    for (final stream in streams) {
      stream._fail(failure);
    }
    if (_closed) return;
    if (_running && options.autoReconnect) {
      _setState(DshConnectionState.reconnecting);
      _scheduleRetry();
    } else {
      _setState(DshConnectionState.idle);
      _failWaiters(failure);
    }
  }

  void _scheduleRetry() {
    if (_closed || !_running || !options.autoReconnect) {
      _failWaiters(_lastError ?? const DshCarrierLostException('not connected'));
      if (!_closed) _setState(DshConnectionState.idle);
      return;
    }
    final caps = options.retryCaps;
    final cap = caps[min(_attempt, caps.length - 1)];
    final delay = cap * (0.5 + _random.nextDouble() * 0.5);
    _attempt++;
    _setState(_everConnected ? DshConnectionState.reconnecting : DshConnectionState.connecting);
    _retryTimer?.cancel();
    _retryTimer = Timer(delay, () {
      _retryTimer = null;
      _ensureConnecting();
    });
  }

  void _failWaiters(Object error) {
    for (final waiter in _readyWaiters) {
      if (!waiter.isCompleted) waiter.completeError(error);
    }
    _readyWaiters.clear();
    final pending = [..._pendingOpens];
    _pendingOpens.clear();
    for (final stream in pending) {
      stream._fail(error);
    }
  }

  void _sendOpen(DshMuxLink link, MuxStream stream) {
    stream._carrier = link;
    _streams[stream.streamId] = stream;
    _trace({'type': 'open', 'streamId': stream.streamId, 'endpoint': stream.endpoint, 'payload': stream._payload});
    link.open(stream.streamId, stream.endpoint, stream._payload);
    stream._opened = true;
    stream._flushUplink();
  }

  void _traceOut(Map<String, Object?> frame) => _trace(frame);

  void _trace(Map<String, Object?> frame) {
    if (carrier is DshHttpCarrier) return;
    carrier.tracer?.call(DshTraceEntry('out', 'mux', frame));
  }

  bool _isLive(DshMuxLink? link) => link != null && link == _link;
}

class MuxStream {
  MuxStream._(this._mux, this.streamId, this.endpoint, this._payload) {
    _controller = StreamController<Object?>(onCancel: () => cancel());
  }

  final DshMux _mux;
  final String streamId;
  final String endpoint;
  final Map<String, Object?> _payload;
  late final StreamController<Object?> _controller;
  final List<Map<String, Object?>> _uplink = [];
  DshMuxLink? _carrier;
  bool _opened = false;
  bool _terminal = false;
  bool _cancelled = false;

  Stream<Object?> get items => _controller.stream;
  bool get isClosed => _terminal || _cancelled;

  bool get supportsUplink => _mux.carrier.supportsUplink;

  void send(Object? value) {
    if (!supportsUplink) {
      throw UnsupportedError('uplink items are not supported by the ${_mux.carrier.kind} carrier');
    }
    if (isClosed) throw StateError('stream $endpoint is closed');
    _uplink.add({'type': 'item', 'streamId': streamId, 'value': value});
    _flushUplink();
  }

  void endUplink() {
    if (isClosed || !supportsUplink) return;
    _uplink.add({'type': 'end', 'streamId': streamId});
    _flushUplink();
  }

  Future<void> cancel() async {
    if (isClosed) return;
    _cancelled = true;
    _mux._pendingOpens.remove(this);
    _mux._streams.remove(streamId);
    final link = _carrier;
    if (_opened && _mux._isLive(link)) {
      _mux._traceOut({'type': 'cancel', 'streamId': streamId});
      link!.cancel(streamId);
    }
    if (!_controller.isClosed) unawaited(_controller.close());
  }

  void _flushUplink() {
    final link = _carrier;
    if (!_opened || !_mux._isLive(link)) return;
    for (final frame in _uplink) {
      _mux._traceOut(frame);
      if (frame['type'] == 'item') {
        link!.sendItem(streamId, frame['value']);
      } else {
        link!.endUplink(streamId);
      }
    }
    _uplink.clear();
  }

  void _deliver(Map<String, Object?> frame) {
    if (isClosed) return;
    switch (frame['type']) {
      case 'item':
        _controller.add(frame['value']);
      case 'end':
        _terminal = true;
        _mux._streams.remove(streamId);
        unawaited(_controller.close());
      case 'error':
        _terminal = true;
        _mux._streams.remove(streamId);
        _controller.addError(DshRemoteException.fromJson(frame['error']));
        unawaited(_controller.close());
    }
  }

  void _fail(Object error) {
    if (isClosed) return;
    _terminal = true;
    _controller.addError(error);
    unawaited(_controller.close());
  }
}
