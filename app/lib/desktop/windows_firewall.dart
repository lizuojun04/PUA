import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show immutable;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

enum WindowsFirewallOutcome {
  allowed,

  cancelled,

  unavailable,

  failed,
}

@immutable
class WindowsFirewallResult {
  const WindowsFirewallResult({required this.outcome, this.code, this.message});

  const WindowsFirewallResult.allowed() : this(outcome: WindowsFirewallOutcome.allowed, code: 'allowed');

  const WindowsFirewallResult.cancelled() : this(outcome: WindowsFirewallOutcome.cancelled, code: 'cancelled');

  const WindowsFirewallResult.unavailable() : this(outcome: WindowsFirewallOutcome.unavailable, code: 'unavailable');

  final WindowsFirewallOutcome outcome;

  final String? code;
  final String? message;

  bool get isAllowed => outcome == WindowsFirewallOutcome.allowed;
  bool get isCancelled => outcome == WindowsFirewallOutcome.cancelled;

  @override
  bool operator ==(Object other) =>
      other is WindowsFirewallResult && other.outcome == outcome && other.code == code && other.message == message;

  @override
  int get hashCode => Object.hash(outcome, code, message);

  @override
  String toString() => 'WindowsFirewallResult(${outcome.name}, code: $code${message == null ? '' : ', message: $message'})';
}

class WindowsFirewallChannel {
  const WindowsFirewallChannel({MethodChannel? channel, this.isWindows})
    : _channel = channel ?? const MethodChannel('dsh/windows');

  final MethodChannel _channel;
  final bool? isWindows;

  Future<WindowsFirewallResult> allowHost({String? program}) async {
    if (!(isWindows ?? Platform.isWindows)) {
      return const WindowsFirewallResult.unavailable();
    }
    try {
      final raw = await _channel.invokeMapMethod<String, Object?>(
        'allowFirewall',
        program != null && program.isNotEmpty ? {'program': program} : const <String, Object?>{},
      );
      return switch (raw?['status']) {
        'allowed' => const WindowsFirewallResult.allowed(),
        'cancelled' => const WindowsFirewallResult.cancelled(),
        final status => WindowsFirewallResult(
          outcome: WindowsFirewallOutcome.failed,
          code: status is String ? status : 'failed',
          message: raw?['message'] is String ? raw!['message']! as String : 'unexpected firewall response',
        ),
      };
    } on MissingPluginException {
      return const WindowsFirewallResult.unavailable();
    } on PlatformException catch (error) {
      if (error.code == 'cancelled') return const WindowsFirewallResult.cancelled();
      return WindowsFirewallResult(
        outcome: WindowsFirewallOutcome.failed,
        code: error.code.isEmpty ? 'failed' : error.code,
        message: error.message,
      );
    }
  }
}

final windowsFirewallProvider = Provider<WindowsFirewallChannel>((ref) => const WindowsFirewallChannel());
