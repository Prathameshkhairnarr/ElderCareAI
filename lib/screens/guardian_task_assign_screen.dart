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
    setState(() => _isLoading = true);
    try {
      final elders = await _apiService.getGuardianDashboard();
      final templates = await _apiService.getTaskTemplates();
      // Stub guardian ID 1 for now. Retrieve actual from current user.
      // Was a hardcoded 1; the endpoint 403s unless it matches the caller.
      final tasksRes = await _apiService.getGuardianAssignedTasks(
        AuthService().currentUser?.id ?? 0,
      );

      if (!mounted) return;
      setState(() {
        _elders = elders;
        final preferred = _selectedElderId ?? widget.initialElderId;
        _selectedElderId = elders.any((e) => e.id == preferred)
            ? preferred
            : elders.firstOrNull?.id;
        _templates = templates;
        if (tasksRes != null && tasksRes['tasks'] != null) {
          _assignedTasks = (tasksRes['tasks'] as List)
              .map((e) => TaskModel.fromJson(e))
              .toList();
        }
      });
    } catch (_) {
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
    if (_titleController.text.trim().isEmpty || _selectedElderId == null)
      return;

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
        const SnackBar(
          content: Text('Task bhej diya gaya! Elder ko voice reminder milega.'),
        ),
      );
      _titleController.clear();
      _descriptionController.clear();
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

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Care tasks')),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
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
                          ? 'Schedule a time (optional)'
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
                  const SizedBox(height: 16),
                  SwitchListTile(
                    title: const Text('Voice Reminder Enabled'),
                    value: _voiceReminderEnabled,
                    onChanged: (v) => setState(() => _voiceReminderEnabled = v),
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
                    'Today\'s Assigned Tasks',
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 8),
                  ..._assignedTasks
                      .map(
                        (t) => ListTile(
                          title: Text(t.title),
                          subtitle: Text(
                            'Status: ${t.status.toUpperCase()} | Priority: ${t.priority}',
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
