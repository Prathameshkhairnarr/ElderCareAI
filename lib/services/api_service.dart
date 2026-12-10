import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import '../models/risk_model.dart';
import '../models/sms_model.dart';
import '../models/guardian_model.dart';
import '../models/alert_model.dart';
import '../models/medication.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../config/api_config.dart';
import 'auth_service.dart';
import 'resilient_http.dart';
import 'app_logger.dart';
import 'network_manager.dart';
import '../models/task_model.dart';

class ApiService {
  // ── Singleton ────────────────────────────────────────
  static final ApiService _instance = ApiService._internal();
  factory ApiService() => _instance;
  ApiService._internal();

  static const _baseUrl = ApiConfig.baseUrl;
  Future<dynamic> careRequest(
    String path, {
    String method = 'GET',
    Map<String, dynamic>? body,
  }) async {
    final uri = Uri.parse('$_baseUrl/care/$path');
    final response = method == 'GET'
        ? await _http.get(uri, headers: _headers)
        : method == 'PATCH'
        ? await _http.patch(uri, headers: _headers, body: jsonEncode(body))
        : await _http.post(uri, headers: _headers, body: jsonEncode(body));
    if (!response.isSuccess) {
      String message = 'Care service unavailable. Please retry.';
      try {
        final detail = jsonDecode(response.body)['detail'];
        if (detail is String) message = detail;
      } catch (_) {}
      throw Exception(message);
    }
    return jsonDecode(response.body);
  }

  final _auth = AuthService();
  final _http = ResilientHttp();

  /// Local cache of analyzed SMS — bounded to 100 entries max.
  final List<SmsModel> _smsHistory = [];
  static const int _maxSmsHistory = 100;

  Map<String, String> get _headers => {
    'Content-Type': 'application/json',
    if (_auth.token != null) 'Authorization': 'Bearer ${_auth.token}',
  };

  // ── Health Check ──────────────────────────────────────
  Future<bool> checkHealth() async {
    final result = await _http.get(
      Uri.parse('$_baseUrl/'),
      timeout: const Duration(seconds: 5),
      retries: 1,
    );
    if (!result.isSuccess) {
      AppLogger.warn(
        LogCategory.network,
        'Health check failed: ${result.errorMessage}',
      );
    }
    return result.isSuccess;
  }

  // ── Risk Score ───────────────────────────────────────
  Future<RiskModel?> getRiskScore() async {
    const cacheKey = 'cache_risk_score';
    try {
      if (!await NetworkManager.isOnline()) {
        AppLogger.info(
          LogCategory.network,
          'Offline: Loading /risk from cache',
        );
        final prefs = await SharedPreferences.getInstance();
        final cached = prefs.getString(cacheKey);
        if (cached != null) {
          return RiskModel.fromJson(
            await compute<String, dynamic>(jsonDecode, cached),
          );
        }
        return null;
      }

      final result = await _http.get(
        Uri.parse('$_baseUrl/risk'),
        headers: _headers,
      );
      if (result.isSuccess) {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(cacheKey, result.body);
        return RiskModel.fromJson(
          await compute<String, dynamic>(jsonDecode, result.body),
        );
      }
      return null;
    } catch (e) {
      AppLogger.error(LogCategory.risk, 'getRiskScore error: $e');
      return null;
    }
  }

  /// Fetch an elder's risk score (guardian use).
  Future<RiskModel?> getElderRiskScore(int elderId) async {
    try {
      final result = await _http.get(
        Uri.parse('$_baseUrl/elder/risk-score?elder_id=$elderId'),
        headers: _headers,
      );
      if (result.isSuccess) {
        return RiskModel.fromJson(
          await compute<String, dynamic>(jsonDecode, result.body),
        );
      }
      return null;
    } catch (e) {
      AppLogger.error(LogCategory.risk, 'getElderRiskScore error: $e');
      return null;
    }
  }

