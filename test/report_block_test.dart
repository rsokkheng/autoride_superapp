import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:autoride_superapp/l10n/app_localizations.dart';
import 'package:autoride_superapp/utils/content_filter.dart';
import 'package:autoride_superapp/widgets/report_block.dart';

void main() {
  test('offensive words are masked, other words are kept', () {
    expect(ContentFilter.clean('you FUCKING idiot'), 'you ******* idiot');
    expect(ContentFilter.clean('Shitake soup, Dickens'), 'Shitake soup, Dickens');
    expect(ContentFilter.clean('សួស្តី ok'), 'សួស្តី ok');
  });

  for (final lang in ['km', 'en', 'zh']) {
    testWidgets('report sheet needs a reason and offers block ($lang)', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
        locale: Locale(lang),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        home: Scaffold(
          body: Builder(
            builder: (c) => TextButton(
              onPressed: () => showReportUserSheet(c, userId: 7, reportContext: 'ride_chat',
                  contextId: '12', messageText: 'bad words'),
              child: const Text('go'),
            ),
          ),
        ),
      ));
      await tester.pumpAndSettle();
      await tester.tap(find.text('go'));
      await tester.pumpAndSettle();

      final l = AppLocalizations(Locale(lang));
      expect(find.text(l.reportMessageAction), findsOneWidget);
      expect(find.text('bad words'), findsOneWidget);
      expect(find.text(l.reportAlsoBlock), findsOneWidget);

      ElevatedButton send() => tester.widget<ElevatedButton>(find.widgetWithText(ElevatedButton, l.reportSend));
      expect(send().onPressed, isNull, reason: 'no reason picked yet');
      await tester.tap(find.text(l.reportReasonHarassment));
      await tester.pump();
      expect(send().onPressed, isNotNull);
    });
  }

  testWidgets('chat menu offers Report and Block, or Unblock once blocked', (tester) async {
    Widget app(bool blocked) => MaterialApp(
          locale: const Locale('en'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: Scaffold(appBar: AppBar(actions: [
            ReportBlockMenu(userId: 3, reportContext: 'chat', blocked: blocked, onBlockedChanged: (_) {}),
          ])),
        );
    await tester.pumpWidget(app(false));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.more_vert));
    await tester.pumpAndSettle();
    expect(find.text('Report'), findsOneWidget);
    expect(find.text('Block'), findsOneWidget);

    await tester.pumpWidget(app(true));
    await tester.pumpAndSettle();
    await tester.tapAt(const Offset(10, 400));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.more_vert));
    await tester.pumpAndSettle();
    expect(find.text('Unblock'), findsOneWidget);
  });
}
