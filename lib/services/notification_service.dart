import 'dart:async';

import '../screens/partner/partner_packages_screen.dart';
import '../screens/partner/partner_register_screen.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart' show Color, MaterialPageRoute, ValueNotifier;
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import '../main.dart' show navigatorKey;
import '../screens/admin/admin_notifications_screen.dart';
import '../screens/passenger/marketplace_screen.dart';
import '../screens/passenger/my_rentals_screen.dart';
import '../utils/app_log.dart';
import 'api_service.dart';
import '../l10n/l10n.dart';

// Mirrors the backend's FcmService::TYPE_SOUNDS map — keep both in sync.
// (The background handler uses channelId; asset names the sound file.)
// channelId must match an AndroidNotificationChannel created in
// NotificationService.initialize(), and asset must match a file under
// assets/sounds/ (foreground playback) and android/.../res/raw +
// ios/Runner (channel/native sound, filename minus extension).
const Map<String, ({String channelId, String asset})> _typeSounds = {
  'ride_requested':      (channelId: 'booking_alerts', asset: 'booking'),
  'delivery_requested':  (channelId: 'booking_alerts', asset: 'booking'),
  'ride_accepted':       (channelId: 'ride_updates',   asset: 'accepted'),
  'delivery_accepted':   (channelId: 'ride_updates',   asset: 'accepted'),
  'driver_arrived':      (channelId: 'ride_updates',   asset: 'accepted'),
};

// Must be a top-level (or static) function — FCM invokes this in a
// separate isolate when a message arrives while the app is fully
// terminated/backgrounded. Registered via
// FirebaseMessaging.onBackgroundMessage in main().
//
// A "notification"-type payload is shown by the OS automatically with no
// app code needing to run. But a data-only payload (no top-level
// "notification" key — which is what the backend's ride_requested push
// looks like, going by its apns.payload.aps having no "alert") shows
// NOTHING unless this handler explicitly displays a local notification.
// That silent gap is almost certainly why backgrounded/locked-screen
// drivers never see or hear a new-booking alert.
@pragma('vm:entry-point')
Future<void> firebaseMessagingBackgroundHandler(RemoteMessage message) async {
  if (message.notification != null) return; // OS already showed it
  final data = message.data;
  final title = data['title'] as String? ?? l10n.trNewRideRequest;
  final body  = data['body']  as String? ??
      [data['pickup'], data['destination']].where((s) => s != null).join(' → ');
  if (body.isEmpty) return;

  final plugin = FlutterLocalNotificationsPlugin();
  await plugin.initialize(const InitializationSettings(
    android: AndroidInitializationSettings('@drawable/ic_notification'),
    iOS: DarwinInitializationSettings(),
  ));
  // Backend already sends data.channel_id matching the channel it targeted;
  // fall back to the type map only if that's missing.
  final channelId = data['channel_id'] as String? ??
      _typeSounds[data['type']]?.channelId ??
      'ride_channel';
  final isBooking = channelId == 'booking_alerts';
  await plugin.show(
    isBooking ? 1 : 2,
    title,
    body,
    NotificationDetails(
      android: AndroidNotificationDetails(
        channelId,
        isBooking ? 'Booking Alerts' : 'Ride Notifications',
        channelDescription: isBooking
            ? 'New ride and delivery request alerts'
            : 'Ride notifications',
        importance: Importance.max,
        priority: Priority.high,
        playSound: true,
        sound: isBooking
            ? const RawResourceAndroidNotificationSound('booking')
            : null,
        enableVibration: true,
        visibility: NotificationVisibility.public,
        icon: '@drawable/ic_notification',
      ),
      iOS: const DarwinNotificationDetails(presentAlert: true, presentSound: true),
    ),
    payload: data['type'] as String?,
  );
}

class NotificationService {
  static final NotificationService _instance = NotificationService._();
  static NotificationService get instance => _instance;
  NotificationService._();

  final _plugin = FlutterLocalNotificationsPlugin();
  bool _initialized = false;

  static const _rideChannel = AndroidNotificationChannel(
    'ride_channel',
    'Ride Notifications',
    description: 'Notifications for ride requests and trip updates',
    importance: Importance.high,
    playSound: true,
  );

  static const _deliveryChannel = AndroidNotificationChannel(
    'delivery_channel',
    'Delivery Notifications',
    description: 'Notifications for delivery status',
    importance: Importance.defaultImportance,
  );

