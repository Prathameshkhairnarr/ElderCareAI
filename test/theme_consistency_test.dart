/// Guards the app's one design language.
///
/// The guardian screens used to hold their own copies of the elder side's
/// dark palette as `static const` hex values — guardian_setup_screen.dart
/// carried an entirely different Tailwind-ish set. Hardcoded constants
/// cannot follow a theme, and `themeMode` defaults to ThemeMode.system, so
/// on a phone in light mode the elder screens went light while every
/// guardian screen stayed dark.
///
/// These tests fail if that regresses.
library;

import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:eldercare_ai/app_colors.dart';

/// WCAG relative luminance.
double _luminance(Color c) {
  double channel(double v) =>
      v <= 0.03928 ? v / 12.92 : math.pow((v + 0.055) / 1.055, 2.4).toDouble();

  return 0.2126 * channel(c.r) + 0.7152 * channel(c.g) + 0.0722 * channel(c.b);
}
double _contrast(Color a, Color b) {
  final la = _luminance(a);
  final lb = _luminance(b);
  final hi = la > lb ? la : lb;
  final lo = la > lb ? lb : la;
  return (hi + 0.05) / (lo + 0.05);
}

void main() {
  // AppTheme uses GoogleFonts, which needs the services binding.
  TestWidgetsFlutterBinding.ensureInitialized();

  group('theme registers the semantic tokens', () {
    // Source-level, not runtime: building AppTheme calls
    // GoogleFonts.interTextTheme, which starts an async font load that
    // cannot succeed in a unit test (the font is fetched at runtime, not
    // bundled as an asset) and surfaces as an unhandled error. The
    // regression worth catching is someone dropping the `extensions:`
    // entry, and reading the source catches exactly that.
    final themeSrc = File('lib/app_theme.dart').readAsStringSync();

    test('dark theme registers AppColors.dark', () {
      expect(themeSrc, contains('AppColors.dark'),
          reason: 'screens calling context.colors would silently fall '
              'back to the dark palette in both themes');
    });

    test('light theme registers AppColors.light', () {
      expect(themeSrc, contains('AppColors.light'),
          reason: 'light mode would keep rendering dark surfaces');
    });

    test('both registrations sit in an extensions list', () {
      expect(
        RegExp(r'extensions:\s*const\s*<ThemeExtension<dynamic>>\[')
            .allMatches(themeSrc)
            .length,
        2,
        reason: 'each of lightTheme and darkTheme needs its own',
      );
    });

    test('the two palettes actually differ', () {
      // If these ever match, theme switching has stopped doing anything.
      expect(AppColors.light.background, isNot(AppColors.dark.background));
      expect(AppColors.light.cardSurface, isNot(AppColors.dark.cardSurface));
      expect(AppColors.light.textPrimary, isNot(AppColors.dark.textPrimary));
      expect(AppColors.light.success, isNot(AppColors.dark.success));
      expect(AppColors.light.danger, isNot(AppColors.dark.danger));
    });
  });

  group('tokens stay legible in both themes', () {
    final cases = <String, AppColors>{
      'dark': AppColors.dark,
      'light': AppColors.light,
    };

    cases.forEach((name, c) {
      test('$name: body text on a card', () {
        expect(_contrast(c.textPrimary, c.cardSurface),
            greaterThanOrEqualTo(4.5),
            reason: '$name textPrimary on cardSurface');
      });

      test('$name: secondary text on a card', () {
        // 3.0 is the large-text / non-essential threshold; secondary text is
        // metadata, so this is the floor we hold it to.
        expect(_contrast(c.textSecondary, c.cardSurface),
            greaterThanOrEqualTo(3.0),
            reason: '$name textSecondary on cardSurface');
      });

      test('$name: status accents on a card', () {
        for (final entry in {
          'success': c.success,
          'warning': c.warning,
          'danger': c.danger,
          'info': c.info,
        }.entries) {
          expect(_contrast(entry.value, c.cardSurface),
              greaterThanOrEqualTo(3.0),
              reason: '$name ${entry.key} on cardSurface');
        }
      });
    });

    test('the old neon green would have failed on a white card', () {
      // Why the light palette needed its own accents: the dark theme's
      // 00E676 was being reused on white, which is what the guardian
      // settings screen did when it kept accents "constant across themes".
      expect(_contrast(const Color(0xFF00E676), Colors.white), lessThan(3.0));
      expect(_contrast(AppColors.light.success, Colors.white),
          greaterThanOrEqualTo(3.0));
    });
  });

  group('no screen re-introduces a hardcoded palette', () {
    // A source-level guard. Cheaper and more reliable than a golden test for
    // catching a copied hex value, which is how the drift happened.
    final screens = [
      'lib/screens/guardian_dashboard_screen.dart',
      'lib/screens/guardian_setup_screen.dart',
      'lib/screens/guardian_settings_screen.dart',
      'lib/screens/elder_detail_screen.dart',
      'lib/screens/alerts_history_screen.dart',
      'lib/screens/profile/profile_screen.dart',
      'lib/screens/prescription_reader_screen.dart',
    ];

    /// Colours a screen may legitimately name: a categorical palette for
    /// per-person avatars is decorative, not UI chrome.
    final allowed = RegExp(r'_avatarColors');

    for (final path in screens) {
      test('$path has no raw Color(0x…)', () {
        final file = File(path);
        if (!file.existsSync()) {
          markTestSkipped('$path not found');
          return;
        }
        final lines = file.readAsLinesSync();
        final offenders = <String>[];
        var inAllowedBlock = false;
        var depth = 0;

        for (var i = 0; i < lines.length; i++) {
          final line = lines[i];
          if (allowed.hasMatch(line)) {
            inAllowedBlock = true;
            depth = 0;
          }
          if (inAllowedBlock) {
            depth += '['.allMatches(line).length;
            depth -= ']'.allMatches(line).length;
            if (depth <= 0 && !allowed.hasMatch(line)) inAllowedBlock = false;
            continue;
          }
          if (RegExp(r'Color\(0x[0-9A-Fa-f]{8}\)').hasMatch(line)) {
            offenders.add('  ${i + 1}: ${line.trim()}');
          }
        }

        expect(
          offenders,
          isEmpty,
          reason: 'Use context.colors / context.scheme instead of a literal '
              'colour, so light mode works:\n${offenders.join("\n")}',
        );
      });
    }
  });
}
