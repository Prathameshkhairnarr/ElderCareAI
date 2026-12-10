import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import '../config/api_config.dart';
import '../models/alert_model.dart';
import '../models/sos_popup_window.dart';

/// Runs in the existing Android protection service as well as foreground fallback.
class GuardianSosDelivery {
  static bool _busy = false;
  static Future<void> poll() async {
    if (_busy) return;
    _busy = true;
    try {
      final p = await SharedPreferences.getInstance();
      await p.reload();
      final raw = p.getString('user_data'), token = p.getString('jwt_token');
      if (raw == null || token == null) return;
      final user = jsonDecode(raw) as Map<String, dynamic>;
      if (user['role'] != 'guardian') return;
      final response = await http
          .get(
            Uri.parse('${ApiConfig.baseUrl}/guardian/alerts'),
            headers: {'Authorization': 'Bearer $token'},
          )
          .timeout(const Duration(seconds: 8));
      if (response.statusCode != 200) return;
      await p.reload();
      if (p.getString('user_data') != raw || p.getString('jwt_token') != token)
        return;
      await deliver(
        (jsonDecode(response.body) as List)
            .map((a) => AlertModel.fromJson(a))
            .toList(),
        user['id'] as int,
      );
    } catch (_) {
      /* Retry on the next service tick. */
    } finally {
      _busy = false;
    }
  }

  static Future<void> deliver(List<AlertModel> alerts, int guardianId) async {
    final p = await SharedPreferences.getInstance();
    await p.reload();
    final plugin = FlutterLocalNotificationsPlugin();
    await plugin.initialize(
      const InitializationSettings(
        android: AndroidInitializationSettings('ic_bg_service_small'),
      ),
    );
    final now = DateTime.now();
    for (final a in alerts.where(SosPopupWindow.isSos)) {
      final key = 'guardian_${guardianId}_sos_delivered_${a.id}';
      if (p.getBool(key) == true) continue;
      final age = now.difference(a.createdAt);
      if (a.isRead || age.isNegative || age >= const Duration(minutes: 5)) {
        await p.setBool(key, true);
        continue;
      }
      await plugin.show(
        4000000 + a.id,
        'SOS · ${a.elderName ?? 'Your elder'}',
        a.details,
        const NotificationDetails(
          android: AndroidNotificationDetails(
            'guardian_sos',
            'Elder emergency alerts',
            channelDescription: 'SOS alerts from approved elders',
            importance: Importance.max,
            priority: Priority.high,
            onlyAlertOnce: true,
            category: AndroidNotificationCategory.alarm,
            icon: 'ic_bg_service_small',
          ),
        ),
      );
      await p.setBool(key, true);
    }
  }
}
