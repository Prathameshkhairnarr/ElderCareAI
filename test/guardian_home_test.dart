import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import '../lib/models/task_model.dart';
import '../lib/models/alert_model.dart';
import '../lib/models/guardian_home_data.dart';
import '../lib/widgets/guardian_home_sections.dart';

void main() {
  final now = DateTime(2026, 12, 10, 12);
  TaskModel task(
    int id,
    DateTime due, {
    String status = 'pending',
    int elder = 1,
  }) => TaskModel(
    id: id,
    guardianId: 2,
    elderId: elder,
    title: 'Walk $id',
    taskType: 'custom',
    iconKey: 'walk',
    scheduledTime: due,
    recurrence: 'none',
    status: status,
    priority: 'normal',
    createdAt: now.subtract(const Duration(days: 2)),
    completedAt: status == 'done'
        ? now.subtract(const Duration(hours: 1))
        : null,
  );
  final elder = ElderStatsModel(
    id: 1,
    elderName: 'Mum',
    elderPhone: '',
    riskScore: 0,
    unreadAlertsCount: 0,
    recentAlerts: [],
  );
  test(
    'today, 24 hour boundaries, linked records and actual activity timestamps',
    () {
      final data = GuardianHomeData(
        [1],
        [
          task(1, now.subtract(const Duration(hours: 2)), status: 'done'),
          task(2, now),
          task(3, now.add(const Duration(hours: 23))),
          task(4, now.add(const Duration(hours: 24))),
          task(5, now, elder: 99),
          task(6, now, status: 'cancelled'),
          task(7, now.subtract(const Duration(days: 1))),
        ],
        [],
        now,
      );
      expect(data.today.map((t) => t.id), [1, 2]);
      expect(data.upcoming.map((t) => t.id), [2, 3]);
      expect(data.lastUpdate(1), now.subtract(const Duration(hours: 1)));
      expect(data.activity.any((a) => a.elderId == 99), false);
      expect(GuardianHomeData([], [], [], now).activity, isEmpty);
    },
  );
  testWidgets('progress, reminder and activity rows open their real records', (
    tester,
  ) async {
    var elderTaps = 0, taskTaps = 0;
    final data = GuardianHomeData([1], [task(1, now)], [], now);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: GuardianHomeSections(
              elders: [elder],
              data: data,
              name: (e) => e.elderName,
              onElder: (_) => elderTaps++,
              onTask: (_) => taskTaps++,
              onAlert: (_) {},
              onReminders: () {},
            ),
          ),
        ),
      ),
    );
    expect(find.text('0 / 1 done'), findsOneWidget);
    await tester.tap(find.text('Mum').first);
    expect(elderTaps, 1);
    await tester.ensureVisible(find.text('Walk 1'));
    await tester.tap(find.text('Walk 1'));
    expect(taskTaps, 1);
    await tester.ensureVisible(find.text('Reminder added: Walk 1'));
    await tester.tap(find.text('Reminder added: Walk 1'));
    expect(taskTaps, 2);
    expect(tester.takeException(), isNull);
  });
}
