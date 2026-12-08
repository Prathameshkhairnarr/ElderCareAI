/// Renders the shared design layer in both themes and writes golden PNGs.
///
/// This is how the light/dark behaviour can be inspected without a device:
/// `flutter test --update-goldens test/theme_golden_test.dart` writes
/// test/goldens/*.png, and a later run compares against them, so a change
/// that breaks one theme shows up as a diff.
///
/// Text renders in the test font rather than Inter — the point here is the
/// colour and geometry of the surfaces, which is what drifted.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:eldercare_ai/app_colors.dart';
import 'package:eldercare_ai/widgets/section_card.dart';

/// A sheet showing every token and the shared card, so one image answers
/// "does this theme hold together?".
Widget _sheet() {
  return Builder(
    builder: (context) {
      final c = context.colors;
      final swatches = <String, Color>{
        'primary': context.scheme.primary,
        'success': c.success,
        'warning': c.warning,
        'danger': c.danger,
        'info': c.info,
        'textSecondary': c.textSecondary,
      };

      return Scaffold(
        body: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SectionCard(
                title: 'Medications',
                icon: Icons.medication_rounded,
                trailing: SectionAction(
                  label: 'Add',
                  icon: Icons.add_rounded,
                  onTap: () {},
                ),
                child: const SectionEmpty('No medications on record.'),
              ),
              SectionCard(
                title: 'Risk',
                icon: Icons.shield_rounded,
                iconColor: c.danger,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (final e in swatches.entries)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Row(
                          children: [
                            Container(
                              width: 28,
                              height: 28,
                              decoration: BoxDecoration(
                                color: e.value,
                                borderRadius: BorderRadius.circular(6),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Text(
                              e.key,
                              style: TextStyle(
                                color: e.value,
                                fontSize: 14,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const Spacer(),
                            Text(
                              'on card',
                              style: TextStyle(
                                color: c.textSecondary,
                                fontSize: 12,
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
              SectionCard(
                title: 'Body text',
                icon: Icons.text_fields_rounded,
                iconColor: c.success,
                child: Text(
                  'Primary body text on a card surface.',
                  style: TextStyle(color: c.textPrimary, fontSize: 14),
                ),
              ),
              const SizedBox(height: 20),
            ],
          ),
        ),
      );
    },
  );
}

/// The theme without the GoogleFonts text theme, which cannot load in a test.
/// Colours — the thing under test — are unaffected.
ThemeData _theme(Brightness brightness) {
  final isDark = brightness == Brightness.dark;
  final tokens = isDark ? AppColors.dark : AppColors.light;
  final base = isDark ? ThemeData.dark() : ThemeData.light();
  return base.copyWith(
    colorScheme: (isDark ? const ColorScheme.dark() : const ColorScheme.light())
        .copyWith(
      primary: isDark ? const Color(0xFF4FC3F7) : const Color(0xFF2E7D32),
      secondary: const Color(0xFF7C4DFF),
      surface: tokens.elevatedSurface,
      onSurface: tokens.textPrimary,
    ),
    scaffoldBackgroundColor: tokens.background,
    extensions: <ThemeExtension<dynamic>>[tokens],
  );
}

void main() {
  for (final brightness in [Brightness.dark, Brightness.light]) {
    final name = brightness == Brightness.dark ? 'dark' : 'light';

    testWidgets('design layer renders in $name', (tester) async {
      tester.view.physicalSize = const Size(1080, 1800);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: _theme(brightness),
          home: _sheet(),
        ),
      );
      await tester.pumpAndSettle();

      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/design_layer_$name.png'),
      );
    });
  }
}
