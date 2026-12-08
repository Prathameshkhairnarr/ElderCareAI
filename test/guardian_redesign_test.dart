import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:eldercare_ai/services/auth_service.dart';
import 'package:eldercare_ai/guardian_theme.dart';
import 'package:eldercare_ai/screens/guardian_settings_screen.dart';
import 'package:eldercare_ai/screens/register_screen.dart';

void main() {
  Map<String, dynamic> user(String role) => {
    'id': 7,
    'name': 'Ananya',
    'phone': '+919000000007',
    'role': role,
  };
  test('unsupported roles are rejected instead of becoming elders', () {
    for (final role in ['child', 'unknown']) {
      expect(() => UserProfile.fromJson(user(role)), throwsFormatException);
    }
    expect(UserProfile.fromJson(user('guardian')).role, UserRole.guardian);
    expect(UserProfile.fromJson(user('elder')).role, UserRole.elder);
  });
  test('legacy child session is cleared on restore', () async {
    SharedPreferences.setMockInitialValues({
      'jwt_token': 'old-token',
      'user_data': jsonEncode(user('child')),
    });
    await AuthService().init();
    expect(AuthService().isLoggedIn, false);
    expect(AuthService().currentUser, isNull);
    expect(
      (await SharedPreferences.getInstance()).getString('jwt_token'),
      isNull,
    );
  });
  testWidgets('registration exposes only elder and guardian roles', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(
      MaterialApp(theme: GuardianTheme.light, home: const RegisterScreen()),
    );
    final picker = tester.widget<DropdownButtonFormField<String>>(
      find.byType(DropdownButtonFormField<String>).last,
    );
    // Open the actual role control, including offscreen content.
    await tester.ensureVisible(find.byWidget(picker));
    await tester.tap(find.byWidget(picker));
    await tester.pumpAndSettle();
    expect(find.text('Child'), findsNothing);
    expect(find.text('Guardian'), findsWidgets);
    expect(find.text('Elder'), findsWidgets);
  });
  for (final dark in [false, true]) {
    testWidgets(
      'guardian settings fits narrow ${dark ? 'dark' : 'light'} layout',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        tester.view.physicalSize = const Size(360, 800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        await tester.pumpWidget(
          MaterialApp(
            theme: dark ? GuardianTheme.dark : GuardianTheme.light,
            home: const GuardianSettingsScreen(),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Guardian circle'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  }
}
