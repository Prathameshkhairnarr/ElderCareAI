import 'dart:async';
import 'dart:ui';
import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:http/http.dart' as http;
import 'package:flutter/material.dart';
import 'package:flutter_background_service/flutter_background_service.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:another_telephony/telephony.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter_contacts/flutter_contacts.dart';
import 'package:permission_handler/permission_handler.dart';
import '../config/api_config.dart';
import 'sms_intelligence/sms_intelligence.dart';
import 'sms_intelligence/sms_verdict.dart';
import 'risk_score_engine.dart';
import 'risk_score_provider.dart';
import 'alert_policy.dart';
import 'app_logger.dart';
import 'voice_alert_service.dart';
import 'task_reminder_service.dart';
import 'guardian_sos_delivery.dart';

// NOTE: initializeBackgroundService() stub removed.
// The actual background init is initECAIBackground() at the bottom of this file.

// ── Constants ──
const String notificationChannelId = 'elder_care_alerts';
const String _serviceChannelId = 'elder_care_service';
const int notificationId = 888;
const String _baseUrl = ApiConfig.baseUrl;

// ── Dedup state (persistent) ──
const String _dedupKey = 'processed_sms_hashes';
const int _dedupCapacity = 300;

// ── Throttle for the periodic "all clear" backend sync ──
DateTime _lastSafeSyncAt = DateTime(2000);
const Duration _safeSyncThrottle = Duration(minutes: 15);

// ── Max message length to prevent OOM ──
const int _maxMessageLength = 2000;

// ── Contact cache ──
// Loading the full address book on every SMS cost hundreds of milliseconds
// and real battery in a background isolate. Cache the last-10-digit
// suffixes and refresh on a timer instead.
Set<String>? _contactSuffixes;
DateTime _contactsLoadedAt = DateTime(2000);
const Duration _contactCacheTtl = Duration(minutes: 30);

// ── Helpers ──

/// Content hash used for de-duplication and for the backend's idempotency
/// key. SHA-256 of the normalized text so the client and the server derive
/// the same value — `String.hashCode` is neither stable across platforms
/// nor comparable with the server's digest.
String messageHash(String text) {
  final normalized = text.toLowerCase().trim().replaceAll(RegExp(r'\s+'), ' ');
  return sha256.convert(utf8.encode(normalized)).toString();
}

/// The only messages worth discarding before analysis are the ones with no
/// analysable content.
///
/// There used to be an OTP pre-filter here that dropped anything containing
/// "otp", "code", "verification", "pin" or "password" together with four or
/// more digits. Measured against the corpus in test/support/, it silently
/// discarded OTP-phishing, KYC-phishing and UPI-PIN fraud — the three most
/// common ways Indian elders actually lose money — before the classifier
/// ever saw them. OTP handling now belongs to the engine, which has an
/// `otp` category for the legitimate ones.
bool hasNoAnalysableContent(String? body) {
  if (body == null) return true;
  final trimmed = body.trim();
  if (trimmed.length < 3) return true;
  return false;
}

/// Last-10-digit suffixes of every saved contact number.
Future<Set<String>> _contactSuffixSet() async {
  final now = DateTime.now();
  if (_contactSuffixes != null &&
      now.difference(_contactsLoadedAt) < _contactCacheTtl) {
    return _contactSuffixes!;
  }
  final out = <String>{};
  try {
    if (await Permission.contacts.isGranted) {
      final contacts = await FlutterContacts.getContacts(withProperties: true);
      for (final c in contacts) {
        for (final phone in c.phones) {
          final digits = phone.number.replaceAll(RegExp(r'[^\d]'), '');
          if (digits.length >= 10) {
            out.add(digits.substring(digits.length - 10));
          } else if (digits.isNotEmpty) {
            out.add(digits);
          }
        }
      }
    }
  } catch (e) {
    AppLogger.warn(LogCategory.sms, 'Contact cache load failed: $e');
    // Keep any previously cached set rather than losing contact awareness.
    if (_contactSuffixes != null) return _contactSuffixes!;
  }
  _contactSuffixes = out;
  _contactsLoadedAt = now;
  return out;
}

/// Invalidate the contact cache (call after the user edits contacts).
void invalidateContactCache() {
  _contactSuffixes = null;
  _contactsLoadedAt = DateTime(2000);
}