  // Matches the backend's intended channel for ride_requested /
  // delivery_requested pushes. Sound file must exist as
  // android/app/src/main/res/raw/booking.wav — Android channel sound can't
  // be changed after the channel is first created on-device.
  static const _bookingChannel = AndroidNotificationChannel(
    'booking_alerts',
    'Booking Alerts',
    description: 'New ride and delivery request alerts',
    importance: Importance.max,
    playSound: true,
    sound: RawResourceAndroidNotificationSound('booking'),
  );

  // Matches the backend's channel for ride_accepted / delivery_accepted
  // pushes. Sound file must exist as
  // android/app/src/main/res/raw/accepted.wav.
  // Matches the backend's channel for every shop_* push (product orders and
  // rentals, for both buyer and seller).
  static const _shopChannel = AndroidNotificationChannel(
    'shop_updates',
    'Shop Orders & Rentals',
    description: 'Updates on products you buy, rent or sell',
    importance: Importance.high,
    playSound: true,
  );

  // Matches the backend's channel for admin_* pushes — only ever sent to
  // admin accounts, so passengers and drivers never see this channel fire.
  static const _adminChannel = AndroidNotificationChannel(
    'admin_alerts',
    'Admin Alerts',
    description: 'New shop orders, rentals, payments and cancellations',
    importance: Importance.high,
    playSound: true,
  );

  /// Bumped whenever an admin alert push arrives in the foreground, so the
  /// admin dashboard can refresh its unread badge.
  final adminAlertReceived = ValueNotifier<int>(0);

  // The server's channel for every push without a sound of its own (driver
  // arrived, trip started, cancellations, wallet…). Without it Android files
  // them under an unnamed "Miscellaneous" channel.
  static const _generalChannel = AndroidNotificationChannel(
    'general',
    'General',
    description: 'Trip, delivery, wallet and account updates',
    importance: Importance.high,
    playSound: true,
  );

  // A booking that arrives while the app is open: shown silently, because the
  // request card on screen is already ringing (BookingRinger).
  static const _bookingInAppChannel = AndroidNotificationChannel(
    'booking_in_app',
    'Booking Alerts (app open)',
    description: 'New requests while the app is open; the request screen rings',
    importance: Importance.high,
    playSound: false,
  );

  static const _rideUpdatesChannel = AndroidNotificationChannel(
    'ride_updates',
    'Ride Updates',
    description: 'Ride and delivery acceptance updates',
    importance: Importance.high,
    playSound: true,
    sound: RawResourceAndroidNotificationSound('accepted'),
  );

  Future<void> initialize() async {
    if (_initialized) return;

    const androidInit = AndroidInitializationSettings('@drawable/ic_notification');
    const iosInit = DarwinInitializationSettings(
      requestAlertPermission: true,
      requestBadgePermission: true,
      requestSoundPermission: true,
    );

    await _plugin.initialize(
      const InitializationSettings(android: androidInit, iOS: iosInit),
      onDidReceiveNotificationResponse: _onNotificationTapped,
    );

    final androidPlugin =
        _plugin.resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin>();
    await androidPlugin?.createNotificationChannel(_rideChannel);
    await androidPlugin?.createNotificationChannel(_deliveryChannel);
    await androidPlugin?.createNotificationChannel(_bookingChannel);
    await androidPlugin?.createNotificationChannel(_rideUpdatesChannel);
    await androidPlugin?.createNotificationChannel(_shopChannel);
    await androidPlugin?.createNotificationChannel(_adminChannel);
    await androidPlugin?.createNotificationChannel(_generalChannel);
    await androidPlugin?.createNotificationChannel(_bookingInAppChannel);
    await androidPlugin?.requestNotificationsPermission();

    FirebaseMessaging.onMessageOpenedApp.listen((m) => openForType(m.data['type'] as String?));
    // App launched by tapping a push: the navigator doesn't exist yet, so
    // SplashScreen calls openPendingTap() once it has routed.
    FirebaseMessaging.instance.getInitialMessage().then(
      (m) => _pendingTapType = m?.data['type'] as String?,
      onError: (Object e) => AppLog.w('FCM', 'getInitialMessage failed: $e'),
    );

    _initialized = true;
  }

  String? _pendingTapType;

  void openPendingTap() {
    final type = _pendingTapType;
    _pendingTapType = null;
    openForType(type);
  }