  Future<bool> resolveRisk(int riskEntryId) async {
    try {
      final result = await _http.post(
        Uri.parse('$_baseUrl/risk/resolve/$riskEntryId'),
        headers: _headers,
      );
      return result.isSuccess;
    } catch (e) {
      AppLogger.error(LogCategory.risk, 'resolveRisk error: $e');
      return false;
    }
  }

  // syncRiskScore() removed.
  //
  // It POSTed to /risk/sync, which the backend never defined — every call
  // returned 404 and failed silently. Its purpose, "so guardians see the
  // real-time score", is now served properly: the guardian dashboard reads
  // the score through get_current_risk(), which applies decay, instead of
  // reading RiskState.current_score off the column.
  //
  // See routers/guardian.py and RiskScoreProvider.onThreatEvent for why
  // pushing the client's score would be wrong anyway: client and server
  // scores are computed on different scales and cannot be reconciled.

  // ── SMS Analysis ─────────────────────────────────────
  Future<SmsModel?> analyzeSms(String message) async {
    try {
      final result = await _http.post(
        Uri.parse('$_baseUrl/sms/analyze-sms'),
        headers: _headers,
        body: jsonEncode({'message': message}),
      );
      if (result.isSuccess) {
        final data = await compute<String, dynamic>(jsonDecode, result.body);
        final sms = SmsModel.fromAnalysis(data, message);
        // Deduplicate
        _smsHistory.removeWhere(
          (s) => s.body.trim().toLowerCase() == message.trim().toLowerCase(),
        );
        _smsHistory.insert(0, sms);
        // Bound memory
        while (_smsHistory.length > _maxSmsHistory) {
          _smsHistory.removeLast();
        }
        return sms;
      }
      return null;
    } catch (e) {
      AppLogger.error(LogCategory.sms, 'analyzeSms error: $e');
      return null;
    }
  }

  // ── SMS History (from backend) ────────────────────────
  Future<List<SmsModel>> getSmsHistory() async {
    try {
      final result = await _http.get(
        Uri.parse('$_baseUrl/sms/sms-history'),
        headers: _headers,
      );
      if (result.isSuccess) {
        final List<dynamic> data = await compute<String, dynamic>(
          jsonDecode,
          result.body,
        );
        return data
            .map((item) => SmsModel.fromHistory(item as Map<String, dynamic>))
            .toList();
      }
      return _smsHistory; // Fallback to local cache
    } catch (e) {
      AppLogger.warn(LogCategory.sms, 'getSmsHistory fallback to cache: $e');
      return _smsHistory;
    }
  }

  /// Resolve a risk entry and return the updated risk score
  Future<RiskModel?> resolveSmsRisk(int riskEntryId) async {
    try {
      final result = await _http.post(
        Uri.parse('$_baseUrl/risk/resolve/$riskEntryId'),
        headers: _headers,
      );
      if (result.isSuccess) {
        return await getRiskScore();
      }
      return null;
    } catch (e) {
      AppLogger.error(LogCategory.risk, 'resolveSmsRisk error: $e');
      return null;
    }
  }

  /// Report a false-positive SMS (Stage 5 feedback loop).
  /// Logs user correction, resolves threat, and auto-promotes header to whitelist if 3+ reports.
  Future<Map<String, dynamic>?> reportFalsePositive({
    String? senderHeader,
    required String messageContent,
  }) async {
    try {
      final normalized = messageContent.trim().toLowerCase().replaceAll(
        RegExp(r'\s+'),
        ' ',
      );
      final messageHash = sha256.convert(utf8.encode(normalized)).toString();

      final result = await _http.post(
        Uri.parse('$_baseUrl/sms/false-positive'),
        headers: _headers,
        body: jsonEncode({
          'sender_header': senderHeader,
          'message_hash': messageHash,
          'message_content': messageContent,
          'false_positive': true,
        }),
      );

      if (result.isSuccess) {
        final data = jsonDecode(result.body) as Map<String, dynamic>;
        AppLogger.info(LogCategory.sms, 'False-positive reported: $data');
        return data;
      }
      return null;
    } catch (e) {
      AppLogger.error(LogCategory.sms, 'reportFalsePositive error: $e');
      return null;
    }
  }

