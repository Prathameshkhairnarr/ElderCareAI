import '../models/alert_model.dart';
import '../models/task_model.dart';

class GuardianCounts {
  final int elders, pendingTasks, pendingSos, vedaConnections;
  const GuardianCounts(
    this.elders,
    this.pendingTasks,
    this.pendingSos,
    this.vedaConnections,
  );
  factory GuardianCounts.fromRecords(
    List<ElderStatsModel> elders,
    List<TaskModel> tasks,
    List<AlertModel> alerts,
    List<Map<String, dynamic>> connections,
  ) {
    final ids = elders.map((e) => e.id).toSet();
    return GuardianCounts(
      ids.length,
      tasks
          .where(
            (t) =>
                ids.contains(t.elderId) &&
                const {'pending', 'snoozed', 'missed'}.contains(t.status),
          )
          .length,
      alerts
          .where(
            (a) =>
                ids.contains(a.elderId) &&
                !a.isRead &&
                (a.type.toLowerCase().contains('sos') ||
                    a.type.toLowerCase().contains('emergency')),
          )
          .length,
      connections
          .where(
            (c) =>
                ids.contains(c['elder_id']) &&
                c['status'] == 'approved' &&
                c['veda_enabled'] == true &&
                c['veda_approved'] == true,
          )
          .length,
    );
  }
}
