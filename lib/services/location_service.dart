import 'dart:async';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:geolocator/geolocator.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import '../l10n/l10n.dart';
import '../models/driver_marker_model.dart';
import '../utils/app_log.dart';
import 'api_service.dart';
import 'auth_service.dart';

enum DriverStatus { online, busy, offline }

enum _Profile { online, trip }

class _Trip {
  final Object owner;
  final String driverId;
  final void Function(Position) onPosition;
  const _Trip(this.owner, this.driverId, this.onPosition);
}

class LocationService with WidgetsBindingObserver {
  LocationService._();
  static final instance = LocationService._();

  // One GPS stream at a time. A trip (5 m) wins over online presence (50 m);
  // when the trip screen lets go, presence resumes by itself. On both
  // platforms the stream keeps running while the app is in the background:
  // an Android foreground service, and iOS background location updates.
  StreamSubscription<Position>? _sub;
  _Profile? _running;            // what [_sub] was opened for
  bool      _restart = false;    // reopen even if the profile is unchanged
  Future<void> _queue = Future.value();

  String?  _onlineDriverId;      // set while the driver wants to be online
  _Trip?   _trip;                // set while a trip / delivery screen tracks
  Position? _lastOnlinePush;
  String   _presence = 'online'; // 'busy' while a job is open

  FirebaseFirestore get _db => FirebaseFirestore.instance;

  /// Replaced in tests.
  @visibleForTesting
  Stream<Position> Function(LocationSettings) openStream =
      (s) => Geolocator.getPositionStream(locationSettings: s);
  @visibleForTesting
  Future<bool> Function() signIn = AuthService.ensureSignedIn;
  @visibleForTesting
  Future<void> Function(Position) pushPresence = (p) =>
      ApiService.updateCurrentLocation(latitude: p.latitude, longitude: p.longitude);
  @visibleForTesting
  late Future<bool> Function() checkPermission = hasPermission;

  /// True while a driver is online or on a job (GPS may run in background).
  bool get isTracking => _trip != null || _onlineDriverId != null;

  bool get inForeground => switch (WidgetsBinding.instance.lifecycleState) {
        null || AppLifecycleState.resumed || AppLifecycleState.inactive => true,
        _ => false,
      };

  // Current service modes — kept in sync with driver_home so every GPS write
  // reflects the latest mode without restarting the stream.
  bool   _modeRide     = true;
  bool   _modeDelivery = false;
  bool   _modeRental   = false;
  String _vehicleType  = 'motorbike';

  // ── Permissions ────────────────────────────────────────────────────────────

  Future<bool> hasPermission() async {
    final perm = await Geolocator.checkPermission();
    return perm == LocationPermission.whileInUse ||
        perm == LocationPermission.always;
  }

  Future<bool> requestPermission() async {
    LocationPermission perm = await Geolocator.checkPermission();
    if (perm == LocationPermission.denied) {
      perm = await Geolocator.requestPermission();
    }
    return perm == LocationPermission.whileInUse ||
        perm == LocationPermission.always;
  }

  // ── Online presence (Smart Dispatch) ──────────────────────────────────────
  // Broadcasts position every 50 m so the backend can match nearby drivers.
  // Includes service modes and vehicle type for dispatch + passenger icon.

  // True once AuthService.ensureSignedIn() confirmed the driver's Firebase
  // session — direct drivers_live writes wait for it.
  bool _firebaseReady = false;

  Future<void> startOnlineTracking(
    String driverId, {
    bool   modeRide     = true,
    bool   modeDelivery = false,
    bool   modeRental   = false,
    String vehicleType  = 'motorbike',
  }) async {
    _modeRide     = modeRide;
    _modeDelivery = modeDelivery;
    _modeRental   = modeRental;
    _vehicleType  = DriverMarkerModel.normalise(vehicleType);

    _onlineDriverId = driverId;
    _lastOnlinePush = null;
    _confirmFirebase();
    await _sync();
  }

  // Deliberately NOT awaited, and NOT gating the GPS stream: the REST push
  // (dispatch matching, fare metering, and the server's own Firestore sync)
  // doesn't depend on this client's Firebase session. Only the direct
  // drivers_live write needs it, and that is best-effort.
  void _confirmFirebase() {
    _firebaseReady = false; // re-confirm for the current account
    signIn().then((ok) => _firebaseReady = ok, onError: (_) => false);
  }

  // ── GPS stream ────────────────────────────────────────────────────────────

  bool _observing = false;

  // Changes run one after another: the plugin reuses an open stream, so the
  // old one must be fully closed before opening one with other settings.
  Future<void> _sync() {
    if (!_observing) {
      _observing = true;
      WidgetsBinding.instance.addObserver(this);
    }
    return _queue = _queue.then((_) => _apply()).catchError((Object e) {
      AppLog.w('LocationService', 'GPS stream change failed: $e');
    });
  }

