import 'dart:async';

import 'package:autoride_superapp/l10n/app_localizations.dart';
import 'package:autoride_superapp/services/location_service.dart';
import 'package:autoride_superapp/utils/driver_location_gate.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:shared_preferences/shared_preferences.dart';

Position at(double lat) => Position(
      latitude: lat, longitude: 104.9, timestamp: DateTime(2026), accuracy: 5,
      altitude: 0, altitudeAccuracy: 0, heading: 0, headingAccuracy: 0,
      speed: 0, speedAccuracy: 0);

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  final gps = LocationService.instance;
  late List<LocationSettings> opened;
  late List<StreamController<Position>> streams;
  late List<Position> presence;
  late bool allowed;

  void emit(double lat) {
    final live = streams.where((s) => s.hasListener).toList();
    expect(live, hasLength(1), reason: 'exactly one GPS stream must be open');
    live.single.add(at(lat));
  }

  int openCount() => streams.where((s) => s.hasListener).length;

  void lifecycle(List<AppLifecycleState> states) =>
      states.forEach(binding.handleAppLifecycleStateChanged);
  void toBackground() => lifecycle(const [
        AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused]);
  void toForeground() => lifecycle(const [
        AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed]);

  setUp(() {
    opened = []; streams = []; presence = []; allowed = true;
    gps.openStream = (s) {
      opened.add(s);
      streams.add(StreamController<Position>.broadcast(sync: true));
      return streams.last.stream;
    };
    gps.signIn          = () async => false;
    gps.checkPermission = () async => allowed;
    gps.pushPresence    = (p) async => presence.add(p);
  });

  tearDown(() async {
    if (!gps.inForeground) toForeground();
    await gps.endSession();
  });

  test('a trip screen closing late does not stop online tracking', () async {
    final trip = Object();
    final got = <Position>[];
    await gps.startOnlineTracking('7');
    await gps.startTracking(owner: trip, driverId: '7', onPosition: got.add);
    emit(11.5);
    expect(got, hasLength(1));
    expect(presence, isEmpty);

    // The home screen resumes presence before the trip screen is disposed.
    await gps.startOnlineTracking('7');
    await gps.stopTripTracking(trip);
    emit(11.6);
    expect(got, hasLength(1));
    expect(presence, hasLength(1));
    expect(opened.last.distanceFilter, 50);
  });

  test('only the owner can end a trip', () async {
    final trip = Object();
    await gps.startTracking(owner: trip, driverId: '7', onPosition: (_) {});
    await gps.stopTripTracking(Object());
    expect(gps.isTracking, isTrue);
    await gps.stopTripTracking(trip); // staff: nothing to go back to
    expect(gps.isTracking, isFalse);
    expect(openCount(), 0);
  });

  test('trip ending in background keeps GPS alive, resume switches it', () async {
    final trip = Object();
    await gps.startOnlineTracking('7');
    await gps.startTracking(owner: trip, driverId: '7', onPosition: (_) {});
    final before = opened.length;
    toBackground();
    await gps.stopTripTracking(trip);
    expect(opened, hasLength(before), reason: 'Android blocks new background services');
    emit(11.50000);
    emit(11.50005); // ~5 m: not worth a push
    emit(11.50100); // ~110 m
    expect(presence, hasLength(2));

    toForeground();
    await pumpEventQueue();
    expect(opened.last.distanceFilter, 50);
    expect(openCount(), 1);
  });

  test('offline and sign-out close the stream', () async {
    await gps.startOnlineTracking('7');
    await gps.stopTracking('7');
    expect(openCount(), 0);
    await gps.startOnlineTracking('7');
    await gps.endSession();
    expect(openCount(), 0);
    expect(gps.isTracking, isFalse);
  });

  test('starts by itself after permission is granted in settings', () async {
    allowed = false;
    await gps.startOnlineTracking('7');
    expect(opened, isEmpty);
    allowed = true;
    toBackground();
    toForeground();
    await pumpEventQueue();
    expect(openCount(), 1);
  });

  test('reopens after a GPS error', () async {
    await gps.startOnlineTracking('7');
    streams.last.addError('location switched off');
    toBackground();
    toForeground();
    await pumpEventQueue();
    expect(opened, hasLength(2));
    expect(openCount(), 1);
  });

  test('both platforms get background settings', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    await gps.startOnlineTracking('7');
    final android = opened.last as AndroidSettings;
    expect(android.forceLocationManager, isTrue);
    expect(android.foregroundNotificationConfig!.enableWakeLock, isTrue);
    expect(android.foregroundNotificationConfig!.notificationTitle, 'អ្នកកំពុង Online');
    await gps.endSession();

    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    await gps.startOnlineTracking('7');
    final ios = opened.last as AppleSettings;
    expect(ios.allowBackgroundLocationUpdates, isTrue);
    expect(ios.showBackgroundLocationIndicator, isTrue);
    expect(ios.pauseLocationUpdatesAutomatically, isFalse);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('explains background use first; "Not now" does not agree', (tester) async {
    SharedPreferences.setMockInitialValues({});
    late BuildContext ctx;
    await tester.pumpWidget(MaterialApp(
      locale: const Locale('en'),
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      home: Builder(builder: (c) { ctx = c; return const SizedBox(); }),
    ));
    await tester.pumpAndSettle(); // translations load
    final result = ensureDriverLocation(ctx);
    await tester.pumpAndSettle();
    expect(find.textContaining('even when the app is in the background'), findsOneWidget);
    await tester.tap(find.text('Not now'));
    await tester.pumpAndSettle();
    expect(await result, isFalse);
    expect((await SharedPreferences.getInstance()).getBool('driver_bg_location_agreed'), isNull);
  });
}
