import 'package:flutter/material.dart';
import '../services/api_service.dart';

class GuardianAccessScreen extends StatefulWidget {
  const GuardianAccessScreen({super.key});
  @override
  State<GuardianAccessScreen> createState() => _GuardianAccessScreenState();
}

class _GuardianAccessScreenState extends State<GuardianAccessScreen> {
  List<dynamic> _rows = [];
  String? _error;
  bool _busy = false;
  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final rows = await ApiService().careRequest('connections') as List;
      if (mounted)
        setState(() {
          _rows = rows;
          _error = null;
        });
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    }
  }

  Future<void> _decide(Map row, bool accept) async {
    bool allowVeda = row['veda_approved'] == true;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, update) => AlertDialog(
          title: Text(
            accept ? 'Share with ${row['guardian_name']}?' : 'Remove access?',
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                accept
                    ? 'This guardian can view your health records, tasks and safety alerts, and manage care tasks. You can revoke access here.'
                    : 'This guardian will lose access to your shared care records.',
              ),
              if (accept)
                CheckboxListTile(
                  value: allowVeda,
                  onChanged: (v) => update(() => allowVeda = v!),
                  title: const Text('Allow Guardian Veda summaries'),
                ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(accept ? 'Approve' : 'Confirm'),
            ),
          ],
        ),
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _busy = true);
    try {
      await ApiService().careRequest(
        'requests/${row['id']}/decision',
        method: 'POST',
        body: {'accept': accept, 'allow_veda': allowVeda},
      );
      await _load();
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Guardian access')),
    body: RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          const Text(
            'Review requests and control who can see your care records.',
          ),
          if (_error != null) Text(_error!),
          if (_rows.isEmpty)
            const Padding(
              padding: EdgeInsets.all(24),
              child: Text('No guardian requests. Pull down to refresh.'),
            ),
          for (final row in _rows)
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.person_outline),
                  title: Text(row['guardian_name']),
                  subtitle: Text("${row['guardian_phone']} · ${row['status']}"),
                ),
                if (row['status'] == 'pending' || row['status'] == 'approved')
                  Wrap(
                    spacing: 12,
                    children: [
                      FilledButton(
                        onPressed: _busy ? null : () => _decide(row, true),
                        child: Text(
                          row['status'] == 'pending'
                              ? 'Review request'
                              : 'Sharing settings',
                        ),
                      ),
                      TextButton(
                        onPressed: _busy ? null : () => _decide(row, false),
                        child: Text(
                          row['status'] == 'pending'
                              ? 'Decline'
                              : 'Revoke access',
                        ),
                      ),
                    ],
                  ),
                const Divider(),
              ],
            ),
        ],
      ),
    ),
  );
}
