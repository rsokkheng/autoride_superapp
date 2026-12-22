import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:autoride_superapp/l10n/app_localizations.dart';
import 'package:autoride_superapp/screens/auth/welcome_screen.dart';
import 'package:autoride_superapp/services/apple_sign_in.dart';

void main() {
  Future<void> pump(WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(MaterialApp(
      locale: const Locale('en'),
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      home: const WelcomeScreen(),
    ));
    await tester.pump(const Duration(seconds: 1));
  }

  testWidgets('iOS never offers Google without Apple; Android always has Google', (tester) async {
    Future<(int, int, int)> shown(TargetPlatform platform) async {
      debugDefaultTargetPlatformOverride = platform;
      await tester.pumpWidget(const SizedBox());
      await pump(tester);
      int count(String t) => find.text(t).evaluate().length;
      return (count('Continue with Phone'), count('Continue with Google'), count('Continue with Apple'));
    }

    final ios     = await shown(TargetPlatform.iOS);
    final android = await shown(TargetPlatform.android);
    debugDefaultTargetPlatformOverride = null;
    final on = AppleSignIn.enabled ? 1 : 0;
    expect(ios, (1, on, on));
    expect(android, (1, 1, 0));
  });
}
