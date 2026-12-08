import 'package:flutter/material.dart';
import '../models/task_model.dart';
import '../models/alert_model.dart';
import '../services/api_service.dart';
import '../services/auth_service.dart';

class GuardianTaskAssignScreen extends StatefulWidget {
  final int? initialElderId;
  const GuardianTaskAssignScreen({super.key, this.initialElderId});

  @override
  _GuardianTaskAssignScreenState createState() =>
      _GuardianTaskAssignScreenState();
}

class _GuardianTaskAssignScreenState extends State<GuardianTaskAssignScreen> {
  final _apiService = ApiService();
  bool _isLoading = false;
  String? _loadError;
  List<Map<String, dynamic>> _templates = [];
  List<TaskModel> _assignedTasks = [];

  // Form State
  final _titleController = TextEditingController();
  final _descriptionController = TextEditingController();
  String _taskType = 'custom';
  String _iconKey = 'task_default';
  String _recurrence = 'once';
  DateTime? _scheduledTime;
  String _priority = 'normal';
  bool _voiceReminderEnabled = true;
  int? _selectedElderId;
  List<ElderStatsModel> _elders = [];

  @override
  void initState() {
    super.initState();
    _loadData();
  }

  Future<void> _loadData() async {
    setState(() {
      _isLoading = true;
      _loadError = null;
    });
    try {
      final elders = await _apiService.getGuardianDashboard();
      final templates = await _apiService.getTaskTemplates();
      final tasksRes = await _apiService.getGuardianAssignedTasks(
        AuthService().currentUser?.id ?? 0,
      );

      if (tasksRes == null) throw Exception('Could not load tasks');
      if (!mounted) return;
      setState(() {
        _elders = elders;
        final preferred = _selectedElderId ?? widget.initialElderId;
        _selectedElderId = elders.any((e) => e.id == preferred)
            ? preferred
            : elders.firstOrNull?.id;
        _templates = templates;
        if (tasksRes['tasks'] != null) {
          _assignedTasks = (tasksRes['tasks'] as List)
              .map((e) => TaskModel.fromJson(e))
              .toList();
        }
      });
    } catch (_) {
      if (mounted)
        setState(() => _loadError = 'Could not load care tasks. Please retry.');
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Could not load care tasks. Please retry.'),
          ),
        );
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<void> _pickSchedule() async {
    final now = DateTime.now();
    final date = await showDatePicker(
      context: context,
      initialDate: now,
      firstDate: now,
      lastDate: now.add(const Duration(days: 365)),
    );
    if (date == null || !mounted) return;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.now(),
    );
    if (time == null || !mounted) return;
    setState(
      () => _scheduledTime = DateTime(
        date.year,
        date.month,
        date.day,
        time.hour,
        time.minute,
      ),
    );
  }

  void _applyTemplate(Map<String, dynamic> template) {
    setState(() {
      _titleController.text = template['title'];
      _taskType = template['task_type'];
      _iconKey = template['icon_key'];
      _priority = template['priority'];
      if (_priority == 'critical') {
        _voiceReminderEnabled = true;
      }
    });
  }

  Future<void> _submitTask() async {
    if (_titleController.text.trim().isEmpty || _selectedElderId == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Choose an elder and enter a task title.'),
        ),
      );
      return;
    }
    if (_scheduledTime != null && _scheduledTime!.isBefore(DateTime.now())) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Choose a future time or clear the schedule.'),
        ),
      );
      return;
    }

    setState(() => _isLoading = true);
    final taskData = {
      'elder_id': _selectedElderId,
      'title': _titleController.text.trim(),
      'task_type': _taskType,
      'description': _descriptionController.text.trim(),
      'icon_key': _iconKey,
      'recurrence': _recurrence,
      if (_scheduledTime != null)
        'scheduled_time': _scheduledTime!.toUtc().toIso8601String(),
      'priority': _priority,
      'voice_reminder_enabled': _voiceReminderEnabled,
    };

    final result = await _apiService.createTask(taskData);
    if (!mounted) return;
    setState(() => _isLoading = false);

    if (result != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Reminder saved for your elder.')),
      );
      _titleController.clear();
      _descriptionController.clear();
      _scheduledTime = null;
      _loadData();
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Could not save this reminder. Please try again.'),
        ),
      );
    }
  }

  @override
  void dispose() {
    _titleController.dispose();
    _descriptionController.dispose();
    super.dispose();
  }

  Future<void> _taskAction(TaskModel task, String action) async {
    if (action == 'delete') {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Delete this reminder?'),
          content: Text(task.title),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Delete'),
            ),
          ],
        ),
      );
      if (confirmed != true) return;
    }
    final ok = action == 'delete'
        ? await _apiService.deleteTask(task.id)
        : await _apiService.updateTaskStatus(
                task.id,
                action,
                snoozeMinutes: action == 'snoozed' ? 30 : null,
              ) !=
              null;
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          ok ? 'Reminder updated.' : 'Could not update reminder. Please retry.',
        ),
      ),
    );
    if (ok) await _loadData();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Care tasks'),
        actions: [
          IconButton(
            onPressed: _isLoading ? null : _loadData,
            icon: const Icon(Icons.refresh),
            tooltip: 'Refresh tasks',
          ),
        ],
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (_loadError != null) ...[
                    Text(_loadError!),
                    TextButton(
                      onPressed: _loadData,
                      child: const Text('Retry'),
                    ),
                  ],
                  const Text(
                    'Care, one task at a time.',
                    style: TextStyle(
                      fontSize: 29,
                      height: 1.15,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 8),
                  SizedBox(
                    height: 50,
                    child: ListView.builder(
                      scrollDirection: Axis.horizontal,
                      itemCount: _templates.length,
                      itemBuilder: (context, index) {
                        final t = _templates[index];
                        return Padding(
                          padding: const EdgeInsets.only(right: 8.0),
                          child: ActionChip(
                            label: Text(t['title']),
                            onPressed: () => _applyTemplate(t),
                            backgroundColor: t['priority'] == 'critical'
                                ? Colors.red.shade100
                                : null,
                          ),
                        );
                      },
                    ),
                  ),
                  const SizedBox(height: 24),
                  const Text(
                    'Create a reminder',
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 8),
                  DropdownButtonFormField<int>(
                    value: _selectedElderId,
                    decoration: const InputDecoration(
                      labelText: 'For your elder',
                    ),
                    items: _elders
                        .map(
                          (e) => DropdownMenuItem(
                            value: e.id,
                            child: Text(e.elderName),
                          ),
                        )
                        .toList(),
                    onChanged: (id) => setState(() => _selectedElderId = id),
                  ),
                  if (_elders.isEmpty)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 12),
                      child: Text(
                        'Link an elder from the Elders tab before assigning a task.',
                      ),
                    ),
                  const SizedBox(height: 16),
                  TextField(
                    controller: _titleController,
                    decoration: const InputDecoration(
                      labelText: 'Task Title (e.g. Dawai lo)',
                    ),
                  ),
                  const SizedBox(height: 16),
                  TextField(
                    controller: _descriptionController,
                    decoration: const InputDecoration(
                      labelText: 'Description (optional)',
                    ),
                  ),
                  const SizedBox(height: 16),
                  DropdownButtonFormField<String>(
                    value: _priority,
                    decoration: const InputDecoration(labelText: 'Priority'),
                    items: const [
                      DropdownMenuItem(value: 'normal', child: Text('Normal')),
                      DropdownMenuItem(
                        value: 'important',
                        child: Text('Important'),
                      ),
                      DropdownMenuItem(
                        value: 'critical',
                        child: Text('Critical 🔴'),
                      ),
                    ],
                    onChanged: (v) {
                      setState(() {
                        _priority = v!;
                        if (_priority == 'critical')
                          _voiceReminderEnabled = true;
                      });
                    },
                  ),
                  const SizedBox(height: 16),
                  OutlinedButton.icon(
                    onPressed: _pickSchedule,
                    icon: const Icon(Icons.schedule),
                    label: Text(
                      _scheduledTime == null
                          ? 'Send now, or choose a time'
                          : _scheduledTime.toString().substring(0, 16),
                    ),
                  ),
                  const SizedBox(height: 16),
                  DropdownButtonFormField<String>(
                    value: _recurrence,
                    decoration: const InputDecoration(labelText: 'Repeat'),
                    items: const [
                      DropdownMenuItem(value: 'once', child: Text('Once')),
                      DropdownMenuItem(value: 'daily', child: Text('Daily')),
                    ],
                    onChanged: (v) => setState(() => _recurrence = v!),
                  ),
                  if (_scheduledTime != null)
                    TextButton(
                      onPressed: () => setState(() => _scheduledTime = null),
                      child: const Text('Clear schedule · send now'),
                    ),
                  const SizedBox(height: 16),
                  SwitchListTile(
                    title: const Text('Voice Reminder Enabled'),
                    subtitle: const Text(
                      'Voice reminders play while the elder app is running.',
                    ),
                    value: _voiceReminderEnabled,
                    onChanged: _priority == 'critical'
                        ? null
                        : (v) => setState(() => _voiceReminderEnabled = v),
                  ),
                  const SizedBox(height: 24),
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton(
                      onPressed: _selectedElderId == null ? null : _submitTask,
                      child: const Text('Assign Task'),
                    ),
                  ),
                  const SizedBox(height: 32),
                  const Text(
                    'Assigned tasks',
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 8),
                  if (_assignedTasks.isEmpty)
                    const Text('No reminders assigned yet.'),
                  ..._assignedTasks
                      .where((t) => t.elderId == _selectedElderId)
                      .map(
                        (t) => ListTile(
                          title: Text(t.title),
                          subtitle: Text(
                            '${t.status.toUpperCase()} · ${t.priority} · ${t.recurrence}\n${t.scheduledTime?.toLocal().toString().substring(0, 16) ?? "Send now"}',
                          ),
                          trailing: PopupMenuButton<String>(
                            onSelected: (action) => _taskAction(t, action),
                            itemBuilder: (_) => [
                              if (t.status != 'done')
                                const PopupMenuItem(
                                  value: 'done',
                                  child: Text('Mark complete'),
                                ),
                              if (t.status != 'done')
                                const PopupMenuItem(
                                  value: 'snoozed',
                                  child: Text('Snooze 30 minutes'),
                                ),
                              const PopupMenuItem(
                                value: 'delete',
                                child: Text('Delete'),
                              ),
                            ],
                          ),
                        ),
                      )
                      .toList(),
                ],
              ),
            ),
    );
  }
}
