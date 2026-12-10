import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import '../lib/widgets/guardian_care_card.dart';
import '../lib/screens/guardian_demo_style.dart';

void main() {
  testWidgets('care cards fit narrow screens and preserve record actions', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    var opened = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: GuardianStyle.theme,
        home: Scaffold(
          body: SingleChildScrollView(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                children: [
                  GuardianCareCard(
                    icon: Icons.notifications_active_outlined,
                    title: 'Evening medication reminder for Mum',
                    subtitle: 'Mum · Dec 10, 6:00 PM',
                    label: 'Overdue',
                    onTap: () => opened++,
                  ),
                  const GuardianCareCard(
                    icon: Icons.hourglass_top_rounded,
                    title: 'Access request',
                    subtitle: 'Waiting for elder approval',
                    label: 'Request sent',
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Evening medication reminder for Mum'));
    expect(opened, 1);
    expect(find.text('Overdue'), findsOneWidget);
    expect(find.byIcon(Icons.arrow_outward_rounded), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
