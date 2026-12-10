import 'alert_model.dart';
import 'task_model.dart';

class CareActivity {
  final int elderId;
  final String title;
  final DateTime at;
  final TaskModel? task;
  final AlertModel? alert;
  const CareActivity(
    this.elderId,
    this.title,
    this.at, {
    this.task,
    this.alert,
  });
}

/// Derived only from shared records; refreshing never changes activity times.
class GuardianHomeData {
  final List<TaskModel> today;
  final List<TaskModel> upcoming;
  final List<CareActivity> activity;
  GuardianHomeData._(this.today, this.upcoming, this.activity);

  factory GuardianHomeData(
    List<int> elderIds,
    List<TaskModel> tasks,
    List<AlertModel> alerts,
    DateTime now,
  ) {
    final ids = elderIds.toSet();
    final local = now.toLocal();
    final start = DateTime(local.year, local.month, local.day);
    final end = DateTime(local.year, local.month, local.day + 1);
    final horizon = now.add(const Duration(hours: 24));
    final shared = tasks.where((t) => ids.contains(t.elderId)).toList();
    final today = shared.where((t) {
      final due = t.scheduledTime;
      return due != null &&
          !due.isBefore(start) &&
          due.isBefore(end) &&
          t.status != 'cancelled';
    }).toList();
    final upcoming = shared.where((t) {
      final due = t.scheduledTime;
      return due != null &&
          !due.isBefore(now) &&
          due.isBefore(horizon) &&
          const ['pending', 'snoozed', 'missed'].contains(t.status);
    }).toList()..sort((a, b) => a.scheduledTime!.compareTo(b.scheduledTime!));
    final activity = <CareActivity>[
      for (final t in shared) ...[
        CareActivity(
          t.elderId,
          'Reminder added: ${t.title}',
          t.createdAt,
          task: t,
        ),
        if (t.status == 'done' && t.completedAt != null)
          CareActivity(
            t.elderId,
            'Completed: ${t.title}',
            t.completedAt!,
            task: t,
          ),
      ],
      for (final a in alerts)
        if (ids.contains(a.elderId))
          CareActivity(a.elderId!, a.title, a.createdAt, alert: a),
    ]..removeWhere((e) => e.at.isAfter(now));
    activity.sort((a, b) => b.at.compareTo(a.at));
    return GuardianHomeData._(today, upcoming, activity);
  }
  DateTime? lastUpdate(int elderId) =>
      activity.where((a) => a.elderId == elderId).firstOrNull?.at;
}