  /// Opens the screen a tapped push is about (shop and admin pushes).
  Future<void> openForType(String? type) async {
    if (type == null || !(type.startsWith('shop_') || type.startsWith('admin_') || type.startsWith('partner_'))) return;
    final nav = navigatorKey.currentState;
    if (nav == null) {
      _pendingTapType = type;
      return;
    }
    // Partner registration result / package updates.
    if (type.startsWith('partner_')) {
      nav.push(MaterialPageRoute(builder: (_) => type == 'partner_package'
          ? const PartnerPackagesScreen(initialTab: 0)
          : const PartnerRegisterScreen()));
      return;
    }
    if (type.startsWith('admin_')) {
      if (await ApiService.getRole() == 'admin') {
        nav.push(MaterialPageRoute(builder: (_) => const AdminNotificationsScreen()));
      }
      return;
    }
    final loggedIn = await ApiService.isLoggedIn();
    nav.push(MaterialPageRoute(
      builder: (_) => type.startsWith('shop_rental') && loggedIn
          ? const MyRentalsScreen()
          : const MarketplaceScreen(initialTab: 1),
    ));
  }

  /// FCM token for a guest shopper (no account). It's sent with the order so
  /// the server can push order updates straight to this phone.
  Future<String?> guestFcmToken() async {
    try {
      final messaging = FirebaseMessaging.instance;
      final settings = await messaging.requestPermission(alert: true, badge: true, sound: true);
      if (settings.authorizationStatus == AuthorizationStatus.denied) return null;
      if (defaultTargetPlatform == TargetPlatform.iOS && await messaging.getAPNSToken() == null) {
        await Future.delayed(const Duration(seconds: 1));
        if (await messaging.getAPNSToken() == null) return null;
      }
      _attachFcmListeners(messaging);
      return await messaging.getToken();
    } catch (e, s) {
      AppLog.e('FCM', 'guestFcmToken failed', e, s);
      return null;
    }
  }

  // ── Push notifications (FCM) ────────────────────────────────────────────
  // This is what actually delivers alerts while the app is backgrounded or
  // the phone is locked — local notifications triggered from in-app Dart
  // code (timers, Firestore listeners, polling) can't fire once the OS
  // suspends the app. A real push, sent by the backend, wakes the device
  // and shows a system notification regardless of app state.

  bool _fcmInitialized = false;
  bool _fcmListenersAttached = false;
  int? _registeredUserId;
  String? _registeredToken;
  Timer? _fcmRetry;

  /// The FCM token this phone last registered for the logged-in user — sent
  /// with logout so the server stops pushing that account's alerts here.
  String? get registeredToken => _registeredToken;

  /// Requests notification permission, registers the device's FCM token
  /// with the backend, and wires up foreground message handling. Call once
  /// the user is authenticated (right after login, and again on app start
  /// if a session already exists) — registering a token requires an auth
  /// token, which is why this is separate from `initialize()`.
  ///
  /// Single backend call for every role — the backend auto-inserts into
  /// the driver_devices multi-device registry when the caller is a driver.
  bool _fcmInitializing = false;

  Future<void> initFcm() async {
    final userId = await ApiService.getUserId();
    if (userId == null) return;
    // Registered per user: logging in as someone else on this phone must
    // re-send the token, or their pushes keep going to the previous account.
    if ((_fcmInitialized && _registeredUserId == userId) || _fcmInitializing) return;
    _fcmInitializing = true;
    _fcmRetry?.cancel();

    try {
      final messaging = FirebaseMessaging.instance;
      final settings = await messaging.requestPermission(
        alert: true, badge: true, sound: true,
      );
      if (settings.authorizationStatus == AuthorizationStatus.denied) {
        AppLog.w('FCM', 'Notification permission denied');
        _fcmInitialized = true; // no point retrying until the user re-grants it
        return;
      }

      // On iOS, getToken() internally needs the APNS token, which Apple
      // delivers to the app asynchronously — calling getToken() right
      // after requestPermission() can race ahead of it and throw
      // apns-token-not-set. Wait for it (briefly) first.
      if (defaultTargetPlatform == TargetPlatform.iOS) {
        var apnsToken = await messaging.getAPNSToken();
        var attempts = 0;
        while (apnsToken == null && attempts < 10) {
          await Future.delayed(const Duration(milliseconds: 500));
          apnsToken = await messaging.getAPNSToken();
          attempts++;
        }
        if (apnsToken == null) {
          // Used to give up here for good — the token then never reached the
          // server and this phone silently got no pushes. Retry instead.
          AppLog.w('FCM', 'APNS token not ready yet — retrying FCM registration in 30 s');
          _scheduleFcmRetry();
          return;
        }
      }

      _attachFcmListeners(messaging);
      final fcmToken = await messaging.getToken();
      if (fcmToken == null || !await _sendTokenToBackend(fcmToken)) {
        _scheduleFcmRetry();
        return;
      }
      _registeredUserId = userId;
      _fcmInitialized = true;
    } catch (e, s) {
      AppLog.e('FCM', 'initFcm failed', e, s);
      _scheduleFcmRetry();
    } finally {
      _fcmInitializing = false;
    }
  }