  // Legacy local cache methods
  Future<List<SmsModel>> getSmsList() async {
    return _smsHistory;
  }

  // ── SOS ──────────────────────────────────────────────
  Future<bool> triggerSos({
    double? lat,
    double? lng,
    String? idempotencyKey,
    String message = 'Emergency SOS triggered from app',
  }) async {
    try {
      final result = await _http.post(
        Uri.parse('$_baseUrl/sos'),
        headers: _headers,
        body: jsonEncode({
          'message': message,
          'latitude': lat,
          'longitude': lng,
          if (idempotencyKey != null) 'idempotency_key': idempotencyKey,
        }),
        timeout: const Duration(seconds: 20), // More generous for SOS
      );
      AppLogger.info(LogCategory.sos, 'SOS backend sync: ${result.statusCode}');
      return result.isSuccess;
    } catch (e) {
      AppLogger.error(LogCategory.sos, 'SOS backend sync error: $e');
      return false;
    }
  }

  // ── Contacts Sync ────────────────────────────────────
  Future<List<dynamic>?> getContacts() async {
    const cacheKey = 'cache_contacts';
    try {
      if (!await NetworkManager.isOnline()) {
        AppLogger.info(
          LogCategory.network,
          'Offline: Loading /contacts from cache',
        );
        final prefs = await SharedPreferences.getInstance();
        final cached = prefs.getString(cacheKey);
        if (cached != null) {
          return await compute<String, dynamic>(jsonDecode, cached);
        }
        return null;
      }

      final result = await _http.get(
        Uri.parse('$_baseUrl/contacts/'),
        headers: _headers,
      );
      if (result.isSuccess) {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(cacheKey, result.body);
        return await compute<String, dynamic>(jsonDecode, result.body);
      }
      return null;
    } catch (e) {
      AppLogger.error(LogCategory.network, 'getContacts error: $e');
      return null;
    }
  }

  Future<Map<String, dynamic>?> addContact(Map<String, dynamic> contact) async {
    try {
      final result = await _http.post(
        Uri.parse('$_baseUrl/contacts/'),
        headers: _headers,
        body: jsonEncode(contact),
      );
      if (result.isSuccess) {
        return await compute<String, dynamic>(jsonDecode, result.body);
      }
      AppLogger.warn(
        LogCategory.network,
        'addContact failed: ${result.statusCode}',
      );
      return null;
    } catch (e) {
      AppLogger.error(LogCategory.network, 'addContact error: $e');
      return null;
    }
  }

  Future<bool> deleteContact(String id) async {
    try {
      final result = await _http.delete(
        Uri.parse('$_baseUrl/contacts/$id'),
        headers: _headers,
      );
      return result.statusCode == 204 || result.isSuccess;
    } catch (e) {
      AppLogger.error(LogCategory.network, 'deleteContact error: $e');
      return false;
    }
  }

  // ── Health Monitor ───────────────────────────────────
  Future<Map<String, dynamic>?> getHealthSummary() async {
    const cacheKey = 'cache_health_summary';
    try {
      if (!await NetworkManager.isOnline()) {
        AppLogger.info(
          LogCategory.network,
          'Offline: Loading /health/summary from cache',
        );
        final prefs = await SharedPreferences.getInstance();
        final cached = prefs.getString(cacheKey);
        if (cached != null) {
          return await compute<String, dynamic>(jsonDecode, cached);
        }
        return null;
      }

      final result = await _http.get(
        Uri.parse('$_baseUrl/health/summary'),
        headers: _headers,
      );
      if (result.isSuccess) {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(cacheKey, result.body);
        return await compute<String, dynamic>(jsonDecode, result.body);
      }
      return null;
    } catch (e) {
      AppLogger.error(LogCategory.network, 'getHealthSummary error: $e');
      return null;
    }
  }

