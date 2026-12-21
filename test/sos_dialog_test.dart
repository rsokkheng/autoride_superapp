import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:autoride_superapp/l10n/app_localizations.dart';
import 'package:autoride_superapp/utils/sos.dart';

void main() {
  for (final lang in ['km', 'en', 'zh']) {
    testWidgets('SOS offers 117 and 119 and reports a failed dial ($lang)', (tester) async {
      SharedPreferences.setMockInitialValues({});
      // Stand-in phone app that refuses to open.
      final dialled = <String>[];
      const channel = MethodChannel('plugins.flutter.io/url_launcher');
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'launch') dialled.add((call.arguments as Map)['url'] as String);
        return false;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
        locale: Locale(lang),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        home: Scaffold(
          body: Builder(
            builder: (c) => TextButton(onPressed: () => showSosDialog(c), child: const Text('go')),
          ),
        ),
      ));
      await tester.pumpAndSettle();
      await tester.tap(find.text('go'));
      await tester.pumpAndSettle();
      expect(find.textContaining('119'), findsOneWidget);
      await tester.tap(find.textContaining('117'));
      await tester.pumpAndSettle();
      expect(dialled, ['tel:117']);
      expect(find.byType(SnackBar), findsOneWidget);
      expect(find.textContaining('117'), findsOneWidget);
    });
  }
}