  Future<void> _apply() async {
    final wanted = _trip != null
        ? _Profile.trip
        : _onlineDriverId != null ? _Profile.online : null;
    if (wanted == null) {
      await _close();
      return;
    }
    if (_sub != null) {
      if (_running == wanted && !_restart) return;
      // Android refuses to start a location service from the background, so
      // keep the running stream (positions are routed by the current state)
      // and switch settings when the app is opened again.
      if (!inForeground) return;
    }
    await _close();
    if (!await checkPermission()) return; // retried when the app resumes
    _restart = false;
    _running = wanted;
    _sub = openStream(_settings(wanted)).listen(_onPosition, onError: (Object e) {
      AppLog.w('LocationService', 'GPS stream error: $e');
      _restart = true; // e.g. location turned off — reopen on resume
    });
  }

  Future<void> _close() async {
    final sub = _sub;
    _sub = null;
    _running = null;
    await sub?.cancel();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && isTracking) _sync();
  }

  static LocationSettings _settings(_Profile profile) {
    final trip     = profile == _Profile.trip;
    // Real GPS in both: Android's balanced mode relies on Wi-Fi / cell towers
    // and can go quiet on the road. Presence saves battery by updating less.
    const accuracy = LocationAccuracy.high;
    final filter   = trip ? 5 : 50;
    switch (defaultTargetPlatform) {
      case TargetPlatform.android:
        return AndroidSettings(
          accuracy:         accuracy,
          distanceFilter:   filter,
          intervalDuration: Duration(seconds: trip ? 5 : 10),
          // Google's client gives no positions at all on phones with "Google
          // Location Accuracy" off; Android's own provider still does.
          forceLocationManager: true,
          // Runs as a foreground service with a visible notification.
          foregroundNotificationConfig: ForegroundNotificationConfig(
            notificationTitle: trip ? l10n.bglTripTitle : l10n.bglOnlineTitle,
            notificationText:  trip ? l10n.bglTripText  : l10n.bglOnlineText,
            notificationChannelName: l10n.bglChannel,
            notificationIcon: const AndroidResource(name: 'ic_notification'),
            enableWakeLock: true,
            setOngoing:     true,
          ),
        );
      case TargetPlatform.iOS:
        return AppleSettings(
          accuracy:       accuracy,
          distanceFilter: filter,
          activityType:   ActivityType.automotiveNavigation,
          pauseLocationUpdatesAutomatically: false,
          allowBackgroundLocationUpdates:    true,
          showBackgroundLocationIndicator:   true,
        );
      default:
        return LocationSettings(accuracy: accuracy, distanceFilter: filter);
    }
  }

  void _onPosition(Position pos) {
    final trip = _trip;
    if (trip != null) {
      _setLive(trip.driverId, pos, 'busy');
      trip.onPosition(pos);
      return;
    }
    final driverId = _onlineDriverId;
    if (driverId == null) return;
    // The trip stream may still be running here (see _apply) — don't send
    // presence every 5 m.
    final last = _lastOnlinePush;
    if (last != null &&
        Geolocator.distanceBetween(
            last.latitude, last.longitude, pos.latitude, pos.longitude) < 40) {
      return;
    }
    _lastOnlinePush = pos;
    _setLive(driverId, pos, _presence);
    // Also keep users.current_latitude/longitude fresh on the backend —
    // DriverMatchingService::findDrivers() (ride dispatch) filters on
    // those DB columns, not Firestore. Without this, a driver who is
    // online but not yet in a trip never gets matched to any new ride.
    pushPresence(pos);
  }

  // Direct drivers_live write. Skipped until Firebase is signed in as this
  // driver — earlier writes are rejected by the rules (PERMISSION_DENIED).
  // The REST push keeps the backend/Firestore updated meanwhile.
  void _setLive(String driverId, Position pos, String status) {
    if (!_firebaseReady) return;
    _db.collection('drivers_live').doc(driverId).set({
      'lat':           pos.latitude,
      'lng':           pos.longitude,
      'speed':         pos.speed,
      'heading':       pos.heading,
      'online':        true,
      'status':        status,
      'vehicle_type':  _vehicleType,
      'mode_ride':     _modeRide,
      'mode_delivery': _modeDelivery,
      'mode_rental':   _modeRental,
      'updated_at':    FieldValue.serverTimestamp(),
    }).catchError((Object e) {
      AppLog.e('LocationService', 'drivers_live/$driverId write failed', e);
    });
  }

  // ── Update service modes while already online ──────────────────────────────

  Future<void> updateServiceMode(
    String driverId, {
    required bool modeRide,
    required bool modeDelivery,
    required bool modeRental,
  }) async {
    _modeRide     = modeRide;
    _modeDelivery = modeDelivery;
    _modeRental   = modeRental;
    await _writeLive(driverId, {
      'mode_ride':     modeRide,
      'mode_delivery': modeDelivery,
      'mode_rental':   modeRental,
    });
  }

  // Direct drivers_live write, only once Firebase is signed in as this driver
  // (custom token, uid user_{id}). Before that the rules reject it with
  // PERMISSION_DENIED — and Firestore keeps retrying the queued write, which
  // floods the log. Merge-set so a missing doc doesn't fail like update().
  // The backend mirrors status/location via the Admin SDK regardless.
  Future<void> _writeLive(String driverId, Map<String, dynamic> data) async {
    if (driverId.isEmpty) return;
    if (!await signIn()) return;
    _firebaseReady = true;
    try {
      await _db.collection('drivers_live').doc(driverId).set({
        ...data,
        'updated_at': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));
    } catch (e) {
      AppLog.w('LocationService', 'drivers_live/$driverId write failed: $e');
    }
  }

  // ── Push a status transition to Firestore immediately ─────────────────────

  Future<void> updateDriverStatus(String driverId, DriverStatus status) async {
    _presence = status == DriverStatus.busy ? 'busy' : 'online';
    final statusStr = switch (status) {
      DriverStatus.online  => 'online',
      DriverStatus.busy    => 'busy',
      DriverStatus.offline => 'offline',
    };
    await _writeLive(driverId, {
      'status': statusStr,
      'online': status != DriverStatus.offline,
    });
  }

  // ── Trip tracking ──────────────────────────────────────────────────────────
  // High-frequency GPS (5 m filter) during an active trip.
  // Writes vehicle_type so passengers get the correct icon.

  // [owner] is the screen: only the screen that started a trip can end it, so
  // one closing late never stops tracking that something else has started.
  Future<void> startTracking({
    required Object   owner,
    required String   driverId,
    required void Function(Position) onPosition,
    String vehicleType = 'motorbike',
  }) {
    _vehicleType = DriverMarkerModel.normalise(vehicleType);
    _trip    = _Trip(owner, driverId, onPosition);
    _restart = true;
    _confirmFirebase();
    return _sync();
  }

  /// Ends a trip's tracking. An online driver goes back to presence tracking;
  /// one who isn't (salaried staff) stops completely.
  Future<void> stopTripTracking(Object owner) async {
    final trip = _trip;
    if (trip == null || !identical(trip.owner, owner)) return;
    _trip = null;
    _lastOnlinePush = null;
    await _sync();
    if (!isTracking) await _writeLive(trip.driverId, {'online': false});
  }

  // ── Stop ──────────────────────────────────────────────────────────────────

  /// Driver went offline.
  Future<void> stopTracking(String driverId) async {
    _trip = null;
    _onlineDriverId = null;
    await _sync();
    await _writeLive(driverId, {'online': false});
  }

  /// Logout, account deletion, expired session: never keep following someone
  /// who is signed out. Must run before Firebase signs out.
  Future<void> endSession() async {
    if (!isTracking) return;
    final driverId = _trip?.driverId ?? _onlineDriverId!;
    final wasReady = _firebaseReady;
    _trip = null;
    _onlineDriverId = null;
    _firebaseReady = false;
    await _sync();
    if (!wasReady) return;
    try {
      await _db.collection('drivers_live').doc(driverId)
          .set({'online': false, 'updated_at': FieldValue.serverTimestamp()}, SetOptions(merge: true))
          .timeout(const Duration(seconds: 2)); // never completes offline
    } catch (e) {
      AppLog.w('LocationService', 'drivers_live/$driverId sign-off failed: $e');
    }
  }

  // ── Passenger side: listen to a driver's live position ────────────────────
  //
  // Returns a [DriverMarkerModel] on every Firestore document snapshot.
  // Includes heading and vehicle_type so callers can rotate + icon-swap
  // the marker without any extra API round-trips.

  // Both listeners wait for the custom-token sign-in first — a snapshot
  // listener started before it gets permission-denied and never recovers.
  Stream<DriverMarkerModel> listenDriver(String driverId) async* {
    await AuthService.ensureSignedIn();
    yield* _db
        .collection('drivers_live')
        .doc(driverId)
        .snapshots()
        .expand((doc) {
      final data = doc.data();
      if (data == null) return const <DriverMarkerModel>[];
      final lat = (data['lat'] as num?)?.toDouble();
      final lng = (data['lng'] as num?)?.toDouble();
      if (lat == null || lng == null) return const <DriverMarkerModel>[];
      return [
        DriverMarkerModel(
          driverId:    driverId,
          position:    LatLng(lat, lng),
          heading:     (data['heading']     as num?)?.toDouble() ?? 0.0,
          vehicleType: data['vehicle_type'] as String? ?? 'motorbike',
        ),
      ];
    });
  }

  // ── Passenger side: stream ride status from Firestore ─────────────────────
  //
  // The backend (FirestoreService::syncRide) writes ride status to
  // `bookings/ride_{rideId}` — {status, driver_id, ...} — on every status
  // transition. This eliminates the 5-second polling timer for detecting
  // driver assignment/arrival/completion.
  //
  // Falls back gracefully if the document doesn't exist: the stream just
  // never emits, and the caller's timer remains the safety net.

  Stream<Map<String, dynamic>> listenRideStatus(String rideId) async* {
    await AuthService.ensureSignedIn();
    yield* _db
        .collection('bookings')
        .doc('ride_$rideId')
        .snapshots()
        .expand((doc) {
      final data = doc.data();
      if (data == null) return const <Map<String, dynamic>>[];
      return [data];
    });
  }
}