  Future<bool> postVital(String type, double value, String unit) async {
    try {
      final result = await _http.post(
        Uri.parse('$_baseUrl/health/'),
        headers: _headers,
        body: jsonEncode({'type': type, 'value': value, 'unit': unit}),
      );
      return result.isSuccess;
    } catch (e) {
      AppLogger.error(LogCategory.network, 'postVital error: $e');
      return false;
    }
  }

  /// Batch-sync vitals from Health Connect / sensors / manual entry.
  Future<bool> syncVitalsBatch({
    double? steps,
    double? heartRate,
    double? spo2,
    double? sleepHours,
    double? temperature,
    double? bpSystolic,
  }) async {
    try {
      final body = <String, dynamic>{};
      if (steps != null) body['steps'] = steps;
      if (heartRate != null) body['heart_rate'] = heartRate;
      if (spo2 != null) body['spo2'] = spo2;
      if (sleepHours != null) body['sleep_hours'] = sleepHours;
      if (temperature != null) body['temperature'] = temperature;
      if (bpSystolic != null) body['bp_systolic'] = bpSystolic;

      final result = await _http.post(
        Uri.parse('$_baseUrl/health/vitals'),
        headers: _headers,
        body: jsonEncode(body),
      );
      return result.isSuccess;
    } catch (e) {
      AppLogger.error(LogCategory.network, 'syncVitalsBatch error: $e');
      return false;
    }
  }

  /// Fetch computed health score from backend.
  Future<Map<String, dynamic>?> getHealthScore() async {
    try {
      final result = await _http.get(
        Uri.parse('$_baseUrl/health/score'),
        headers: _headers,
      );
      if (result.isSuccess) {
        return await compute<String, dynamic>(jsonDecode, result.body);
      }
      return null;
    } catch (e) {
      AppLogger.error(LogCategory.network, 'getHealthScore error: $e');
      return null;
    }
  }

  // ── Health Profile ──────────────────────────────────
  Future<Map<String, dynamic>?> getHealthProfile() async {
    const cacheKey = 'cache_health_profile';
    try {
      if (!await NetworkManager.isOnline()) {
        AppLogger.info(
          LogCategory.network,
          'Offline: Loading /health/profile from cache',
        );
        final prefs = await SharedPreferences.getInstance();
        final cached = prefs.getString(cacheKey);
        if (cached != null) {
          return await compute<String, dynamic>(jsonDecode, cached);
        }
        return null;
      }

      final result = await _http.get(
        Uri.parse('$_baseUrl/health/profile'),
        headers: _headers,
      );
      if (result.isSuccess) {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(cacheKey, result.body);
        return await compute<String, dynamic>(jsonDecode, result.body);
      }
      return null;
    } catch (e) {
      AppLogger.error(LogCategory.network, 'getHealthProfile error: $e');
      return null;
    }
  }

  Future<Map<String, dynamic>?> saveHealthProfile(
    Map<String, dynamic> data, {
    int? elderId,
  }) async {
    try {
      final result = await _http.post(
        Uri.parse(
          elderId == null
              ? '$_baseUrl/health/profile'
              : '$_baseUrl/guardian/elder/$elderId/profile',
        ),
        headers: _headers,
        body: jsonEncode(data),
      );
      if (result.isSuccess) {
        return await compute<String, dynamic>(jsonDecode, result.body);
      }
      AppLogger.warn(
        LogCategory.network,
        'saveHealthProfile failed: ${result.statusCode}',
      );
      return null;
    } catch (e) {
      AppLogger.error(LogCategory.network, 'saveHealthProfile error: $e');
      return null;
    }
  }

