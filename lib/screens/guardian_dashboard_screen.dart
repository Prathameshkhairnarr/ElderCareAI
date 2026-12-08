import 'dart:async';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import '../app_colors.dart';
import '../models/alert_model.dart';
import '../services/api_service.dart';
import '../services/auth_service.dart';
import '../services/guardian_notification_service.dart';
import 'guardian_settings_screen.dart';
import 'guardian_task_assign_screen.dart';
import 'elder_detail_screen.dart';

class GuardianDashboardScreen extends StatefulWidget {
  const GuardianDashboardScreen({super.key});
  @override
  State<GuardianDashboardScreen> createState() =>
      _GuardianDashboardScreenState();
}

class _GuardianDashboardScreenState extends State<GuardianDashboardScreen> {
  final _api = ApiService();
  final _notifications = GuardianNotificationService();
  List<ElderStatsModel> _elders = [];
  List<AlertModel> _alerts = [];
  bool _loading = true;
  bool _linking = false;
  bool _refreshing = false;
  String? _error;
  int _tab = 0;
  Timer? _timer;
  @override
  void initState() {
    super.initState();
    _load();
    _timer = Timer.periodic(
      const Duration(seconds: 30),
      (_) => _load(silent: true),
    );
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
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
      final elders = await _api.getGuardianDashboard();
      if (!mounted) return;
      final alerts = await _api.getGuardianAlerts();
      if (!mounted) return;
      setState(() {
        _elders = elders;
        _alerts = alerts;
        _error = null;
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

  Future<void> _link() async {
    if (_linking) return;
    final controller = TextEditingController();
    final form = GlobalKey<FormState>();
    final phone = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Connect with your elder'),
        content: Form(
          key: form,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text(
                'Enter the phone number they used to register with ElderCare.',
              ),
              const SizedBox(height: 20),
              TextFormField(
                controller: controller,
                keyboardType: TextInputType.phone,
                decoration: const InputDecoration(
                  labelText: 'Elder’s phone number',
                ),
                validator: (v) =>
                    !RegExp(
                      r'^(?:91)?[0-9]{10}$',
                    ).hasMatch((v ?? '').replaceAll(RegExp(r'\D'), ''))
                    ? 'Enter a valid phone number'
                    : null,
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () {
              if (form.currentState!.validate())
                Navigator.pop(ctx, controller.text.trim());
            },
            child: const Text('Connect'),
          ),
        ],
      ),
    );
    // The dialog route may still be animating while its controller is in use.
    if (phone == null || !mounted) return;
    setState(() => _linking = true);
    final result = await _api.linkElder(phone);
    if (!mounted) return;
    setState(() => _linking = false);
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(result.message)));
    if (result.ok) {
      setState(() => _tab = 1);
      await _load();
    }
  }

  Future<void> _unlink(ElderStatsModel elder) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Unlink ${elder.elderName}?'),
        content: const Text(
          'Their health records and alerts will no longer appear in your care circle.',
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
    if (confirmed != true) return;
    final ok = await _api.unlinkElder(elder.id);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          ok ? 'Elder unlinked.' : 'Could not unlink. Please retry.',
        ),
      ),
    );
    if (ok) await _load();
  }

  void _detail(ElderStatsModel elder) => Navigator.push(
    context,
    MaterialPageRoute(builder: (_) => ElderDetailScreen(elder: elder)),
  );
  Future<void> _call(ElderStatsModel elder) async {
    final opened = await launchUrl(Uri(scheme: 'tel', path: elder.elderPhone));
    if (!opened && mounted)
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Unable to open the phone app.')),
      );
  }

  void _remind(ElderStatsModel elder) => Navigator.push(
    context,
    MaterialPageRoute(
      builder: (_) => GuardianTaskAssignScreen(initialElderId: elder.id),
    ),
  );

  Widget _heading(String title, String subtitle) => Padding(
    padding: const EdgeInsets.only(top: 10, bottom: 22),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: TextStyle(
            fontSize: 30,
            height: 1.15,
            letterSpacing: -0.8,
            fontWeight: FontWeight.w700,
            color: context.colors.textPrimary,
          ),
        ),
        const SizedBox(height: 10),
        Text(
          subtitle,
          style: TextStyle(
            fontSize: 15,
            height: 1.5,
            color: context.colors.textSecondary,
          ),
        ),
      ],
    ),
  );

  Widget _empty() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      _heading(
        'Care starts with\na connection.',
        'Link an elder to begin your shared care routine.',
      ),
      Card(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            children: [
              Icon(
                Icons.diversity_1_outlined,
                size: 46,
                color: context.scheme.primary,
              ),
              const SizedBox(height: 18),
              const Text(
                'Your care circle is waiting',
                style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 10),
              const Text(
                'Connect an elder’s registered account to view their shared safety alerts and assign care reminders.',
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 22),
              FilledButton.icon(
                onPressed: _linking ? null : _link,
                icon: const Icon(Icons.add),
                label: Text(_linking ? 'Connecting…' : 'Link your first elder'),
              ),
            ],
          ),
        ),
      ),
    ],
  );

  Widget _elderCard(ElderStatsModel e) {
    final c = context.colors;
    final riskColor = e.riskScore >= 75
        ? c.danger
        : e.riskScore >= 40
        ? c.warning
        : c.success;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          children: [
            ListTile(
              contentPadding: EdgeInsets.zero,
              onTap: () => _detail(e),
              leading: CircleAvatar(
                backgroundColor: c.elevatedSurface,
                foregroundColor: context.scheme.primary,
                child: Text(
                  e.elderName.isEmpty ? 'E' : e.elderName[0].toUpperCase(),
                ),
              ),
              title: Text(
                e.elderName,
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                ),
              ),
              subtitle: Text(e.elderPhone),
              trailing: PopupMenuButton<String>(
                onSelected: (_) => _unlink(e),
                itemBuilder: (_) => [
                  const PopupMenuItem(
                    value: 'unlink',
                    child: Text('Unlink elder'),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Reported risk',
                        style: TextStyle(color: c.textSecondary),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        '${e.riskScore} / 100',
                        style: TextStyle(
                          fontSize: 22,
                          fontWeight: FontWeight.w700,
                          color: riskColor,
                        ),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Unread alerts',
                        style: TextStyle(color: c.textSecondary),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        '${e.unreadAlertsCount}',
                        style: const TextStyle(
                          fontSize: 22,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 18),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () => _call(e),
                    icon: const Icon(Icons.call_outlined, size: 18),
                    label: const Text('Call'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: FilledButton.icon(
                    onPressed: () => _remind(e),
                    icon: const Icon(Icons.notifications_outlined, size: 18),
                    label: const Text('Remind'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _overview({bool eldersOnly = false}) {
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(22, 8, 22, 30),
        children: [
          if (_error != null) ...[
            Text(_error!),
            TextButton(onPressed: _load, child: const Text('Try again')),
          ],
          if (_elders.isEmpty)
            _empty()
          else ...[
            _heading(
              eldersOnly ? 'Your people.' : 'A little closer.\nEven from afar.',
              eldersOnly
                  ? 'Your elders’ care, together in one place.'
                  : 'Welcome, ${AuthService().currentUser?.name ?? 'Guardian'}',
            ),
            if (!eldersOnly)
              Card(
                color: context.colors.elevatedSurface,
                child: Padding(
                  padding: const EdgeInsets.all(22),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        'TODAY’S CARE OVERVIEW',
                        style: TextStyle(
                          fontSize: 12,
                          letterSpacing: 1.4,
                          fontWeight: FontWeight.w700,
                          color: context.scheme.primary,
                        ),
                      ),
                      const SizedBox(height: 14),
                      Text(
                        '${_elders.length} connected elder${_elders.length == 1 ? '' : 's'}',
                        style: const TextStyle(
                          fontSize: 23,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        '${_elders.fold<int>(0, (n, e) => n + e.unreadAlertsCount)} unread alerts. Review shared updates and support their daily routine.',
                        style: const TextStyle(height: 1.5),
                      ),
                      const SizedBox(height: 18),
                      FilledButton(
                        onPressed: () => setState(() => _tab = 2),
                        child: const Text('Review care tasks'),
                      ),
                    ],
                  ),
                ),
              ),
            const SizedBox(height: 20),
            Row(
              children: [
                const Expanded(
                  child: Text(
                    'Your elders',
                    style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
                  ),
                ),
                TextButton.icon(
                  onPressed: _linking ? null : _link,
                  icon: const Icon(Icons.add, size: 18),
                  label: const Text('Link elder'),
                ),
              ],
            ),
            ..._elders.map(_elderCard),
          ],
        ],
      ),
    );
  }

  Widget _alertsPage() => RefreshIndicator(
    onRefresh: _load,
    child: ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.all(22),
      children: [
        _heading('Know what matters.', 'Shared safety alerts from your elders'),
        if (_alerts.isEmpty)
          const Card(
            child: Padding(
              padding: EdgeInsets.all(24),
              child: Text('No shared alerts to show. Pull down to refresh.'),
            ),
          ),
        ..._alerts.map(
          (a) => Card(
            child: ListTile(
              contentPadding: const EdgeInsets.all(18),
              leading: Icon(
                a.type.toLowerCase().contains('sos')
                    ? Icons.sos_rounded
                    : Icons.shield_outlined,
                color: context.colors.danger,
              ),
              title: Text(a.title),
              subtitle: Text(
                "${a.elderName ?? 'Elder'} · ${a.isRead ? 'Read' : 'Unread'}\n${a.details}",
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => showDialog(
                context: context,
                builder: (ctx) => AlertDialog(
                  title: Text("${a.elderName ?? 'Elder'} · ${a.title}"),
                  content: SingleChildScrollView(
                    child: Text('${a.details}\n\n${a.createdAt.toLocal()}'),
                  ),
                  actions: [
                    if (!a.isRead && a.elderId != null)
                      TextButton(
                        onPressed: () async {
                          final ok = await _api.readElderAlert(
                            a.elderId!,
                            a.id,
                          );
                          if (!ctx.mounted) return;
                          Navigator.pop(ctx);
                          if (ok) {
                            await _load();
                          } else if (mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                content: Text(
                                  'Could not mark alert as read. Please retry.',
                                ),
                              ),
                            );
                          }
                        },
                        child: const Text('Mark read'),
                      ),
                    TextButton(
                      onPressed: () => Navigator.pop(ctx),
                      child: const Text('Close'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: _tab == 2 || _tab == 4
        ? null
        : AppBar(
            title: const Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('ElderCare'),
                Text(
                  'GUARDIAN',
                  style: TextStyle(fontSize: 10, letterSpacing: 2),
                ),
              ],
            ),
            actions: [
              IconButton(
                tooltip: 'Alerts',
                onPressed: () => setState(() => _tab = 3),
                icon: const Icon(Icons.notifications_outlined),
              ),
              const SizedBox(width: 8),
            ],
          ),
    body: _tab == 2
        ? const GuardianTaskAssignScreen()
        : _tab == 4
        ? const GuardianSettingsScreen()
        : _loading
        ? const Center(child: CircularProgressIndicator())
        : _tab == 3
        ? _alertsPage()
        : _overview(eldersOnly: _tab == 1),
    bottomNavigationBar: NavigationBar(
      selectedIndex: _tab,
      onDestinationSelected: (i) => setState(() => _tab = i),
      destinations: const [
        NavigationDestination(icon: Icon(Icons.home_outlined), label: 'Home'),
        NavigationDestination(
          icon: Icon(Icons.people_outline),
          label: 'Elders',
        ),
        NavigationDestination(
          icon: Icon(Icons.checklist_rounded),
          label: 'Care',
        ),
        NavigationDestination(
          icon: Icon(Icons.notifications_outlined),
          label: 'Alerts',
        ),
        NavigationDestination(
          icon: Icon(Icons.tune_rounded),
          label: 'Settings',
        ),
      ],
    ),
  );
}
