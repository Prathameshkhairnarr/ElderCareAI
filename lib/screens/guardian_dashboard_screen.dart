import 'dart:async';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'guardian_demo_style.dart';
import '../widgets/dashboard_card.dart';
import '../widgets/guardian_care_card.dart';
import '../widgets/dashboard_profile_avatar.dart';
import 'guardian_task_assign_screen.dart';
import '../models/alert_model.dart';
import '../services/api_service.dart';
import '../services/auth_service.dart';
import '../services/guardian_notification_service.dart';
import 'profile/profile_screen.dart';
import 'guardian_veda_screen.dart';
import '../models/task_model.dart';
import '../models/guardian_counts.dart';
import '../models/guardian_home_data.dart';
import '../widgets/guardian_home_sections.dart';
import '../models/sos_popup_window.dart';

class GuardianDashboardScreen extends StatefulWidget {
  const GuardianDashboardScreen({super.key});
  @override
  State<GuardianDashboardScreen> createState() =>
      _GuardianDashboardScreenState();
}

class _GuardianDashboardScreenState extends State<GuardianDashboardScreen>
    with WidgetsBindingObserver {
  final _api = ApiService();
  final _notifications = GuardianNotificationService();
  List<ElderStatsModel> _elders = [];
  List<AlertModel> _alerts = [];
  List<Map<String, dynamic>> _connections = [];
  List<TaskModel> _tasks = [];
  bool _loading = true;
  bool _linking = false;
  bool _refreshing = false;
  String? _error;
  int _tab = 0;
  bool _upcomingAgenda = false, _saving = false;
  bool _overdue = false, _daily = false;
  VoidCallback? _sheetRefresh;
  final _phone = TextEditingController();
  int? _selected;
  final _nick = TextEditingController(), _taskTitle = TextEditingController();
  DateTime? _due, _synced;
  ElderStatsModel? get _elder =>
      _elders.where((e) => e.id == _selected).firstOrNull ??
      _elders.firstOrNull;
  Timer? _timer, _popupTimer;
  SosPopupWindow _popupWindow = SosPopupWindow();
  bool _popupLoaded = false;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
    _loadPrefs();
    _timer = Timer.periodic(
      const Duration(seconds: 5),
      (_) => _load(silent: true),
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    _popupTimer?.cancel();
    _nick.dispose();
    _phone.dispose();
    _taskTitle.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _timer?.cancel();
    if (state == AppLifecycleState.resumed) {
      _load(silent: true);
      profilePhotoRevision.value++;
      _timer = Timer.periodic(
        const Duration(seconds: 5),
        (_) => _load(silent: true),
      );
    }
  }

  GuardianCounts get _counts =>
      GuardianCounts.fromRecords(_elders, _tasks, _alerts, _connections);
  Future<void> _unlinkSelected() async {
    final e = _elder;
    if (e == null) return;
    final approved = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Unlink ${_name(e)}?'),
        content: const Text(
          'Shared records will be removed from your dashboard.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Unlink'),
          ),
        ],
      ),
    );
    if (approved != true) return;
    if (await _api.unlinkElder(e.id)) {
      await _load(silent: true);
    } else {
      _message('Could not unlink. Please retry.');
    }
  }

  void _schedulePopupExpiry() {
    _popupTimer?.cancel();
    final visible = _popupWindow.visible(_alerts, DateTime.now());
    if (visible.isEmpty) return;
    final expiry = visible
        .map((a) => _popupWindow.firstSeen[a.id]!.add(SosPopupWindow.lifetime))
        .reduce((a, b) => a.isBefore(b) ? a : b);
    final delay = expiry.difference(DateTime.now());
    _popupTimer = Timer(delay.isNegative ? Duration.zero : delay, () {
      if (mounted) {
        setState(() {});
        _schedulePopupExpiry();
      }
    });
  }

  Future<void> _load({bool silent = false}) async {
    if (_refreshing) return;
    _refreshing = true;
    if (!silent)
      setState(() {
        _loading = true;
        _error = null;
      });
    try {
      final results = await Future.wait<dynamic>([
        _api.getGuardianDashboard(),
        _api.getGuardianAlerts(),
        _api.careRequest('connections'),
        _api.getGuardianAssignedTasks(AuthService().currentUser!.id),
      ]);
      final elders = results[0] as List<ElderStatsModel>;
      final alerts = results[1] as List<AlertModel>;
      final connections = results[2] as List;
      final tasks = results[3] as Map<String, dynamic>?;
      if (tasks == null) throw StateError('Task refresh failed');
      if (!mounted) return;
      final prefs = await SharedPreferences.getInstance();
      final popupKey =
          'guardian_${AuthService().currentUser!.id}_popup_first_seen';
      if (!_popupLoaded) {
        final saved = <int, DateTime>{};
        for (final item in prefs.getStringList(popupKey) ?? []) {
          final parts = item.split('|');
          if (parts.length == 2) {
            final id = int.tryParse(parts[0]), time = int.tryParse(parts[1]);
            if (id != null && time != null)
              saved[id] = DateTime.fromMillisecondsSinceEpoch(time);
          }
        }
        _popupWindow = SosPopupWindow(saved);
        _popupLoaded = true;
      }
      _popupWindow.observe(alerts, DateTime.now());
      await prefs.setStringList(
        popupKey,
        _popupWindow.firstSeen.entries
            .map((e) => '${e.key}|${e.value.millisecondsSinceEpoch}')
            .toList(),
      );
      if (!mounted) return;
      _popupTimer?.cancel();
      final current = _popupWindow.visible(alerts, DateTime.now());
      if (current.isNotEmpty) {
        final expiry = current
            .map(
              (a) => _popupWindow.firstSeen[a.id]!.add(SosPopupWindow.lifetime),
            )
            .reduce((a, b) => a.isBefore(b) ? a : b);
        _popupTimer = Timer(
          expiry.difference(DateTime.now()).isNegative
              ? Duration.zero
              : expiry.difference(DateTime.now()),
          () {
            if (mounted) {
              setState(() {});
              _schedulePopupExpiry();
            }
          },
        );
      }
      setState(() {
        _elders = elders;
        _alerts = alerts;
        _connections = connections.cast<Map<String, dynamic>>();
        _tasks = ((tasks['tasks'] as List?) ?? [])
            .map((t) => TaskModel.fromJson(t))
            .where((t) => elders.any((e) => e.id == t.elderId))
            .toList();
        _error = null;
        _synced = DateTime.now();
        if (!_elders.any((e) => e.id == _selected) && _elders.isNotEmpty) {
          _selected = _elders.first.id;
          _nick.text =
              _connections
                  .where((r) => r['elder_id'] == _selected)
                  .firstOrNull?['nickname'] ??
              '';
        }
      });
      unawaited(_notifications.update(elders, alerts));
    } catch (_) {
      if (mounted)
        setState(
          () =>
              _error = 'Could not refresh care information. Please try again.',
        );
    } finally {
      _refreshing = false;
      if (mounted) setState(() => _loading = false);
    }
  }

  void _link() => _openSheet(
    'Link an elder',
    () => GStack(
      children: [
        const GSmall('Send a request. Your elder accepts it in their profile.'),
        TextField(
          controller: _phone,
          keyboardType: TextInputType.phone,
          decoration: const InputDecoration(
            labelText: 'Registered phone number',
            prefixIcon: Icon(Icons.phone_outlined),
          ),
        ),
        GButton(
          _linking ? 'Sending…' : 'Send request',
          _linking ? null : _sendRequest,
          primary: true,
        ),
      ],
    ),
  );
  Future<void> _openSheet(String title, Widget Function() content) async {
    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      backgroundColor: GuardianStyle.panel,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, update) {
          _sheetRefresh = () => update(() {});
          return SafeArea(
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                24,
                0,
                24,
                24 + MediaQuery.viewInsetsOf(ctx).bottom,
              ),
              child: SingleChildScrollView(
                child: GStack(children: [GTitle(title, size: 20), content()]),
              ),
            ),
          );
        },
      ),
    );
    _sheetRefresh = null;
  }

  void _newTask() =>
      _openSheet('New reminder', () => GStack(children: [_select(), _form()]));
  void _editNickname() => _openSheet(
    'Nickname',
    () => GStack(
      children: [
        const GSmall('Only you see this name.'),
        TextField(
          controller: _nick,
          maxLength: 60,
          decoration: const InputDecoration(hintText: 'Mum, Papa…'),
        ),
        GButton(
          _saving ? 'Saving…' : 'Save nickname',
          _saving
              ? null
              : () async {
                  await _saveNick();
                  _sheetRefresh?.call();
                },
          primary: true,
        ),
      ],
    ),
  );
  void _preferences() => _openSheet(
    'Notifications',
    () => GStack(
      children: [
        _setting('Overdue tasks', 'Updates while the app is active', _overdue, (
          v,
        ) async {
          await _pref('overdue', v);
          _sheetRefresh?.call();
        }),
        _setting(
          'Daily briefing',
          'After 8 pm while the app is active',
          _daily,
          (v) async {
            await _pref('summary', v);
            _sheetRefresh?.call();
          },
        ),
      ],
    ),
  );
  void _taskDetails(TaskModel t) => _openSheet(
    t.title,
    () => GStack(
      children: [
        Text(
          '${t.status == 'done' ? 'Completed' : 'Due'} · ${_time(t.scheduledTime)}',
        ),
        if (t.description?.isNotEmpty == true) Text(t.description!),
        GButton('Manage reminder', () {
          Navigator.pop(context);
          Navigator.push(
            context,
            MaterialPageRoute(
              builder: (_) =>
                  GuardianTaskAssignScreen(initialElderId: t.elderId),
            ),
          ).then((_) {
            if (mounted) _load(silent: true);
          });
        }),
        if (t.status != 'done')
          GButton('Remind now', () {
            final e = _elders.where((e) => e.id == t.elderId).firstOrNull;
            if (e != null) _sms(e, 'A reminder: ${t.title}');
          }, primary: true),
      ],
    ),
  );

  Future<void> _sendRequest() async {
    if (_linking) return;
    final phone = _phone.text.trim();
    if (!RegExp(
      r'^(?:91)?[0-9]{10}$',
    ).hasMatch(phone.replaceAll(RegExp(r'\D'), ''))) {
      _message('Enter a valid registered phone number.');
      return;
    }
    setState(() => _linking = true);
    _sheetRefresh?.call();
    try {
      await _api.careRequest(
        'requests',
        method: 'POST',
        body: {'elder_phone': phone},
      );
      _message(
        'Request sent. Your elder can accept in Profile → Guardian access.',
      );
      _phone.clear();
      await _load(silent: true);
    } catch (e) {
      _message('$e');
    } finally {
      if (mounted) {
        setState(() => _linking = false);
        _sheetRefresh?.call();
      }
    }
  }

  Future<void> _call(ElderStatsModel elder) async {
    final opened = await launchUrl(Uri(scheme: 'tel', path: elder.elderPhone));
    if (!opened && mounted)
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Unable to open the phone app.')),
      );
  }

  String _name(ElderStatsModel e) {
    final n =
        _connections
                .where((r) => r['elder_id'] == e.id)
                .firstOrNull?['nickname']
            as String? ??
        '';
    return n.isEmpty ? e.elderName : n;
  }

  void _message(String message) {
    if (mounted)
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(message)));
  }

  String _age(DateTime date) {
    final d = DateTime.now().difference(date);
    if (d.inMinutes < 1) return 'Just now';
    if (d.inMinutes < 60) return '${d.inMinutes} minutes ago';
    if (d.inHours < 24) return '${d.inHours} hours ago';
    return '${d.inDays} days ago';
  }

  String get _sync => _synced == null
      ? 'Awaiting refresh'
      : 'Records refreshed ${_age(_synced!).toLowerCase()}';
  String _time(DateTime? date) => date == null
      ? 'Any time'
      : TimeOfDay.fromDateTime(date.toLocal()).format(context);
  List<AlertModel> get _sos =>
      _alerts
          .where(
            (a) =>
                a.type.toLowerCase().contains('sos') ||
                a.type.toLowerCase().contains('emergency'),
          )
          .toList()
        ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
  Future<void> _loadPrefs() async {
    final p = await SharedPreferences.getInstance();
    final key = 'guardian_${AuthService().currentUser!.id}_';
    if (mounted)
      setState(() {
        _overdue = p.getBool('${key}overdue') ?? false;
        _daily = p.getBool('${key}summary') ?? false;
      });
  }

  Future<void> _pref(String name, bool value) async {
    final p = await SharedPreferences.getInstance();
    await p.setBool('guardian_${AuthService().currentUser!.id}_$name', value);
    if (mounted)
      setState(() {
        if (name == 'summary') {
          _daily = value;
        } else {
          _overdue = value;
        }
      });
  }

  void _choose(int? id) {
    setState(() {
      _selected = id;
      _nick.text =
          _connections
              .where((r) => r['elder_id'] == id)
              .firstOrNull?['nickname'] ??
          '';
    });
    _sheetRefresh?.call();
  }

  Future<void> _saveNick() async {
    if (_elder == null || _saving) return;
    setState(() => _saving = true);
    _sheetRefresh?.call();
    try {
      await _api.careRequest(
        'connections/${_elder!.id}',
        method: 'PATCH',
        body: {
          'nickname': _nick.text.trim(),
          'veda_enabled':
              _connections
                  .where((r) => r['elder_id'] == _elder!.id)
                  .firstOrNull?['veda_enabled'] ??
              false,
        },
      );
      await _load(silent: true);
      _message('Nickname saved.');
      if (_sheetRefresh != null && mounted) Navigator.pop(context);
    } catch (e) {
      _message('$e');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _pickDue() async {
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
    if (time != null && mounted)
      setState(
        () => _due = DateTime(
          date.year,
          date.month,
          date.day,
          time.hour,
          time.minute,
        ),
      );
    _sheetRefresh?.call();
  }

  Future<void> _assign({String? title}) async {
    if (_elder == null || _saving) return;
    final text = title ?? _taskTitle.text.trim();
    if (text.isEmpty || (title == null && _due == null)) {
      _message('Enter a task and choose a due time.');
      return;
    }
    if (title == null && _due!.isBefore(DateTime.now())) {
      _message('Choose a future due time.');
      return;
    }
    setState(() => _saving = true);
    _sheetRefresh?.call();
    final result = await _api.createTask({
      'elder_id': _elder!.id,
      'title': text,
      'task_type': 'custom',
      'description': 'Assigned by your guardian',
      'icon_key': 'task_default',
      'recurrence': 'once',
      'scheduled_time': (title == null ? _due! : DateTime.now())
          .toUtc()
          .toIso8601String(),
      'priority': 'normal',
      'voice_reminder_enabled': true,
    });
    if (!mounted) return;
    setState(() => _saving = false);
    _sheetRefresh?.call();
    if (result == null) {
      _message('Could not save the task. Please retry.');
      return;
    }
    _taskTitle.clear();
    setState(() {
      _due = null;
    });
    await _load(silent: true);
    _message('Task sent to your elder.');
    if (_sheetRefresh != null && mounted) Navigator.pop(context);
  }

  Future<void> _sms(ElderStatsModel e, String message) async {
    if (!await launchUrl(
      Uri(
        scheme: 'sms',
        path: e.elderPhone,
        queryParameters: {'body': message},
      ),
    ))
      _message('Unable to open messages.');
  }

  Future<void> _backup(ElderStatsModel e) async {
    try {
      final care = await _api.getElderCare(e.id);
      final rows = (care['guardians'] as List? ?? [])
          .where((r) => r['phone'] != AuthService().currentUser?.phone)
          .toList();
      if (!mounted) return;
      await showDialog(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Backup guardians'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (rows.isEmpty)
                  const Text('No backup guardian is listed for this elder.'),
                for (final r in rows)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: GuardianCareCard(
                      icon: Icons.support_agent_rounded,
                      title: r['name'] ?? 'Guardian',
                      subtitle: r['phone'] ?? '',
                      label: 'Open dialler',
                      onTap: () =>
                          launchUrl(Uri(scheme: 'tel', path: r['phone'])),
                    ),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Close'),
            ),
          ],
        ),
      );
    } catch (e) {
      _message('Could not load backup contacts.');
    }
  }

  Future<void> _reviewSos() async {
    final e = _elder;
    if (e == null) return;
    await showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Raise an alert for ${_name(e)}'),
        content: const Text(
          'Contact the elder and their backup guardian now. Messages open for your review before sending.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () {
              Navigator.pop(ctx);
              _backup(e);
            },
            child: const Text('Contact care circle'),
          ),
          FilledButton(
            onPressed: () {
              Navigator.pop(ctx);
              _sms(
                e,
                'I am concerned about your safety. Please contact me immediately.',
              );
            },
            child: const Text('Review message'),
          ),
        ],
      ),
    );
  }

  Widget _button(String text, VoidCallback? action, {bool primary = false}) =>
      GButton(text, action, primary: primary);
  Widget _row(String title, Widget action) => Row(
    children: [
      Expanded(child: GTitle(title)),
      const SizedBox(width: 8),
      action,
    ],
  );
  Widget _select() => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      const Text('Elder'),
      const SizedBox(height: 6),
      DropdownButtonFormField<int>(
        key: ValueKey(_elder?.id),
        initialValue: _elder?.id,
        isExpanded: true,
        items: _elders
            .map((e) => DropdownMenuItem(value: e.id, child: Text(_name(e))))
            .toList(),
        onChanged: _choose,
      ),
    ],
  );
  Widget _form() => GStack(
    children: [
      const Text('New task'),
      TextField(
        controller: _taskTitle,
        decoration: const InputDecoration(
          hintText: 'e.g. Record evening blood pressure',
        ),
      ),
      const Text('Due time'),
      _button(
        _due == null
            ? 'Choose date and time'
            : '${MaterialLocalizations.of(context).formatMediumDate(_due!)} · ${_time(_due)}',
        _pickDue,
      ),
      Align(
        alignment: Alignment.centerLeft,
        child: _button(
          _saving ? 'Saving…' : 'Assign task',
          _saving || _elder == null ? null : () => _assign(),
          primary: true,
        ),
      ),
    ],
  );

  Widget _home() {
    final emergency = _popupWindow.visible(_sos, DateTime.now()).firstOrNull;
    return GStack(
      gap: 22,
      children: [
        if (emergency != null)
          _actionRow(
            Icons.sos_rounded,
            'An elder needs your attention',
            '${emergency.elderName ?? 'Elder'} · Unread emergency alert',
            GuardianStyle.danger,
            () => setState(() => _tab = 4),
          ),
        const GTitle('How can we help today?', size: 20),
        LayoutBuilder(
          builder: (context, c) {
            final cards = [
              (
                Icons.people_rounded,
                'Your elders',
                '${_counts.elders} linked',
                const Color(0xff4fc3f7),
                1,
              ),
              (
                Icons.notifications_active_rounded,
                'Reminders',
                '${_counts.pendingTasks} pending',
                const Color(0xff4fc3f7),
                2,
              ),
              (
                Icons.mic_rounded,
                'Guardian Veda',
                '${_counts.vedaConnections} connected',
                const Color(0xff4fc3f7),
                3,
              ),
              (
                Icons.shield_rounded,
                'Safety',
                '${_counts.pendingSos} pending SOS',
                const Color(0xffef5350),
                4,
              ),
            ];
            return Wrap(
              spacing: 12,
              runSpacing: 12,
              children: cards.asMap().entries.map((entry) {
                final card = entry.value;
                return SizedBox(
                  width: (c.maxWidth - 12) / 2,
                  height: 145,
                  child: DashboardCard(
                    icon: card.$1,
                    title: card.$2,
                    subtitle: card.$3,
                    color: card.$4,
                    index: entry.key,
                    onTap: () => setState(() => _tab = card.$5),
                  ),
                );
              }).toList(),
            );
          },
        ),
        if (_elders.isEmpty)
          _actionRow(
            Icons.person_add_alt_1,
            'Link your first elder',
            'They approve access from their profile',
            GuardianStyle.accent,
            _link,
          ),
        GuardianHomeSections(
          elders: _elders,
          name: _name,
          data: GuardianHomeData(
            _elders.map((e) => e.id).toList(),
            _tasks,
            _alerts,
            DateTime.now(),
          ),
          refreshedAt: _synced,
          onElder: (e) {
            _choose(e.id);
            setState(() => _tab = 1);
          },
          onTask: _taskDetails,
          onAlert: (a) => _openSheet(a.title, () => Text(a.details)),
          onReminders: () => setState(() => _tab = 2),
        ),
      ],
    );
  }

  Widget _personChips() => SingleChildScrollView(
    scrollDirection: Axis.horizontal,
    child: Row(
      children: _elders
          .map(
            (e) => Padding(
              padding: const EdgeInsets.only(right: 8),
              child: ChoiceChip(
                showCheckmark: false,
                avatar: const Icon(Icons.person_outline, size: 18),
                label: Text(_name(e)),
                selected: e.id == _elder?.id,
                onSelected: (_) => _choose(e.id),
              ),
            ),
          )
          .toList(),
    ),
  );
  Widget _elderSummary(ElderStatsModel e) {
    final home = GuardianHomeData(
      _elders.map((e) => e.id).toList(),
      _tasks,
      _alerts,
      DateTime.now(),
    );
    final tasks = home.today.where((t) => t.elderId == e.id).toList();
    final done = tasks.where((t) => t.status == 'done').length;
    final last = home.lastUpdate(e.id);
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(24),
        color: GuardianStyle.panel,
      ),
      child: GStack(
        children: [
          Row(
            children: [
              SizedBox(
                width: 64,
                height: 64,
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
                            '${_name(e)}: $done of ${tasks.length} completed today',
                      ),
                    ),
                    const Icon(
                      Icons.person_outline_rounded,
                      size: 28,
                      color: GuardianStyle.accent,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    GTitle(_name(e), size: 20),
                    if (_name(e) != e.elderName) GSmall(e.elderName),
                  ],
                ),
              ),
              IconButton(
                tooltip: 'Edit nickname',
                onPressed: _editNickname,
                icon: const Icon(Icons.edit_outlined, size: 20),
              ),
            ],
          ),
          Row(
            children: [
              Expanded(
                child: Text(
                  tasks.isEmpty
                      ? 'No tasks scheduled today'
                      : '$done of ${tasks.length} complete today',
                ),
              ),
              if (_sos.any((a) => a.elderId == e.id && !a.isRead))
                ActionChip(
                  label: const Text('SOS unread'),
                  avatar: const Icon(
                    Icons.warning_amber_rounded,
                    size: 16,
                    color: GuardianStyle.danger,
                  ),
                  onPressed: () => setState(() => _tab = 4),
                ),
            ],
          ),
          GSmall(
            last == null
                ? 'No shared updates yet'
                : 'Last update · ${_dateTime(last)}',
          ),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              FilledButton.icon(
                onPressed: () => _call(e),
                icon: const Icon(Icons.call_rounded, size: 18),
                label: const Text('Call'),
              ),
              OutlinedButton.icon(
                onPressed: _saving
                    ? null
                    : () =>
                          _assign(title: 'Please check in with your guardian'),
                icon: const Icon(Icons.waving_hand_outlined, size: 18),
                label: const Text('Check in'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  String _dateTime(DateTime? time) {
    if (time == null) return 'Any time';
    final local = time.toLocal();
    return '${MaterialLocalizations.of(context).formatMediumDate(local)} · ${_time(local)}';
  }

  Widget _taskTile(TaskModel t) {
    final elder = _elders.where((e) => e.id == t.elderId).firstOrNull;
    final overdue =
        t.status != 'done' &&
        t.scheduledTime != null &&
        t.scheduledTime!.isBefore(DateTime.now());
    final status = t.status == 'done'
        ? 'Completed'
        : t.status == 'snoozed'
        ? 'Snoozed'
        : overdue
        ? 'Overdue'
        : 'Pending';
    return GuardianCareCard(
      icon: t.status == 'done'
          ? Icons.task_alt_rounded
          : Icons.notifications_active_outlined,
      title: t.title,
      subtitle:
          '${elder == null ? 'Elder' : _name(elder)} · ${_dateTime(t.scheduledTime)}',
      label: status,
      onTap: () => _taskDetails(t),
    );
  }

  Widget _eldersPage() {
    final e = _elder;
    return GStack(
      gap: 20,
      children: [
        _row(
          'Your care circle',
          FilledButton.icon(
            onPressed: _link,
            icon: const Icon(Icons.person_add_alt_1, size: 18),
            label: const Text('Link elder'),
          ),
        ),
        ..._connections
            .where((r) => r['status'] == 'pending')
            .map(
              (r) => GuardianCareCard(
                icon: Icons.hourglass_top_rounded,
                title: r['elder_name'] ?? 'Elder',
                subtitle: 'Your access request is waiting for their approval.',
                label: 'Request sent',
              ),
            ),
        if (e == null)
          _empty(
            Icons.people_outline,
            'Your care circle starts here',
            'Link an elder to see their daily progress.',
            _link,
            'Link elder',
          )
        else ...[
          Row(
            children: [
              Expanded(child: _personChips()),
              PopupMenuButton<String>(
                tooltip: 'Elder options',
                onSelected: (_) => _unlinkSelected(),
                itemBuilder: (_) => [
                  const PopupMenuItem(
                    value: 'unlink',
                    child: Text('Unlink elder'),
                  ),
                ],
              ),
            ],
          ),
          _elderSummary(e),
          _row(
            'Their tasks',
            IconButton.filledTonal(
              tooltip: 'Add task',
              onPressed: _newTask,
              icon: const Icon(Icons.add),
            ),
          ),
          if (!_tasks.any((t) => t.elderId == e.id))
            _empty(
              Icons.checklist_rounded,
              'No tasks yet',
              'Add a reminder to support their day.',
              _newTask,
              'Add reminder',
            ),
          ..._tasks.where((t) => t.elderId == e.id).map(_taskTile),
          _actionRow(
            Icons.mic_rounded,
            'Veda connection',
            'Manage shared care updates',
            const Color(0xff4fc3f7),
            () => setState(() => _tab = 3),
          ),
        ],
      ],
    );
  }

  Widget _empty(
    IconData icon,
    String title,
    String subtitle,
    VoidCallback action,
    String label,
  ) => GuardianCareCard(
    icon: icon,
    title: title,
    subtitle: subtitle,
    label: label,
    onTap: action,
  );
  Widget _actionRow(
    IconData icon,
    String title,
    String subtitle,
    Color color,
    VoidCallback action,
  ) => GuardianCareCard(
    icon: icon,
    title: title,
    subtitle: subtitle,
    color: color,
    onTap: action,
  );
  Widget _remindersPage() {
    final now = DateTime.now(), today = DateUtils.dateOnly(DateTime.now());
    final tomorrow = today.add(const Duration(days: 1));
    final tasks =
        _tasks.where((t) {
          final d = t.scheduledTime?.toLocal();
          return _upcomingAgenda
              ? d != null && !d.isBefore(tomorrow)
              : d == null ||
                    d.isBefore(tomorrow) &&
                        (t.status != 'done' || !d.isBefore(today));
        }).toList()..sort(
          (a, b) => (a.scheduledTime ?? now).compareTo(b.scheduledTime ?? now),
        );
    return GStack(
      gap: 20,
      children: [
        _row(
          'Your reminders',
          Row(
            children: [
              IconButton(
                tooltip: 'Notification preferences',
                onPressed: _preferences,
                icon: const Icon(Icons.tune_rounded),
              ),
              IconButton.filled(
                tooltip: 'Add reminder',
                onPressed: _newTask,
                icon: const Icon(Icons.add),
              ),
            ],
          ),
        ),
        Row(
          children: [
            ChoiceChip(
              label: const Text('Today & overdue'),
              selected: !_upcomingAgenda,
              onSelected: (_) => setState(() => _upcomingAgenda = false),
            ),
            const SizedBox(width: 8),
            ChoiceChip(
              label: const Text('Upcoming'),
              selected: _upcomingAgenda,
              onSelected: (_) => setState(() => _upcomingAgenda = true),
            ),
          ],
        ),
        if (tasks.isNotEmpty)
          GuardianCareCard(
            icon: Icons.event_note_rounded,
            title: '${tasks.where((t) => t.status != 'done').length} pending',
            subtitle: _upcomingAgenda
                ? 'Scheduled from tomorrow'
                : 'Today and earlier unfinished reminders',
            label: 'Add a reminder',
            onTap: _elders.isEmpty ? _link : _newTask,
          ),
        if (tasks.isEmpty)
          _empty(
            Icons.event_available_rounded,
            'All clear',
            'No reminders ${_upcomingAgenda ? 'coming up' : 'for today'}.',
            _newTask,
            'Add reminder',
          ),
        ...tasks.map(_taskTile),
        _actionRow(
          Icons.graphic_eq_rounded,
          'Daily briefing',
          'Hear the latest shared updates',
          const Color(0xff4fc3f7),
          () => setState(() => _tab = 3),
        ),
      ],
    );
  }

  Widget _setting(
    String title,
    String subtitle,
    bool value,
    ValueChanged<bool> change,
  ) => Row(
    children: [
      Expanded(
        child: GStack(gap: 4, children: [Text(title), GSmall(subtitle)]),
      ),
      Checkbox(value: value, onChanged: (v) => change(v!)),
    ],
  );

  Widget _sosPage() {
    final a = _sos.where((a) => !a.isRead).firstOrNull ?? _sos.firstOrNull;
    final e = _elders.where((e) => e.id == a?.elderId).firstOrNull ?? _elder;
    return GStack(
      gap: 20,
      children: [
        GTitle(
          '${_sos.where((a) => !a.isRead).length} alerts awaiting response',
          size: 20,
        ),
        Container(
          padding: const EdgeInsets.all(22),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(24),
            color: GuardianStyle.panel,
          ),
          child: GStack(
            children: [
              Row(
                children: [
                  const Icon(
                    Icons.health_and_safety_rounded,
                    color: GuardianStyle.danger,
                    size: 30,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: GTitle(
                      a == null
                          ? 'Your safety circle'
                          : '${e == null ? a.elderName : _name(e)} · SOS',
                      size: 20,
                    ),
                  ),
                ],
              ),
              Text(
                a == null
                    ? 'No shared emergency alerts.'
                    : a.isRead
                    ? 'Alert reviewed'
                    : 'This alert needs a response.',
              ),
              if (a != null)
                GSmall('Reported ${_age(a.createdAt).toLowerCase()}'),
              Wrap(
                spacing: 10,
                runSpacing: 10,
                children: [
                  if (e != null)
                    FilledButton.icon(
                      onPressed: () => _call(e),
                      icon: const Icon(Icons.call_rounded, size: 18),
                      label: const Text('Call elder'),
                    ),
                  if (a != null && !a.isRead)
                    OutlinedButton.icon(
                      onPressed: () async {
                        final ok = await _api.readElderAlert(a.elderId!, a.id);
                        if (ok) {
                          await _load(silent: true);
                        } else {
                          _message('Could not acknowledge the alert.');
                        }
                      },
                      icon: const Icon(Icons.check_rounded, size: 18),
                      label: const Text('I’m responding'),
                    ),
                ],
              ),
              if (a != null)
                GAction(
                  'View alert details',
                  () => _openSheet(
                    a.title,
                    () => GStack(
                      children: [
                        Text(a.details),
                        GSmall('Reported ${_age(a.createdAt)}'),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
        if (e != null)
          _actionRow(
            Icons.support_agent_rounded,
            'Backup guardian',
            'Contact another person in their care circle',
            const Color(0xff4fc3f7),
            () => _backup(e),
          ),
        _actionRow(
          Icons.emergency_rounded,
          'Emergency services',
          'Open emergency calling options',
          const Color(0xffef5350),
          () => showDialog(
            context: context,
            builder: (ctx) => AlertDialog(
              title: const Text('Emergency services'),
              content: const Text(
                'Use the emergency number for the elder’s location. For India, dial 112.',
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('Cancel'),
                ),
                FilledButton(
                  onPressed: () {
                    Navigator.pop(ctx);
                    launchUrl(Uri(scheme: 'tel', path: '112'));
                  },
                  child: const Text('Open dialler · 112'),
                ),
              ],
            ),
          ),
        ),
        _actionRow(
          Icons.add_alert_rounded,
          'Raise a safety alert',
          'Choose an elder and review contact options',
          const Color(0xff4fc3f7),
          () => _openSheet(
            'Raise a safety alert',
            () => GStack(
              children: [
                _select(),
                GButton(
                  'Review alert',
                  _elder == null
                      ? null
                      : () {
                          Navigator.pop(context);
                          _reviewSos();
                        },
                  primary: true,
                ),
              ],
            ),
          ),
        ),
        if (_alerts.isNotEmpty)
          ExpansionTile(
            shape: const Border(),
            collapsedShape: const Border(),
            tilePadding: EdgeInsets.zero,
            title: const GTitle('Alert history'),
            leading: const Icon(Icons.history_rounded),
            children: _alerts
                .map(
                  (a) => Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: GuardianCareCard(
                      icon: a.isRead
                          ? Icons.mark_email_read_outlined
                          : Icons.notifications_active_outlined,
                      title: a.title,
                      subtitle:
                          '${a.elderName ?? 'Elder'} · ${_dateTime(a.createdAt)}',
                      label: a.isRead ? 'Reviewed' : 'Unread',
                      onTap: () => _openSheet(a.title, () => Text(a.details)),
                    ),
                  ),
                )
                .toList(),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final user = AuthService().currentUser;
    final hour = DateTime.now().hour;
    final greeting = hour < 12
        ? 'Good morning'
        : hour < 17
        ? 'Good afternoon'
        : 'Good evening';
    final titles = [
      '$greeting, ${user?.name.split(' ').first ?? 'Guardian'}',
      'Your elders',
      'Reminders',
      'Guardian Veda',
      'Emergency centre',
    ];
    final initials = (user?.name ?? 'Guardian')
        .split(' ')
        .where((s) => s.isNotEmpty)
        .take(2)
        .map((s) => s[0])
        .join()
        .toUpperCase();
    return Theme(
      data: GuardianStyle.theme.copyWith(
        colorScheme: GuardianStyle.theme.colorScheme.copyWith(
          primary: Theme.of(context).colorScheme.primary,
        ),
      ),
      child: Builder(
        builder: (context) => Scaffold(
          backgroundColor: GuardianStyle.background,
          body: SafeArea(
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 20, 16, 18),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const GSmall('ElderCare · Guardian'),
                            Text(
                              titles[_tab],
                              style: const TextStyle(
                                fontSize: 20,
                                fontWeight: FontWeight.w700,
                                letterSpacing: -.5,
                                height: 1.4,
                              ),
                            ),
                          ],
                        ),
                      ),
                      InkWell(
                        borderRadius: BorderRadius.circular(22),
                        onTap: () => Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => const ProfileScreen(),
                          ),
                        ),
                        child: DashboardProfileAvatar(
                          phone: user?.phone ?? '',
                          initials: initials,
                        ),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: _loading
                      ? const Center(child: CircularProgressIndicator())
                      : _tab == 3
                      ? GuardianVedaScreen(
                          elders: _elders,
                          initialElderId: _elder?.id,
                          onOpenElders: () => setState(() => _tab = 1),
                          names: {for (final e in _elders) e.id: _name(e)},
                          onOpenSos: () => setState(() => _tab = 4),
                        )
                      : RefreshIndicator(
                          onRefresh: _load,
                          child: ListView(
                            padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                            physics: const AlwaysScrollableScrollPhysics(),
                            children: [
                              if (_error != null)
                                Padding(
                                  padding: const EdgeInsets.only(bottom: 14),
                                  child: Text(
                                    _error!,
                                    style: const TextStyle(
                                      color: GuardianStyle.danger,
                                    ),
                                  ),
                                ),
                              [
                                _home,
                                _eldersPage,
                                _remindersPage,
                                _sosPage,
                              ][_tab == 4 ? 3 : _tab](),
                              const SizedBox(height: 24),
                              GSmall(_sync),
                            ],
                          ),
                        ),
                ),
                Container(
                  decoration: const BoxDecoration(
                    color: GuardianStyle.panel,
                    border: Border(top: BorderSide(color: GuardianStyle.line)),
                  ),
                  padding: const EdgeInsets.fromLTRB(8, 10, 8, 14),
                  child: Row(
                    children: List.generate(
                      5,
                      (i) => Expanded(
                        child: InkWell(
                          onTap: () {
                            setState(() => _tab = i);
                            _load(silent: true);
                          },
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Container(
                                width: 52,
                                height: 31,
                                decoration: BoxDecoration(
                                  color: _tab == i
                                      ? const Color(0xff203c50)
                                      : Colors.transparent,
                                  borderRadius: BorderRadius.circular(18),
                                ),
                                child: Icon(
                                  [
                                    Icons.home_outlined,
                                    Icons.people_outline,
                                    Icons.notifications_active_outlined,
                                    Icons.graphic_eq,
                                    Icons.shield_outlined,
                                  ][i],
                                  size: 21,
                                  color: i == 4
                                      ? GuardianStyle.danger
                                      : _tab == i
                                      ? GuardianStyle.accent
                                      : const Color(0xffa3acc4),
                                ),
                              ),
                              const SizedBox(height: 5),
                              Text(
                                [
                                  'Home',
                                  'Elders',
                                  'Reminders',
                                  'Veda',
                                  'SOS',
                                ][i],
                                style: TextStyle(
                                  fontSize: 10,
                                  color: _tab == i
                                      ? GuardianStyle.accent
                                      : const Color(0xffa3acc4),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
