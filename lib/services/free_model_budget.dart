import 'package:shared_preferences/shared_preferences.dart';

import '../config/api_config.dart';
import 'app_logger.dart';

/// Persisted token-budget guard for the single FreeModel brain model.
///
/// FreeModel gives 1,000,000 tokens per calendar month. Every request also
/// pays a fixed platform prompt overhead (~1.0–1.2K tokens), so unbounded
/// chat would silently drain the quota. This class:
///
///   • records the real `usage.total_tokens` after every successful call,
///   • resets automatically when the month changes,
///   • blocks further FreeModel calls once the soft limit is reached, so the
///     app falls back to direct Gemini instead of hitting a hard 429.
///
/// Spend is estimated pessimistically ([estimatedRequestTokens]) for the
/// pre-flight check and corrected with the actual number afterwards.
class FreeModelBudget {
  FreeModelBudget._();
  static final FreeModelBudget instance = FreeModelBudget._();

  static const String _kMonth = 'freemodel_usage_month';
  static const String _kTokens = 'freemodel_usage_tokens';

  /// Pessimistic per-request cost: platform overhead + system prompt + reply.
  static const int estimatedRequestTokens = 2400;

  int _tokens = 0;
  String _month = '';
  bool _loaded = false;

  /// Tokens spent this month.
  int get usedTokens => _tokens;

  /// Tokens still available under the soft limit.
  int get remainingTokens {
    final left = ApiConfig.freeModelMonthlySoftLimit - _tokens;
    return left < 0 ? 0 : left;
  }

  static String _monthKey([DateTime? at]) {
    final now = at ?? DateTime.now();
    return '${now.year}-${now.month.toString().padLeft(2, '0')}';
  }

  /// Load persisted counters and roll over on month change.
  Future<void> _ensureLoaded(SharedPreferences prefs) async {
    if (_loaded) return;

    _month = prefs.getString(_kMonth) ?? '';
    _tokens = prefs.getInt(_kTokens) ?? 0;

    final current = _monthKey();
    if (_month != current) {
      _month = current;
      _tokens = 0;
      await prefs.setString(_kMonth, _month);
      await prefs.setInt(_kTokens, 0);
      AppLogger.info(
        LogCategory.lifecycle,
        '[BUDGET] New month ($current) — FreeModel token counter reset',
      );
    }
    _loaded = true;
  }

  /// Whether another request fits inside this month's soft limit.
  Future<bool> canSpend({int estimated = estimatedRequestTokens}) async {
    final prefs = await SharedPreferences.getInstance();
    await _ensureLoaded(prefs);

    final allowed = _tokens + estimated <= ApiConfig.freeModelMonthlySoftLimit;
    if (!allowed) {
      AppLogger.warn(
        LogCategory.lifecycle,
        '[BUDGET] FreeModel monthly guard hit — '
        'used $_tokens / ${ApiConfig.freeModelMonthlySoftLimit} tokens. '
        'Switching to fallback AI for the rest of this month.',
      );
    }
    return allowed;
  }

  /// Record actual usage reported by the API.
  Future<void> record(int totalTokens) async {
    final prefs = await SharedPreferences.getInstance();
    await _ensureLoaded(prefs);

    final spent = totalTokens > 0 ? totalTokens : estimatedRequestTokens;
    _tokens += spent;
    await prefs.setInt(_kTokens, _tokens);

    AppLogger.info(
      LogCategory.lifecycle,
      '[BUDGET] FreeModel +$spent tokens → $_tokens / '
      '${ApiConfig.freeModelMonthlySoftLimit} used this month '
      '($remainingTokens left)',
    );
  }

  /// Manual reset (useful for debugging / a new API key).
  Future<void> reset() async {
    final prefs = await SharedPreferences.getInstance();
    _loaded = true;
    _month = _monthKey();
    _tokens = 0;
    await prefs.setString(_kMonth, _month);
    await prefs.setInt(_kTokens, 0);
  }
}
