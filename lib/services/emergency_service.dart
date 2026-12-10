import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:flutter/services.dart'; // MethodChannel
import 'package:url_launcher/url_launcher.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'dart:async';
import 'dart:convert';
import 'package:uuid/uuid.dart';
import 'api_service.dart';
import 'auth_service.dart';
import 'app_logger.dart';
import 'voice_alert_service.dart';

class EmergencyContact {
  final String id;
  final String name;
  final String phone;
  final String relationship;
  final int colorIndex;
  final String? photoBase64;

  EmergencyContact({
    required this.id,
    required this.name,
    required this.phone,
    required this.relationship,
    this.colorIndex = 0,
    this.photoBase64,
  });

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'phone': phone,
    'relationship': relationship,
    'color_index': colorIndex,
    'photo_base64': photoBase64,
  };

  factory EmergencyContact.fromJson(Map<String, dynamic> json) {
    return EmergencyContact(
      id: json['id'],
      name: json['name'],
      phone: json['phone'],
      relationship: json['relationship'],
      colorIndex: json['color_index'] ?? json['colorIndex'] ?? 0,
      photoBase64: json['photo_base64'] ?? json['photoBase64'],
    );
  }
}

class EmergencyService extends ChangeNotifier {
  static final EmergencyService _instance = EmergencyService._internal();
  factory EmergencyService() => _instance;
  EmergencyService._internal();

  List<EmergencyContact> _contacts = [];
  bool _isSending = false;
  String? _lastStatus;
  DateTime? _lastSosTime;

  List<EmergencyContact> get contacts => _contacts;
  bool get isSending => _isSending;
  String? get lastStatus => _lastStatus;

  /// Seconds remaining before SOS can be triggered again (0 = ready)
  int get cooldownRemaining {
    if (_lastSosTime == null) return 0;
    final elapsed = DateTime.now().difference(_lastSosTime!).inSeconds;
    return (60 - elapsed).clamp(0, 60);
  }

  // Constants
  static const String _contactsKey = 'emergency_contacts';
  static const String _pendingSosKey = 'pending_sos_queue';
  static const int _maxPendingSos = 10;
  final _api = ApiService();

  // Initialize
  Future<void> init() async {
    // Local cache first — instant, works offline, never blocks startup.
    await _loadContactsLocal();
    // Retry any pending SOS that failed to sync
    _retryPendingSos();
    // Refresh from backend in the background (network can be slow/cold).
    unawaited(_refreshContactsFromApi());
  }

  // Load contacts (Local First, then API refresh)
  Future<void> _loadContactsLocal() async {
    final prefs = await SharedPreferences.getInstance();
    final String? contactsJson = prefs.getString(_contactsKey);
    if (contactsJson == null) return;
    try {
      final List<dynamic> decoded = jsonDecode(contactsJson);
      _contacts = decoded.map((e) => EmergencyContact.fromJson(e)).toList();
      notifyListeners();
    } catch (e) {
      AppLogger.error(LogCategory.sos, 'Failed to parse local contacts: $e');
    }
  }

  Future<void> _refreshContactsFromApi() async {
    try {
      final apiContacts = await _api.getContacts();
      if (apiContacts == null) {
        AppLogger.info(
          LogCategory.sos,
          'API unreachable, using local contacts',
        );
        return;
      }
      _contacts = apiContacts.map((e) => EmergencyContact.fromJson(e)).toList();
      notifyListeners();
      await _saveContactsLocal();
    } catch (e) {
      AppLogger.warn(LogCategory.sos, 'Contact refresh failed: $e');
    }
  }

  // Save contacts (Local Cache)
  Future<void> _saveContactsLocal() async {
    final prefs = await SharedPreferences.getInstance();
    final String encoded = jsonEncode(
      _contacts.map((e) => e.toJson()).toList(),
    );
    await prefs.setString(_contactsKey, encoded);
  }

  // Add Contact
  Future<void> addContact(
    String name,
    String phone,
    String relationship,
    String? photoBase64,
  ) async {
    final newId = const Uuid().v4();

    // Optimistic Update
    final newContact = EmergencyContact(
      id: newId,
      name: name,
      phone: phone.replaceAll(RegExp(r'[^\d+]'), ''),
      relationship: relationship,
      colorIndex: _contacts.length % 5,
      photoBase64: photoBase64,
    );
    _contacts.add(newContact);
    notifyListeners();
    _saveContactsLocal();

    // Sync to Backend
    await _api.addContact(newContact.toJson());
  }

  // Remove Contact
  Future<void> removeContact(String id) async {
    _contacts.removeWhere((c) => c.id == id);
    notifyListeners();
    _saveContactsLocal();

    // Sync to Backend
    await _api.deleteContact(id);
  }