Future<bool> _isSavedContact(String sender) async {
  final normalized = sender.replaceAll(RegExp(r'[^\d]'), '');
  if (normalized.length < 10) return false; // DLT headers are not contacts
  final target = normalized.substring(normalized.length - 10);
  final suffixes = await _contactSuffixSet();
  return suffixes.contains(target);
}

/// Load `.env` into THIS isolate if it is not already loaded.
///
/// `dotenv.load()` runs in `main()`, on the main isolate. The background
/// service and the killed-app SMS handler are separate isolates with their
/// own memory, so without this they have no environment at all: every
/// `ApiConfig` key read there threw `NotInitializedError`, which on this
/// isolate is unhandled because there is no `runZonedGuarded` around it.
/// That is how a scam SMS arriving while the app was killed could take the
/// protection service down.
///
/// ApiConfig also tolerates an unloaded dotenv now, so this is what makes
/// voice alerts and the AI brain actually work in the background rather
/// than silently degrade.
Future<void> ensureEnvLoaded() async {
  try {
    if (dotenv.isInitialized && dotenv.env.isNotEmpty) return;
    await dotenv.load(fileName: '.env');
    AppLogger.info(
      LogCategory.lifecycle,
      'dotenv loaded in background isolate',
    );
  } catch (e) {
    AppLogger.warn(
      LogCategory.lifecycle,
      'dotenv unavailable in background isolate: $e — '
      'continuing with built-in defaults',
    );
  }
}

/// Record a hash as seen. Returns false when it was already present.
Future<bool> claimMessageHash(SharedPreferences prefs, String hash) async {
  final recent = prefs.getStringList(_dedupKey) ?? <String>[];
  if (recent.contains(hash)) return false;
  recent.add(hash);
  while (recent.length > _dedupCapacity) {
    recent.removeAt(0);
  }
  await prefs.setStringList(_dedupKey, recent);
  return true;
}

// ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
//  CORE SMS INTELLIGENCE PIPELINE
// ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━

/// Process an SMS through the full intelligence pipeline.
/// Called from both foreground and background handlers.
/// NEVER crashes — all exceptions swallowed defensively.
Future<void> processSms(String body, String sender) async {
  try {
    // Truncate oversized messages to prevent OOM
    final safeBody = body.length > _maxMessageLength
        ? body.substring(0, _maxMessageLength)
        : body;

    final prefs = await SharedPreferences.getInstance();

    // Both background entry points land here, so this is the one place
    // that guarantees the isolate has its environment before anything
    // touches ApiConfig. It is a no-op once loaded.
    await ensureEnvLoaded();

    // ── STEP 1: Sender identity (cached address-book lookup) ──
    final isContact = await _isSavedContact(sender);

    // ── STEP 2: Analysis — on device, no network ──
    await SmsIntelligence.warmUp(
      promotedHeaders: (prefs.getStringList('user_promoted_dlt_headers') ?? [])
          .toSet(),
    );

    final verdict = SmsIntelligence.analyze(
      safeBody,
      sender: sender,
      isContact: isContact,
      priorReports: _reputationFor(prefs, sender),
      receivedAt: DateTime.now(),
    );

    AppLogger.info(
      LogCategory.sms,
      'SMS ${verdict.category.label} action=${verdict.action.name} '
      'score=${verdict.fraudScore} sender=${verdict.senderClass.name}',
    );

    // Nothing to record at all.
    if (verdict.action == SmsAction.ignore) return;

    // ── STEP 3: File it under its category, whatever it is ──
    await _saveLocalResult(prefs, sender, safeBody, verdict);

    // ── STEP 4: Risk score — only confirmed fraud moves it ──
    //
    // This is the fix for "the app treats every SMS as a scam and pushes
    // the score up". Benign categories and the `watch` tier report
    // affectsRiskScore == false, so bills, promos, OTPs and borderline
    // messages leave the score untouched. A safe message still nudges the
    // score down so it decays with ordinary traffic.
    final updatedScore = await RiskScoreEngine.recordEvent(
      isScam: verdict.affectsRiskScore,
      riskScore: verdict.fraudScore,
    );

    // ── STEP 5: Backend sync ──
    if (verdict.visibleToGuardian) {
      await _syncWithBackend(safeBody, sender, verdict);
      try {
        RiskScoreProvider().onThreatEvent();
      } catch (_) {
        // Background isolate has no UI provider — safe to ignore.
      }
    } else {
      // Periodic all-clear so the server-side score decays too. The old
      // code set a timestamp here and never sent anything, which left the
      // backend's SAFE decay path unreachable.
      final now = DateTime.now();
      if (now.difference(_lastSafeSyncAt) > _safeSyncThrottle) {
        _lastSafeSyncAt = now;
        await _syncWithBackend(safeBody, sender, verdict);
      }
    }

    // ── STEP 6: Alert the elder, only for fraud ──
    if (!verdict.alertsElder) {
      if (verdict.action == SmsAction.watch) {
        AppLogger.info(
          LogCategory.sms,
          'Recorded for guardian review, elder not alerted: '
          '${verdict.explanation}',
        );
      }
      return;
    }

    await _recordSafetyAlert(prefs, sender, safeBody, verdict);
    await _bumpReputation(prefs, sender);

    final allowed = AlertPolicy.shouldAlert(
      currentRiskScore: updatedScore,
      smsRiskScore: verdict.fraudScore,
      scamType: verdict.category.label,
      isCritical: verdict.action == SmsAction.block,
    );
    if (!allowed) {
      AppLogger.info(LogCategory.sms, 'Alert suppressed by cooldown policy');
      return;
    }

    final title = verdict.action == SmsAction.block
        ? '🚨 Dhokhadhadi ka message'
        : '⚠️ Sandigdh message';
    _showNotification('$title — $sender', verdict.elderReason, true);

    if (verdict.action == SmsAction.block) {
      _speakScamWarning(sender, verdict.elderReason);
    }
  } catch (e, stackTrace) {
    AppLogger.error(LogCategory.sms, 'CRITICAL ERROR in processSms: $e');
    assert(() {
      // ignore: avoid_print
      print(stackTrace);
      return true;
    }());
    // Suppress crash to prevent ANR or background service death
  }
}