  // ── Alerts ───────────────────────────────────────────
  Future<List<dynamic>?> getAlerts({bool? isRead}) async {
    try {
      String query = '';
      if (isRead != null) {
        query = '?is_read=$isRead';
      }
      final result = await _http.get(
        Uri.parse('$_baseUrl/alerts$query'),
        headers: _headers,
      );
      if (result.isSuccess) {
        return await compute<String, dynamic>(jsonDecode, result.body);
      }
      return null;
    } catch (e) {
      AppLogger.error(LogCategory.network, 'getAlerts error: $e');
      return null;
    }
  }

  Future<List<AlertModel>> getElderAlerts(int elderId) async {
    try {
      final result = await _http.get(
        Uri.parse('$_baseUrl/guardian/elder/$elderId/alerts'),
        headers: _headers,
      );
      if (result.isSuccess) {
        final List<dynamic> data = await compute<String, dynamic>(
          jsonDecode,
          result.body,
        );
        return data.map((e) => AlertModel.fromJson(e)).toList();
      }
      return [];
    } catch (e) {
      AppLogger.error(LogCategory.network, 'getElderAlerts error: $e');
      return [];
    }
  }

  Future<bool> markAlertRead(int alertId) async {
    try {
      final result = await _http.post(
        Uri.parse('$_baseUrl/alerts/$alertId/read'),
        headers: _headers,
      );
      return result.isSuccess;
    } catch (e) {
      AppLogger.error(LogCategory.network, 'markAlertRead error: $e');
      return false;
    }
  }

  Future<bool> deleteAlert(int alertId) async {
    try {
      final result = await _http.delete(
        Uri.parse('$_baseUrl/alerts/$alertId'),
        headers: _headers,
      );
      return result.statusCode == 204 || result.isSuccess;
    } catch (e) {
      AppLogger.error(LogCategory.network, 'deleteAlert error: $e');
      return false;
    }
  }

  // ── Guardian Connect ─────────────────────────────────
  Future<List<GuardianModel>> getGuardians() async {
    try {
      final result = await _http.get(
        Uri.parse('$_baseUrl/guardians'),
        headers: _headers,
      );
      if (result.isSuccess) {
        final List<dynamic> data = await compute<String, dynamic>(
          jsonDecode,
          result.body,
        );
        return data.map((e) => GuardianModel.fromJson(e)).toList();
      }
      return [];
    } catch (e) {
      AppLogger.error(LogCategory.network, 'getGuardians error: $e');
      return [];
    }
  }

  Future<GuardianModel?> addGuardian(
    String name,
    String phone, {
    String? email,
  }) async {
    try {
      final result = await _http.post(
        Uri.parse('$_baseUrl/guardians'),
        headers: _headers,
        body: jsonEncode({
          'name': name,
          'phone': phone,
          'email': email,
          'is_primary': false,
        }),
      );
      if (result.statusCode == 201 || result.isSuccess) {
        return GuardianModel.fromJson(
          await compute<String, dynamic>(jsonDecode, result.body),
        );
      }
      AppLogger.warn(
        LogCategory.network,
        'addGuardian failed: ${result.statusCode}',
      );
      return null;
    } catch (e) {
      AppLogger.error(LogCategory.network, 'addGuardian error: $e');
      return null;
    }
  }

