import 'package:flutter/material.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:autoride_superapp/l10n/app_localizations.dart';
import 'package:autoride_superapp/widgets/legal_links.dart';

void main() {
  test('referral text shows the amount from the server in every language', () {
    for (final lang in ['km', 'en', 'zh']) {
      final t = AppLocalizations(Locale(lang)).referralDesc('4,000 ៛');
      expect(t, contains('4,000 ៛'));
      expect(t, isNot(contains('{amount}')));
    }
  });

  Future<int> links(WidgetTester tester, String env) async {
    dotenv.testLoad(fileInput: env);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(const MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(body: LegalLinks()),
    ));
    await tester.pumpAndSettle();
    return find.byType(TextButton).evaluate().length;
  }

  testWidgets('legal links appear only once their page has an address', (tester) async {
    expect(await links(tester, 'PRIVACY_URL=\nTERMS_URL='), 0);
    expect(await links(tester, 'PRIVACY_URL=https://example.com/p\nTERMS_URL='), 1);
    expect(await links(tester, 'PRIVACY_URL=https://example.com/p\nTERMS_URL=https://example.com/t'), 2);
  });
}
