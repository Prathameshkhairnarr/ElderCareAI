import 'package:flutter/material.dart';
import '../models/alert_model.dart';
import '../models/task_model.dart';
import '../models/guardian_home_data.dart';
import '../screens/guardian_demo_style.dart';

class GuardianHomeSections extends StatefulWidget {
  final List<ElderStatsModel> elders;
  final GuardianHomeData data;
  final DateTime? refreshedAt;
  final String Function(ElderStatsModel) name;
  final void Function(ElderStatsModel) onElder;
  final void Function(TaskModel) onTask;
  final void Function(AlertModel) onAlert;
  final VoidCallback onReminders;
  const GuardianHomeSections({
    super.key,
    required this.elders,
    required this.data,
    required this.name,
    required this.onElder,
    required this.onTask,
    required this.onAlert,
    required this.onReminders,
    this.refreshedAt,
  });
  @override
  State<GuardianHomeSections> createState() => _GuardianHomeSectionsState();
}

class _GuardianHomeSectionsState extends State<GuardianHomeSections> {
  bool _expanded = false;
  String _name(int id) =>
      widget.name(widget.elders.firstWhere((e) => e.id == id));
  String _time(DateTime date) {
    final local = date.toLocal(), now = DateTime.now();
    final day =
        local.year == now.year &&
            local.month == now.month &&
            local.day == now.day
        ? 'Today'
        : MaterialLocalizations.of(context).formatMediumDate(local);
    return '$day, ${MaterialLocalizations.of(context).formatTimeOfDay(TimeOfDay.fromDateTime(local))}';
  }

  Widget _surface({required Widget child, required VoidCallback onTap}) =>
      Material(
        color: GuardianStyle.panel,
        borderRadius: BorderRadius.circular(22),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(padding: const EdgeInsets.all(18), child: child),
        ),
      );

  Widget _heading(String title, String action, VoidCallback tap) => Row(
    children: [
      Expanded(child: GTitle(title, size: 20)),
      TextButton(onPressed: tap, child: Text(action)),
    ],
  );

  Widget _badge(IconData icon) => Container(
    padding: const EdgeInsets.all(10),
    decoration: BoxDecoration(
      color: GuardianStyle.accent.withValues(alpha: .12),
      borderRadius: BorderRadius.circular(14),
    ),
    child: Icon(icon, color: GuardianStyle.accent, size: 24),
  );

  @override
  Widget build(BuildContext context) => GStack(
    gap: 18,
    children: [
      const GTitle("Today's progress", size: 20),
      for (final elder in widget.elders) _progress(elder),
      const SizedBox(height: 4),
      _heading('Next 24 hours', 'View all', widget.onReminders),
      if (widget.data.upcoming.isEmpty)
        _surface(
          onTap: widget.onReminders,
          child: Row(
            children: [
              _badge(Icons.event_available_rounded),
              const SizedBox(width: 14),
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'A clear day ahead',
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    SizedBox(height: 5),
                    GSmall('No upcoming reminders'),
                    SizedBox(height: 12),
                    Text(
                      'Plan a reminder',
                      style: TextStyle(
                        color: GuardianStyle.accent,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
              const Icon(
                Icons.arrow_forward_rounded,
                size: 20,
                color: GuardianStyle.accent,
              ),
            ],
          ),
        )
      else
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final task in widget.data.upcoming.take(5))
                Padding(
                  padding: const EdgeInsets.only(right: 12),
                  child: SizedBox(
                    width: 250,
                    child: _surface(
                      onTap: () => widget.onTask(task),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              _badge(Icons.notifications_active_outlined),
                              const Spacer(),
                              const Icon(
                                Icons.arrow_outward_rounded,
                                size: 20,
                                color: GuardianStyle.accent,
                              ),
                            ],
                          ),
                          const SizedBox(height: 16),
                          Text(
                            task.title,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 5),
                          GSmall(_name(task.elderId)),
                          const SizedBox(height: 16),
                          Text(
                            _time(task.scheduledTime!),
                            style: const TextStyle(
                              color: GuardianStyle.accent,
                              fontSize: 13,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      const SizedBox(height: 4),
      if (widget.data.activity.length > 1)
        _heading(
          'Latest updates',
          _expanded ? 'Show less' : 'View all',
          () => setState(() => _expanded = !_expanded),
        )
      else
        const GTitle('Latest updates', size: 20),
      if (widget.data.activity.isEmpty)
        Row(
          children: [
            _badge(Icons.update_rounded),
            const SizedBox(width: 14),
            const Expanded(child: GSmall('Shared updates will appear here.')),
          ],
        ),
      for (final event in widget.data.activity.take(_expanded ? 30 : 1))
        _activity(event),
    ],
  );

  Widget _activity(CareActivity event) => _surface(
    onTap: () {
      if (event.task != null) {
        widget.onTask(event.task!);
      } else {
        widget.onAlert(event.alert!);
      }
    },
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            _badge(
              event.alert != null
                  ? Icons.notifications_outlined
                  : event.title.startsWith('Completed:')
                  ? Icons.task_alt
                  : Icons.event_note_rounded,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                _name(event.elderId),
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
            ),
            const Icon(
              Icons.arrow_outward_rounded,
              size: 20,
              color: GuardianStyle.accent,
            ),
          ],
        ),
        const SizedBox(height: 14),
        Text(
          event.title,
          style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 8),
        GSmall(_time(event.at)),
      ],
    ),
  );

  Widget _progress(ElderStatsModel elder) {
    final tasks = widget.data.today
        .where((t) => t.elderId == elder.id)
        .toList();
    final done = tasks.where((t) => t.status == 'done').length;
    final last = widget.data.lastUpdate(elder.id);
    return _surface(
      onTap: () => widget.onElder(elder),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              SizedBox(
                width: 66,
                height: 66,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    SizedBox.expand(
                      child: CircularProgressIndicator(
                        value: tasks.isEmpty ? 0 : done / tasks.length,
                        strokeWidth: 5,
                        color: GuardianStyle.accent,
                        backgroundColor: Colors.white10,
                        semanticsLabel:
                            '${widget.name(elder)}: $done of ${tasks.length} tasks completed today',
                      ),
                    ),
                    Icon(
                      tasks.isEmpty
                          ? Icons.person_outline_rounded
                          : Icons.task_alt_rounded,
                      color: GuardianStyle.accent,
                      size: 28,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 18),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      widget.name(elder),
                      style: const TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      tasks.isEmpty
                          ? 'No tasks today'
                          : '$done / ${tasks.length} done',
                      style: const TextStyle(color: Colors.white70),
                    ),
                  ],
                ),
              ),
              const Icon(
                Icons.chevron_right_rounded,
                color: GuardianStyle.accent,
              ),
            ],
          ),
          const SizedBox(height: 18),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 7,
                ),
                decoration: BoxDecoration(
                  color: GuardianStyle.accent.withValues(alpha: .12),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: const Text(
                  'Care details',
                  style: TextStyle(
                    color: GuardianStyle.accent,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              if (tasks.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 7),
                  child: GSmall('${tasks.length - done} remaining'),
                ),
            ],
          ),
          const SizedBox(height: 12),
          GSmall(
            last == null
                ? 'No shared activity yet'
                : 'Last update · ${_time(last)}',
          ),
        ],
      ),
    );
  }
}
