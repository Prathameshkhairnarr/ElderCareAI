import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:eldercare_ai/widgets/veda_voice_panel.dart';

void main() {
  Widget panel({
    bool processing = false,
    VoidCallback? tap,
    VoidCallback? longPress,
    VoidCallback? reset,
  }) => MaterialApp(
    home: Scaffold(
      body: VedaVoicePanel(
        title: 'Talk to Veda',
        description: 'Shared care updates',
        statusText: processing ? 'Thinking…' : 'Tap to speak',
        statusColor: Colors.teal,
        pulse: const AlwaysStoppedAnimation(0),
        processing: processing,
        idle: !processing,
        onTap: tap,
        onLongPress: longPress,
        onDoubleTap: reset,
      ),
    ),
  );
  testWidgets('shared mic preserves tap, conversation and reset gestures', (
    tester,
  ) async {
    var taps = 0, conversations = 0, resets = 0;
    await tester.pumpWidget(
      panel(
        tap: () => taps++,
        longPress: () => conversations++,
        reset: () => resets++,
      ),
    );
    await tester.pumpAndSettle();
    final mic = find.byIcon(Icons.mic_rounded);
    await tester.tap(mic);
    await tester.pump(const Duration(milliseconds: 400));
    expect(taps, 1);
    await tester.longPress(mic);
    await tester.pumpAndSettle();
    expect(conversations, 1);
    await tester.tap(mic);
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tap(mic);
    await tester.pumpAndSettle();
    expect(resets, 1);
  });
  testWidgets('processing keeps Thinking label and progress indicator', (
    tester,
  ) async {
    await tester.pumpWidget(panel(processing: true));
    await tester.pump(const Duration(milliseconds: 700));
    expect(find.text('Thinking…'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(find.textContaining('Preparing'), findsNothing);
  });
}
