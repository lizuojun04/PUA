import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:dsh_remote/dsh_remote.dart' show GatewayException, GatewayPairLink;

import '../l10n/l10n.dart';
import '../remote/relay/relay_backend.dart';
import 'computers_state.dart';
import 'hosts_state.dart';
import 'read_list_epoch.dart';

enum PairingStep {
  scanning,

  resolving,

  confirming,

  claiming,

  showingCode,

  done,
  failed,
}

@immutable
class PairingFlowState {
  const PairingFlowState({
    this.step = PairingStep.scanning,
    this.offer,
    this.session,
    this.approved = false,
    this.host,
    this.error,
    this.link,
    this.computer,
  });

  final PairingStep step;
  final RelayPairingOffer? offer;

  final RelayPairingSession? session;

  final bool approved;
  final RelayHost? host;
  final RelayPairingError? error;

  final GatewayPairLink? link;

  final PairedComputer? computer;
}

final remotePairingProvider = NotifierProvider.autoDispose<PairingFlowController, PairingFlowState>(
  PairingFlowController.new,
);

class PairingFlowController extends Notifier<PairingFlowState> {
  int _epoch = 0;

  String? _scanned;
  StreamSubscription<RelayPairingPhase>? _phases;

  RelayPairingSession? _shown;

  bool _paused = false;

  @override
  PairingFlowState build() {
    ref.onDispose(() {
      _epoch++;
      _scanned = null;
      unawaited(_phases?.cancel());
      final shown = _shown;
      _shown = null;
      if (shown != null) unawaited(shown.cancel());
    });
    return const PairingFlowState();
  }

  RelayPairingBackend? get _backend {
    final backend = ref.read(relayBackendProvider);
    return backend is RelayPairingBackend ? backend as RelayPairingBackend : null;
  }

  bool _current(int epoch) => ref.mounted && epoch == _epoch;

  void _fail(int epoch, Object error) {
    if (!_current(epoch)) return;
    _shown = null;
    final e = error is RelayPairingError
        ? error
        : RelayPairingError(RelayPairingErrorKind.other, appL10n.remotePairErrFailed, detail: '$error');
    state = PairingFlowState(step: PairingStep.failed, offer: state.offer, error: e);
  }

  Future<void> scanned(String text) async {
    if (state.step != PairingStep.scanning) return;
    if (GatewayPairLink.tryParse(text) case final link?) return _offerComputer(link);
    final backend = _backend;
    final epoch = ++_epoch;
    if (backend == null) {
      return _fail(epoch, RelayPairingError(RelayPairingErrorKind.unsupported, appL10n.remotePairErrUnsupported));
    }
    _scanned = text;
    state = const PairingFlowState(step: PairingStep.resolving);
    try {
      final offer = await backend.resolvePairing(text);
      if (!_current(epoch)) return;
      state = PairingFlowState(step: PairingStep.confirming, offer: offer);
    } catch (e) {
      _fail(epoch, e);
    }
  }

  Future<void> scannedComputer(String text) async {
    if (state.step != PairingStep.scanning) return;
    if (GatewayPairLink.tryParse(text) case final link?) return _offerComputer(link);
    _fail(++_epoch, RelayPairingError(RelayPairingErrorKind.other, appL10n.computerPairErrNotLink));
  }

  void _offerComputer(GatewayPairLink link) {
    _epoch++;
    state = PairingFlowState(
      step: PairingStep.confirming,
      link: link,
      offer: RelayPairingOffer(
        server: link.addresses.join('\n'),
        hostName: link.name,
        hostPlatform: '',
        fingerprint: '',
        token: link,
      ),
    );
  }

  Future<void> _pairComputer(GatewayPairLink link) async {
    final epoch = ++_epoch;
    state = PairingFlowState(step: PairingStep.claiming, link: link, offer: state.offer);
    try {
      final computer = await ref.read(computersProvider.notifier).pair(link);
      if (!_current(epoch)) return;
      state = PairingFlowState(step: PairingStep.done, link: link, computer: computer);
    } on GatewayException catch (e) {
      _fail(
        epoch,
        RelayPairingError(RelayPairingErrorKind.other, switch (e.code) {
          'expired' => appL10n.computerPairErrExpired,
          'unreachable' || 'timeout' || 'closed' => appL10n.computerPairErrUnreachable,
          _ => appL10n.computerPairErrRefused,
        }),
      );
    } catch (e) {
      _fail(epoch, e);
    }
  }

  Future<void> switchServerAndRetry() async {
    final server = state.error?.server;
    final text = _scanned;
    if (state.step != PairingStep.failed || server == null || text == null) return;
    final epoch = ++_epoch;
    state = const PairingFlowState(step: PairingStep.resolving);
    try {
      await ref.read(relayServerProvider.notifier).useServer(server);
    } catch (e) {
      return _fail(epoch, RelayPairingError(RelayPairingErrorKind.other, appL10n.remoteErrInvalidServer));
    }
    if (!_current(epoch)) return;
    state = const PairingFlowState();
    await scanned(text);
  }

  Future<void> confirm({String? deepseekUserId}) async {
    final offer = state.offer;
    if (state.step == PairingStep.confirming && state.link != null) return _pairComputer(state.link!);
    final backend = _backend;
    if (state.step != PairingStep.confirming || offer == null || backend == null) return;
    final epoch = ++_epoch;
    state = PairingFlowState(step: PairingStep.claiming, offer: offer);
    ref.read(readListCredentialEpochProvider.notifier).advance();
    final RelayPairingSession session;
    try {
      session = await backend.claimPairing(offer, deepseekUserId: deepseekUserId);
    } catch (e) {
      return _fail(epoch, e);
    }
    if (!_current(epoch)) {
      session.completed.ignore();
      unawaited(session.cancel());
      return;
    }
    _scanned = null;
    _shown = session;
    if (_paused) session.paused = true;
    state = PairingFlowState(step: PairingStep.showingCode, offer: offer, session: session);
    await _phases?.cancel();
    _phases = session.phases.listen((phase) {
      if (!_current(epoch) || state.step != PairingStep.showingCode) return;
      state = PairingFlowState(
        step: PairingStep.showingCode,
        offer: offer,
        session: session,
        approved: phase == RelayPairingPhase.approved,
      );
    });
    try {
      final host = await session.completed;
      if (!_current(epoch)) return;
      _shown = null;
      state = PairingFlowState(step: PairingStep.done, offer: offer, host: host);
    } catch (e) {
      _fail(epoch, e);
    }
  }

  void restart() {
    final shown = _shown;
    _shown = null;
    _epoch++;
    _scanned = null;
    unawaited(_phases?.cancel());
    _phases = null;
    if (shown != null) unawaited(shown.cancel());
    state = const PairingFlowState();
  }

  Future<void> cancel() async {
    final shown = _shown;
    if (shown == null) return;
    await shown.cancel();
  }

  void setPaused(bool paused) {
    _paused = paused;
    _shown?.paused = paused;
  }
}
