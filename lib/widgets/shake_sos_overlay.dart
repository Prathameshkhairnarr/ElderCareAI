import 'package:flutter/material.dart';
import '../services/shake_detector_service.dart';

class ShakeSosOverlay extends StatelessWidget {
  final Widget child;
  const ShakeSosOverlay({super.key, required this.child});
  @override
  Widget build(BuildContext context) {
    final countdown = ShakeDetectorService().countdown;
    return AnimatedBuilder(
      animation: countdown,
      builder: (context, _) => Stack(
        children: [
          child,
          if (countdown.active)
            Positioned(
              left: 16,
              right: 16,
              bottom: 24,
              child: SafeArea(
                child: Material(
                  elevation: 12,
                  color: Theme.of(context).colorScheme.surface,
                  borderRadius: BorderRadius.circular(24),
                  child: Padding(
                    padding: const EdgeInsets.all(20),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          countdown.practice
                              ? 'Practice countdown'
                              : 'Strong shaking detected',
                          style: const TextStyle(
                            fontSize: 20,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          countdown.practice
                              ? 'No alerts will be sent. ${countdown.remaining}s remaining.'
                              : 'Sending SOS to your care circle in ${countdown.remaining}s.',
                        ),
                        const SizedBox(height: 16),
                        Row(
                          children: [
                            Expanded(
                              child: FilledButton(
                                onPressed: countdown.cancel,
                                child: const Text('I’m OK · Cancel'),
                              ),
                            ),
                            if (!countdown.practice) ...[
                              const SizedBox(width: 8),
                              TextButton(
                                onPressed: countdown.sendNow,
                                child: const Text('Send now'),
                              ),
                            ],
                          ],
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
  }
}
