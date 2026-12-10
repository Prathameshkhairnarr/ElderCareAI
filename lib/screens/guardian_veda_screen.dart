import 'package:flutter/material.dart';
import '../models/alert_model.dart';
import '../services/api_service.dart';
import '../voice/speech_service.dart';
import '../voice/voice_engine.dart';
import 'guardian_demo_style.dart';
import '../widgets/veda_voice_panel.dart';
import '../widgets/guardian_care_card.dart';

class GuardianVedaScreen extends StatefulWidget {
  final List<ElderStatsModel> elders;
  final int? initialElderId;
  final Map<int, String> names;
  final VoidCallback? onOpenSos, onOpenElders;
  const GuardianVedaScreen({
    super.key,
    required this.elders,
    this.initialElderId,
    this.names = const {},
    this.onOpenSos,
    this.onOpenElders,
  });
  @override
  State<GuardianVedaScreen> createState() => _GuardianVedaScreenState();
}

class _GuardianVedaScreenState extends State<GuardianVedaScreen>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulse;
  final _voice = VoiceEngine();
  final _speech = SpeechService.instance;
  int? _elder;
  int _epoch = 0;
  String _state = 'Tap to speak', _transcript = '', _answer = '';
  bool _enabled = false, _busy = false;
  Map<String, dynamic>? _connection;
  @override
  void initState() {
    super.initState();
    _pulse = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1200),
    )..repeat(reverse: true);
    _elder = widget.initialElderId ?? widget.elders.firstOrNull?.id;
    _load();
  }

  Future<void> _load() async {
    final epoch = ++_epoch;
    await _speech.cancel();
    await _voice.stop();
    if (!mounted) return;
    setState(() {
      _enabled = false;
      _connection = null;
      _answer = '';
      _transcript = '';
      _state = 'Tap to speak';
    });
    try {
      final rows = await ApiService().careRequest('connections') as List;
      if (!mounted || epoch != _epoch) return;
      final row = rows
          .cast<Map<String, dynamic>>()
          .where((r) => r['elder_id'] == _elder && r['status'] == 'approved')
          .firstOrNull;
      setState(() {
        _connection = row;
        _enabled =
            row?['veda_enabled'] == true && row?['veda_approved'] == true;
      });
    } catch (e) {
      if (mounted && epoch == _epoch)
        setState(
          () => _answer = 'Unable to load shared care. Please try again.',
        );
    }
  }

  Future<void> _toggle(bool value) async {
    if (_elder == null || _busy) return;
    setState(() => _busy = true);
    try {
      await ApiService().careRequest(
        'connections/$_elder',
        method: 'PATCH',
        body: {
          'nickname': _connection?['nickname'] ?? '',
          'veda_enabled': value,
        },
      );
      await _load();
    } catch (e) {
      if (mounted) setState(() => _answer = '$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _briefing() async {
    if (!_enabled || _elder == null) return;
    final epoch = ++_epoch;
    await _speech.cancel();
    if (!mounted) return;
    setState(() => _state = 'Thinking…');
    try {
      final data = await ApiService().careRequest('veda/$_elder');
      if (!mounted || epoch != _epoch) return;
      setState(() => _answer = data['summary'] as String);
      await _voice.initialize();
      if (!mounted || epoch != _epoch) return;
      await _voice.speak(
        _answer,
        'en-IN',
        onPlaybackStarted: () {
          if (mounted && epoch == _epoch) setState(() => _state = 'Speaking…');
        },
      );
    } catch (e) {
      if (mounted && epoch == _epoch)
        setState(
          () => _answer = 'Unable to load shared care. Please try again.',
        );
    } finally {
      if (mounted && epoch == _epoch) setState(() => _state = 'Tap to speak');
    }
  }

  Future<void> _listen() async {
    if (!_enabled) return;
    if (_state != 'Tap to speak') {
      ++_epoch;
      await _speech.cancel();
      await _voice.stop();
      if (mounted) setState(() => _state = 'Tap to speak');
      return;
    }
    final epoch = ++_epoch;
    setState(() {
      _state = 'Listening…';
      _transcript = '';
    });
    await _speech.startListening(
      localeId: 'en_IN',
      onPartial: (text) {
        if (mounted && epoch == _epoch) setState(() => _transcript = text);
      },
      onResult: (text) {
        if (!mounted || epoch != _epoch) return;
        setState(() => _transcript = text);
        _briefing();
      },
      onTimeout: () {
        if (mounted && epoch == _epoch) setState(() => _state = 'Tap to speak');
      },
    );
  }

  @override
  void didUpdateWidget(covariant GuardianVedaScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.elders.any((e) => e.id == _elder)) {
      _elder = widget.elders.firstOrNull?.id;
      _connection = null;
      _load();
    }
  }

  @override
  void dispose() {
    ++_epoch;
    _pulse.dispose();
    _speech.cancel();
    _voice.dispose();
    super.dispose();
  }

  Future<void> _connections() async {
    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      backgroundColor: GuardianStyle.panel,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const GTitle('Veda sharing'),
              const SizedBox(height: 12),
              Text(
                _connection?['veda_approved'] == true
                    ? 'Your elder allows Veda to use their shared tasks and alerts.'
                    : 'Your elder must enable Veda in Profile → Guardian access.',
              ),
              const SizedBox(height: 20),
              GButton(
                _enabled ? 'Pause connection' : 'Enable connection',
                _busy || _connection?['veda_approved'] != true
                    ? null
                    : () {
                        Navigator.pop(ctx);
                        _toggle(!_enabled);
                      },
                primary: true,
              ),
              GButton('Refresh approval', () {
                Navigator.pop(ctx);
                _load();
              }),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final listening = _state == 'Listening…',
        processing = _state == 'Thinking…',
        speaking = _state == 'Speaking…';
    final color = listening
        ? const Color(0xffef5350)
        : processing
        ? const Color(0xff7c4dff)
        : speaking
        ? const Color(0xff26a69a)
        : Theme.of(context).colorScheme.primary;
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
      children: [
        GStack(
          gap: 20,
          children: [
            if (widget.elders.isEmpty)
              GButton(
                'Link an elder to get started',
                widget.onOpenElders,
                primary: true,
              )
            else
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: widget.elders
                      .map(
                        (e) => Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: ChoiceChip(
                            showCheckmark: false,
                            avatar: const Icon(Icons.person_outline, size: 18),
                            label: Text(widget.names[e.id] ?? e.elderName),
                            selected: e.id == _elder,
                            onSelected: (_) {
                              _elder = e.id;
                              _load();
                            },
                          ),
                        ),
                      )
                      .toList(),
                ),
              ),
            VedaVoicePanel(
              title: 'Talk to Guardian Veda',
              description: 'Ask about daily tasks, care updates, or alerts',
              statusText: _enabled ? _state : 'Connect your elder',
              statusColor: color,
              pulse: _pulse,
              listening: listening,
              processing: processing,
              idle: !listening && !processing && !speaking,
              onTap: _enabled ? _listen : _connections,
              onDoubleTap: _enabled ? _listen : null,
              hint: _enabled
                  ? 'Tap to speak · Tap again to stop'
                  : 'Tap the mic to review sharing access',
            ),
            Row(
              children: [
                const Expanded(child: GTitle('Transcription')),
                if (_transcript.isNotEmpty || _answer.isNotEmpty)
                  IconButton(
                    tooltip: 'Clear conversation',
                    onPressed: () => setState(() {
                      _transcript = '';
                      _answer = '';
                    }),
                    icon: const Icon(Icons.clear_all_rounded),
                  ),
              ],
            ),
            if (_transcript.isEmpty && _answer.isEmpty)
              Container(
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  color: GuardianStyle.panel,
                  borderRadius: BorderRadius.circular(22),
                ),
                child: const Row(
                  children: [
                    Icon(Icons.subtitles_outlined, color: GuardianStyle.accent),
                    SizedBox(width: 14),
                    Expanded(
                      child: GSmall(
                        'Your words and Veda’s reply will appear here.',
                      ),
                    ),
                  ],
                ),
              )
            else ...[
              if (_transcript.isNotEmpty)
                _bubble('You said', _transcript, Icons.person_rounded, false),
              if (_answer.isNotEmpty)
                _bubble(
                  'Guardian Veda',
                  _answer,
                  Icons.smart_toy_rounded,
                  true,
                ),
            ],
            GuardianCareCard(
              icon: _enabled ? Icons.link_rounded : Icons.lock_outline_rounded,
              title: _enabled ? 'Shared care connected' : 'Connect shared care',
              subtitle: _enabled
                  ? 'Tasks and alerts shared by your elder'
                  : _connection?['veda_approved'] == true
                  ? 'Sharing approved · connection paused'
                  : 'Your elder’s approval is required',
              label: 'Manage connection',
              onTap: _connections,
            ),
            GuardianCareCard(
              icon: Icons.graphic_eq_rounded,
              title: 'Daily briefing',
              subtitle: _enabled
                  ? 'Hear the latest approved care updates'
                  : 'Connect shared care to hear updates',
              label: _state == 'Tap to speak' ? 'Listen to update' : _state,
              onTap: !_enabled
                  ? _connections
                  : _state == 'Tap to speak'
                  ? _briefing
                  : null,
            ),
            GuardianCareCard(
              icon: Icons.shield_outlined,
              title: 'Safety alerts',
              subtitle: 'Review your care circle’s emergency alerts',
              onTap: widget.onOpenSos,
            ),
            if (_answer.isNotEmpty)
              const GSmall('Based on your elder’s approved shared records.'),
          ],
        ),
      ],
    );
  }

  Widget _bubble(String label, String text, IconData icon, bool answer) =>
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                icon,
                size: 18,
                color: answer ? GuardianStyle.accent : Colors.white54,
              ),
              const SizedBox(width: 8),
              GSmall(label),
            ],
          ),
          const SizedBox(height: 6),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: answer
                  ? GuardianStyle.accent.withValues(alpha: .08)
                  : GuardianStyle.panel,
              borderRadius: BorderRadius.circular(14),
              border: answer
                  ? Border.all(
                      color: GuardianStyle.accent.withValues(alpha: .15),
                    )
                  : null,
            ),
            child: SelectableText(
              text,
              style: const TextStyle(fontSize: 16, height: 1.5),
            ),
          ),
        ],
      );
}