  void _scheduleFcmRetry() {
    _fcmRetry?.cancel();
    _fcmRetry = Timer(const Duration(seconds: 30), initFcm);
  }

  /// Forget this phone's registration — call when the session ends, so the
  /// next login (possibly a different user) registers again.
  void resetFcmRegistration() {
    _fcmRetry?.cancel();
    _fcmInitialized   = false;
    _registeredUserId = null;
    _registeredToken  = null;
  }

  // Attached once per app run — initFcm() can run again (retry, next login),
  // and each extra listener would show every notification twice.
  void _attachFcmListeners(FirebaseMessaging messaging) {
    if (_fcmListenersAttached) return;
    _fcmListenersAttached = true;

    messaging.onTokenRefresh.listen(_sendTokenToBackend);

    // App in foreground: FCM doesn't show a system notification itself,
    // so surface it via the existing local-notification channel. Also
    // handles data-only payloads (message.notification == null), which
    // is what the backend's ride_requested/delivery_requested push
    // looks like — falling back to that silently was the actual cause
    // of drivers never seeing/hearing new-booking alerts.
    FirebaseMessaging.onMessage.listen((message) {
      final data = message.data;
      final type = data['type'] as String?;
      final title = message.notification?.title ?? data['title'] as String?;
      final body  = message.notification?.body  ?? data['body']  as String? ??
          [data['pickup'], data['destination']].where((s) => s != null).join(' → ');
      if ((title == null || title.isEmpty) && body.isEmpty) return;

      // Sound comes from the notification shown below (its Android channel /
      // iOS sound). A booking is silent here: its request card rings in a
      // loop (BookingRinger) — a second sound on top would just clash.
      if (type == 'ride_requested' || type == 'delivery_requested') {
        showRideRequest(
          passengerName: data['passenger_name'] as String? ?? l10n.trNewRequest,
          pickup:        data['pickup'] as String? ?? '',
          destination:   data['destination'] as String? ?? '',
          fare:          data['fare'] as String? ?? '',
        );
      } else if (_typeSounds[type]?.asset == 'accepted') {
        showRideAccepted(title: title ?? 'ROTEH', body: body);
      } else if (type != null && type.startsWith('shop_')) {
        showShopUpdate(title: title ?? 'ROTEH', body: body, type: type);
      } else if (type != null && type.startsWith('admin_')) {
        adminAlertReceived.value++;
        showAdminAlert(title: title ?? 'ROTEH Admin', body: body, type: type);
      } else {
        showTripUpdate(title: title ?? 'ROTEH', body: body, payload: type);
      }
    });
  }

  Future<bool> _sendTokenToBackend(String? fcmToken) async {
    if (fcmToken == null || fcmToken.isEmpty) return false;
    final saved = await ApiService.saveFcmToken(
      fcmToken,
      platform: defaultTargetPlatform == TargetPlatform.iOS ? 'ios' : 'android',
    );
    if (saved) {
      _registeredToken = fcmToken;
      AppLog.d('FCM', 'Push token registered with the server (${fcmToken.substring(0, 8)}…)');
    }
    return saved;
  }

  void _onNotificationTapped(NotificationResponse response) {
    if (kDebugMode) print('Notification tapped: ${response.payload}');
    openForType(response.payload);
  }

