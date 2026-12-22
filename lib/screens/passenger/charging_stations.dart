import 'dart:math' show cos, sin, sqrt, atan2, pi;
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:autoride_superapp/theme/app_theme.dart';
import '../../services/api_service.dart';
import '../../services/maps_service.dart';
import '../../services/locale_service.dart';
import '../../utils/location_display.dart';
import '../../l10n/app_localizations.dart';
import 'ride_booking.dart';
import '../../widgets/tablet_frame.dart';

// Restrict the map to Cambodia only.
const _kCambodiaSW = LatLng(10.4, 102.3);
const _kCambodiaNE = LatLng(14.7, 107.6);
final _kCambodiaBounds = LatLngBounds(southwest: _kCambodiaSW, northeast: _kCambodiaNE);
const _kPhnomPenh = LatLng(11.5563738, 104.9282099);

// Phnom Penh metro area only — this screen now shows Phnom Penh stations
// exclusively, per request, rather than all of Cambodia.
const _kPhnomPenhSW = LatLng(11.40, 104.75);
const _kPhnomPenhNE = LatLng(11.70, 105.05);

bool _latLngInCambodia(double lat, double lng) =>
    lat >= _kCambodiaSW.latitude  && lat <= _kCambodiaNE.latitude &&
    lng >= _kCambodiaSW.longitude && lng <= _kCambodiaNE.longitude;

bool _latLngInPhnomPenh(double lat, double lng) =>
    lat >= _kPhnomPenhSW.latitude  && lat <= _kPhnomPenhNE.latitude &&
    lng >= _kPhnomPenhSW.longitude && lng <= _kPhnomPenhNE.longitude;

bool _isInCambodia(Position p) => _latLngInCambodia(p.latitude, p.longitude);

// Straight-line distance in km — always computed client-side from the
// user's live position rather than trusted from the backend's own
// distance_km, which has been observed to return nonsense (~12,000+ km,
// consistent with a broken/default (0,0) reference point server-side).
double _haversineKm(double lat1, double lng1, double lat2, double lng2) {
  const r = 6371.0;
  final dLat = (lat2 - lat1) * pi / 180;
  final dLng = (lng2 - lng1) * pi / 180;
  final a = sin(dLat / 2) * sin(dLat / 2) +
      cos(lat1 * pi / 180) * cos(lat2 * pi / 180) * sin(dLng / 2) * sin(dLng / 2);
  return r * 2 * atan2(sqrt(a), sqrt(1 - a));
}


// ── Fixed light palette — this screen always renders in a white/light
// theme, regardless of the app's dark/light mode setting. ────────────────────
const _kBg       = Color(0xFFF5F7F5);
const _kCard     = Color(0xFFFFFFFF);
const _kChip     = Color(0xFFEEF1EF);
const _kTextSec  = Color(0xFF6B7280);
const _kTextPri  = Color(0xFF14181C);

const _kLightMapStyle = '''
[
  {"elementType":"labels.icon","stylers":[{"visibility":"off"}]},
  {"featureType":"poi","stylers":[{"visibility":"off"}]},
  {"featureType":"transit","stylers":[{"visibility":"off"}]}
]
''';

const _kFilters = ['All', 'Fast Charging', 'Available', 'Favorites'];

String _filterLabel(BuildContext context, String f) {
  final l = AppLocalizations.of(context);
  return switch (f) {
    'Fast Charging' => l.fastChargingLabel,
    'Available'     => l.available,
    'Favorites'     => l.favoritesLabel,
    _               => l.all,
  };
}

class ChargingStationsScreen extends StatefulWidget implements TabletFullWidth {
  // Drivers only browse station locations on the map — they don't book
  // rides to them, so tapping a station just centers the map instead of
  // pushing the passenger ride-booking flow.
  final bool isDriver;
  // When this screen is embedded as a bottom-nav tab body (driver mode)
  // rather than pushed with Navigator.push, popping the Navigator would
  // pop the screen underneath it (leaving a black screen) instead of just
  // switching tabs — so the caller supplies this to switch tabs instead.
  final VoidCallback? onBack;
  const ChargingStationsScreen({super.key, this.isDriver = false, this.onBack});

  @override
  State<ChargingStationsScreen> createState() => _ChargingStationsScreenState();
}

class _ChargingStationsScreenState extends State<ChargingStationsScreen> {
  List<ChargingStationModel> _stations = [];
  bool    _loading = true;
  bool    _showAll = false;
  String? _error;
  Position? _position;

  String _filter = 'All';
  final _searchCtrl = TextEditingController();
  final Set<int> _favorites = {};

