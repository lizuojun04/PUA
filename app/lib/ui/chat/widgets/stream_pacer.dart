import 'dart:math' as math;

class StreamPacer {
  StreamPacer({int shown = 0}) : _shown = shown.toDouble(), _arrived = shown;

  static const maxLag = 0.35;

  static const minRate = 24.0;

  static const _rateSeconds = 0.8;

  double _shown;
  double _rate = minRate * 2;
  int _arrived;
  double _sinceArrival = 0;

  int get shown => _shown.floor();

  bool caughtUp(int target) => _shown >= target;

  void reset(int shown) {
    _shown = shown.toDouble();
    _arrived = shown;
    _sinceArrival = 0;
  }

  void advance(double seconds, int target) {
    if (seconds <= 0) return;
    _sinceArrival += seconds;
    if (target > _arrived) {
      final observed = (target - _arrived) / _sinceArrival;
      final blend = 1 - math.exp(-_sinceArrival / _rateSeconds);
      _rate += (observed - _rate) * blend;
      _arrived = target;
      _sinceArrival = 0;
    } else if (target < _arrived) {
      _arrived = target;
    }
    final backlog = target - _shown;
    if (backlog <= 0) {
      _shown = math.min(_shown, target.toDouble());
      return;
    }
    final speed = math.max(math.max(_rate, minRate), backlog / maxLag);
    _shown = math.min(_shown + speed * seconds, target.toDouble());
  }
}
