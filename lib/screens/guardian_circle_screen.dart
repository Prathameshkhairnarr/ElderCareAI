import 'package:flutter/material.dart';
import '../models/alert_model.dart';
import '../services/api_service.dart';
import '../app_colors.dart';

class GuardianCircleScreen extends StatefulWidget {
  const GuardianCircleScreen({super.key});
  @override
  State<GuardianCircleScreen> createState() => _GuardianCircleScreenState();
}

class _GuardianCircleScreenState extends State<GuardianCircleScreen> {
  final _api = ApiService();
  List<ElderStatsModel> _elders = [];
  List<dynamic> _guardians = [];
  int? _selected;
  bool _loading = true;
  String? _error;
  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load([int? id]) async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final elders = await _api.getGuardianDashboard();
      final selected = id ?? elders.firstOrNull?.id;
      final data = selected == null ? null : await _api.getElderCare(selected);
      if (!mounted) return;
      setState(() {
        _elders = elders;
        _selected = selected;
        _guardians = data?['guardians'] as List? ?? [];
      });
    } catch (_) {
      if (mounted)
        setState(
          () => _error = 'Could not load your care circle. Please retry.',
        );
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Guardian circle')),
    body: _loading
        ? const Center(child: CircularProgressIndicator())
        : ListView(
            padding: const EdgeInsets.all(22),
            children: [
              Text(
                'Care is a team effort.',
                style: TextStyle(
                  fontSize: 29,
                  fontWeight: FontWeight.w700,
                  color: context.colors.textPrimary,
                ),
              ),
              const SizedBox(height: 12),
              const Text('See the guardians connected to each elder.'),
              const SizedBox(height: 24),
              if (_error != null) ...[
                Text(_error!),
                TextButton(onPressed: _load, child: const Text('Retry')),
              ],
              if (_elders.isEmpty && _error == null)
                const Text(
                  'Link an elder from the Elders tab to see their care circle.',
                ),
              if (_elders.isNotEmpty)
                DropdownButtonFormField<int>(
                  value: _selected,
                  decoration: const InputDecoration(labelText: 'Your elder'),
                  items: _elders
                      .map(
                        (e) => DropdownMenuItem(
                          value: e.id,
                          child: Text(e.elderName),
                        ),
                      )
                      .toList(),
                  onChanged: (id) => _load(id),
                ),
              const SizedBox(height: 18),
              ..._guardians.map(
                (g) => Card(
                  child: ListTile(
                    contentPadding: const EdgeInsets.all(18),
                    leading: CircleAvatar(
                      child: Icon(
                        g['is_primary'] == true
                            ? Icons.star_outline
                            : Icons.person_outline,
                      ),
                    ),
                    title: Text(g['name'] ?? 'Guardian'),
                    subtitle: Text(
                      g['is_primary'] == true ? 'Primary guardian' : 'Guardian',
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 24),
              Card(
                color: context.colors.elevatedSurface,
                child: const Padding(
                  padding: EdgeInsets.all(20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Sharing & access',
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      SizedBox(height: 12),
                      Text(
                        'Your linked elder’s health records, medications and safety alerts are available to their guardians. The elder manages their guardian connections from Guardian Hub.',
                      ),
                      SizedBox(height: 12),
                      Text(
                        'To add another guardian, ask your elder to add them from their account.',
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
  );
}