  // Driver mode only: when set, the list panel is hidden so the map takes
  // the full screen, focused on this station.
  ChargingStationModel? _focusedStation;
  String?   _currentLocationName;
  Set<Polyline> _routePolylines = {};
  bool      _routeLoading = false;
  BitmapDescriptor? _focusedPinIcon;

  GoogleMapController? _mapController;
  final Map<int, BitmapDescriptor> _pinIcons = {};
  final Map<int, BitmapDescriptor> _labelIcons = {};
  final Map<int, Offset> _labelAnchors = {};

  // Canvas-space total heights of the pin bitmaps below (headR*2 + tail) —
  // used to compute how far above each pin its name-label bubble sits.
  static const _kPinCanvasH = 46.0 * 3.0;

  String? _prevMapsLanguage;

  @override
  void initState() {
    super.initState();
    // Force the native Maps SDK (road/place labels) to Khmer for this whole
    // screen, regardless of the app's current UI language — restored on
    // dispose so the rest of the app keeps the user's chosen language.
    _prevMapsLanguage = MapsService.language;
    MapsService.language = 'km';
    LocaleService.setLocale('km');
    _load();
  }

  @override
  void dispose() {
    if (_prevMapsLanguage != null) {
      MapsService.language = _prevMapsLanguage!;
      LocaleService.setLocale(_prevMapsLanguage!);
    }
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() { _loading = true; _error = null; });
    // Best-effort location — proceed without if denied
    try {
      final permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        await Geolocator.requestPermission();
      }
      final pos = await Geolocator.getCurrentPosition(
          desiredAccuracy: LocationAccuracy.low, forceAndroidLocationManager: true)
          .timeout(const Duration(seconds: 5));
      // Reject a fix outside Cambodia — a stale cached position or a mock
      // location (common on emulators/simulators) should not silently
      // teleport the map to another country.
      _position = _isInCambodia(pos) ? pos : null;
    } catch (_) {}

    try {
      final stations = await ApiService.getChargingStations(
        lat: _position?.latitude,
        lng: _position?.longitude,
      );
      if (!mounted) return;
      // Drop any station with bogus/placeholder coordinates outside
      // Cambodia — bad data here was clamping the map camera to the
      // Cambodia border trying to reach it (see _kCambodiaBounds above).
      var validStations =
          stations.where((s) => _latLngInCambodia(s.lat, s.lng)).toList();
      // This screen shows Phnom Penh only.
      validStations = validStations.where((s) => _latLngInPhnomPenh(s.lat, s.lng)).toList();

      // Compare every station against "My Location" and sort nearest-first
      // so the "Nearby" panel and marker numbering both reflect real
      // proximity. Always computed client-side — the backend's own
      // distance_km has been observed to return nonsense (~12,000+ km).
      // Falls back to the Phnom Penh reference point when GPS isn't
      // available, so the list is always sorted by *some* real proximity
      // rather than left in whatever arbitrary order the data arrived in —
      // but the distance figure itself is only shown on cards when it's
      // measured from the user's actual position (see _StationCard).
      final refLat = _position?.latitude  ?? _kPhnomPenh.latitude;
      final refLng = _position?.longitude ?? _kPhnomPenh.longitude;
      validStations = validStations
          .map((s) => s.copyWith(
              distanceKm: _haversineKm(refLat, refLng, s.lat, s.lng)))
          .toList()
        ..sort((a, b) => a.distanceKm!.compareTo(b.distanceKm!));

      setState(() { _stations = validStations; _loading = false; });
      await _buildPinIcons();
      _fitOverviewCamera();
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() { _error = e.message; _loading = false; });
    } catch (e) {
      if (!mounted) return;
      setState(() { _error = e.toString(); _loading = false; });
    }
  }

  // ── Filtering ──────────────────────────────────────────────────────────────

  List<ChargingStationModel> get _filteredStations {
    var list = _stations;
    switch (_filter) {
      case 'Fast Charging':
        list = list.where((s) => s.fastCharging).toList();
        break;
      case 'Available':
        list = list.where((s) => s.availablePorts > 0).toList();
        break;
      case 'Favorites':
        list = list.where((s) => _favorites.contains(s.id)).toList();
        break;
    }
    final q = _searchCtrl.text.trim().toLowerCase();
    if (q.isNotEmpty) {
      list = list
          .where((s) =>
              s.name.toLowerCase().contains(q) ||
              s.address.toLowerCase().contains(q))
          .toList();
    }
    return list;
  }

  // ── Numbered pin markers ─────────────────────────────────────────────────

  Future<void> _buildPinIcons() async {
    for (int i = 0; i < _stations.length; i++) {
      final n = i + 1;
      if (_pinIcons.containsKey(n)) continue;
      _pinIcons[n] = await _paintNumberedPin(n);
      final (labelIcon, labelAnchor) =
          await _paintNameLabel(_stations[i].name, _kPinCanvasH);
      _labelIcons[n]   = labelIcon;
      _labelAnchors[n] = labelAnchor;
    }
    if (mounted) setState(() {});
  }

  // White rounded-pill name label shown above each station pin — mimics
  // Google Maps' place-name labels. Positioned via `anchor`, which offsets
  // the bitmap upward (as a fraction of its OWN height) so its bottom edge
  // sits just above the pin's head rather than overlapping it.
  static Future<(BitmapDescriptor, Offset)> _paintNameLabel(
      String name, double pinCanvasH) async {
    const scale = 3.0;
    final text = name.length > 22 ? '${name.substring(0, 21)}…' : name;
    final tp = TextPainter(
      text: TextSpan(
        text: text,
        style: const TextStyle(
            color: Colors.white, fontSize: 11 * scale, fontWeight: FontWeight.w700),
      ),
      textDirection: TextDirection.ltr,
      maxLines: 1,
    )..layout();

    const padH = 8.0 * scale;
    const padV = 5.0 * scale;
    final labelW = tp.width + padH * 2;
    final labelH = tp.height + padV * 2;

    final recorder = ui.PictureRecorder();
    final canvas    = Canvas(recorder);
    final rrect = RRect.fromRectAndRadius(
        Rect.fromLTWH(0, 0, labelW, labelH), Radius.circular(labelH / 2));

    canvas.drawRRect(
      rrect.shift(const Offset(0, 2)),
      Paint()..color = Colors.black.withValues(alpha: 0.25)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4),
    );
    canvas.drawRRect(rrect, Paint()..color = AppTheme.accent);
    tp.paint(canvas, Offset(padH, padV));

    final picture = recorder.endRecording();
    final img     = await picture.toImage(labelW.ceil(), labelH.ceil());
    final bytes   = await img.toByteData(format: ui.ImageByteFormat.png);
    img.dispose();
    final icon = BitmapDescriptor.bytes(bytes!.buffer.asUint8List(), imagePixelRatio: scale);

    const gap = 6.0 * scale;
    final anchor = Offset(0.5, 1 + (pinCanvasH + gap) / labelH);
    return (icon, anchor);
  }

  static Future<BitmapDescriptor> _paintNumberedPin(int number) async {
    const scale  = 3.0;
    const headR  = 15.0 * scale;
    const w      = headR * 2 + 10 * scale;
    const h      = headR * 2 + 16 * scale;
    final headCx = w / 2;
    final headCy = headR + 4 * scale;

    final recorder = ui.PictureRecorder();
    final canvas    = Canvas(recorder);

    // Teardrop pin: circular head + tapering tail down to a point.
    final path = Path()
      ..moveTo(headCx, h)
      ..quadraticBezierTo(headCx - headR, headCy + headR * 0.7, headCx - headR, headCy)
      ..arcToPoint(Offset(headCx + headR, headCy),
          radius: Radius.circular(headR), clockwise: true)
      ..quadraticBezierTo(headCx + headR, headCy + headR * 0.7, headCx, h)
      ..close();

    canvas.drawPath(
      path.shift(const Offset(0, 3)),
      Paint()..color = Colors.black.withValues(alpha: 0.3)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3),
    );
    canvas.drawPath(path, Paint()..color = AppTheme.accent);

    // Bolt glyph in the pin head — a real vector icon rather than an emoji,
    // for consistent rendering across devices.
    final boltTp = TextPainter(
      text: TextSpan(
        text: String.fromCharCode(Icons.electric_bolt.codePoint),
        style: TextStyle(
          fontFamily: Icons.electric_bolt.fontFamily,
          package:    Icons.electric_bolt.fontPackage,
          color:      Colors.white,
          fontSize:   headR * 1.15,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    boltTp.paint(canvas,
        Offset(headCx - boltTp.width / 2, headCy - boltTp.height / 2));

    // Number badge, top-right of the head.
    final badgeCenter = Offset(headCx + headR * 0.72, headCy - headR * 0.72);
    const badgeR = 9.0 * scale;
    canvas.drawCircle(badgeCenter, badgeR, Paint()..color = Colors.white);
    canvas.drawCircle(badgeCenter, badgeR,
        Paint()..color = AppTheme.accent..style = PaintingStyle.stroke..strokeWidth = 2);
    final numTp = TextPainter(
      text: TextSpan(
        text: '$number',
        style: const TextStyle(
            color: Color(0xFF0B0F14), fontSize: badgeR * 1.05, fontWeight: FontWeight.w800),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    numTp.paint(canvas,
        badgeCenter - Offset(numTp.width / 2, numTp.height / 2));

    final picture = recorder.endRecording();
    final img     = await picture.toImage(w.ceil(), h.ceil());
    final bytes   = await img.toByteData(format: ui.ImageByteFormat.png);
    img.dispose();
    return BitmapDescriptor.bytes(bytes!.buffer.asUint8List(), imagePixelRatio: scale);
  }

  // Red teardrop pin with a bolt glyph — used for the focused destination
  // marker (driver mode) instead of the plain default red Google marker.
  static Future<BitmapDescriptor> _paintFocusedPin() async {
    const scale  = 3.0;
    const headR  = 16.0 * scale;
    const w      = headR * 2 + 10 * scale;
    const h      = headR * 2 + 18 * scale;
    final headCx = w / 2;
    final headCy = headR + 4 * scale;

    final recorder = ui.PictureRecorder();
    final canvas    = Canvas(recorder);

    final path = Path()
      ..moveTo(headCx, h)
      ..quadraticBezierTo(headCx - headR, headCy + headR * 0.7, headCx - headR, headCy)
      ..arcToPoint(Offset(headCx + headR, headCy),
          radius: Radius.circular(headR), clockwise: true)
      ..quadraticBezierTo(headCx + headR, headCy + headR * 0.7, headCx, h)
      ..close();

    canvas.drawPath(
      path.shift(const Offset(0, 3)),
      Paint()..color = Colors.black.withValues(alpha: 0.35)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4),
    );
    canvas.drawPath(path, Paint()..color = const Color(0xFFE53935));

    final boltTp = TextPainter(
      text: TextSpan(
        text: String.fromCharCode(Icons.electric_bolt.codePoint),
        style: TextStyle(
          fontFamily: Icons.electric_bolt.fontFamily,
          package:    Icons.electric_bolt.fontPackage,
          color:      Colors.white,
          fontSize:   headR * 1.2,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    boltTp.paint(canvas,
        Offset(headCx - boltTp.width / 2, headCy - boltTp.height / 2));

    final picture = recorder.endRecording();
    final img     = await picture.toImage(w.ceil(), h.ceil());
    final bytes   = await img.toByteData(format: ui.ImageByteFormat.png);
    img.dispose();
    return BitmapDescriptor.bytes(bytes!.buffer.asUint8List(), imagePixelRatio: scale);
  }

  void _fitOverviewCamera() {
    // Guards against "GoogleMapController used after widget disposed" —
    // this can fire after the user has already navigated away from this
    // screen while an async load was still pending.
    if (!mounted || _mapController == null) return;
    final points = [
      if (_position != null) LatLng(_position!.latitude, _position!.longitude),
      ..._stations.map((s) => LatLng(s.lat, s.lng)),
    ];
    if (points.length < 2) return;
    final lats = points.map((p) => p.latitude);
    final lngs = points.map((p) => p.longitude);
    final sw = LatLng(lats.reduce((a, b) => a < b ? a : b) - 0.01,
                      lngs.reduce((a, b) => a < b ? a : b) - 0.01);
    final ne = LatLng(lats.reduce((a, b) => a > b ? a : b) + 0.01,
                      lngs.reduce((a, b) => a > b ? a : b) + 0.01);
    try {
      _mapController!.animateCamera(
          CameraUpdate.newLatLngBounds(LatLngBounds(southwest: sw, northeast: ne), 48));
    } catch (_) {}
  }

  void _recenter() {
    if (_position == null || !mounted || _mapController == null) return;
    try {
      _mapController!.animateCamera(
          CameraUpdate.newLatLngZoom(LatLng(_position!.latitude, _position!.longitude), 15));
    } catch (_) {}
  }

  // Tapping a station opens the normal ride-booking confirm screen
  // (My Location → this EV station as the destination) — the same flow
  // used everywhere else in the app to book a ride. Drivers can't book
  // rides, so for them this just centers the map on the station instead.
  void _bookRideTo(ChargingStationModel station) {
    if (widget.isDriver) {
      _focusStation(station);
      return;
    }
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => RideBookingScreen(
          initialDestAddress: station.name,
          initialDestLatLng:  LatLng(station.lat, station.lng),
        ),
      ),
    );
  }

  // Back button: if a station is currently focused (full-map mode), the
  // first tap returns to the nearby-stations list instead of leaving the
  // screen entirely.
  void _handleBack() {
    if (_focusedStation != null) {
      setState(() {
        _focusedStation      = null;
        _routePolylines      = {};
        _currentLocationName = null;
      });
      return;
    }
    // maybePop: never removes the last route (that leaves a black screen).
    widget.onBack != null ? widget.onBack!() : Navigator.of(context).maybePop();
  }

  // Driver mode: full-map focus on a station — shows the driver's current
  // location name and draws a route line from there to the station.
  Future<void> _focusStation(ChargingStationModel station) async {
    _focusedPinIcon ??= await _paintFocusedPin();
    if (!mounted) return;
    setState(() {
      _focusedStation   = station;
      _routePolylines   = {};
      _routeLoading     = true;
    });
    _mapController?.animateCamera(CameraUpdate.newLatLngZoom(
        LatLng(station.lat, station.lng), 15));

    // Fall back to the Phnom Penh reference point when GPS is unavailable
    // (denied permission, simulator, etc.) so the route line still draws
    // instead of silently disappearing.
    final origin = _position != null
        ? LatLng(_position!.latitude, _position!.longitude)
        : _kPhnomPenh;
    final dest = LatLng(station.lat, station.lng);

    final results = await Future.wait([
      MapsService.reverseGeocode(origin),
      MapsService.getRoute(origin: origin, destination: dest),
    ]);
    if (!mounted) return;

    final address = results[0] as String?;
    final route   = results[1] as DirectionsResult?;

    setState(() {
      _currentLocationName = address != null
          ? getDisplayLocation(name: '', address: address)
          : AppLocalizations.of(context).myLocationLabel;
      _routeLoading = false;
      if (route != null) {
        _routePolylines = {
          Polyline(
            polylineId: const PolylineId('driver_to_station'),
            points: route.points,
            color: const Color(0xFF1FA855),
            width: 6,
            startCap: Cap.roundCap,
            endCap: Cap.roundCap,
            jointType: JointType.round,
          ),
        };
        final bounds = _boundsFor([origin, dest, ...route.points]);
        _mapController?.animateCamera(
            CameraUpdate.newLatLngBounds(bounds, 60));
      }
    });
  }

  LatLngBounds _boundsFor(List<LatLng> points) {
    final lats = points.map((p) => p.latitude);
    final lngs = points.map((p) => p.longitude);
    return LatLngBounds(
      southwest: LatLng(lats.reduce((a, b) => a < b ? a : b),
                         lngs.reduce((a, b) => a < b ? a : b)),
      northeast: LatLng(lats.reduce((a, b) => a > b ? a : b),
                         lngs.reduce((a, b) => a > b ? a : b)),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Scaffold(
        backgroundColor: _kBg,
        body: Center(child: CircularProgressIndicator(color: AppTheme.accent)),
      );
    }
    if (_error != null) {
      return Scaffold(
        backgroundColor: _kBg,
        body: Center(child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Icon(Icons.error_outline, color: AppTheme.danger, size: 40),
            const SizedBox(height: 12),
            Text(_error!, style: const TextStyle(color: _kTextPri), textAlign: TextAlign.center),
            const SizedBox(height: 16),
            ElevatedButton(
              onPressed: _load,
              style: ElevatedButton.styleFrom(backgroundColor: AppTheme.accent),
              child: Text(AppLocalizations.of(context).retry, style: TextStyle(color: AppTheme.primary)),
            ),
          ]),
        )),
      );
    }

    final filtered = _filteredStations;

    return Scaffold(
      backgroundColor: _kBg,
      body: Stack(children: [
        GoogleMap(
          key: const ValueKey('ev_overview_map_km'),
          initialCameraPosition: CameraPosition(
            target: _position != null
                ? LatLng(_position!.latitude, _position!.longitude)
                : (_stations.isNotEmpty
                    ? LatLng(_stations.first.lat, _stations.first.lng)
                    : _kPhnomPenh),
            zoom: 13,
          ),
          style: _kLightMapStyle,
          onMapCreated: (c) {
            _mapController = c;
            _fitOverviewCamera();
          },
          myLocationEnabled: _position != null,
          myLocationButtonEnabled: false,
          zoomControlsEnabled: false,
          cameraTargetBounds: CameraTargetBounds(_kCambodiaBounds),
          minMaxZoomPreference: const MinMaxZoomPreference(6, 20),
          markers: {
            for (int i = 0; i < _stations.length; i++)
              if (_pinIcons.containsKey(i + 1))
                Marker(
                  markerId: MarkerId('station_${_stations[i].id}'),
                  position: LatLng(_stations[i].lat, _stations[i].lng),
                  icon: (_focusedStation?.id == _stations[i].id && _focusedPinIcon != null)
                      ? _focusedPinIcon!
                      : _pinIcons[i + 1]!,
                  anchor: const Offset(0.5, 1.0),
                  infoWindow: InfoWindow(title: _stations[i].name, snippet: _stations[i].address),
                  onTap: () => _bookRideTo(_stations[i]),
                ),
            // Station name label, floating just above each pin.
            for (int i = 0; i < _stations.length; i++)
              if (_labelIcons.containsKey(i + 1))
                Marker(
                  markerId: MarkerId('station_label_${_stations[i].id}'),
                  position: LatLng(_stations[i].lat, _stations[i].lng),
                  icon:   _labelIcons[i + 1]!,
                  anchor: _labelAnchors[i + 1]!,
                  zIndexInt: 1,
                  onTap: () => _bookRideTo(_stations[i]),
                ),
            // Driver's current (or fallback) location, shown only while a
            // station is focused with a route drawn to it.
            if (_focusedStation != null)
              Marker(
                markerId: const MarkerId('driver_origin'),
                position: _position != null
                    ? LatLng(_position!.latitude, _position!.longitude)
                    : _kPhnomPenh,
                icon: BitmapDescriptor.defaultMarkerWithHue(BitmapDescriptor.hueGreen),
                anchor: const Offset(0.5, 0.5),
                zIndexInt: 2,
              ),
          },
          polylines: _routePolylines,
        ),

        // ── Top search bar + filter chips ─────────────────────────────────
        SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: Column(children: [
              Row(children: [
                GestureDetector(
                  onTap: _handleBack,
                  child: Container(
                    width: 46, height: 46,
                    decoration: const BoxDecoration(
                      color: _kCard,
                      shape: BoxShape.circle,
                      boxShadow: [BoxShadow(color: Colors.black38, blurRadius: 10)],
                    ),
                    child: const Icon(Icons.arrow_back_ios_new, color: _kTextPri, size: 18),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Container(
                    height: 46,
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    decoration: BoxDecoration(
                      color: _kCard,
                      borderRadius: BorderRadius.circular(23),
                      boxShadow: const [BoxShadow(color: Colors.black38, blurRadius: 10)],
                    ),
                    child: Row(children: [
                      const Icon(Icons.search, color: _kTextSec, size: 20),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextField(
                          controller: _searchCtrl,
                          onChanged: (_) => setState(() {}),
                          style: const TextStyle(color: _kTextPri, fontSize: 14),
                          decoration: InputDecoration(
                            hintText: AppLocalizations.of(context).searchChargingStation,
                            hintStyle: const TextStyle(color: _kTextSec, fontSize: 13),
                            border: InputBorder.none,
                            isDense: true,
                          ),
                        ),
                      ),
                      if (_searchCtrl.text.isNotEmpty)
                        GestureDetector(
                          onTap: () => setState(() => _searchCtrl.clear()),
                          child: const Icon(Icons.close, color: _kTextSec, size: 18),
                        ),
                    ]),
                  ),
                ),
                const SizedBox(width: 10),
                GestureDetector(
                  onTap: _load,
                  child: Container(
                    width: 46, height: 46,
                    decoration: const BoxDecoration(color: _kCard, shape: BoxShape.circle),
                    child: const Icon(Icons.tune, color: _kTextPri, size: 20),
                  ),
                ),
              ]),
              const SizedBox(height: 10),
              SizedBox(
                height: 34,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: _kFilters.length,
                  separatorBuilder: (_, __) => const SizedBox(width: 8),
                  itemBuilder: (context, i) {
                    final f = _kFilters[i];
                    final selected = _filter == f;
                    final icon = switch (f) {
                      'Fast Charging' => Icons.bolt,
                      'Available'     => Icons.circle,
                      'Favorites'     => Icons.star,
                      _               => Icons.done_all,
                    };
                    return GestureDetector(
                      onTap: () => setState(() => _filter = f),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 14),
                        decoration: BoxDecoration(
                          color: selected ? AppTheme.accent : _kChip,
                          borderRadius: BorderRadius.circular(17),
                        ),
                        child: Row(mainAxisSize: MainAxisSize.min, children: [
                          Icon(icon,
                              size: f == 'Available' ? 8 : 14,
                              color: selected
                                  ? Colors.white
                                  : (f == 'Available' ? AppTheme.accent : _kTextSec)),
                          const SizedBox(width: 6),
                          Text(_filterLabel(context, f),
                              style: TextStyle(
                                  color: selected ? Colors.white : _kTextPri,
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w600)),
                        ]),
                      ),
                    );
                  },
                ),
              ),
              if (_stations.isNotEmpty) ...[
                const SizedBox(height: 8),
                Row(children: [
                  const Icon(Icons.location_on, color: AppTheme.accent, size: 12),
                  const SizedBox(width: 4),
                  Text(
                      _position != null
                          ? AppLocalizations.of(context).sortedByDistanceFromLocation
                          : AppLocalizations.of(context).sortedByDistanceFromPhnomPenh,
                      style: const TextStyle(color: _kTextSec, fontSize: 11)),
                ]),
              ],
            ]),
          ),
        ),

        // ── Recenter FAB ────────────────────────────────────────────────────
        Positioned(
          right: 16,
          bottom: 300,
          child: GestureDetector(
            onTap: _recenter,
            child: Container(
              width: 44, height: 44,
              decoration: const BoxDecoration(
                color: Colors.white,
                shape: BoxShape.circle,
                boxShadow: [BoxShadow(color: Colors.black38, blurRadius: 8)],
              ),
              child: const Icon(Icons.my_location, color: Color(0xFF0B0F14), size: 20),
            ),
          ),
        ),

        // ── Focused-station full map mode (driver only) ─────────────────────
        if (_focusedStation != null)
          Positioned(
            left: 0, right: 0, bottom: 0,
            child: SafeArea(
              top: false,
              child: Container(
                margin: const EdgeInsets.all(16),
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: _kCard,
                  borderRadius: BorderRadius.circular(18),
                  boxShadow: const [BoxShadow(color: Colors.black26, blurRadius: 16)],
                ),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    // Route dots + connecting line
                    Padding(
                      padding: const EdgeInsets.only(top: 3),
                      child: Column(children: [
                        Container(width: 9, height: 9,
                            decoration: const BoxDecoration(color: AppTheme.accent, shape: BoxShape.circle)),
                        Container(width: 1.5, height: 28, color: _kChip),
                        const Icon(Icons.ev_station, color: AppTheme.accent, size: 14),
                      ]),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(
                          _routeLoading
                              ? AppLocalizations.of(context).findingYourLocation
                              : (_currentLocationName ?? AppLocalizations.of(context).myLocationUnavailable),
                          style: const TextStyle(color: _kTextPri, fontWeight: FontWeight.w600, fontSize: 13),
                          maxLines: 1, overflow: TextOverflow.ellipsis,
                        ),
                        const SizedBox(height: 22),
                        Text(_focusedStation!.name,
                            style: const TextStyle(color: _kTextPri, fontWeight: FontWeight.w700, fontSize: 14),
                            maxLines: 1, overflow: TextOverflow.ellipsis),
                        if (_focusedStation!.address.isNotEmpty)
                          Text(_focusedStation!.address,
                              style: const TextStyle(color: _kTextSec, fontSize: 12),
                              maxLines: 1, overflow: TextOverflow.ellipsis),
                      ]),
                    ),
                    GestureDetector(
                      onTap: () => setState(() {
                        _focusedStation      = null;
                        _routePolylines      = {};
                        _currentLocationName = null;
                      }),
                      child: Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(color: _kChip, shape: BoxShape.circle),
                        child: const Icon(Icons.close, color: _kTextPri, size: 16),
                      ),
                    ),
                  ]),
                ]),
              ),
            ),
          ),

        // ── Bottom "Nearby Charging Stations" panel ─────────────────────────
        if (_focusedStation == null)
        Positioned(
          left: 0, right: 0, bottom: 0,
          child: SafeArea(
            top: false,
            child: Container(
              constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.46),
              decoration: const BoxDecoration(
                color: _kBg,
                borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
                boxShadow: [BoxShadow(color: Colors.black26, blurRadius: 16)],
              ),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Container(
                  margin: const EdgeInsets.only(top: 10),
                  width: 40, height: 4,
                  decoration: BoxDecoration(
                      color: Colors.black12, borderRadius: BorderRadius.circular(2)),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(18, 14, 18, 8),
                  child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                    Text(AppLocalizations.of(context).nearbyChargingStationsTitle,
                        style: const TextStyle(color: _kTextPri, fontSize: 16, fontWeight: FontWeight.w700)),
                    GestureDetector(
                      onTap: () => setState(() => _showAll = !_showAll),
                      child: Text(_showAll ? AppLocalizations.of(context).showLess : AppLocalizations.of(context).seeAll,
                          style: const TextStyle(
                              color: AppTheme.accent, fontSize: 13, fontWeight: FontWeight.w600)),
                    ),
                  ]),
                ),
                Flexible(
                  child: filtered.isEmpty
                      ? Padding(
                          padding: const EdgeInsets.all(24),
                          child: Text(AppLocalizations.of(context).noChargingStationsFound,
                              style: const TextStyle(color: _kTextSec)),
                        )
                      : ListView.builder(
                          shrinkWrap: true,
                          padding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
                          itemCount: (_showAll || _searchCtrl.text.trim().isNotEmpty)
                              ? filtered.length
                              : filtered.length.clamp(0, 5),
                          itemBuilder: (context, i) {
                            final s = filtered[i];
                            return _StationCard(
                              station: s,
                              index: _stations.indexOf(s) + 1,
                              favorite: _favorites.contains(s.id),
                              showDistance: _position != null,
                              onToggleFavorite: () => setState(() {
                                _favorites.contains(s.id)
                                    ? _favorites.remove(s.id)
                                    : _favorites.add(s.id);
                              }),
                              onNavigate: () => _bookRideTo(s),
                            );
                          },
                        ),
                ),
              ]),
            ),
          ),
        ),
      ]),
    );
  }

}