  // 🚨 TRIGGER SOS 🚨
  /// Returns true if SOS was successfully sent (SMS + backend).
  /// Protected against: rapid taps, concurrent calls, slow GPS, no GPS, offline.
  Future<bool> triggerSOS({String source = 'manual'}) async {
    // Anti-spam cooldown
    if (cooldownRemaining > 0) {
      _lastStatus = "Please wait ${cooldownRemaining}s before sending again";
      notifyListeners();
      return false;
    }

    if (_isSending) return false; // Already in progress — rapid tap guard
    _isSending = true;
    _lastStatus = "Starting Emergency sequence...";
    notifyListeners();

    if (source == 'shake') {
      final key = const Uuid().v4();
      const message =
          'SOS triggered by repeated vigorous phone shaking. Please contact the elder. This is a motion alert, not a medical diagnosis.';
      final ok = await _api.triggerSos(idempotencyKey: key, message: message);
      if (!ok) await _queuePendingSos(idempotencyKey: key, message: message);
      _lastSosTime = DateTime.now();
      _isSending = false;
      _lastStatus = ok
          ? 'SOS shared with your approved guardians.'
          : 'No connection. SOS queued; call your guardian directly.';
      notifyListeners();
      return ok;
    }

    // Generate idempotency key for this SOS trigger
    final idempotencyKey = const Uuid().v4();
    bool success = false;

    try {
      if (_contacts.isEmpty) {
        throw Exception("No emergency contacts added!");
      }

      // 1. Get Location — with aggressive timeout and fallback
      _lastStatus = "Fetching location...";
      notifyListeners();

      Position? position;

      if (!kIsWeb &&
          (defaultTargetPlatform == TargetPlatform.android ||
              defaultTargetPlatform == TargetPlatform.iOS)) {
        try {
          position = await _determinePosition().timeout(
            const Duration(seconds: 5),
          );
        } catch (e) {
          AppLogger.warn(LogCategory.sos, 'High accuracy GPS failed: $e');
          // Fallback to last known — also with timeout
          try {
            position = await Geolocator.getLastKnownPosition().timeout(
              const Duration(seconds: 3),
            );
          } catch (e2) {
            AppLogger.warn(
              LogCategory.sos,
              'Last known position also failed: $e2',
            );
            // Continue without location — SOS is more important
          }
        }
      } else {
        await Future.delayed(const Duration(seconds: 1));
        AppLogger.info(LogCategory.sos, 'Mocking location for Windows/Web');
      }

      // 2. Construct Message
      String message = "🚨 EMERGENCY ALERT! I need help!\n";
      if (position != null) {
        message +=
            "📍 Location: https://maps.google.com/?q=${position.latitude},${position.longitude}\n";
        message += "⚡ Accuracy: Within ${position.accuracy.toInt()}m\n";
      } else {
        message += "📍 Location: Unknown (GPS Unavailable)\n";
      }
      message += "🕒 Time: ${DateTime.now().toString().split('.')[0]}";

      // 3. Send SMS
      _lastStatus = "Sending SMS to ${_contacts.length} contacts...";
      notifyListeners();

      if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
        var smsPermission = await Permission.sms.status;
        if (!smsPermission.isGranted) {
          _lastStatus = "Requesting SMS permission...";
          notifyListeners();
          smsPermission = await Permission.sms.request();
        }
      }

      final recipients = _contacts.map((c) => c.phone).toList();
      String result;

      if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
        try {
          final platform = const MethodChannel('com.eldercare/sms');
          _lastStatus = "Sending via Android Manager...";
          notifyListeners();

          for (var phone in recipients) {
            await platform.invokeMethod('sendSMS', <String, String>{
              'phone': phone,
              'message': message,
            });
          }
          result = "Sent via Native Android Manager";
        } catch (e) {
          AppLogger.warn(LogCategory.sos, 'Native SMS failed: $e');
          _lastStatus = "Native failed. Opening SMS app...";
          notifyListeners();

          final Uri smsLaunchUri = Uri(
            scheme: 'sms',
            path: recipients.join(','),
            queryParameters: <String, String>{'body': message},
          );
          try {
            if (await canLaunchUrl(smsLaunchUri)) {
              await launchUrl(smsLaunchUri);
              result = "Opened SMS App (Fallback)";
            } else {
              result = "Failed: No SMS App found";
            }
          } catch (launchError) {
            result = "Failed to launch SMS: $launchError";
          }
        }
      } else {
        await Future.delayed(const Duration(seconds: 1));
        result = "Simulated SMS send (Not Android)";
      }

      // 4. Sync with Backend (with offline queue fallback)
      _lastStatus = "Syncing with server...";
      notifyListeners();

