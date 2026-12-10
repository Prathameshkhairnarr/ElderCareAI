import 'package:flutter/material.dart';

/// Shared visual panel for Elder Doctor Veda and Guardian Veda.
class VedaVoicePanel extends StatelessWidget {
  final String title, description, statusText, hint;
  final Color statusColor;
  final Animation<double> pulse;
  final bool listening, processing, conversation, idle;
  final VoidCallback? onTap, onLongPress, onDoubleTap;
  const VedaVoicePanel({
    super.key,
    required this.title,
    required this.description,
    required this.statusText,
    required this.statusColor,
    required this.pulse,
    required this.onTap,
    this.onLongPress,
    this.onDoubleTap,
    this.listening = false,
    this.processing = false,
    this.conversation = false,
    this.idle = true,
    this.hint = 'Tap the mic to start',
  });
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0.0, end: 1.0),
      duration: const Duration(milliseconds: 600),
      curve: Curves.easeOutCubic,
      builder: (context, value, child) => Opacity(
        opacity: value,
        child: Transform.translate(
          offset: Offset(0, 30 * (1 - value)),
          child: child,
        ),
      ),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 32, horizontal: 24),
        decoration: BoxDecoration(
          color: Theme.of(context).brightness == Brightness.dark
              ? statusColor.withValues(alpha: 0.05)
              : cs.surface,
          borderRadius: BorderRadius.circular(24),
          border: Theme.of(context).brightness == Brightness.light
              ? Border.all(
                  color: statusColor.withValues(alpha: 0.25),
                  width: 1.5,
                )
              : null,
          boxShadow: Theme.of(context).brightness == Brightness.light
              ? [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.04),
                    blurRadius: 20,
                    offset: const Offset(0, 8),
                  ),
                ]
              : null,
        ),
        child: Column(
          children: [
            // Title
            Text(
              title,
              style: TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.w700,
                color: cs.onSurface,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              description,
              style: TextStyle(
                fontSize: 14,
                color: cs.onSurface.withValues(alpha: 0.6),
              ),
            ),
            const SizedBox(height: 28),

            // Mic button with pulse — supports long-press for conversation
            AnimatedBuilder(
              animation: pulse,
              builder: (context, child) {
                final scale = listening || conversation
                    ? 1.0 + (pulse.value * 0.10)
                    : 1.0;
                return Transform.scale(
                  scale: scale,
                  child: Container(
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      boxShadow: [
                        BoxShadow(
                          color: (conversation ? Colors.green : statusColor)
                              .withValues(alpha: 0.35),
                          blurRadius: listening || conversation ? 24 : 12,
                          spreadRadius: listening || conversation ? 6 : 0,
                        ),
                      ],
                    ),
                    child: Material(
                      shape: const CircleBorder(),
                      color: conversation ? Colors.green : statusColor,
                      elevation: 4,
                      child: InkWell(
                        onTap: onTap,
                        onLongPress: onLongPress,
                        onDoubleTap: onDoubleTap,
                        customBorder: const CircleBorder(),
                        splashColor: Colors.white24,
                        child: SizedBox(
                          width: 88,
                          height: 88,
                          child: Center(
                            child: processing
                                ? const SizedBox(
                                    width: 30,
                                    height: 30,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 3,
                                      color: Colors.white,
                                    ),
                                  )
                                : Icon(
                                    listening
                                        ? Icons.stop_rounded
                                        : (conversation
                                              ? Icons.chat_rounded
                                              : Icons.mic_rounded),
                                    size: 38,
                                    color: Colors.white,
                                  ),
                          ),
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
            const SizedBox(height: 18),

            // Status chip
            AnimatedSwitcher(
              duration: const Duration(milliseconds: 300),
              child: Container(
                key: ValueKey('$statusText-${conversation}'),
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  color: (conversation ? Colors.green : statusColor).withValues(
                    alpha: 0.12,
                  ),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(
                    color: (conversation ? Colors.green : statusColor)
                        .withValues(alpha: 0.25),
                  ),
                ),
                child: Text(
                  conversation && idle ? '🟢 Conversation Active' : statusText,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: conversation ? Colors.green : statusColor,
                  ),
                ),
              ),
            ),

            // Hint text
            if (!conversation && idle)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Text(
                  hint,
                  style: TextStyle(
                    fontSize: 12,
                    color: cs.onSurface.withValues(alpha: 0.4),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