  /// Link the signed-in guardian to an existing elder, by the phone number
  /// the elder registered with.
  ///
  /// Returns the backend's own message on failure rather than a bare false:
  /// /guardian/link distinguishes "no such user — they must install the app
  /// first" (404) from "you are already linked" (400), and a guardian who
  /// typed a number needs to know which one it was.
  ///
  /// There was no client method for this endpoint at all. The Add/Link Elder
  /// dialog validated the number, showed "Linking elder account…" and then
  /// only reloaded the dashboard — the number was discarded and no request
  /// was ever sent, so linking silently never happened.
  Future<({bool ok, String message})> linkElder(String elderPhone) async {
    try {
      final result = await _http.post(
        Uri.parse('$_baseUrl/care/requests'),
        headers: _headers,
        body: jsonEncode({'elder_phone': elderPhone}),
      );

      if (result.statusCode == 201 || result.isSuccess) {
        return (
          ok: true,
          message: 'Access request sent. Waiting for elder approval.',
        );
      }

      // Surface the server's explanation where it sent one.
      String detail;
      switch (result.statusCode) {
        case 404:
          detail =
              'No account found for that number. '
              'They need to install ElderSaathi and register first.';
          break;
        case 400:
          detail = 'You are already linked to this person.';
          break;
        case 401:
          detail = 'Your session expired. Please sign in again.';
          break;
        default:
          detail =
              'Could not link right now (error ${result.statusCode}). '
              'Please try again.';
      }
      try {
        final body = jsonDecode(result.body);
        if (body is Map && body['detail'] is String) {
          detail = body['detail'] as String;
        }
      } catch (_) {
        // Keep the mapped message.
      }

      AppLogger.warn(
        LogCategory.network,
        'linkElder failed: ${result.statusCode}',
      );
      return (ok: false, message: detail);
    } catch (e) {
      AppLogger.error(LogCategory.network, 'linkElder error: $e');
      return (
        ok: false,
        message: 'Could not reach the server. Check your connection.',
      );
    }
  }

  Future<bool> deleteGuardian(int id) async {
    try {
      final result = await _http.delete(
        Uri.parse('$_baseUrl/guardians/$id'),
        headers: _headers,
      );
      return result.statusCode == 204 || result.isSuccess;
    } catch (e) {
      AppLogger.error(LogCategory.network, 'deleteGuardian error: $e');
      return false;
    }
  }

  Future<Map<String, dynamic>> getElderCare(int elderId) async {
    final result = await _http.get(
      Uri.parse('$_baseUrl/guardian/elder/$elderId/care'),
      headers: _headers,
    );
    if (!result.isSuccess)
      throw Exception(
        'Shared care details are unavailable. Please try again later.',
      );
    return jsonDecode(result.body) as Map<String, dynamic>;
  }

  Future<List<AlertModel>> getGuardianAlerts() async {
    final result = await _http.get(
      Uri.parse('$_baseUrl/guardian/alerts'),
      headers: _headers,
    );
    if (!result.isSuccess) throw Exception('Could not load shared alerts.');
    return (jsonDecode(result.body) as List)
        .map((a) => AlertModel.fromJson(a))
        .toList();
  }

  Future<bool> readElderAlert(int elderId, int alertId) async {
    final result = await _http.patch(
      Uri.parse('$_baseUrl/guardian/elder/$elderId/alerts/$alertId/read'),
      headers: _headers,
      body: '{}',
    );
    return result.isSuccess;
  }

  Future<bool> unlinkElder(int elderId) async {
    final result = await _http.delete(
      Uri.parse('$_baseUrl/guardian/elder/$elderId/link'),
      headers: _headers,
    );
    return result.isSuccess;
  }

  Future<bool> deleteTask(int taskId) async {
    final result = await _http.delete(
      Uri.parse('$_baseUrl/tasks/$taskId'),
      headers: _headers,
    );
    return result.isSuccess;
  }

  Future<List<ElderStatsModel>> getGuardianDashboard() async {
    try {
      final result = await _http.get(
        Uri.parse('$_baseUrl/guardian/dashboard'),
        headers: _headers,
      );
      if (result.isSuccess) {
        final data = await compute<String, dynamic>(jsonDecode, result.body);
        final List<dynamic> elders = data['elders'];
        return elders.map((e) => ElderStatsModel.fromJson(e)).toList();
      }
      throw Exception('Could not load your elders.');
    } catch (e) {
      AppLogger.error(LogCategory.network, 'getGuardianDashboard error: $e');
      rethrow;
    }
  }