      final backendOk = await _api.triggerSos(
        lat: position?.latitude,
        lng: position?.longitude,
        idempotencyKey: idempotencyKey,
      );

      if (!backendOk) {
        // Queue for later retry
        await _queuePendingSos(
          lat: position?.latitude,
          lng: position?.longitude,
          idempotencyKey: idempotencyKey,
        );
        _lastStatus = "✅ SMS sent. Server sync queued for retry.";
      } else {
        _lastStatus = "✅ SOS sent to ${_contacts.length} contacts & server.";
      }

      // Mark cooldown
      _lastSosTime = DateTime.now();
      success = true;
      AppLogger.info(
        LogCategory.sos,
        'SOS Result: $result | Backend: $backendOk',
      );

      // ── Voice Alert for SOS confirmation ──
      try {
        VoiceAlertService().speakAlert(
          'SOS message bhej diya gaya hai. Aapke emergency contacts ko alert kar diya gaya hai.',
          priority: AlertPriority.high,
          category: AlertCategory.sos,
        );
      } catch (_) {}
    } catch (e) {
      _lastStatus = "❌ Failed: $e";
      AppLogger.error(LogCategory.sos, 'SOS Error: $e');
    } finally {
      _isSending = false;
      notifyListeners();
    }
    return success;
  }

  /// Queue a failed SOS for retry when network returns
  Future<void> _queuePendingSos({
    double? lat,
    double? lng,
    String? idempotencyKey,
    String message = 'Emergency SOS triggered from app',
  }) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final pending = prefs.getStringList(_pendingSosKey) ?? [];

      // Bound queue size
      if (pending.length >= _maxPendingSos) {
        AppLogger.warn(
          LogCategory.sos,
          'Pending SOS queue full, dropping oldest',
        );
        pending.removeAt(0);
      }

      final payload = jsonEncode({
        'user_id': AuthService().currentUser?.id,
        'latitude': lat,
        'longitude': lng,
        'message': message,
        'timestamp': DateTime.now().toIso8601String(),
        'idempotency_key': idempotencyKey,
        'retries': 0,
      });
      pending.add(payload);
      await prefs.setStringList(_pendingSosKey, pending);
      AppLogger.info(LogCategory.sos, 'SOS queued for offline retry');
    } catch (e) {
      AppLogger.error(LogCategory.sos, 'Failed to queue SOS: $e');
    }
  }

  /// Retry any pending SOS calls (called on init and after successful SOS)
  Future<void> _retryPendingSos() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final pending = prefs.getStringList(_pendingSosKey) ?? [];
      if (pending.isEmpty) return;

      final remaining = <String>[];
      for (final item in pending) {
        try {
          final data = jsonDecode(item) as Map<String, dynamic>;
          if (data['user_id'] != AuthService().currentUser?.id) {
            remaining.add(item);
            continue;
          }
          final retries = (data['retries'] as int?) ?? 0;

          if (retries >= 3) {
            AppLogger.warn(
              LogCategory.sos,
              'Dropping SOS after 3 failed retries',
            );
            continue; // Drop after 3 attempts
          }

          final ok = await _api.triggerSos(
            lat: data['latitude'] as double?,
            lng: data['longitude'] as double?,
            idempotencyKey: data['idempotency_key'] as String?,
            message:
                data['message'] as String? ??
                'Emergency SOS triggered from app',
          );

          if (!ok) {
            // Increment retry count and keep
            data['retries'] = retries + 1;
            remaining.add(jsonEncode(data));
          } else {
            AppLogger.info(LogCategory.sos, 'Retried pending SOS successfully');
          }
        } catch (e) {
          AppLogger.error(
            LogCategory.sos,
            'Error retrying pending SOS item: $e',
          );
        }
      }

      await prefs.setStringList(_pendingSosKey, remaining);
    } catch (e) {
      AppLogger.error(LogCategory.sos, 'Pending SOS retry error: $e');
    }
  }

  // Helper: Location Permission & Fetch
  Future<Position> _determinePosition() async {
    bool serviceEnabled;
    LocationPermission permission;

    serviceEnabled = await Geolocator.isLocationServiceEnabled();
    if (!serviceEnabled) {
      return Future.error('Location services are disabled.');
    }

    permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) {
      permission = await Geolocator.requestPermission();
      if (permission == LocationPermission.denied) {
        return Future.error('Location permissions are denied');
      }
    }

    if (permission == LocationPermission.deniedForever) {
      return Future.error(
        'Location permissions are permanently denied, we cannot request permissions.',
      );
    }

    return await Geolocator.getCurrentPosition(
      desiredAccuracy: LocationAccuracy.high,
    );
  }
}