  Future<void> showAdminAlert({
    required String title,
    required String body,
    required String type,
  }) async {
    await _plugin.show(
      6,
      title,
      body,
      NotificationDetails(
        android: AndroidNotificationDetails(
          _adminChannel.id,
          _adminChannel.name,
          channelDescription: _adminChannel.description,
          importance: Importance.high,
          priority: Priority.high,
          icon: '@drawable/ic_notification',
          color: const Color(0xFF00D4AA),
        ),
        iOS: const DarwinNotificationDetails(
          presentAlert: true,
          presentBadge: true,
          presentSound: true,
        ),
      ),
      payload: type,
    );
  }

  Future<void> showShopUpdate({
    required String title,
    required String body,
    required String type,
  }) async {
    await _plugin.show(
      5,
      title,
      body,
      NotificationDetails(
        android: AndroidNotificationDetails(
          _shopChannel.id,
          _shopChannel.name,
          channelDescription: _shopChannel.description,
          importance: Importance.high,
          priority: Priority.high,
          icon: '@drawable/ic_notification',
          color: const Color(0xFF00D4AA),
        ),
        iOS: const DarwinNotificationDetails(
          presentAlert: true,
          presentBadge: true,
          presentSound: true,
        ),
      ),
      payload: type,
    );
  }

  Future<void> showRideRequest({
    required String passengerName,
    required String pickup,
    required String destination,
    required String fare,
  }) async {
    await _plugin.show(
      1,
      l10n.trNewRideRequest,
      '$passengerName • $pickup → $destination • $fare',
      NotificationDetails(
        android: AndroidNotificationDetails(
          _bookingInAppChannel.id,
          _bookingInAppChannel.name,
          channelDescription: _bookingInAppChannel.description,
          importance: Importance.high,
          priority: Priority.high,
          playSound: false,
          icon: '@drawable/ic_notification',
          color: const Color(0xFF00D4AA),
        ),
        iOS: const DarwinNotificationDetails(
          presentAlert: true,
          presentBadge: true,
          presentSound: false,
        ),
      ),
      payload: 'ride_request',
    );
  }

  Future<void> showRideAccepted({
    required String title,
    required String body,
  }) async {
    await _plugin.show(
      2,
      title,
      body,
      NotificationDetails(
        android: AndroidNotificationDetails(
          _rideUpdatesChannel.id,
          _rideUpdatesChannel.name,
          channelDescription: _rideUpdatesChannel.description,
          importance: Importance.high,
          priority: Priority.high,
          icon: '@drawable/ic_notification',
          color: const Color(0xFF00D4AA),
        ),
        iOS: const DarwinNotificationDetails(
          presentAlert: true,
          presentBadge: true,
          presentSound: true,
          sound: 'accepted.wav',
        ),
      ),
      payload: 'ride_accepted',
    );
  }

  Future<void> showTripUpdate({
    required String title,
    required String body,
    String? payload,
  }) async {
    await _plugin.show(
      2,
      title,
      body,
      NotificationDetails(
        android: AndroidNotificationDetails(
          _generalChannel.id,
          _generalChannel.name,
          channelDescription: _generalChannel.description,
          importance: Importance.high,
          priority: Priority.high,
          icon: '@drawable/ic_notification',
          color: const Color(0xFF00D4AA),
        ),
        iOS: const DarwinNotificationDetails(
          presentAlert: true,
          presentBadge: true,
          presentSound: true,
        ),
      ),
      payload: payload ?? 'trip_update',
    );
  }

  Future<void> showDeliveryUpdate({
    required String title,
    required String body,
  }) async {
    await _plugin.show(
      3,
      title,
      body,
      NotificationDetails(
        android: AndroidNotificationDetails(
          _deliveryChannel.id,
          _deliveryChannel.name,
          channelDescription: _deliveryChannel.description,
          importance: Importance.defaultImportance,
          icon: '@drawable/ic_notification',
        ),
        iOS: const DarwinNotificationDetails(),
      ),
      payload: 'delivery_update',
    );
  }

  Future<void> showPaymentSuccess({
    required String amount,
    required String method,
  }) async {
    await _plugin.show(
      4,
      l10n.trPaymentSuccessful,
      l10n.trPaidVia(amount, method),
      NotificationDetails(
        android: AndroidNotificationDetails(
          _rideChannel.id,
          _rideChannel.name,
          importance: Importance.defaultImportance,
          icon: '@drawable/ic_notification',
          color: const Color(0xFF00D4AA),
        ),
        iOS: const DarwinNotificationDetails(),
      ),
      payload: 'payment_success',
    );
  }

  Future<void> cancelAll() async => _plugin.cancelAll();
}