  // ── Profile Photo (Cloud Sync) ──────────────────────
  Future<bool> uploadProfilePhoto(String base64Image) async {
    try {
      final result = await _http.post(
        Uri.parse('$_baseUrl/auth/profile-photo'),
        headers: _headers,
        body: jsonEncode({'photo': base64Image}),
        timeout: const Duration(seconds: 30),
      );
      if (result.isSuccess) {
        AppLogger.info(LogCategory.network, 'Profile photo uploaded to cloud');
        return true;
      }
      AppLogger.warn(
        LogCategory.network,
        'uploadProfilePhoto failed: ${result.statusCode}',
      );
      return false;
    } catch (e) {
      AppLogger.error(LogCategory.network, 'uploadProfilePhoto error: $e');
      return false;
    }
  }

  Future<String?> getProfilePhoto() async {
    try {
      final result = await _http.get(
        Uri.parse('$_baseUrl/auth/profile-photo'),
        headers: _headers,
        timeout: const Duration(seconds: 10),
      );
      if (result.isSuccess) {
        final data = jsonDecode(result.body);
        if (data['has_photo'] == true && data['photo'] != null) {
          return data['photo'] as String;
        }
      }
      return null;
    } catch (e) {
      AppLogger.error(LogCategory.network, 'getProfilePhoto error: $e');
      return null;
    }
  }

  // ── Change PIN (Backend) ─────────────────────────────
  /// Returns null on success, or error message string on failure.
  Future<String?> changePin(String currentPin, String newPin) async {
    try {
      final result = await _http.post(
        Uri.parse('$_baseUrl/auth/change-pin'),
        headers: _headers,
        body: jsonEncode({'current_pin': currentPin, 'new_pin': newPin}),
      );
      if (result.isSuccess) {
        AppLogger.info(LogCategory.auth, 'PIN changed via backend');
        return null; // success
      }
      // Extract error detail from backend
      try {
        final errData = jsonDecode(result.body);
        return errData['detail'] as String? ?? 'Failed to change PIN';
      } catch (_) {
        return 'Failed to change PIN (${result.statusCode})';
      }
    } catch (e) {
      AppLogger.error(LogCategory.auth, 'changePin error: $e');
      return 'Network error. Please check your connection.';
    }
  }

  // ── Medications & Prescriptions ────────────────────
  Future<List<Medicine>> searchMedicines(String query) async {
    try {
      if (query.length < 2) return [];
      final encodedQuery = Uri.encodeComponent(query);
      final result = await _http.get(
        Uri.parse('$_baseUrl/medicines/search?q=$encodedQuery'),
        headers: _headers,
      );
      if (result.isSuccess) {
        final List<dynamic> data = await compute<String, dynamic>(
          jsonDecode,
          result.body,
        );
        return data.map((e) => Medicine.fromJson(e)).toList();
      }
      return [];
    } catch (e) {
      AppLogger.error(LogCategory.network, 'searchMedicines error: $e');
      return [];
    }
  }

  Future<List<UserMedication>> getUserMedications() async {
    try {
      final result = await _http.get(
        Uri.parse('$_baseUrl/user/medications'),
        headers: _headers,
      );
      if (result.isSuccess) {
        final List<dynamic> data = await compute<String, dynamic>(
          jsonDecode,
          result.body,
        );
        return data.map((e) => UserMedication.fromJson(e)).toList();
      }
      return [];
    } catch (e) {
      AppLogger.error(LogCategory.network, 'getUserMedications error: $e');
      return [];
    }
  }

  Future<UserMedication?> addUserMedication({
    int? elderId,
    required int medicineId,
    double? dosageValue,
    String? dosageUnit,
    int frequencyPerDay = 1,
    String? timeOfDay,
    String? notes,
  }) async {
    try {
      final body = {
        'medicine_id': medicineId,
        'dosage_value': dosageValue,
        'dosage_unit': dosageUnit,
        'frequency_per_day': frequencyPerDay,
        'time_of_day': timeOfDay,
        'notes': notes,
      };

      final result = await _http.post(
        Uri.parse(
          elderId == null
              ? '$_baseUrl/user/medications'
              : '$_baseUrl/guardian/elder/$elderId/medications',
        ),
        headers: _headers,
        body: jsonEncode(body),
      );
      if (result.isSuccess) {
        final data = await compute<String, dynamic>(jsonDecode, result.body);
        return UserMedication.fromJson(data);
      }
      return null;
    } catch (e) {
      AppLogger.error(LogCategory.network, 'addUserMedication error: $e');
      return null;
    }
  }

