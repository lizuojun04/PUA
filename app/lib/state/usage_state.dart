import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'connection_state.dart';
import 'session_control_stream.dart';

class SessionUsage {
  const SessionUsage({
    this.uncachedInput = 0,
    this.output = 0,
    this.cacheRead = 0,
    this.cacheWrite = 0,
    this.pressureTokens,
    this.projectedTokens,
    this.contextWindow,
    this.systemTokens,
    this.toolsTokens,
    this.messageTokens,
    this.turns,
    this.llmMs,
    this.toolMs,
  });

  factory SessionUsage.fromProjections(Map<String, Object?> values) {
    Map<String, Object?> map(String key) {
      final v = values[key];
      return v is Map<String, Object?> ? v : const {};
    }

    int? n(Map<String, Object?> m, String key) {
      final v = m[key];
      return v is num ? v.toInt() : null;
    }

    final tokens = map('tokenUsage');
    final pressure = map('contextPressure');
    final breakdown = map('contextBreakdown');
    final stats = map('sessionStats');
    return SessionUsage(
      uncachedInput: n(tokens, 'uncachedInputTokens') ?? 0,
      output: n(tokens, 'outputTokens') ?? 0,
      cacheRead: n(tokens, 'cacheReadTokens') ?? 0,
      cacheWrite: n(tokens, 'cacheWriteTokens') ?? 0,
      pressureTokens: n(pressure, 'pressureTokens'),
      projectedTokens: n(pressure, 'projectedTokens'),
      contextWindow: n(pressure, 'contextWindow'),
      systemTokens: n(breakdown, 'systemTokens'),
      toolsTokens: n(breakdown, 'toolsTokens'),
      messageTokens: n(breakdown, 'messageTokens'),
      turns: n(stats, 'turns'),
      llmMs: n(stats, 'llmMs'),
      toolMs: n(stats, 'toolMs'),
    );
  }

  static const empty = SessionUsage();

  final int uncachedInput;
  final int output;
  final int cacheRead;
  final int cacheWrite;

  final int? pressureTokens;

  final int? projectedTokens;
  final int? contextWindow;
  final int? systemTokens;
  final int? toolsTokens;
  final int? messageTokens;
  final int? turns;
  final int? llmMs;
  final int? toolMs;

  int get input => uncachedInput + cacheRead + cacheWrite;

  double? get cacheHitRate => input == 0 ? null : cacheRead / input;

  int? get contextTokens => projectedTokens ?? pressureTokens;

  double? get contextFraction {
    final window = contextWindow;
    final tokens = contextTokens;
    if (window == null || window <= 0 || tokens == null) return null;
    return (tokens / window).clamp(0.0, 1.0);
  }

  bool get hasTokens => input > 0 || output > 0;
}

class TokenPricing {
  const TokenPricing({
    required this.currency,
    required this.inputPerMillion,
    required this.cacheHitPerMillion,
    required this.outputPerMillion,
  });

  final String currency;
  final double inputPerMillion;
  final double cacheHitPerMillion;
  final double outputPerMillion;
}

const Map<String, TokenPricing> knownPricing = {};

double estimateCost(SessionUsage usage, TokenPricing pricing) =>
    ((usage.uncachedInput + usage.cacheWrite) * pricing.inputPerMillion +
        usage.cacheRead * pricing.cacheHitPerMillion +
        usage.output * pricing.outputPerMillion) /
    1e6;

class SessionUsageController extends Notifier<SessionUsage> {
  SessionUsageController(this.sessionId);

  final String sessionId;
  Map<String, Object?> _values = const {};

  final Map<String, int> _keySeq = {};

  int _seedTicket = 0;
  bool _hasControlCut = false;

  static const _keys = {'tokenUsage', 'contextPressure', 'contextBreakdown', 'sessionStats'};

  @override
  SessionUsage build() {
    final conn = ref.watch(activeConnectionProvider).value;
    _values = const {};
    _keySeq.clear();
    _hasControlCut = false;
    if (conn == null) return SessionUsage.empty;
    final hub = ref.watch(sessionControlHubProvider(conn.client));
    final cancel = hub.subscribe(sessionId, (update) => _onControl(update, hub));
    ref.onDispose(cancel);
    if (!hub.hasResidentBaseline(sessionId)) unawaited(_seed(hub));
    return SessionUsage.empty;
  }

  Future<void> _seed(SessionControlHub hub) async {
    final r = ref;
    final client = hub.client;
    final ticket = ++_seedTicket;
    final readyGeneration = client.mux.lastReadyGenerationNumber;
    try {
      final projections = await hub.projections(sessionId);
      if (!r.mounted ||
          ticket != _seedTicket ||
          client.mux.lastReadyGenerationNumber != readyGeneration ||
          projections == null) {
        return;
      }
      _merge(projections);
    } catch (_) {
    }
  }

  void _onControl(SessionControlUpdate update, SessionControlHub hub) {
    if (!ref.mounted) return;
    switch (update) {
      case SessionControlBaseline(:final projections):
        if (_hasControlCut) ++_seedTicket;
        _hasControlCut = true;
        final mine = projections[sessionId];
        if (mine != null) {
          _replace(mine);
        } else {
          _keySeq.clear();
          unawaited(_seed(hub));
        }
      case SessionControlProjection(:final sessionId, :final key, :final value, :final seq)
          when sessionId == this.sessionId && _keys.contains(key):
        if (seq <= (_keySeq[key] ?? -1)) return;
        _keySeq[key] = seq;
        _values = {..._values, key: value};
        state = SessionUsage.fromProjections(_values);
      default:
        break;
    }
  }

  void _replace(SessionProjections projections) {
    for (final key in _keys) {
      _keySeq[key] = projections.asOfSeq;
    }
    _values = {
      for (final key in _keys)
        if (projections.values.containsKey(key)) key: projections.values[key],
    };
    state = SessionUsage.fromProjections(_values);
  }

  void _merge(SessionProjections projections) {
    final values = {..._values};
    for (final key in _keys) {
      final seen = _keySeq[key];
      if (seen != null && projections.asOfSeq <= seen) continue;
      _keySeq[key] = projections.asOfSeq;
      if (projections.values.containsKey(key)) {
        values[key] = projections.values[key];
      } else {
        values.remove(key);
      }
    }
    _values = values;
    state = SessionUsage.fromProjections(_values);
  }
}

final sessionUsageProvider = NotifierProvider.autoDispose.family<SessionUsageController, SessionUsage, String>(
  SessionUsageController.new,
);
