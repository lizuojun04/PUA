import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'windows_firewall.dart';

export 'windows_firewall.dart' show WindowsFirewallOutcome, WindowsFirewallResult;

enum ThisComputerPhase { starting, ready, failed }

@immutable
class ThisComputer {
  const ThisComputer({this.phase = ThisComputerPhase.starting, this.gateway, this.error, this.hostEpoch = 0});

  final ThisComputerPhase phase;

  final GatewayState? gateway;
  final Object? error;

  final int hostEpoch;

  @override
  bool operator ==(Object other) =>
      other is ThisComputer &&
      phase == other.phase &&
      gateway == other.gateway &&
      error == other.error &&
      hostEpoch == other.hostEpoch;

  @override
  int get hashCode => Object.hash(phase, gateway, error, hostEpoch);
}

abstract class ThisComputerController extends Notifier<ThisComputer> {
  Future<void> retry();

  Future<void> pair();
  Future<void> cancelPairing();

  Future<void> join(String link);
  Future<void> rename(String name);
  Future<void> remove(String deviceId);

  Future<WindowsFirewallResult> allowFirewall() async => const WindowsFirewallResult.unavailable();

  Future<void> refreshFirewall() async {}
}

final thisComputerProvider = NotifierProvider<ThisComputerController, ThisComputer>(
  () => throw UnimplementedError('only on a computer'),
);