  Future<bool> deleteUserMedication(int medId, {int? elderId}) async {
    try {
      final result = await _http.delete(
        Uri.parse(
          elderId == null
              ? '$_baseUrl/user/medications/$medId'
              : '$_baseUrl/guardian/elder/$elderId/medications/$medId',
        ),
        headers: _headers,
      );
      return result.statusCode == 204 || result.isSuccess;
    } catch (e) {
      AppLogger.error(LogCategory.network, 'deleteUserMedication error: $e');
      return false;
    }
  }

  // ── Tasks ────────────────────────────────────────────
  Future<TaskModel?> createTask(Map<String, dynamic> taskData) async {
    try {
      final result = await _http.post(
        Uri.parse('$_baseUrl/tasks/create'),
        headers: _headers,
        body: jsonEncode(taskData),
      );
      if (result.isSuccess) {
        return TaskModel.fromJson(
          await compute<String, dynamic>(jsonDecode, result.body),
        );
      }
      return null;
    } catch (e) {
      AppLogger.error(LogCategory.network, 'createTask error: $e');
      return null;
    }
  }

  Future<Map<String, dynamic>?> getGuardianAssignedTasks(int guardianId) async {
    try {
      final result = await _http.get(
        Uri.parse('$_baseUrl/tasks/guardian/$guardianId'),
        headers: _headers,
      );
      if (result.isSuccess) {
        return await compute<String, dynamic>(jsonDecode, result.body);
      }
      return null;
    } catch (e) {
      AppLogger.error(
        LogCategory.network,
        'getGuardianAssignedTasks error: $e',
      );
      return null;
    }
  }

  Future<List<TaskModel>> getPendingReminders(int elderId) async {
    try {
      final result = await _http.get(
        Uri.parse('$_baseUrl/tasks/$elderId/pending-reminders'),
        headers: _headers,
      );
      if (result.isSuccess) {
        final List<dynamic> data = await compute<String, dynamic>(
          jsonDecode,
          result.body,
        );
        return data.map((e) => TaskModel.fromJson(e)).toList();
      }
      return [];
    } catch (e) {
      AppLogger.error(LogCategory.network, 'getPendingReminders error: $e');
      return [];
    }
  }

  Future<TaskModel?> updateTaskStatus(
    int taskId,
    String status, {
    int? snoozeMinutes,
  }) async {
    try {
      final Map<String, dynamic> body = {'status': status};
      if (snoozeMinutes != null) {
        body['snooze_minutes'] = snoozeMinutes;
      }
      final result = await _http.patch(
        Uri.parse('$_baseUrl/tasks/$taskId/update'),
        headers: _headers,
        body: jsonEncode(body),
      );
      if (result.isSuccess) {
        return TaskModel.fromJson(
          await compute<String, dynamic>(jsonDecode, result.body),
        );
      }
      return null;
    } catch (e) {
      AppLogger.error(LogCategory.network, 'updateTaskStatus error: $e');
      return null;
    }
  }

  Future<List<Map<String, dynamic>>> getTaskTemplates() async {
    try {
      final result = await _http.get(
        Uri.parse('$_baseUrl/tasks/templates'),
        headers: _headers,
      );
      if (result.isSuccess) {
        final List<dynamic> data = await compute<String, dynamic>(
          jsonDecode,
          result.body,
        );
        return data.cast<Map<String, dynamic>>();
      }
      return [];
    } catch (e) {
      AppLogger.error(LogCategory.network, 'getTaskTemplates error: $e');
      return [];
    }
  }
}
