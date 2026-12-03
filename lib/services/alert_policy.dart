/// Alert pacing — stops a scam burst turning into a notification storm.
///
/// This used to be the last line of defence against false alarms: it
/// re-checked risk scores and tried to decide whether a "scam" was scam
/// enough to show. That is the engine's job now, and doing it twice meant
/// genuine fraud could be suppressed because the elder's rolling score
/// happened to be low.
///
/// What is left is pacing only. The engine decides *whether* a message is
/// fraud; this decides *how often* the elder is interrupted about it. A
/// critical verdict is never suppressed — if someone is actively trying to
/// harvest an OTP, a cooldown must not swallow the warning.
library;

class AlertPolicy {
  AlertPolicy._();

  // ── Tuning ──
  static const Duration _globalCooldown = Duration(minutes: 2);
  static const Duration _sameTypeCooldown = Duration(minutes: 15);

  /// Hard ceiling so a flood cannot produce endless notifications even if
  /// every message is genuinely critical.
  static const int _maxCriticalPerWindow = 3;
  static const Duration _criticalWindow = Duration(minutes: 10);

  // ── State (in-memory, resets on restart — acceptable) ──
  static DateTime? _lastAlertTime;
  static final Map<String, DateTime> _lastAlertByType = {};
  static final List<DateTime> _criticalTimes = [];

  /// Decide whether to interrupt the elder.
  ///
  /// [isCritical] comes from a `block` verdict. Critical alerts bypass the
  /// cooldowns up to [_maxCriticalPerWindow] within [_criticalWindow].
  static bool shouldAlert({
    required int currentRiskScore,
    required int smsRiskScore,
    required String scamType,
    bool isCritical = false,
  }) {
    final now = DateTime.now();

    if (isCritical) {
      _criticalTimes.removeWhere((t) => now.difference(t) > _criticalWindow);
      if (_criticalTimes.length < _maxCriticalPerWindow) {
        _criticalTimes.add(now);
        _lastAlertTime = now;
        _lastAlertByType[scamType] = now;
        return true;
      }
      // Fall through to the ordinary cooldowns.
    }

    if (_lastAlertTime != null &&
        now.difference(_lastAlertTime!) < _globalCooldown) {
      return false;
    }

    final lastForType = _lastAlertByType[scamType];
    if (lastForType != null &&
        now.difference(lastForType) < _sameTypeCooldown) {
      return false;
    }

    _lastAlertTime = now;
    _lastAlertByType[scamType] = now;
    return true;
  }

  /// Reset all state (for testing).
  static void reset() {
    _lastAlertTime = null;
    _lastAlertByType.clear();
    _criticalTimes.clear();
  }
}