// ─────────────────────────────────────────────────────────────────────────────

class _StationCard extends StatelessWidget {
  final ChargingStationModel station;
  final int index;
  final bool favorite;
  final bool showDistance;
  final VoidCallback onToggleFavorite;
  final VoidCallback onNavigate;

  const _StationCard({
    required this.station,
    required this.index,
    required this.favorite,
    required this.showDistance,
    required this.onToggleFavorite,
    required this.onNavigate,
  });

  static const _logoPalette = [
    Color(0xFF00B14F), Color(0xFF2196F3), Color(0xFF9C27B0),
    Color(0xFFFF6B00), Color(0xFF00C48C), Color(0xFF6366F1),
  ];

  @override
  Widget build(BuildContext context) {
    final logoColor = _logoPalette[station.id.abs() % _logoPalette.length];
    final initials = station.operator.isNotEmpty
        ? station.operator.substring(0, 1).toUpperCase()
        : (station.name.isNotEmpty ? station.name.substring(0, 1).toUpperCase() : 'E');

    final connectorLabel = [
      if (station.connectorTypes.isNotEmpty)
        station.connectorTypes.join('/')
      else if (station.fastCharging)
        AppLocalizations.of(context).fastChargingLabel,
      if (station.hours.isNotEmpty) station.hours,
    ].join(' · ');

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: _kCard,
        borderRadius: BorderRadius.circular(16),
        boxShadow: const [BoxShadow(color: Colors.black12, blurRadius: 6, offset: Offset(0, 2))],
      ),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Container(
          width: 44, height: 44,
          decoration: BoxDecoration(
              color: logoColor.withValues(alpha: 0.15),
              borderRadius: BorderRadius.circular(12)),
          child: Center(
            child: Text(initials,
                style: TextStyle(color: logoColor, fontWeight: FontWeight.w800, fontSize: 16)),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Flexible(
                child: Text(station.name,
                    style: const TextStyle(color: _kTextPri, fontWeight: FontWeight.w700, fontSize: 14),
                    maxLines: 1, overflow: TextOverflow.ellipsis),
              ),
              if (station.verified) ...[
                const SizedBox(width: 4),
                const Icon(Icons.verified, color: AppTheme.accent, size: 14),
              ],
            ]),
            const SizedBox(height: 2),
            Text(connectorLabel,
                style: const TextStyle(color: _kTextSec, fontSize: 12),
                maxLines: 1, overflow: TextOverflow.ellipsis),
            const SizedBox(height: 3),
            Text(
              station.totalPorts != null
                  ? '${station.availablePorts}/${station.totalPorts} ${AppLocalizations.of(context).availableSuffix}'
                  : '${station.availablePorts} ${AppLocalizations.of(context).availableSuffix}',
              style: const TextStyle(color: AppTheme.accent, fontSize: 12, fontWeight: FontWeight.w600),
            ),
          ]),
        ),
        const SizedBox(width: 8),
        Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
          GestureDetector(
            onTap: onToggleFavorite,
            child: Icon(favorite ? Icons.star : Icons.star_border,
                color: favorite ? AppTheme.gold : _kTextSec, size: 18),
          ),
          const SizedBox(height: 6),
          if (showDistance && station.distanceKm != null)
            Text('${station.distanceKm!.toStringAsFixed(1)} km',
                style: const TextStyle(color: _kTextPri, fontSize: 12.5, fontWeight: FontWeight.w700)),
          if (station.pricePerKwh != null)
            Text('\$${station.pricePerKwh!.toStringAsFixed(2)}/kWh',
                style: const TextStyle(color: _kTextSec, fontSize: 11)),
          const SizedBox(height: 6),
          GestureDetector(
            onTap: onNavigate,
            child: Container(
              width: 30, height: 30,
              decoration: const BoxDecoration(color: AppTheme.accent, shape: BoxShape.circle),
              child: const Icon(Icons.navigation, color: Colors.white, size: 15),
            ),
          ),
        ]),
      ]),
    );
  }
}
