import 'dart:math';

/// Detects four separated vigorous peaks, not constant acceleration or a single bump.
class ShakePatternDetector {
  final List<DateTime> _peaks = [];
  bool _armed = true;
  DateTime? _lastPeak;
  void reset() {
    _peaks.clear();
    _armed = true;
    _lastPeak = null;
  }

  bool add(double x, double y, double z, DateTime now) {
    final magnitude = sqrt(x * x + y * y + z * z);
    if (!magnitude.isFinite || magnitude > 50) return false;
    if (magnitude < 12.6) {
      _armed = true;
      return false;
    }
    if (magnitude < 18 || !_armed) return false;
    _armed = false;
    if (_lastPeak != null &&
        now.difference(_lastPeak!) < const Duration(milliseconds: 120))
      return false;
    _lastPeak = now;
    _peaks.removeWhere((t) => now.difference(t) > const Duration(seconds: 2));
    _peaks.add(now);
    if (_peaks.length < 4) return false;
    reset();
    return true;
  }
}