/// Speak a scam warning without blocking the SMS pipeline.
///
/// Speech must be fire-and-forget. Awaiting it serialises message
/// processing behind text-to-speech: TTS initialisation enumerates every
/// installed voice (473 on the test device) and speaking the warning takes
/// seconds, so a burst of scam messages would stall the background isolate
/// for as long as it took to finish talking about the first one.
///
/// But fire-and-forget is exactly what caused the original crash: an async
/// failure with nothing attached to it becomes an unhandled error, and the
/// background isolate has no `runZonedGuarded`. The fix is to not await the
/// future while still attaching handlers to it, so the failure is logged
/// instead of escaping.
///
/// The elder has already been shown a notification by this point; speech is
/// an enhancement, never the only warning. VoiceAlertService does its own
/// de-duplication and rate limiting, so repeated calls are safe.
void _speakScamWarning(String sender, String reason) {
  try {
    VoiceAlertService()
        .speakAlert(
          'Saavdhan! $sender se aaya message dhokha ho sakta hai. '
          '$reason. Is message ka jawab na de, '
          'koi link na kholen, aur kisi ko OTP ya PIN na bataye.',
          priority: AlertPriority.high,
          category: AlertCategory.scam,
        )
        .timeout(const Duration(seconds: 30))
        .then((spoken) {
          if (!spoken) {
            AppLogger.info(
              LogCategory.sms,
              'Voice alert skipped by VoiceAlertService filters',
            );
          }
        })
        .catchError((Object e) {
          AppLogger.warn(LogCategory.sms, 'Voice alert failed: $e');
        });
  } catch (e) {
    // A synchronous throw before the future even exists.
    AppLogger.warn(LogCategory.sms, 'Voice alert could not start: $e');
  }
}

// ── Local persistence ──

Future<void> _saveLocalResult(
  SharedPreferences prefs,
  String sender,
  String body,
  SmsVerdict verdict,
) async {
  try {
    final results = prefs.getStringList('local_sms_results') ?? [];
    results.insert(
      0,
      jsonEncode({
        'sender': sender,
        'body': body,
        'riskScore': verdict.fraudScore,
        'category': verdict.category.name,
        'categoryLabel': verdict.category.label,
        'senderClass': verdict.senderClass.name,
        'action': verdict.action.name,
        'mechanisms': verdict.mechanisms.map((m) => m.name).toList(),
        'isFraud': verdict.isFraud,
        'explanation': verdict.explanation,
        'elderReason': verdict.elderReason,
        'isResolved': false,
        'timestamp': DateTime.now().toIso8601String(),
      }),
    );
    if (results.length > 50) results.removeRange(50, results.length);
    await prefs.setStringList('local_sms_results', results);
  } catch (e) {
    AppLogger.error(LogCategory.sms, 'Local SMS save failed: $e');
  }
}

