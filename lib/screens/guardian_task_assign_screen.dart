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
  int _step = 0;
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
      _step = 0;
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

  Widget _choice(
    String title,
    IconData icon,
    bool selected,
    VoidCallback action,
  ) => Card(
    color: selected ? Theme.of(context).colorScheme.primaryContainer : null,
    child: ListTile(
      leading: Icon(icon),
      title: Text(title),
      trailing: Icon(selected ? Icons.check_circle : Icons.chevron_right),
      onTap: action,
    ),
  );

  Widget _questionFlow() {
    final questions = [
      'Who are we caring for?',
      'What should we remind them?',
      'When should we remind them?',
      'How would you like to remind them?',
      'Ready to send some care?',
    ];
    final elder = _elders.where((e) => e.id == _selectedElderId).firstOrNull;
    final canContinue = _step == 0
        ? elder != null
        : _step == 1
        ? _titleController.text.trim().isNotEmpty
        : true;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'A little care goes a long way.',
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: 20),
        Row(
          children: List.generate(
            5,
            (i) => Expanded(
              child: Container(
                height: 5,
                margin: const EdgeInsets.only(right: 6),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(8),
                  color: i <= _step
                      ? Theme.of(context).colorScheme.primary
                      : Theme.of(context).dividerColor,
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 12),
        Text('STEP ${_step + 1} OF 5'),
        const SizedBox(height: 16),
        Text(
          questions[_step],
          style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 20),
        AnimatedSize(
          duration: const Duration(milliseconds: 220),
          alignment: Alignment.topCenter,
          child: Column(
            key: ValueKey(_step),
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (_step == 0) ...[
                if (_elders.isEmpty)
                  const Card(
                    child: Padding(
                      padding: EdgeInsets.all(24),
                      child: Text(
                        'Your care circle is waiting. Link an elder from the Elders tab, then come back to create a reminder.',
                      ),
                    ),
                  ),
                ..._elders.map(
                  (e) => _choice(
                    e.elderName,
                    Icons.person_outline,
                    e.id == _selectedElderId,
                    () => setState(() => _selectedElderId = e.id),
                  ),
                ),
              ],
              if (_step == 1) ...[
                Text(
                  'Choose an idea for ${elder?.elderName ?? "your elder"}, or write your own.',
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: _templates
                      .map(
                        (t) => ChoiceChip(
                          label: Text(t['title']),
                          selected: _titleController.text == t['title'],
                          onSelected: (_) => _applyTemplate(t),
                        ),
                      )
                      .toList(),
                ),
                const SizedBox(height: 18),
                TextField(
                  controller: _titleController,
                  onChanged: (_) => setState(() {}),
                  decoration: const InputDecoration(
                    hintText: 'What would you like them to do?',
                    prefixIcon: Icon(Icons.edit_outlined),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _descriptionController,
                  maxLines: 2,
                  decoration: const InputDecoration(
                    hintText: 'Add a personal note (optional)',
                  ),
                ),
              ],
              if (_step == 2) ...[
                _choice(
                  'Right now',
                  Icons.bolt_outlined,
                  _scheduledTime == null,
                  () => setState(() => _scheduledTime = null),
                ),
                _choice(
                  _scheduledTime == null
                      ? 'Choose a date and time'
                      : _scheduledTime.toString().substring(0, 16),
                  Icons.schedule,
                  _scheduledTime != null,
                  _pickSchedule,
                ),
                const SizedBox(height: 20),
                const Text('Should this become a daily routine?'),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 10,
                  children: ['once', 'daily']
                      .map(
                        (v) => ChoiceChip(
                          label: Text(v == 'once' ? 'Just once' : 'Every day'),
                          selected: _recurrence == v,
                          onSelected: (_) => setState(() => _recurrence = v),
                        ),
                      )
                      .toList(),
                ),
              ],
              if (_step == 3) ...[
                const Text('How important is this reminder?'),
                ...['normal', 'important', 'critical'].map(
                  (v) => _choice(
                    v == 'normal'
                        ? 'A gentle nudge'
                        : v == 'important'
                        ? 'Important to remember'
                        : 'Needs extra attention',
                    Icons.notifications_outlined,
                    _priority == v,
                    () => setState(() {
                      _priority = v;
                      if (v == 'critical') _voiceReminderEnabled = true;
                    }),
                  ),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Read the reminder aloud'),
                  subtitle: const Text(
                    'Voice plays while the elder app is running.',
                  ),
                  value: _voiceReminderEnabled,
                  onChanged: _priority == 'critical'
                      ? null
                      : (v) => setState(() => _voiceReminderEnabled = v),
                ),
              ],
              if (_step == 4)
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(22),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(
                          Icons.favorite_outline,
                          size: 32,
                          color: Theme.of(context).colorScheme.primary,
                        ),
                        const SizedBox(height: 16),
                        Text(
                          elder?.elderName ?? '',
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
                        const SizedBox(height: 12),
                        Text(
                          _titleController.text,
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        if (_descriptionController.text.isNotEmpty)
                          Text(_descriptionController.text),
                        const SizedBox(height: 16),
                        Text(
                          '${_scheduledTime?.toString().substring(0, 16) ?? "Right now"} · ${_recurrence == "daily" ? "Every day" : "Just once"}',
                        ),
                        const SizedBox(height: 8),
                        Text(
                          'Priority: $_priority · Voice ${_voiceReminderEnabled ? "on" : "off"}',
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 24),
        Row(
          children: [
            if (_step > 0)
              TextButton(
                onPressed: () => setState(() => _step--),
                child: const Text('Back'),
              ),
            const Spacer(),
            FilledButton.icon(
              onPressed: !canContinue
                  ? null
                  : _step == 4
                  ? _submitTask
                  : () {
                      FocusScope.of(context).unfocus();
                      setState(() => _step++);
                    },
              icon: Icon(_step == 4 ? Icons.check : Icons.arrow_forward),
              label: Text(_step == 4 ? 'Save reminder' : 'Continue'),
            ),
          ],
        ),
      ],
    );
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
                  _questionFlow(),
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
                            '${t.status.toUpperCase()} Â· ${t.priority} Â· ${t.recurrence}\n${t.scheduledTime?.toLocal().toString().substring(0, 16) ?? "Send now"}',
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
