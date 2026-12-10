import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/alert_model.dart';
import 'auth_service.dart';
import 'api_service.dart';
import 'guardian_sos_delivery.dart';
import '../models/sos_popup_window.dart';

/// Poll-driven notifications while the Guardian app is running. Preferences and
/// delivered IDs are account-scoped so a refresh never replays old notifications.
class GuardianNotificationService {
  final _plugin = FlutterLocalNotificationsPlugin();
  bool _ready = false;
  bool _busy = false;

  Future<void> update(
    List<ElderStatsModel> elders,
    List<AlertModel> alerts,
  ) async {
    if (_busy) return;
    _busy = true;
    try {
      final user = AuthService().currentUser;
      if (user == null || user.role != UserRole.guardian) return;
      final prefs = await SharedPreferences.getInstance();
      final key = 'guardian_${user.id}_';
      if (!_ready) {
        await _plugin.initialize(
          const InitializationSettings(
            android: AndroidInitializationSettings('ic_bg_service_small'),
          ),
        );
        await _plugin
            .resolvePlatformSpecificImplementation<
              AndroidFlutterLocalNotificationsPlugin
            >()
            ?.requestNotificationsPermission();
        _ready = true;
      }
      await GuardianSosDelivery.deliver(alerts, user.id);
      final seen = (prefs.getStringList('${key}delivered') ?? []).toSet();
      for (final a in alerts) {
        if (SosPopupWindow.isSos(a)) continue;
        final id = a.id.toString();
        if (seen.contains(id)) continue;
        seen.add(id);
        final type = a.type.toLowerCase();
        final enabled = type.contains('sos')
            ? prefs.getBool('${key}sos') ?? true
            : type.contains('sms') || type.contains('scam')
            ? prefs.getBool('${key}sms') ?? true
            : prefs.getBool('${key}risk') ?? true;
        // Do not replay historical alerts when linking or reinstalling.
        final age = DateTime.now().difference(a.createdAt);
        if (enabled && !a.isRead && age.inMinutes >= 0 && age.inMinutes < 5) {
          await _show(a.id, '${a.elderName ?? 'Elder'}: ${a.title}', a.details);
        }
      }
      await prefs.setStringList('${key}delivered', seen.toList());
      for (final e in elders) {
        final riskKey = '${key}risk_high_${e.id}';
        final high = e.riskScore >= 75;
        if (high &&
            !(prefs.getBool(riskKey) ?? false) &&
            (prefs.getBool('${key}risk') ?? true)) {
          await _show(
            1000000 + e.id,
            '${e.elderName}: high risk',
            'Reported risk is ${e.riskScore}. Open their alerts to review.',
          );
        }
        await prefs.setBool(riskKey, high);
      }
      final now = DateTime.now();
      final today = '${now.year}-${now.month}-${now.day}';
      if (prefs.getBool('${key}overdue') ?? false) {
        final data = await ApiService().getGuardianAssignedTasks(user.id);
        final delivered = (prefs.getStringList('${key}overdue_delivered') ?? [])
            .toSet();
        for (final task in (data?['tasks'] as List? ?? [])) {
          final raw = task['scheduled_time'] as String?;
          if (raw == null || task['status'] == 'done') continue;
          final due = DateTime.tryParse(
            RegExp(r'(Z|[+-]\d{2}:\d{2})$').hasMatch(raw) ? raw : '${raw}Z',
          );
          final id = task['id'].toString();
          if (due != null && due.isBefore(now) && !delivered.contains(id)) {
            await _show(
              3000000 + (task['id'] as int),
              'Care task overdue',
              task['title'] as String,
            );
            delivered.add(id);
          }
        }
        await prefs.setStringList(
          '${key}overdue_delivered',
          delivered.toList(),
        );
      }

      if (elders.isNotEmpty &&
          now.hour >= 20 &&
          (prefs.getBool('${key}summary') ?? false) &&
          prefs.getString('${key}summary_date') != today) {
        final tasks = await ApiService().getGuardianAssignedTasks(user.id);
        if (tasks != null) {
          final summary = tasks['completion_summary'] as Map;
          await _show(
            2000000,
            'Your daily care summary',
            '${elders.length} linked elders · ${alerts.where((a) => !a.isRead).length} unread alerts · ${summary['pending']} pending reminders.',
          );
          await prefs.setString('${key}summary_date', today);
        }
      }
    } catch (_) {
      // Notification permission/platform failures must not block care data.
    } finally {
      _busy = false;
    }
  }

  Future<void> _show(int id, String title, String body) => _plugin.show(
    id,
    title,
    body,
    const NotificationDetails(
      android: AndroidNotificationDetails(
        'guardian_care',
        'Guardian care updates',
        channelDescription: 'Shared elder alerts and care summaries',
        importance: Importance.high,
        priority: Priority.high,
        icon: 'ic_bg_service_small',
      ),
    ),
  );
}