Future<void> _recordSafetyAlert(
  SharedPreferences prefs,
  String sender,
  String body,
  SmsVerdict verdict,
) async {
  try {
    final alerts = prefs.getStringList('local_safety_alerts') ?? [];
    final severity = verdict.action == SmsAction.block
        ? (verdict.fraudScore >= 85 ? 'critical' : 'high')
        : 'medium';
    final preview = body.length > 100 ? '${body.substring(0, 100)}...' : body;
    alerts.insert(
      0,
      jsonEncode({
        'title': verdict.mechanisms.contains(FraudMechanism.hostileLink)
            ? 'Khatarnak link mila'
            : 'Dhokhadhadi ka SMS',
        'details': '${verdict.elderReason}\n\nFrom: $sender\nMessage: $preview',
        'alert_type': 'sms_fraud',
        'severity': severity,
        'category': verdict.category.name,
        'mechanisms': verdict.mechanisms.map((m) => m.name).toList(),
        'created_at': DateTime.now().toIso8601String(),
      }),
    );
    if (alerts.length > 100) alerts.removeRange(100, alerts.length);
    await prefs.setStringList('local_safety_alerts', alerts);
  } catch (e) {
    AppLogger.error(LogCategory.sms, 'Local alert save failed: $e');
  }
}

// ── Local sender reputation ──

const String _reputationKey = 'sms_sender_reputation';

int _reputationFor(SharedPreferences prefs, String sender) {
  try {
    final raw = prefs.getString(_reputationKey);
    if (raw == null) return 0;
    final map = jsonDecode(raw) as Map<String, dynamic>;
    final key = _reputationKeyFor(sender);
    final v = map[key];
    return v is int ? v : 0;
  } catch (_) {
    return 0;
  }
}

Future<void> _bumpReputation(SharedPreferences prefs, String sender) async {
  try {
    final raw = prefs.getString(_reputationKey);
    final map = raw == null
        ? <String, dynamic>{}
        : (jsonDecode(raw) as Map<String, dynamic>);
    final key = _reputationKeyFor(sender);
    final current = map[key];
    map[key] = (current is int ? current : 0) + 1;
    // Bound the store.
    if (map.length > 200) {
      final keys = map.keys.toList();
      for (final k in keys.take(map.length - 200)) {
        map.remove(k);
      }
    }
    await prefs.setString(_reputationKey, jsonEncode(map));
  } catch (_) {}
}

String _reputationKeyFor(String sender) {
  final digits = sender.replaceAll(RegExp(r'[^\d]'), '');
  if (digits.length >= 10) return digits.substring(digits.length - 10);
  return sender.toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]'), '');
}

/// Sync a verdict with the backend.
///
/// The engine's real category and confidence are sent, instead of the
/// three-value label the old payload carried. The server used to re-derive
/// confidence from that label as a flat 80 or 90, so a borderline message
/// and an obvious attack both reached the guardian dashboard as "80%".
Future<void> _syncWithBackend(
  String body,
  String sender,
  SmsVerdict verdict,
) async {
  try {
    final prefs = await SharedPreferences.getInstance();
    final token = prefs.getString('jwt_token');
    if (token == null) {
      AppLogger.warn(LogCategory.sms, 'No token, skipping backend sync');
      return;
    }

    final response = await http
        .post(
          Uri.parse('$_baseUrl/risk/sms-event'),
          headers: {
            'Content-Type': 'application/json',
            'Authorization': 'Bearer $token',
          },
          body: jsonEncode({
            'message_hash': messageHash(body),
            'sender': sender,
            'content': body,
            // Retained for older server builds that validate this field.
            'label': verdict.isFraud
                ? (verdict.mechanisms.contains(FraudMechanism.hostileLink)
                      ? 'PHISHING_LINK'
                      : 'SCAM')
                : 'SAFE',
            'category': verdict.category.name,
            'sender_class': verdict.senderClass.name,
            'action': verdict.action.name,
            'confidence': verdict.fraudScore,
            'mechanisms': verdict.mechanisms.map((m) => m.name).toList(),
            'explanation': verdict.explanation,
          }),
        )
        .timeout(const Duration(seconds: 10));

    if (response.statusCode == 200) {
      AppLogger.info(LogCategory.sms, 'Backend sync OK');
    } else {
      AppLogger.warn(
        LogCategory.sms,
        'Backend sync failed: ${response.statusCode}',
      );
    }
  } on TimeoutException catch (_) {
    AppLogger.warn(LogCategory.sms, 'Backend sync timed out');
  } catch (e) {
    AppLogger.error(LogCategory.sms, 'Backend sync error: $e');
    // Fail silently — on-device analysis already handled it.
  }
}

// ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
//  BACKGROUND SERVICE ENTRY POINTS
// ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━

/// Top-level handler for SMS received when app is in background isolate
@pragma('vm:entry-point')
Future<void> backgroundMessageHandler(SmsMessage message) async {
  WidgetsFlutterBinding.ensureInitialized();
  try {
    final body = message.body ?? '';
    final sender = message.address ?? 'Unknown';

    AppLogger.info(LogCategory.sms, 'BG SMS received from $sender');

    if (hasNoAnalysableContent(body)) {
      AppLogger.info(LogCategory.sms, 'BG SMS ignored: no content');
      return;
    }

    final prefs = await SharedPreferences.getInstance();
    if (!await claimMessageHash(prefs, messageHash(body))) {
      AppLogger.info(LogCategory.sms, 'BG SMS duplicate suppressed');
      return;
    }

    await processSms(body, sender);
  } catch (e) {
    AppLogger.error(LogCategory.sms, 'Error in backgroundMessageHandler: $e');
  }
}

/// Foreground service entry point
@pragma('vm:entry-point')
void onStart(ServiceInstance service) async {
  WidgetsFlutterBinding.ensureInitialized();
  try {
    AppLogger.info(LogCategory.lifecycle, 'Background service starting');
    DartPluginRegistrant.ensureInitialized();
    await ensureEnvLoaded();

    // Init notifications
    try {
      final notifPlugin = FlutterLocalNotificationsPlugin();
      const channel = AndroidNotificationChannel(
        notificationChannelId,
        'ElderCare Alerts',
        description: 'Alerts for detected scams and threats',
        importance: Importance.high,
      );
      await notifPlugin
          .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin
          >()
          ?.createNotificationChannel(channel);
    } catch (e) {
      AppLogger.error(
        LogCategory.lifecycle,
        'Notification channel init failed: $e',
      );
    }

    if (service is AndroidServiceInstance) {
      try {
        // CRITICAL: Set as foreground immediately to prevent kill
        await service.setAsForegroundService();

        service.on('setAsForeground').listen((_) {
          service.setAsForegroundService();
        });
        service.on('setAsBackground').listen((_) {
          service.setAsBackgroundService();
        });
      } catch (e) {
        AppLogger.error(
          LogCategory.lifecycle,
          'Service mode listener failed: $e',
        );
      }
    }

    final guardianTimer = Timer.periodic(
      const Duration(seconds: 10),
      (_) => GuardianSosDelivery.poll(),
    );
    unawaited(GuardianSosDelivery.poll());
    service.on('stopService').listen((_) {
      guardianTimer.cancel();
      service.stopSelf();
    });

    // ── Watchdog Timer: keeps service alive ──
    // Updates the notification periodically so Android knows the service is active
    Timer.periodic(const Duration(minutes: 5), (timer) async {
      if (service is AndroidServiceInstance) {
        if (await service.isForegroundService()) {
          service.setForegroundNotificationInfo(
            title: 'ElderCare AI Active',
            content: 'SMS intelligence monitoring active...',
          );
        }
      }
    });

    // ── Task Reminder Poller ──
    try {
      TaskReminderService().startPolling();
    } catch (e) {
      AppLogger.error(
        LogCategory.lifecycle,
        'TaskReminderService init failed: $e',
      );
    }

    // ── SMS Listener ──
    try {
      final Telephony telephony = Telephony.instance;

      // We rely on the Main isolate (sms_listener_service) to request permissions.
      // Requesting them here in the background isolate concurrently causes Android crashes.

      telephony.listenIncomingSms(
        onNewMessage: (SmsMessage message) async {
          final body = message.body ?? '';
          final sender = message.address ?? 'Unknown';

          AppLogger.info(LogCategory.sms, 'FG SMS received from $sender');

          if (hasNoAnalysableContent(body)) {
            AppLogger.info(LogCategory.sms, 'FG SMS ignored: no content');
            return;
          }

          try {
            // Content-hash dedup only.
            //
            // There used to be a blanket 3-second debounce here that
            // dropped any message arriving soon after another, regardless
            // of content. During an SMS burst — exactly when a scam
            // campaign lands — most messages were discarded unread. The
            // hash check already suppresses genuine duplicates, so the
            // debounce only ever cost coverage.
            final prefs = await SharedPreferences.getInstance();
            if (!await claimMessageHash(prefs, messageHash(body))) {
              AppLogger.info(LogCategory.sms, 'FG SMS duplicate suppressed');
              return;
            }

            AppLogger.info(LogCategory.sms, 'FG SMS → pipeline');
            await processSms(body, sender);
          } catch (e) {
            AppLogger.error(LogCategory.sms, 'Error in onNewMessage: $e');
          }
        },
        onBackgroundMessage: backgroundMessageHandler,
        listenInBackground: true,
      );
    } catch (e) {
      AppLogger.error(
        LogCategory.sms,
        'SMS listener init in BG service failed: $e',
      );
    }

    AppLogger.info(LogCategory.lifecycle, 'ElderCare SMS Intelligence active');
  } catch (e) {
    AppLogger.error(
      LogCategory.lifecycle,
      'Background service onStart FATAL: $e',
    );
    // Service degrades gracefully — does not crash
  }
}

// ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
//  NOTIFICATIONS
// ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━

/// Monotonic notification ids. The previous code used
/// `DateTime.now().millisecond`, which only spans 0–999 and collides often,
/// so a second alert would silently replace the first.
int _notificationSeq = 1000;
int _nextNotificationId() {
  _notificationSeq = _notificationSeq >= 0x7FFFFFF0
      ? 1000
      : _notificationSeq + 1;
  return _notificationSeq;
}

void _showNotification(String title, String body, bool isScam) async {
  try {
    final plugin = FlutterLocalNotificationsPlugin();
    await plugin.show(
      _nextNotificationId(),
      title,
      body,
      NotificationDetails(
        android: AndroidNotificationDetails(
          notificationChannelId,
          'ElderCare Alerts',
          channelDescription: 'Alerts for detected scams and threats',
          importance: Importance.max,
          priority: Priority.high,
          color: isScam ? Colors.red : Colors.green,
          icon: 'ic_bg_service_small',
        ),
      ),
    );
  } catch (e) {
    AppLogger.error(LogCategory.sms, 'Notification error: $e');
  }
}

// ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
//  SERVICE INITIALIZATION
// ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━

Future<void> _createNotificationChannel() async {
  final plugin = FlutterLocalNotificationsPlugin();
  final androidPlugin = plugin
      .resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin
      >();

  // 1. Scam alert channel — HIGH importance (popup + sound)
  const alertChannel = AndroidNotificationChannel(
    notificationChannelId,
    'ElderCare Alerts',
    description: 'Alerts for detected scams and threats',
    importance: Importance.high,
  );
  await androidPlugin?.createNotificationChannel(alertChannel);

  // 2. Service channel — LOW importance (silent, no popup, persistent)
  const serviceChannel = AndroidNotificationChannel(
    _serviceChannelId,
    'ElderCare Background Service',
    description: 'Keeps SMS protection running in the background',
    importance: Importance.low,
    showBadge: false,
    enableVibration: false,
    playSound: false,
  );
  await androidPlugin?.createNotificationChannel(serviceChannel);
}

Future<void> initECAIBackground() async {
  final service = FlutterBackgroundService();

  // Create channel BEFORE starting service (Android 13+ crash prevention)
  await _createNotificationChannel();

  // Request battery optimization exemption (critical for OEM devices)
  // Without this, Xiaomi/Samsung/Huawei will kill the service aggressively
  try {
    await service.configure(
      androidConfiguration: AndroidConfiguration(
        onStart: onStart,
        autoStart: true,
        autoStartOnBoot: true,
        isForegroundMode: true,
        notificationChannelId: _serviceChannelId,
        initialNotificationTitle: 'ElderCare AI Active',
        initialNotificationContent: 'SMS intelligence monitoring active...',
        foregroundServiceNotificationId: notificationId,
      ),
      iosConfiguration: IosConfiguration(
        autoStart: true,
        onForeground: onStart,
        onBackground: (ServiceInstance service) {
          return true;
        },
      ),
    );
  } catch (e) {
    AppLogger.error(
      LogCategory.lifecycle,
      'Background service configure failed: $e',
    );
  }

  service.startService();
}
