import 'dart:async';
import 'package:autoride_superapp/services/payway_pay.dart';
import 'package:autoride_superapp/widgets/payment_logo.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:autoride_superapp/theme/app_theme.dart';
import 'package:autoride_superapp/widgets/common_widgets.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:geolocator/geolocator.dart';
import '../../services/api_service.dart';
import '../../l10n/app_localizations.dart';
import '../../utils/phone_utils.dart';
import '../../models/delivery_model.dart' show MovingEstimateModel;
import '../../services/maps_service.dart';
import '../../services/location_service.dart';
import '../../utils/app_log.dart';
import '../../utils/location_display.dart';
import 'delivery_tracking_screen.dart';
import '../../utils/feature_flags.dart';

const _kPickerSW     = LatLng(10.4, 102.3);
const _kPickerNE     = LatLng(14.7, 107.6);
final  _kPickerBounds = LatLngBounds(southwest: _kPickerSW, northeast: _kPickerNE);

bool _inDeliveryPickerBounds(LatLng p) =>
    p.latitude  >= _kPickerSW.latitude  && p.latitude  <= _kPickerNE.latitude &&
    p.longitude >= _kPickerSW.longitude && p.longitude <= _kPickerNE.longitude;

// Fallback pickup point when the device's real GPS fix is unavailable or
// outside Cambodia (e.g. a simulator with no custom location set, which
// defaults to Apple's Cupertino/SF coordinates) — gives the pickup field a
// real, editable starting address instead of staying blank.
const _kDeliveryFallbackPickup = LatLng(11.5563738, 104.9282099); // Phnom Penh

class DeliveryScreen extends StatefulWidget {
  const DeliveryScreen({super.key});

  @override
  State<DeliveryScreen> createState() => _DeliveryScreenState();
}

class _DeliveryScreenState extends State<DeliveryScreen> {
  // ── Mode ─────────────────────────────────────────────────────────────────
  String _mode = 'delivery'; // 'delivery' | 'moving'

  // ── Delivery fields ──────────────────────────────────────────────────────
  final _senderNameCtrl      = TextEditingController();
  final _senderPhoneCtrl     = TextEditingController();
  final _pickupCtrl          = TextEditingController();
  final _recipientNameCtrl   = TextEditingController();
  final _recipientPhoneCtrl  = TextEditingController();
  final _dropoffCtrl         = TextEditingController();
  final _packageDetailsCtrl  = TextEditingController();
  final _packageAmountCtrl   = TextEditingController();
  final _notesCtrl           = TextEditingController();
  final _delivPartnerCodeCtrl = TextEditingController();

  bool     _isScheduled          = false;
  String   _packageSize          = 'small';
  String   _deliveryServiceOption = 'normal'; // 'normal' | 'express'
  String   _deliveryVehicleType  = 'tuk_tuk'; // 'car'|'tuk_tuk'
  String   _paymentBy            = 'sender';
  String   _paymentMethod        = 'cash';
  DateTime _scheduledTime        = DateTime.now().add(const Duration(hours: 2));

  // Delivery has its own vehicle lineup (includes Bike, unlike the ride
  // side's AppTheme.vehicleTypes) since small-package bike delivery is a
  // distinct, commonly-offered option here.
  // Built per-frame rather than held as a static, so the labels follow the
  // active locale.
  List<_DropItem<String>> _deliveryVehicles(AppLocalizations l) => [
    _DropItem(value: 'bike',    label: l.bike,   subtitle: l.upTo20KgFastest,        icon: Icons.two_wheeler_outlined),
    _DropItem(value: 'tuk_tuk', label: l.tukTuk, subtitle: l.upTo100KgAffordable,    icon: Icons.electric_rickshaw_outlined),
    _DropItem(value: 'car',     label: l.car,    subtitle: l.upTo200KgComfortable,   icon: Icons.directions_car_outlined),
  ];

  // ── Moving fields ────────────────────────────────────────────────────────
  final _moveFromCtrl  = TextEditingController();
  final _moveToCtrl    = TextEditingController();
  final _moveNotesCtrl = TextEditingController();

  String   _moveType            = 'home';   // 'home' | 'office'
  String   _movingServiceOption  = 'normal'; // 'normal' | 'express'
  String   _propertySize        = 'home';
  int      _floorPickup         = 0;
  int      _floorDropoff      = 0;
  bool     _hasElevator       = true;
  bool     _needsStairsCarry  = false;
  bool     _heavyItems        = false;
  bool     _packingService    = false;
  int      _requiresHelpers   = 0;        // 0–5
  String   _movePaymentMethod = 'cash';
  bool     _isMoveScheduled   = false;
  DateTime _moveDate          = DateTime.now().add(const Duration(days: 1));

  // ── Location lat/lng (from map picker) ──────────────────────────────────
  LatLng? _pickupLatLng;
  LatLng? _dropoffLatLng;
  LatLng? _moveFromLatLng;
  LatLng? _moveToLatLng;

  // ── Moving fare estimate (from API) ─────────────────────────────────────
  MovingEstimateModel? _movingEstimate;
  bool    _estimateLoading = false;

  // ── Shared ───────────────────────────────────────────────────────────────
  bool    _submitting = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _prefillSenderInfo();
    _detectPickupGps();
  }

  // Sender name/phone default to the logged-in passenger's own profile —
  // cached locally (no network call), so it's instant and works offline.
  Future<void> _prefillSenderInfo() async {
    final user = await ApiService.getSavedUser();
    if (!mounted || user == null) return;
    setState(() {
      if (user.name.isNotEmpty)  _senderNameCtrl.text  = user.name;
      if (user.phone.isNotEmpty) _senderPhoneCtrl.text = user.phone;
    });
  }

  // Sender pickup location defaults to the device's current GPS position,
  // same pattern as ride_booking.dart's _detectGps().
  Future<void> _detectPickupGps() async {
    var latLng = _kDeliveryFallbackPickup;
    try {
      final granted = await LocationService.instance.requestPermission();
      if (!granted) {
        AppLog.w('Delivery', 'GPS pickup detection: permission denied — using Phnom Penh fallback');
      } else if (!mounted) {
        return;
      } else {
        final pos = await Geolocator.getCurrentPosition(
          desiredAccuracy: LocationAccuracy.high, forceAndroidLocationManager: true,
        ).timeout(const Duration(seconds: 15));
        if (!mounted) return;
        final gpsLatLng = LatLng(pos.latitude, pos.longitude);
        if (_inDeliveryPickerBounds(gpsLatLng)) {
          latLng = gpsLatLng;
        } else {
          // Expected on a simulator with no custom location set (defaults
          // to Apple's Cupertino/SF coordinates, outside Cambodia bounds)
          // — fall back to Phnom Penh so the field still gets a real,
          // editable address instead of staying blank.
          AppLog.w('Delivery',
              'GPS pickup detection: position outside Cambodia bounds (${gpsLatLng.latitude}, ${gpsLatLng.longitude}) — using Phnom Penh fallback');
        }
      }

      setState(() => _pickupLatLng = latLng);
      final address = await MapsService.reverseGeocode(latLng);
      if (!mounted || address == null) return;
      // Don't overwrite anything the user already typed while we waited.
      if (_pickupCtrl.text.trim().isEmpty) {
        setState(() => _pickupCtrl.text = getDisplayLocation(name: '', address: address));
      }
    } catch (e, s) {
      AppLog.e('Delivery', 'GPS pickup detection failed', e, s);
    }
  }

  @override
  void dispose() {
    _senderNameCtrl.dispose();
    _senderPhoneCtrl.dispose();
    _pickupCtrl.dispose();
    _recipientNameCtrl.dispose();
    _recipientPhoneCtrl.dispose();
    _dropoffCtrl.dispose();
    _packageDetailsCtrl.dispose();
    _packageAmountCtrl.dispose();
    _notesCtrl.dispose();
    _delivPartnerCodeCtrl.dispose();
    _moveFromCtrl.dispose();
    _moveToCtrl.dispose();
    _moveNotesCtrl.dispose();
    super.dispose();
  }

  // ── Submit delivery ──────────────────────────────────────────────────────

  Future<void> _submitDelivery() async {
    final pickup  = _pickupCtrl.text.trim();
    final dropoff = _dropoffCtrl.text.trim();
    if (pickup.isEmpty || dropoff.isEmpty) {
      setState(() => _error = AppLocalizations.of(context).pickupAndDeliveryAddressAre);
      return;
    }
    for (final ctrl in [_senderPhoneCtrl, _recipientPhoneCtrl]) {
      if (ctrl.text.trim().isEmpty) continue;
      final phoneError = validateLocalPhone(normalizeLocalPhone(ctrl.text));
      if (phoneError != null) {
        setState(() => _error = phoneError);
        return;
      }
    }

    // ── Confirmation dialog ──────────────────────────────────────────────
    final packageAmount = int.tryParse(_packageAmountCtrl.text.trim());
    final confirmed = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => _DeliveryConfirmDialog(
        pickupAddress:  pickup,
        dropoffAddress: dropoff,
        senderName:     _senderNameCtrl.text.trim().isEmpty    ? null : _senderNameCtrl.text.trim(),
        senderPhone:    _senderPhoneCtrl.text.trim().isEmpty   ? null : normalizeLocalPhone(_senderPhoneCtrl.text),
        recipientName:  _recipientNameCtrl.text.trim().isEmpty ? null : _recipientNameCtrl.text.trim(),
        recipientPhone: _recipientPhoneCtrl.text.trim().isEmpty? null : normalizeLocalPhone(_recipientPhoneCtrl.text),
        packageDetails: _packageDetailsCtrl.text.trim().isEmpty
            ? AppLocalizations.of(context).noDescription
            : _packageDetailsCtrl.text.trim(),
        packageSize:    _packageSize,
        serviceOption:  _deliveryServiceOption,
        paymentBy:      _paymentBy,
        paymentMethod:  _paymentMethod,
        packageAmount:  packageAmount,
        scheduledAt:    _isScheduled ? _scheduledTime : null,
        notes:          _notesCtrl.text.trim().isEmpty ? null : _notesCtrl.text.trim(),
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() { _submitting = true; _error = null; });
    try {
      final created = await ApiService.createDelivery(
        pickupAddress:  pickup,
        dropoffAddress: dropoff,
        packageDetails: _packageDetailsCtrl.text.trim().isEmpty
            ? AppLocalizations.of(context).noDescription
            : _packageDetailsCtrl.text.trim(),
        senderName:     _senderNameCtrl.text.trim().isEmpty     ? null : _senderNameCtrl.text.trim(),
        senderPhone:    _senderPhoneCtrl.text.trim().isEmpty    ? null : normalizeLocalPhone(_senderPhoneCtrl.text),
        recipientName:  _recipientNameCtrl.text.trim().isEmpty  ? null : _recipientNameCtrl.text.trim(),
        recipientPhone: _recipientPhoneCtrl.text.trim().isEmpty ? null : normalizeLocalPhone(_recipientPhoneCtrl.text),
        packageSize:    _packageSize,
        packageAmount:  packageAmount,
        paymentBy:      _paymentBy,
        paymentMethod:  _paymentMethod,
        serviceOption:  _deliveryServiceOption,
        notes:          _notesCtrl.text.trim().isEmpty ? null : _notesCtrl.text.trim(),
        scheduledAt:    _isScheduled ? _formatDateTime(_scheduledTime) : null,
      );
      if (!mounted) return;
      if (isPayWayMethod(_paymentMethod)) {
        await payOrderWithAba(context, type: 'delivery', id: created.id);
        if (!mounted) return;
      }
      final recipientName = _recipientNameCtrl.text.trim();
      Navigator.pushReplacement(
        context,
        MaterialPageRoute(
          builder: (_) => DeliveryTrackingScreen(
            deliveryId:    created.id,
            from:          pickup,
            to:            dropoff,
            fareDisplay:   AppTheme.khr(created.fee),
            serviceType:   'delivery',
            recipientName: recipientName.isEmpty ? AppLocalizations.of(context).recipient : recipientName,
          ),
        ),
      );
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  // ── Submit moving ────────────────────────────────────────────────────────

  Future<void> _submitMoving() async {
    final from = _moveFromCtrl.text.trim();
    final to   = _moveToCtrl.text.trim();
    if (from.isEmpty || to.isEmpty) {
      setState(() => _error = AppLocalizations.of(context).fromAndToAddressesAre);
      return;
    }
    if (_senderPhoneCtrl.text.trim().isNotEmpty) {
      final phoneError = validateLocalPhone(normalizeLocalPhone(_senderPhoneCtrl.text));
      if (phoneError != null) {
        setState(() => _error = phoneError);
        return;
      }
    }

    // ── Confirmation dialog ──────────────────────────────────────────────
    final confirmed = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => _MovingConfirmDialog(
        from:           from,
        to:             to,
        floorPickup:    _floorPickup,
        floorDropoff:   _floorDropoff,
        hasElevator:    _hasElevator,
        requiresHelpers: _requiresHelpers,
        heavyItems:     _heavyItems,
        serviceOption:  _movingServiceOption,
        paymentMethod:  _movePaymentMethod,
        estimate:       _movingEstimate,
        scheduledAt:    _isMoveScheduled ? _moveDate : null,
        notes:          _moveNotesCtrl.text.trim().isEmpty
                            ? null
                            : _moveNotesCtrl.text.trim(),
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() { _submitting = true; _error = null; });
    try {
      final createdMoving = await ApiService.createMoving(
        pickupAddress:    from,
        dropoffAddress:   to,
        pickupLat:        _moveFromLatLng?.latitude,
        pickupLng:        _moveFromLatLng?.longitude,
        dropoffLat:       _moveToLatLng?.latitude,
        dropoffLng:       _moveToLatLng?.longitude,
        floorPickup:      _floorPickup,
        floorDropoff:     _floorDropoff,
        hasElevator:      _hasElevator,
        needsStairsCarry: _needsStairsCarry,
        heavyItems:       _heavyItems,
        requiresHelpers:  _requiresHelpers,
        helperType:       _heavyItems ? 'heavy_carry' : 'normal_carry',
        serviceOption:    _movingServiceOption,
        paymentMethod:    _movePaymentMethod,
        fee:              _movingEstimate?.total,
        notes:            _moveNotesCtrl.text.trim().isEmpty
                              ? null
                              : _moveNotesCtrl.text.trim(),
        scheduledAt:      _isMoveScheduled ? _formatDateTime(_moveDate) : null,
      );
      if (!mounted) return;
      if (isPayWayMethod(_movePaymentMethod)) {
        await payOrderWithAba(context, type: 'delivery', id: createdMoving.id);
        if (!mounted) return;
      }
      Navigator.pushReplacement(
        context,
        MaterialPageRoute(
          builder: (_) => DeliveryTrackingScreen(
            deliveryId:    createdMoving.id,
            from:          from,
            to:            to,
            fareDisplay:   _movingEstimate != null
                ? AppTheme.khr(_movingEstimate!.total)
                : AppTheme.khr(createdMoving.fee),
            serviceType:   'moving',
            recipientName: AppLocalizations.of(context).movingCrew,
          ),
        ),
      );
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  // ── Moving fare estimate (real API) ──────────────────────────────────────

  Future<void> _fetchMovingEstimate() async {
    final from = _moveFromLatLng;
    final to   = _moveToLatLng;
    if (from == null || to == null) return;

    setState(() { _estimateLoading = true; });
    try {
      final est = await ApiService.estimateMoving(
        pickupLat:      from.latitude,
        pickupLng:      from.longitude,
        dropoffLat:     to.latitude,
        dropoffLng:     to.longitude,
        floorPickup:    _floorPickup,
        floorDropoff:   _floorDropoff,
        hasElevator:    _hasElevator,
        requiresHelpers: _requiresHelpers,
        helperType:     _heavyItems ? 'heavy_carry' : 'normal_carry',
        serviceOption:  _movingServiceOption,
      );
      if (!mounted) return;
      setState(() { _movingEstimate = est; _estimateLoading = false; });
    } catch (e) {
      if (mounted) {
        setState(() { _estimateLoading = false; });
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('${AppLocalizations.of(context).couldNotFetchEstimate}: ${e is ApiException ? e.message : e.toString()}'),
          backgroundColor: AppTheme.danger,
          behavior: SnackBarBehavior.floating,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        ));
      }
    }
  }

  // ── Helpers ──────────────────────────────────────────────────────────────

  String _formatDateTime(DateTime dt) =>
      '${dt.year}-${dt.month.toString().padLeft(2,'0')}-${dt.day.toString().padLeft(2,'0')} '
      '${dt.hour.toString().padLeft(2,'0')}:${dt.minute.toString().padLeft(2,'0')}:00';

  void _showSuccess(String msg) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(msg),
      backgroundColor: AppTheme.success,
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
    ));
  }

  Future<void> _pickDeliverySchedule() async {
    final date = await showDatePicker(
      context: context,
      initialDate: _scheduledTime,
      firstDate: DateTime.now(),
      lastDate: DateTime.now().add(const Duration(days: 30)),
    );
    if (date == null || !mounted) return;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(_scheduledTime),
    );
    if (time == null) return;
    setState(() {
      _scheduledTime = DateTime(date.year, date.month, date.day, time.hour, time.minute);
    });
  }

  Future<void> _pickMoveDate() async {
    final date = await showDatePicker(
      context: context,
      initialDate: _moveDate,
      firstDate: DateTime.now(),
      lastDate: DateTime.now().add(const Duration(days: 90)),
    );
    if (date == null || !mounted) return;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(_moveDate),
    );
    if (time == null) return;
    setState(() {
      _moveDate = DateTime(date.year, date.month, date.day, time.hour, time.minute);
    });
  }

  // ── Map picker ───────────────────────────────────────────────────────────

  static const _kDefaultPos = LatLng(11.5680, 104.9195);

  Future<void> _openLocationPicker(
      TextEditingController ctrl,
      LatLng? current,
      ValueChanged<LatLng> onLatLng) async {
    LatLng initial = current ?? _kDefaultPos;
    if (current == null) {
      try {
        final pos = await Geolocator.getLastKnownPosition();
        if (pos != null) {
          final ll = LatLng(pos.latitude, pos.longitude);
          // Only use GPS position if it is actually inside Cambodia
          if (_kPickerBounds.contains(ll)) initial = ll;
        }
      } catch (_) {}
    }
    if (!mounted) return;
    final result = await Navigator.push<_LocationResult>(
      context,
      MaterialPageRoute(
        builder: (_) => _LocationPickerScreen(initial: initial),
        fullscreenDialog: true,
      ),
    );
    if (result != null && mounted) {
      ctrl.text = result.address;
      setState(() => onLatLng(result.latLng));
    }
  }

  // ── Build ────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final bottomPadding = MediaQuery.of(context).padding.bottom;
    final isDelivery = _mode == 'delivery';
    return Scaffold(
      appBar: AppBar(title: Text(AppLocalizations.of(context).deliveryAndMoving)),
      body: Column(
        children: [
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 20, 20, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // ── Mode toggle ──────────────────────────────────────
                  _ModeToggle(
                    selected: _mode,
                    onChanged: (m) => setState(() { _mode = m; _error = null; }),
                  ),
                  const SizedBox(height: 20),

                  // ── Error banner ─────────────────────────────────────
                  if (_error != null) ...[
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                      decoration: BoxDecoration(
                        color: AppTheme.danger.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: AppTheme.danger.withValues(alpha: 0.4)),
                      ),
                      child: Row(children: [
                        const Icon(Icons.error_outline, color: AppTheme.danger, size: 18),
                        const SizedBox(width: 10),
                        Expanded(child: Text(_error!, style: const TextStyle(color: AppTheme.danger, fontSize: 13))),
                      ]),
                    ),
                    const SizedBox(height: 16),
                  ],

                  // ── Form ─────────────────────────────────────────────
                  if (isDelivery) _buildDeliveryForm()
                  else            _buildMovingForm(),
                ],
              ),
            ),
          ),

          // ── Sticky bottom button ──────────────────────────────────────
          Container(
            padding: EdgeInsets.fromLTRB(20, 12, 20, 20 + bottomPadding),
            decoration: BoxDecoration(
              color: Theme.of(context).scaffoldBackgroundColor,
              border: Border(top: BorderSide(color: Colors.grey.withValues(alpha: 0.15))),
            ),
            child: _SubmitButton(
              label: isDelivery
                  ? (_isScheduled ? AppLocalizations.of(context).scheduleDelivery2 : AppLocalizations.of(context).sendNow)
                  : (_isMoveScheduled ? AppLocalizations.of(context).scheduleMoving : AppLocalizations.of(context).bookMoving),
              icon: isDelivery ? Icons.delivery_dining : Icons.local_shipping,
              loading: _submitting,
              onPressed: isDelivery ? _submitDelivery : _submitMoving,
            ),
          ),
        ],
      ),
    );
  }

  // ═══════════════════════════════════════════════════════════════════════
  // Delivery form
  // ═══════════════════════════════════════════════════════════════════════

  Widget _buildDeliveryForm() {
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      GradientCard(
        colors: const [Color(0xFF00C48C), Color(0xFF00A37A)],
        child: Row(children: [
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(AppLocalizations.of(context).sendAnything,
                style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w700)),
            SizedBox(height: 6),
            Text(AppLocalizations.of(context).avgDelivery,
                style: TextStyle(color: Colors.white.withValues(alpha: 0.8), fontSize: 13)),
          ])),
          Icon(Icons.delivery_dining, color: Colors.white, size: 56),
        ]),
      ),
      SizedBox(height: 20),

      // Sender
      SectionHeader(title: AppLocalizations.of(context).sender),
      SizedBox(height: 14),
      _Field(hint: AppLocalizations.of(context).senderNameHint,  icon: Icons.person_outline,      controller: _senderNameCtrl),
      SizedBox(height: 10),
      _Field(hint: AppLocalizations.of(context).senderPhoneHint, icon: Icons.phone_outlined,       controller: _senderPhoneCtrl,
          keyboardType: TextInputType.phone,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly]),
      SizedBox(height: 10),
      _AddressWithMap(
        hint: AppLocalizations.of(context).pickupAddress, icon: Icons.location_on_outlined, controller: _pickupCtrl,
        onMapTap: () => _openLocationPicker(_pickupCtrl, _pickupLatLng, (ll) => _pickupLatLng = ll),
        onLatLng: (ll) => setState(() => _pickupLatLng = ll),
      ),
      SizedBox(height: 20),

      // Recipient
      SectionHeader(title: AppLocalizations.of(context).recipient),
      SizedBox(height: 14),
      _Field(hint: AppLocalizations.of(context).recipientNameHint,  icon: Icons.person_outline, controller: _recipientNameCtrl),
      SizedBox(height: 10),
      _Field(hint: AppLocalizations.of(context).recipientPhoneHint, icon: Icons.phone_outlined,  controller: _recipientPhoneCtrl,
          keyboardType: TextInputType.phone,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly]),
      SizedBox(height: 10),
      _AddressWithMap(
        hint: AppLocalizations.of(context).deliveryAddress, icon: Icons.location_on, controller: _dropoffCtrl,
        onMapTap: () => _openLocationPicker(_dropoffCtrl, _dropoffLatLng, (ll) => _dropoffLatLng = ll),
        onLatLng: (ll) => setState(() => _dropoffLatLng = ll),
      ),
      SizedBox(height: 20),

      // Package
      SectionHeader(title: AppLocalizations.of(context).package),
      const SizedBox(height: 14),
      _Field(hint: AppLocalizations.of(context).packageDescriptionOptional, icon: Icons.inventory_2_outlined,
          controller: _packageDetailsCtrl),
      const SizedBox(height: 10),
      _Field(
        hint: AppLocalizations.of(context).packageAmountHint,
        icon: Icons.payments_outlined,
        controller: _packageAmountCtrl,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
      ),
      const SizedBox(height: 10),
      _Field(hint: AppLocalizations.of(context).notesOptional, icon: Icons.notes_outlined, controller: _notesCtrl),
      const SizedBox(height: 16),

      // Package size
      _AppDropdown<String>(
        label: AppLocalizations.of(context).packageSize,
        icon: Icons.inventory_2_outlined,
        value: _packageSize,
        items: [
          _DropItem(value: 'small',  label: AppLocalizations.of(context).small,  subtitle: AppLocalizations.of(context).upTo2Kg,   icon: Icons.circle_outlined),
          _DropItem(value: 'medium', label: AppLocalizations.of(context).medium, subtitle: AppLocalizations.of(context).n210Kg,    icon: Icons.circle_outlined),
          _DropItem(value: 'large',  label: AppLocalizations.of(context).large,  subtitle: AppLocalizations.of(context).n10KgAndAbove, icon: Icons.circle_outlined),
        ],
        onChanged: (v) => setState(() => _packageSize = v),
      ),
      SizedBox(height: 12),

      // Service option
      _AppDropdown<String>(
        label: AppLocalizations.of(context).serviceOption,
        icon: Icons.speed,
        value: _deliveryServiceOption,
        items: [
          _DropItem(value: 'normal',  label: AppLocalizations.of(context).normal,  subtitle: AppLocalizations.of(context).standardDeliverySpeed, icon: Icons.check_circle_outline),
          _DropItem(value: 'express', label: AppLocalizations.of(context).express, subtitle: AppLocalizations.of(context).fasterDeliveryAtHigherFee, icon: Icons.flash_on_outlined),
        ],
        onChanged: (v) => setState(() => _deliveryServiceOption = v),
      ),
      SizedBox(height: 12),

      // Delivery vehicle — Bike / Tuk Tuk / Car
      _AppDropdown<String>(
        label: AppLocalizations.of(context).deliveryVehicle,
        icon: Icons.directions_car_outlined,
        value: _deliveryVehicleType,
        items: _deliveryVehicles(AppLocalizations.of(context)),
        onChanged: (v) => setState(() => _deliveryVehicleType = v),
      ),
      SizedBox(height: 12),

      // Payment by
      _AppDropdown<String>(
        label: AppLocalizations.of(context).paymentBy,
        icon: Icons.person_outline,
        value: _paymentBy,
        items: [
          _DropItem(value: 'sender',    label: AppLocalizations.of(context).sender,    subtitle: AppLocalizations.of(context).paysUpfront, icon: Icons.upload_outlined),
          _DropItem(value: 'recipient', label: AppLocalizations.of(context).recipient, subtitle: AppLocalizations.of(context).cashOnDeliveryCod, icon: Icons.download_outlined),
        ],
        onChanged: (v) => setState(() => _paymentBy = v),
      ),
      SizedBox(height: 12),

      // Payment method (always visible, no payment model needed)
      _AppDropdown<String>(
        label: AppLocalizations.of(context).paymentMethod,
        icon: Icons.wallet_outlined,
        value: _paymentMethod,
        items: [
          _DropItem(value: 'cash',        label: AppLocalizations.of(context).cash,         subtitle: AppLocalizations.of(context).payWithCash,           icon: Icons.money, logo: 'cash'),
          _DropItem(value: 'wallet',       label: AppLocalizations.of(context).rotehWallet, subtitle: AppLocalizations.of(context).payFromWalletBalance,  icon: Icons.account_balance_wallet_outlined, logo: 'wallet'),
          _DropItem(value: 'aba',          label: AppLocalizations.of(context).abaPay,      subtitle: AppLocalizations.of(context).abaMobileBanking,      icon: Icons.credit_card, logo: 'aba'),
          _DropItem(value: 'acleda',       label: AppLocalizations.of(context).acleda,      subtitle: AppLocalizations.of(context).abaMobileBanking.replaceAll('ABA', 'ACLEDA'), icon: Icons.account_balance, logo: 'acleda'),
        ],
        onChanged: (v) => setState(() => _paymentMethod = v),
      ),
      SizedBox(height: 20),

      // Schedule toggle
      if (FeatureFlags.scheduledBookings) Row(children: [
        Text(AppLocalizations.of(context).scheduleDelivery,
            style: TextStyle(color: context.appTextPrimary, fontSize: 15, fontWeight: FontWeight.w600)),
        const Spacer(),
        Switch(
          value: _isScheduled,
          onChanged: (v) => setState(() => _isScheduled = v),
          activeThumbColor: AppTheme.accent,
          activeTrackColor: AppTheme.accent.withValues(alpha: 0.4),
        ),
      ]),
      if (_isScheduled) ...[
        const SizedBox(height: 10),
        _DateTimeTile(
          dateTime: _scheduledTime,
          color: AppTheme.accent,
          onTap: _pickDeliverySchedule,
        ),
      ],
      const SizedBox(height: 8),
    ]);
  }

  // ═══════════════════════════════════════════════════════════════════════
  // Moving form
  // ═══════════════════════════════════════════════════════════════════════

  Widget _buildMovingForm() {
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      GradientCard(
        colors: const [Color(0xFF00C48C), Color(0xFF00A37A)],
        child: Row(children: [
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(AppLocalizations.of(context).moveWithEase,
                style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w700)),
            const SizedBox(height: 6),
            Text(AppLocalizations.of(context).professionalMovingService,
                style: TextStyle(color: Colors.white.withValues(alpha: 0.8), fontSize: 13)),
          ])),
          const Icon(Icons.local_shipping, color: Colors.white, size: 56),
        ]),
      ),
      const SizedBox(height: 20),

       // Sender
      SectionHeader(title: AppLocalizations.of(context).informationOfMover),
      SizedBox(height: 14),
      _Field(hint: AppLocalizations.of(context).senderNameHint,  icon: Icons.person_outline,      controller: _senderNameCtrl),
      SizedBox(height: 10),
      _Field(hint: AppLocalizations.of(context).senderPhoneHint, icon: Icons.phone_outlined,       controller: _senderPhoneCtrl,
          keyboardType: TextInputType.phone,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly]),
      SizedBox(height: 10),
      const SizedBox(height: 14),
      _AddressWithMap(
        hint: AppLocalizations.of(context).movingFromFullAddress, icon: Icons.location_on_outlined, controller: _moveFromCtrl,
        onMapTap: () => _openLocationPicker(_moveFromCtrl, _moveFromLatLng, (ll) {
          _moveFromLatLng = ll;
          _fetchMovingEstimate();
        }),
        onLatLng: (ll) => setState(() {
          _moveFromLatLng = ll;
          _fetchMovingEstimate();
        }),
      ),
      const SizedBox(height: 10),
      _AddressWithMap(
        hint: AppLocalizations.of(context).movingToFullAddress, icon: Icons.location_on, controller: _moveToCtrl,
        onMapTap: () => _openLocationPicker(_moveToCtrl, _moveToLatLng, (ll) {
          _moveToLatLng = ll;
          _fetchMovingEstimate();
        }),
        onLatLng: (ll) => setState(() {
          _moveToLatLng = ll;
          _fetchMovingEstimate();
        }),
      ),
      const SizedBox(height: 20),

      // ── Move type ─────────────────────────────────────────────────────────
      _AppDropdown<String>(
        label: AppLocalizations.of(context).moveType,
        icon: Icons.local_shipping_outlined,
        value: _moveType,
        items: [
          _DropItem(value: 'home',   label: AppLocalizations.of(context).homeMove,   subtitle: AppLocalizations.of(context).residentialMoving,          icon: Icons.home_outlined),
          _DropItem(value: 'office', label: AppLocalizations.of(context).officeMove, subtitle: AppLocalizations.of(context).commercialOfficeMoving,  icon: Icons.business_outlined),
        ],
        onChanged: (v) => setState(() => _moveType = v),
      ),
      const SizedBox(height: 12),

      _AppDropdown<String>(
        label: AppLocalizations.of(context).serviceOption,
        icon: Icons.speed,
        value: _movingServiceOption,
        items: [
          _DropItem(value: 'normal',  label: AppLocalizations.of(context).normal,  subtitle: AppLocalizations.of(context).standardMovingService, icon: Icons.check_circle_outline),
          _DropItem(value: 'express', label: AppLocalizations.of(context).express, subtitle: AppLocalizations.of(context).priorityMovingService, icon: Icons.flash_on_outlined),
        ],
        onChanged: (v) {
          setState(() => _movingServiceOption = v);
          _fetchMovingEstimate();
        },
      ),
      const SizedBox(height: 12),

      // ── Property size ─────────────────────────────────────────────────────
      _AppDropdown<String>(
        label: AppLocalizations.of(context).propertySize,
        icon: Icons.home_work_outlined,
        value: _propertySize,
        items: [
          _DropItem(value: 'home',   label: AppLocalizations.of(context).home3,   subtitle: AppLocalizations.of(context).privateHome,          icon: Icons.home_outlined),
          _DropItem(value: 'studio', label: AppLocalizations.of(context).studio1Room, subtitle: AppLocalizations.of(context).smallSpace,        icon: Icons.meeting_room_outlined),
          _DropItem(value: '1br',    label: AppLocalizations.of(context).n1Bedroom,        subtitle: AppLocalizations.of(context).mediumApartment,   icon: Icons.bed_outlined),
          _DropItem(value: '2br',    label: AppLocalizations.of(context).n2Bedrooms,       subtitle: AppLocalizations.of(context).largerApartment,   icon: Icons.bedroom_parent_outlined),
          _DropItem(value: '3br+',   label: AppLocalizations.of(context).n3Bedrooms,      subtitle: AppLocalizations.of(context).largeHomeOrVilla, icon: Icons.villa_outlined),
        ],
        onChanged: (v) => setState(() => _propertySize = v),
      ),
      const SizedBox(height: 20),

      // ── 🏢 Building Info ──────────────────────────────────────────────────
      SectionHeader(title: AppLocalizations.of(context).buildingInfo),
      const SizedBox(height: 14),

      // Pickup floor
      _FloorPicker(
        label: AppLocalizations.of(context).pickupFloor,
        value: _floorPickup,
        onChanged: (v) {
          setState(() {
            _floorPickup = v;
            _needsStairsCarry = !_hasElevator && (_floorPickup > 1 || _floorDropoff > 1);
          });
          _fetchMovingEstimate();
        },
      ),
      const SizedBox(height: 10),

      // Dropoff floor
      _FloorPicker(
        label: AppLocalizations.of(context).dropoffFloor,
        value: _floorDropoff,
        onChanged: (v) {
          setState(() {
            _floorDropoff = v;
            _needsStairsCarry = !_hasElevator && (_floorPickup > 1 || _floorDropoff > 1);
          });
          _fetchMovingEstimate();
        },
      ),
      const SizedBox(height: 14),

      // Elevator toggle
      _BoolToggleRow(
        label: AppLocalizations.of(context).hasElevator,
        subtitle: AppLocalizations.of(context).buildingHasAWorkingElevator,
        icon: Icons.elevator_outlined,
        value: _hasElevator,
        onChanged: (v) {
          setState(() {
            _hasElevator = v;
            _needsStairsCarry = !v && (_floorPickup > 1 || _floorDropoff > 1);
          });
          _fetchMovingEstimate();
        },
      ),
      const SizedBox(height: 10),

      // Stairs carry (auto-set but still editable)
      _BoolToggleRow(
        label: AppLocalizations.of(context).needsStairsCarry,
        subtitle: AppLocalizations.of(context).manualCarryUpDownStairs,
        icon: Icons.stairs_outlined,
        value: _needsStairsCarry,
        onChanged: (v) => setState(() => _needsStairsCarry = v),
      ),
      const SizedBox(height: 20),

      // ── 🧍 Service Options ────────────────────────────────────────────────
      SectionHeader(title: AppLocalizations.of(context).serviceOptions),
      const SizedBox(height: 14),

      // Helpers count
      _HelperCountRow(
        value: _requiresHelpers,
        onChanged: (v) {
          setState(() => _requiresHelpers = v);
          _fetchMovingEstimate();
        },
      ),
      const SizedBox(height: 14),

      // Heavy items
      _CheckOption(
        label: AppLocalizations.of(context).hasHeavyItems,
        subtitle: AppLocalizations.of(context).fridgeSofaBedWardrobe,
        icon: Icons.chair_outlined,
        value: _heavyItems,
        onChanged: (v) {
          setState(() => _heavyItems = v);
          _fetchMovingEstimate();
        },
      ),
      SizedBox(height: 10),

      // Packing service
      _CheckOption(
        label: AppLocalizations.of(context).packingService,
        subtitle: AppLocalizations.of(context).weBoxAndWrapYour,
        icon: Icons.inventory_2_outlined,
        value: _packingService,
        onChanged: (v) => setState(() => _packingService = v),
      ),
      SizedBox(height: 20),

      // ── Notes ─────────────────────────────────────────────────────────────
      _Field(hint: AppLocalizations.of(context).notesOptional, icon: Icons.notes_outlined, controller: _moveNotesCtrl),
      SizedBox(height: 20),

      // ── 💳 Payment Method ─────────────────────────────────────────────────
      _AppDropdown<String>(
        label: AppLocalizations.of(context).paymentMethod,
        icon: Icons.wallet_outlined,
        value: _movePaymentMethod,
        items: [
          _DropItem(value: 'cash',        label: AppLocalizations.of(context).cash,         subtitle: AppLocalizations.of(context).payWithCash,           icon: Icons.money, logo: 'cash'),
          _DropItem(value: 'wallet',       label: AppLocalizations.of(context).rotehWallet, subtitle: AppLocalizations.of(context).payFromWalletBalance,  icon: Icons.account_balance_wallet_outlined, logo: 'wallet'),
          _DropItem(value: 'aba',          label: AppLocalizations.of(context).abaPay,      subtitle: AppLocalizations.of(context).abaMobileBanking,      icon: Icons.credit_card, logo: 'aba'),
          _DropItem(value: 'acleda',       label: AppLocalizations.of(context).acleda,      subtitle: AppLocalizations.of(context).abaMobileBanking.replaceAll('ABA', 'ACLEDA'), icon: Icons.account_balance, logo: 'acleda'),
        ],
        onChanged: (v) => setState(() => _movePaymentMethod = v),
      ),
      SizedBox(height: 20),

      // ── Moving date ───────────────────────────────────────────────────────
      SizedBox(height: 14),
      if (FeatureFlags.scheduledBookings) Row(children: [
        Text(AppLocalizations.of(context).scheduleMovingDate,
            style: TextStyle(color: context.appTextPrimary, fontSize: 15, fontWeight: FontWeight.w600)),
        Spacer(),
        Switch(
          value: _isMoveScheduled,
          onChanged: (v) => setState(() => _isMoveScheduled = v),
          activeThumbColor: AppTheme.accent,
          activeTrackColor: AppTheme.accent.withValues(alpha: 0.4),
        ),
      ]),
      if (_isMoveScheduled) ...[
        SizedBox(height: 10),
        _DateTimeTile(dateTime: _moveDate, color: AppTheme.accent, onTap: _pickMoveDate),
      ],
      SizedBox(height: 20),

      // ── 💰 Price Estimate (real API) ──────────────────────────────────────
      if (_moveFromLatLng == null || _moveToLatLng == null)
        Container(
          padding: EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: context.appCardBg,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: AppTheme.accent.withValues(alpha: 0.2)),
          ),
          child: Row(children: [
            Icon(Icons.receipt_long_outlined, color: context.appTextSecondary, size: 18),
            SizedBox(width: 10),
            Expanded(
              child: Text(AppLocalizations.of(context).selectLocationsForFare,
                  style: TextStyle(color: context.appTextSecondary, fontSize: 13)),
            ),
          ]),
        )
      else if (_estimateLoading)
        Container(
          padding: EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: context.appCardBg,
            borderRadius: BorderRadius.circular(14),
          ),
          child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            SizedBox(width: 18, height: 18,
                child: CircularProgressIndicator(strokeWidth: 2, color: AppTheme.accent)),
            SizedBox(width: 12),
            Text(AppLocalizations.of(context).calculatingFare,
                style: TextStyle(color: context.appTextSecondary, fontSize: 13)),
          ]),
        )
      else if (_movingEstimate != null)
        _MovingFareBreakdown(estimate: _movingEstimate!),
      const SizedBox(height: 8),
    ]);
  }
}

// ── Floor picker ─────────────────────────────────────────────────────────────

class _FloorPicker extends StatelessWidget {
  final String label;
  final int value;
  final ValueChanged<int> onChanged;
  const _FloorPicker({required this.label, required this.value, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: context.appSurface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: context.appCardBg),
      ),
      child: Row(children: [
        Icon(Icons.apartment_outlined, color: context.appTextSecondary, size: 20),
        SizedBox(width: 10),
        Expanded(child: Text(label,
            style: TextStyle(color: context.appTextPrimary, fontSize: 14))),
        GestureDetector(
          onTap: value > 1 ? () => onChanged(value - 1) : null,
          child: Container(
            width: 32, height: 32,
            decoration: BoxDecoration(
              color: value > 1 ? AppTheme.accent.withValues(alpha: 0.12) : context.appCardBg,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Icon(Icons.remove, size: 16,
                color: value > 1 ? AppTheme.accent : context.appTextSecondary),
          ),
        ),
        Padding(
          padding: EdgeInsets.symmetric(horizontal: 14),
          child: Text('$value',
              style: TextStyle(color: context.appTextPrimary,
                  fontWeight: FontWeight.w700, fontSize: 16)),
        ),
        GestureDetector(
          onTap: value < 20 ? () => onChanged(value + 1) : null,
          child: Container(
            width: 32, height: 32,
            decoration: BoxDecoration(
              color: value < 20 ? AppTheme.accent.withValues(alpha: 0.12) : context.appCardBg,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Icon(Icons.add, size: 16,
                color: value < 20 ? AppTheme.accent : context.appTextSecondary),
          ),
        ),
      ]),
    );
  }
}

// ── Bool toggle row ───────────────────────────────────────────────────────────

class _BoolToggleRow extends StatelessWidget {
  final String label, subtitle;
  final IconData icon;
  final bool value;
  final ValueChanged<bool> onChanged;
  const _BoolToggleRow({
    required this.label,
    required this.subtitle,
    required this.icon,
    required this.value,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: context.appSurface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
            color: value ? AppTheme.accent.withValues(alpha: 0.4) : context.appCardBg),
      ),
      child: Row(children: [
        Icon(icon, color: value ? AppTheme.accent : context.appTextSecondary, size: 20),
        SizedBox(width: 10),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(label, style: TextStyle(
              color: value ? AppTheme.accent : context.appTextPrimary,
              fontWeight: FontWeight.w600, fontSize: 14)),
          Text(subtitle, style: TextStyle(color: context.appTextSecondary, fontSize: 11)),
        ])),
        Row(children: [
          GestureDetector(
            onTap: value ? null : () => onChanged(true),
            child: Container(
              padding: EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              decoration: BoxDecoration(
                color: value ? AppTheme.accent : context.appCardBg,
                borderRadius: BorderRadius.horizontal(left: Radius.circular(8)),
              ),
              child: Text(AppLocalizations.of(context).yes, style: TextStyle(
                  color: value ? Colors.white : context.appTextSecondary,
                  fontWeight: FontWeight.w600, fontSize: 13)),
            ),
          ),
          GestureDetector(
            onTap: value ? () => onChanged(false) : null,
            child: Container(
              padding: EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              decoration: BoxDecoration(
                color: !value ? AppTheme.danger.withValues(alpha: 0.15) : context.appCardBg,
                borderRadius: BorderRadius.horizontal(right: Radius.circular(8)),
              ),
              child: Text(AppLocalizations.of(context).no, style: TextStyle(
                  color: !value ? AppTheme.danger : context.appTextSecondary,
                  fontWeight: FontWeight.w600, fontSize: 13)),
            ),
          ),
        ]),
      ]),
    );
  }
}

// ── Helper count row ──────────────────────────────────────────────────────────

class _HelperCountRow extends StatelessWidget {
  final int value;
  final ValueChanged<int> onChanged;
  const _HelperCountRow({required this.value, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: context.appSurface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: context.appCardBg),
      ),
      child: Row(children: [
        Icon(Icons.people_outline, color: AppTheme.accent, size: 20),
        SizedBox(width: 10),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(AppLocalizations.of(context).helpersNeeded, style: TextStyle(color: context.appTextPrimary, fontWeight: FontWeight.w600, fontSize: 14)),
          Text(AppLocalizations.of(context).personsForCarrying, style: TextStyle(color: context.appTextSecondary, fontSize: 11)),
        ])),
        Row(children: List.generate(5, (i) {
          final n = i + 0;
          final selected = value == n;
          return GestureDetector(
            onTap: () => onChanged(n),
            child: Container(
              margin: EdgeInsets.only(left: 6),
              width: 36, height: 36,
              decoration: BoxDecoration(
                color: selected ? AppTheme.accent : context.appCardBg,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Center(child: Text('$n',
                  style: TextStyle(
                      color: selected ? Colors.white : context.appTextSecondary,
                      fontWeight: FontWeight.w700))),
            ),
          );
        })),
      ]),
    );
  }
}

// ── Helper type chip ──────────────────────────────────────────────────────────

// ── Price breakdown ───────────────────────────────────────────────────────────

// ── Moving fare breakdown (from API) ─────────────────────────────────────────

class _MovingFareBreakdown extends StatelessWidget {
  final MovingEstimateModel estimate;
  const _MovingFareBreakdown({required this.estimate});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppTheme.accent.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppTheme.accent.withValues(alpha: 0.25)),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(Icons.receipt_long_outlined, color: AppTheme.accent, size: 18),
          SizedBox(width: 6),
          Text(AppLocalizations.of(context).fareEstimate, style: TextStyle(
              color: AppTheme.accent, fontWeight: FontWeight.w700, fontSize: 14)),
        ]),
        SizedBox(height: 12),
        _PriceRow(label: AppLocalizations.of(context).baseFee,     value: AppTheme.khr(estimate.baseFee)),
        if (estimate.distanceFee > 0)
          _PriceRow(label: AppLocalizations.of(context).distanceFee, value: AppTheme.khr(estimate.distanceFee)),
        if (estimate.helperFee > 0)
          _PriceRow(label: AppLocalizations.of(context).helperFee,   value: AppTheme.khr(estimate.helperFee)),
        if (estimate.floorFee > 0)
          _PriceRow(label: AppLocalizations.of(context).floorFee,    value: AppTheme.khr(estimate.floorFee)),
        Divider(height: 16, color: context.appCardBg),
        Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
          Text(AppLocalizations.of(context).totalEstimate,
              style: TextStyle(color: context.appTextPrimary, fontWeight: FontWeight.w700)),
          Text(AppTheme.khr(estimate.total),
              style: TextStyle(
                  color: AppTheme.accent, fontWeight: FontWeight.w800, fontSize: 18)),
        ]),
        SizedBox(height: 4),
        Text(AppLocalizations.of(context).finalPriceConfirmed,
            style: TextStyle(color: context.appTextSecondary, fontSize: 11)),
      ]),
    );
  }
}


class _PriceRow extends StatelessWidget {
  final String label, value;
  const _PriceRow({required this.label, required this.value});
  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(bottom: 6),
      child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
        Text(label, style: TextStyle(color: context.appTextSecondary, fontSize: 13)),
        Text(value, style: TextStyle(color: context.appTextPrimary,
            fontWeight: FontWeight.w600, fontSize: 13)),
      ]),
    );
  }
}

// ── Generic dropdown (bottom-sheet style) ────────────────────────────────────

class _DropItem<T> {
  final T value;
  final String label;
  final String subtitle;
  final IconData icon;
  final String? logo; // payment method → PaymentLogo instead of the icon
  const _DropItem({
    required this.value,
    required this.label,
    required this.subtitle,
    required this.icon,
    this.logo,
  });
}

class _AppDropdown<T> extends StatelessWidget {
  final String label;
  final IconData icon;
  final T value;
  final List<_DropItem<T>> items;
  final ValueChanged<T> onChanged;

  const _AppDropdown({
    required this.label,
    required this.icon,
    required this.value,
    required this.items,
    required this.onChanged,
  });

  String get _selectedLabel =>
      items.firstWhere((i) => i.value == value,
          orElse: () => items.first).label;

  IconData get _selectedIcon =>
      items.firstWhere((i) => i.value == value,
          orElse: () => items.first).icon;

  void _open(BuildContext context) {
    showModalBottomSheet(
      context: context,
      backgroundColor: context.appSurface,
      shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheet) => SafeArea(
          top: false,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            // Handle
            Container(
              margin: EdgeInsets.symmetric(vertical: 12),
              width: 40, height: 4,
              decoration: BoxDecoration(
                  color: context.appCardBg,
                  borderRadius: BorderRadius.circular(2)),
            ),
            // Title
            Padding(
              padding: EdgeInsets.fromLTRB(20, 0, 20, 12),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(label,
                    style: TextStyle(
                        color: context.appTextPrimary,
                        fontSize: 16,
                        fontWeight: FontWeight.w700)),
              ),
            ),
            Divider(height: 1, color: context.appCardBg),
            // Options
            ...items.map((item) {
              final selected = item.value == value;
              return InkWell(
                onTap: () {
                  onChanged(item.value);
                  Navigator.pop(ctx);
                },
                child: Container(
                  padding: EdgeInsets.symmetric(
                      horizontal: 20, vertical: 14),
                  child: Row(children: [
                    if (item.logo != null)
                      PaymentLogo(method: item.logo!, size: 40)
                    else
                    Container(
                      width: 40, height: 40,
                      decoration: BoxDecoration(
                        color: selected
                            ? AppTheme.accent.withValues(alpha: 0.12)
                            : context.appCardBg,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Icon(item.icon,
                          color: selected
                              ? AppTheme.accent
                              : context.appTextSecondary,
                          size: 20),
                    ),
                    SizedBox(width: 14),
                    Expanded(child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(item.label,
                              style: TextStyle(
                                  color: selected
                                      ? AppTheme.accent
                                      : context.appTextPrimary,
                                  fontWeight: FontWeight.w600,
                                  fontSize: 14)),
                          if (item.subtitle.isNotEmpty)
                            Text(item.subtitle,
                                style: TextStyle(
                                    color: context.appTextSecondary,
                                    fontSize: 12)),
                        ])),
                    if (selected)
                      Icon(Icons.check_circle,
                          color: AppTheme.accent, size: 20)
                    else
                      Icon(Icons.radio_button_off,
                          color: context.appTextSecondary, size: 20),
                  ]),
                ),
              );
            }),
            const SizedBox(height: 8),
          ]),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: () => _open(context),
      child: Container(
        padding: EdgeInsets.symmetric(horizontal: 14, vertical: 14),
        decoration: BoxDecoration(
          color: context.appSurface,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: context.appCardBg),
        ),
        child: Row(children: [
          Icon(_selectedIcon, color: AppTheme.accent, size: 20),
          SizedBox(width: 12),
          Expanded(child: Column(
              crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(label,
                style: TextStyle(
                    color: context.appTextSecondary,
                    fontSize: 11,
                    fontWeight: FontWeight.w500)),
            SizedBox(height: 2),
            Text(_selectedLabel,
                style: TextStyle(
                    color: context.appTextPrimary,
                    fontSize: 14,
                    fontWeight: FontWeight.w600)),
          ])),
          Icon(Icons.keyboard_arrow_down,
              color: context.appTextSecondary, size: 22),
        ]),
      ),
    );
  }
}

// ── Mode toggle ───────────────────────────────────────────────────────────────

class _ModeToggle extends StatelessWidget {
  final String selected;
  final ValueChanged<String> onChanged;
  const _ModeToggle({required this.selected, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    return Row(children: [
      Expanded(child: _ModeCard(
        value: 'delivery',
        label: AppLocalizations.of(context).delivery,
        subtitle: AppLocalizations.of(context).sendPackages,
        icon: Icons.delivery_dining,
        selected: selected == 'delivery',
        onTap: () => onChanged('delivery'),
      )),
      const SizedBox(width: 12),
      Expanded(child: _ModeCard(
        value: 'moving',
        label: AppLocalizations.of(context).moving,
        subtitle: AppLocalizations.of(context).relocateHomeOffice,
        icon: Icons.local_shipping,
        selected: selected == 'moving',
        onTap: () => onChanged('moving'),
      )),
    ]);
  }
}

class _ModeCard extends StatelessWidget {
  final String value, label, subtitle;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;
  const _ModeCard({
    required this.value,
    required this.label,
    required this.subtitle,
    required this.icon,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: Duration(milliseconds: 200),
        padding: EdgeInsets.symmetric(vertical: 16, horizontal: 14),
        decoration: BoxDecoration(
          color: selected ? AppTheme.accent.withValues(alpha: 0.10) : context.appSurface,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: selected ? AppTheme.accent : context.appCardBg,
            width: 2,
          ),
          boxShadow: selected
              ? [BoxShadow(color: AppTheme.accent.withValues(alpha: 0.12), blurRadius: 8, offset: Offset(0, 3))]
              : [],
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Container(
              padding: EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: selected ? AppTheme.accent : context.appCardBg,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(icon, color: selected ? Colors.white : context.appTextSecondary, size: 22),
            ),
            Spacer(),
            if (selected)
              Icon(Icons.check_circle, color: AppTheme.accent, size: 18),
          ]),
          SizedBox(height: 12),
          Text(label,
              style: TextStyle(
                color: selected ? AppTheme.accent : context.appTextPrimary,
                fontWeight: FontWeight.w700,
                fontSize: 15,
              )),
          SizedBox(height: 2),
          Text(subtitle,
              style: TextStyle(color: context.appTextSecondary, fontSize: 11)),
        ]),
      ),
    );
  }
}

// ── Checkbox option ───────────────────────────────────────────────────────────

class _CheckOption extends StatelessWidget {
  final String label, subtitle;
  final IconData icon;
  final bool value;
  final ValueChanged<bool> onChanged;
  const _CheckOption({
    required this.label,
    required this.subtitle,
    required this.icon,
    required this.value,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: () => onChanged(!value),
      child: Container(
        padding: EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          color: value ? AppTheme.accent.withValues(alpha: 0.08) : context.appSurface,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: value ? AppTheme.accent : context.appCardBg, width: 1.5),
        ),
        child: Row(children: [
          Icon(icon, color: value ? AppTheme.accent : context.appTextSecondary, size: 20),
          SizedBox(width: 12),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(label, style: TextStyle(
              color: value ? AppTheme.accent : context.appTextPrimary,
              fontWeight: FontWeight.w600,
              fontSize: 14,
            )),
            Text(subtitle, style: TextStyle(color: context.appTextSecondary, fontSize: 11)),
          ])),
          Checkbox(
            value: value,
            onChanged: (v) => onChanged(v ?? false),
            activeColor: AppTheme.accent,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
          ),
        ]),
      ),
    );
  }
}

// ── Date-time tile ────────────────────────────────────────────────────────────

class _DateTimeTile extends StatelessWidget {
  final DateTime dateTime;
  final Color    color;
  final VoidCallback onTap;
  const _DateTimeTile({required this.dateTime, required this.color, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: context.appSurface,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: color.withValues(alpha: 0.4)),
        ),
        child: Row(children: [
          Icon(Icons.schedule, color: color, size: 20),
          const SizedBox(width: 10),
          Text(
            '${dateTime.day}/${dateTime.month}/${dateTime.year}  '
            '${dateTime.hour.toString().padLeft(2,'0')}:${dateTime.minute.toString().padLeft(2,'0')}',
            style: TextStyle(color: context.appTextPrimary),
          ),
          const Spacer(),
          Text(AppLocalizations.of(context).change, style: TextStyle(color: color, fontSize: 13)),
        ]),
      ),
    );
  }
}

// ── Submit button ─────────────────────────────────────────────────────────────

class _SubmitButton extends StatelessWidget {
  final String label;
  final IconData icon;
  final bool loading;
  final VoidCallback onPressed;
  const _SubmitButton({required this.label, required this.icon, required this.loading, required this.onPressed});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: double.infinity,
      child: ElevatedButton(
        onPressed: loading ? null : onPressed,
        style: AppTheme.confirmButtonStyle(),
        child: loading
            ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2.5))
            : Row(mainAxisSize: MainAxisSize.min, children: [
                Icon(icon, size: 20),
                const SizedBox(width: 8),
                Text(label),
              ]),
      ),
    );
  }
}

// ── Typable address field with autocomplete — plus a map-picker shortcut ──────

class _AddressWithMap extends StatefulWidget {
  final TextEditingController controller;
  final String hint;
  final IconData icon;
  final VoidCallback onMapTap;
  final ValueChanged<LatLng>? onLatLng;
  const _AddressWithMap({
    required this.controller,
    required this.hint,
    required this.icon,
    required this.onMapTap,
    this.onLatLng,
  });

  @override
  State<_AddressWithMap> createState() => _AddressWithMapState();
}

class _AddressWithMapState extends State<_AddressWithMap> {
  final _focusNode = FocusNode();
  List<PlaceResult> _results = [];
  bool _searching = false;
  Timer? _debounce;

  @override
  void dispose() {
    _focusNode.dispose();
    _debounce?.cancel();
    super.dispose();
  }

  void _onChanged(String q) {
    _debounce?.cancel();
    if (q.trim().isEmpty) {
      setState(() { _results = []; _searching = false; });
      return;
    }
    setState(() => _searching = true);
    _debounce = Timer(const Duration(milliseconds: 400), () async {
      final results = await MapsService.searchAddress(q.trim());
      if (!mounted) return;
      setState(() { _results = results; _searching = false; });
    });
  }

  void _selectResult(PlaceResult r) {
    widget.controller.text = r.address;
    widget.onLatLng?.call(r.latLng);
    setState(() => _results = []);
    _focusNode.unfocus();
  }

  @override
  Widget build(BuildContext context) {
    final filled = widget.controller.text.trim().isNotEmpty;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Container(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        decoration: BoxDecoration(
          color: context.appSurface,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: filled
                ? const Color(0xFF00C853).withValues(alpha: 0.4)
                : context.appTextSecondary.withValues(alpha: 0.25),
          ),
        ),
        child: Row(children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Icon(widget.icon,
                color: filled ? const Color(0xFF00C853) : context.appTextSecondary,
                size: 20),
          ),
          Expanded(
            child: TextField(
              controller: widget.controller,
              focusNode: _focusNode,
              onChanged: _onChanged,
              style: TextStyle(color: context.appTextPrimary, fontSize: 14),
              decoration: InputDecoration(
                hintText: widget.hint,
                hintStyle: TextStyle(color: context.appTextSecondary, fontSize: 14),
                border: InputBorder.none,
                isDense: true,
                contentPadding: const EdgeInsets.symmetric(vertical: 16),
              ),
            ),
          ),
          if (_searching)
            const Padding(
              padding: EdgeInsets.only(right: 12),
              child: SizedBox(width: 16, height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2, color: AppTheme.accent)),
            )
          else
            GestureDetector(
              onTap: () {
                _focusNode.unfocus();
                setState(() => _results = []);
                widget.onMapTap();
              },
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                child: Icon(
                  filled ? Icons.check_circle : Icons.map_outlined,
                  color: filled ? const Color(0xFF00C853) : AppTheme.accent,
                  size: 20,
                ),
              ),
            ),
        ]),
      ),
      if (_results.isNotEmpty)
        Container(
          margin: const EdgeInsets.only(top: 4),
          decoration: BoxDecoration(
            color: context.appSurface,
            borderRadius: BorderRadius.circular(14),
            boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.1), blurRadius: 8)],
          ),
          constraints: const BoxConstraints(maxHeight: 220),
          child: ListView.builder(
            shrinkWrap: true,
            padding: EdgeInsets.zero,
            itemCount: _results.length,
            itemBuilder: (_, i) {
              final r = _results[i];
              return ListTile(
                dense: true,
                leading: Icon(Icons.location_on_outlined, color: context.appTextSecondary, size: 18),
                title: Text(r.address,
                    style: TextStyle(color: context.appTextPrimary, fontSize: 13),
                    maxLines: 2, overflow: TextOverflow.ellipsis),
                onTap: () => _selectResult(r),
              );
            },
          ),
        ),
    ]);
  }
}

// ── Location picker result ────────────────────────────────────────────────────

class _LocationResult {
  final String address;
  final LatLng latLng;
  const _LocationResult(this.address, this.latLng);
}

// ── Full-screen map drag-drop location picker ─────────────────────────────────

class _LocationPickerScreen extends StatefulWidget {
  final LatLng initial;
  const _LocationPickerScreen({required this.initial});

  @override
  State<_LocationPickerScreen> createState() => _LocationPickerScreenState();
}

class _LocationPickerScreenState extends State<_LocationPickerScreen> {
  late LatLng _center;
  String _address  = '';
  bool   _geocoding = false;
  GoogleMapController? _ctrl;

  // Search
  final _searchCtrl    = TextEditingController();
  List<PlaceResult> _searchResults = [];
  bool   _searching    = false;
  bool   _showResults  = false;
  Timer? _debounce;

  @override
  void initState() {
    super.initState();
    _center = widget.initial;
  }

  @override
  void dispose() {
    _ctrl?.dispose();
    _searchCtrl.dispose();
    _debounce?.cancel();
    super.dispose();
  }

  Future<void> _geocode() async {
    setState(() => _geocoding = true);
    final addr = await MapsService.reverseGeocode(_center);
    if (!mounted) return;
    setState(() {
      _address  = addr != null
          ? getDisplayLocation(name: '', address: addr)
          : '${_center.latitude.toStringAsFixed(4)}, '
            '${_center.longitude.toStringAsFixed(4)}';
      _geocoding = false;
    });
  }

  void _onSearchChanged(String q) {
    _debounce?.cancel();
    if (q.trim().isEmpty) {
      setState(() { _searchResults = []; _searching = false; _showResults = false; });
      return;
    }
    setState(() => _searching = true);
    _debounce = Timer(const Duration(milliseconds: 450), () async {
      final results = await MapsService.searchAddress(q.trim());
      if (!mounted) return;
      setState(() {
        _searchResults = results;
        _searching     = false;
        _showResults   = true;
      });
    });
  }

  void _selectResult(PlaceResult r) {
    _ctrl?.animateCamera(CameraUpdate.newLatLngZoom(r.latLng, 16));
    _center  = r.latLng;
    _address = r.address;
    _searchCtrl.clear();
    FocusScope.of(context).unfocus();
    setState(() { _searchResults = []; _showResults = false; _address = r.address; });
  }

  @override
  Widget build(BuildContext context) {
    final bottomPad = MediaQuery.of(context).viewPadding.bottom;
    return Scaffold(
      resizeToAvoidBottomInset: false,
      body: Stack(children: [

        // ── Map ───────────────────────────────────────────────────────────
        GoogleMap(
          onMapCreated: (c) {
            _ctrl = c;
            c.animateCamera(CameraUpdate.newLatLng(_center));
            _geocode();
          },
          initialCameraPosition: CameraPosition(target: _center, zoom: 15),
          onCameraMove: (pos) {
            _center = pos.target;
            if (_showResults) setState(() => _showResults = false);
          },
          onCameraIdle:  _geocode,
          myLocationEnabled:       true,
          myLocationButtonEnabled: false,
          zoomControlsEnabled:     false,
          cameraTargetBounds:      CameraTargetBounds(_kPickerBounds),
          minMaxZoomPreference:    MinMaxZoomPreference(10, 20),
        ),

        // ── Green crosshair pin ───────────────────────────────────────────
        Center(child: _DeliveryCrosshair()),

        // ── Top bar: back + search ────────────────────────────────────────
        SafeArea(
          child: Padding(
            padding: EdgeInsets.fromLTRB(12, 12, 12, 0),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(children: [
                  // Back button
                  GestureDetector(
                    onTap: () => Navigator.pop(context),
                    child: Container(
                      width: 40, height: 40,
                      decoration: BoxDecoration(
                        color: context.appSurface,
                        shape: BoxShape.circle,
                        boxShadow: [BoxShadow(
                            color: Colors.black.withValues(alpha: 0.25),
                            blurRadius: 8)],
                      ),
                      child: Icon(Icons.arrow_back_ios_new,
                          color: context.appTextPrimary, size: 18),
                    ),
                  ),
                  SizedBox(width: 10),
                  // Search field
                  Expanded(
                    child: Container(
                      height: 44,
                      decoration: BoxDecoration(
                        color: context.appSurface,
                        borderRadius: BorderRadius.circular(22),
                        boxShadow: [BoxShadow(
                            color: Colors.black.withValues(alpha: 0.2),
                            blurRadius: 8)],
                      ),
                      child: TextField(
                        controller: _searchCtrl,
                        onChanged: _onSearchChanged,
                        style: TextStyle(
                            color: context.appTextPrimary, fontSize: 14),
                        textAlignVertical: TextAlignVertical.center,
                        decoration: InputDecoration(
                          hintText: AppLocalizations.of(context).searchLocation,
                          hintStyle: TextStyle(
                              color: context.appTextSecondary, fontSize: 14),
                          prefixIcon: _searching
                              ? Padding(
                                  padding: EdgeInsets.all(12),
                                  child: SizedBox(
                                    width: 16, height: 16,
                                    child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                        color: Color(0xFF00C853)),
                                  ),
                                )
                              : Icon(Icons.search,
                                  color: context.appTextSecondary, size: 20),
                          suffixIcon: _searchCtrl.text.isNotEmpty
                              ? GestureDetector(
                                  onTap: () {
                                    _searchCtrl.clear();
                                    setState(() {
                                      _searchResults = [];
                                      _showResults   = false;
                                      _searching     = false;
                                    });
                                    FocusScope.of(context).unfocus();
                                  },
                                  child: Icon(Icons.close,
                                      color: context.appTextSecondary, size: 18),
                                )
                              : null,
                          border: InputBorder.none,
                          contentPadding: EdgeInsets.symmetric(
                              horizontal: 4, vertical: 0),
                          isDense: true,
                        ),
                      ),
                    ),
                  ),
                ]),

                // Search results dropdown
                if (_showResults && _searchResults.isNotEmpty) ...[
                  SizedBox(height: 8),
                  Container(
                    constraints: BoxConstraints(maxHeight: 260),
                    decoration: BoxDecoration(
                      color: context.appSurface,
                      borderRadius: BorderRadius.circular(14),
                      boxShadow: [BoxShadow(
                          color: Colors.black.withValues(alpha: 0.25),
                          blurRadius: 12)],
                    ),
                    child: ListView.separated(
                      shrinkWrap: true,
                      padding: EdgeInsets.symmetric(vertical: 6),
                      itemCount: _searchResults.length > 6
                          ? 6
                          : _searchResults.length,
                      separatorBuilder: (_, __) => Divider(
                          height: 1,
                          indent: 50,
                          color: context.appCardBg),
                      itemBuilder: (_, i) {
                        final r = _searchResults[i];
                        return InkWell(
                          onTap: () => _selectResult(r),
                          child: Padding(
                            padding: EdgeInsets.symmetric(
                                horizontal: 16, vertical: 10),
                            child: Row(children: [
                              Icon(Icons.location_on_outlined,
                                  color: Color(0xFF00C853), size: 18),
                              SizedBox(width: 12),
                              Expanded(
                                child: Text(r.address,
                                    style: TextStyle(
                                        color: context.appTextPrimary,
                                        fontSize: 13),
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis),
                              ),
                            ]),
                          ),
                        );
                      },
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),

        // ── Bottom confirm bar ────────────────────────────────────────────
        Positioned(
          bottom: 0, left: 0, right: 0,
          child: Container(
            decoration: BoxDecoration(
              color: context.appSurface,
              borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
              boxShadow: [BoxShadow(color: Colors.black26, blurRadius: 20)],
            ),
            padding: EdgeInsets.fromLTRB(20, 16, 20, 16 + bottomPad),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Row(children: [
                Icon(Icons.location_on,
                    color: Color(0xFF00C853), size: 20),
                SizedBox(width: 10),
                Expanded(
                  child: _geocoding
                      ? Row(children: [
                          SizedBox(width: 14, height: 14,
                            child: CircularProgressIndicator(
                                strokeWidth: 2, color: AppTheme.accent)),
                          SizedBox(width: 8),
                          Text(AppLocalizations.of(context).findingAddress,
                              style: TextStyle(
                                  color: context.appTextSecondary, fontSize: 13)),
                        ])
                      : Text(
                          _address.isEmpty
                              ? AppLocalizations.of(context).dragMapToSelectLocation
                              : _address,
                          style: TextStyle(
                            color: _address.isEmpty
                                ? context.appTextSecondary
                                : context.appTextPrimary,
                            fontSize: 14,
                            fontWeight: _address.isEmpty
                                ? FontWeight.normal
                                : FontWeight.w500,
                          ),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                ),
              ]),
              SizedBox(height: 16),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  onPressed: (_geocoding || _address.isEmpty)
                      ? null
                      : () => Navigator.pop(
                            context,
                            _LocationResult(_address, _center),
                          ),
                  style: AppTheme.confirmButtonStyle(),
                  child: Text(AppLocalizations.of(context).confirmLocation),
                ),
              ),
            ]),
          ),
        ),
      ]),
    );
  }
}

// ── Green crosshair drag pin ──────────────────────────────────────────────────

class _DeliveryCrosshair extends StatelessWidget {
  const _DeliveryCrosshair();
  static const _green = Color(0xFF00C853);

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Container(
            width: 36, height: 36,
            decoration: BoxDecoration(
              color: _green,
              shape: BoxShape.circle,
              border: Border.all(color: Colors.white, width: 3),
              boxShadow: const [
                BoxShadow(
                    color: Colors.black38,
                    blurRadius: 8,
                    offset: Offset(0, 3)),
              ],
            ),
            child: const Icon(Icons.location_on,
                color: Colors.white, size: 20),
          ),
          Container(
            width: 3, height: 18,
            decoration: const BoxDecoration(
              color: _green,
              borderRadius:
                  BorderRadius.vertical(bottom: Radius.circular(2)),
            ),
          ),
          Container(
            width: 10, height: 4,
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: 0.18),
              borderRadius: BorderRadius.circular(5),
            ),
          ),
        ],
      ),
    );
  }
}

// ── Delivery booking confirmation dialog ─────────────────────────────────────

class _DeliveryConfirmDialog extends StatelessWidget {
  final String  pickupAddress;
  final String  dropoffAddress;
  final String? senderName;
  final String? senderPhone;
  final String? recipientName;
  final String? recipientPhone;
  final String  packageDetails;
  final String  packageSize;
  final String  serviceOption;
  final String  paymentBy;
  final String  paymentMethod;
  final int?    packageAmount;
  final int?    fee;
  final DateTime? scheduledAt;
  final String? notes;

  const _DeliveryConfirmDialog({
    required this.pickupAddress,
    required this.dropoffAddress,
    required this.packageDetails,
    required this.packageSize,
    required this.serviceOption,
    required this.paymentBy,
    required this.paymentMethod,
    this.senderName,
    this.senderPhone,
    this.recipientName,
    this.recipientPhone,
    this.packageAmount,
    this.fee,
    this.scheduledAt,
    this.notes,
  });

  @override
  Widget build(BuildContext context) {
    final String payLabel = {
      'cash': AppLocalizations.of(context).cash,
      'wallet': AppLocalizations.of(context).wallet,
      'aba': AppLocalizations.of(context).abaPay,
      'acleda': AppLocalizations.of(context).acleda,
    }[paymentMethod] ?? paymentMethod;

    final String sizeLabel = {
      'small':  AppLocalizations.of(context).small,
      'medium': AppLocalizations.of(context).medium,
      'large':  AppLocalizations.of(context).large,
    }[packageSize] ?? packageSize;

    return Dialog(
      backgroundColor: context.appSurface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      insetPadding: EdgeInsets.symmetric(horizontal: 20, vertical: 40),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // ── Header ──────────────────────────────────────────────────────
          Container(
            width: double.infinity,
            padding: EdgeInsets.symmetric(vertical: 18),
            decoration: BoxDecoration(
              color: Color(0xFF00C853),
              borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
            ),
            child: Column(children: [
              Icon(Icons.delivery_dining_outlined, color: Colors.white, size: 32),
              SizedBox(height: 6),
              Text(AppLocalizations.of(context).confirmDeliveryBooking,
                  style: TextStyle(
                      color: Colors.white,
                      fontSize: 16,
                      fontWeight: FontWeight.w800)),
            ]),
          ),

          // ── Body ────────────────────────────────────────────────────────
          Flexible(
            child: SingleChildScrollView(
              padding: EdgeInsets.fromLTRB(20, 16, 20, 0),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [

                // Addresses
                _ConfirmRow(
                  icon: Icons.location_on_outlined,
                  iconColor: Color(0xFF00C853),
                  label: AppLocalizations.of(context).pickup,
                  value: pickupAddress,
                ),
                SizedBox(height: 8),
                _ConfirmRow(
                  icon: Icons.location_on,
                  iconColor: AppTheme.danger,
                  label: AppLocalizations.of(context).dropoff,
                  value: dropoffAddress,
                ),

                Divider(height: 20, color: context.appCardBg),

                // Sender / recipient
                if (senderName != null)
                  _ConfirmRow(icon: Icons.person_outline, label: AppLocalizations.of(context).sender, value: senderName!),
                if (senderPhone != null) ...[
                  SizedBox(height: 6),
                  _ConfirmRow(icon: Icons.phone_outlined, label: AppLocalizations.of(context).senderPh, value: senderPhone!),
                ],
                if (recipientName != null) ...[
                  SizedBox(height: 6),
                  _ConfirmRow(icon: Icons.person_outline, iconColor: AppTheme.accentOrange, label: AppLocalizations.of(context).recipient, value: recipientName!),
                ],
                if (recipientPhone != null) ...[
                  SizedBox(height: 6),
                  _ConfirmRow(icon: Icons.phone_outlined, iconColor: AppTheme.accentOrange, label: AppLocalizations.of(context).recipPh, value: recipientPhone!),
                ],

                Divider(height: 20, color: context.appCardBg),

                // Package
                _ConfirmRow(
                  icon: Icons.inventory_2_outlined,
                  label: AppLocalizations.of(context).package,
                  value: packageDetails,
                ),
                const SizedBox(height: 6),
                _ConfirmRow(
                  icon: Icons.straighten_outlined,
                  label: AppLocalizations.of(context).size,
                  value: sizeLabel,
                ),
                const SizedBox(height: 6),
                _ConfirmRow(
                  icon: Icons.flash_on_outlined,
                  label: AppLocalizations.of(context).service,
                  value: serviceOption == 'express' ? AppLocalizations.of(context).express : AppLocalizations.of(context).normal,
                ),
                const SizedBox(height: 6),
                _ConfirmRow(
                  icon: Icons.payment_outlined,
                  label: AppLocalizations.of(context).payment,
                  value: '$payLabel (${paymentBy == 'recipient' ? AppLocalizations.of(context).trPaidByRecipient : AppLocalizations.of(context).trPaidBySender})',
                ),
                if (packageAmount != null && packageAmount! > 0) ...[
                  const SizedBox(height: 6),
                  _ConfirmRow(
                    icon: Icons.payments_outlined,
                    iconColor: AppTheme.accent,
                    label: AppLocalizations.of(context).packageAmount,
                    value: AppTheme.khr(packageAmount!),
                  ),
                ],
                if (fee != null && fee! > 0) ...[
                  const SizedBox(height: 6),
                  _ConfirmRow(
                    icon: Icons.receipt_long_outlined,
                    iconColor: AppTheme.accent,
                    label: AppLocalizations.of(context).deliveryFee,
                    value: AppTheme.khr(fee!),
                  ),
                ],
                if (scheduledAt != null) ...[
                  const SizedBox(height: 6),
                  _ConfirmRow(
                    icon: Icons.schedule_outlined,
                    iconColor: AppTheme.warning,
                    label: AppLocalizations.of(context).scheduled,
                    value: '${scheduledAt!.day}/${scheduledAt!.month}/${scheduledAt!.year}'
                        '  ${scheduledAt!.hour.toString().padLeft(2, '0')}:'
                        '${scheduledAt!.minute.toString().padLeft(2, '0')}',
                  ),
                ],
                if (notes != null && notes!.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  _ConfirmRow(
                    icon: Icons.notes_outlined,
                    label: AppLocalizations.of(context).notes,
                    value: notes!,
                  ),
                ],
                const SizedBox(height: 20),
              ]),
            ),
          ),

          // ── Buttons ─────────────────────────────────────────────────────
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
            child: Row(children: [
              Expanded(
                child: ElevatedButton(
                  onPressed: () => Navigator.pop(context, false),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFFE53935),
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12)),
                    elevation: 0,
                  ),
                  child: Text(AppLocalizations.of(context).noCancel,
                      style: TextStyle(fontWeight: FontWeight.w600)),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: ElevatedButton(
                  onPressed: () => Navigator.pop(context, true),
                  style: AppTheme.confirmButtonStyle(background: const Color(0xFF1976D2)),
                  child: Text(AppLocalizations.of(context).yesSendNow),
                ),
              ),
            ]),
          ),
        ],
      ),
    );
  }
}

// ── Moving booking confirmation dialog ───────────────────────────────────────

class _MovingConfirmDialog extends StatelessWidget {
  final String  from;
  final String  to;
  final int     floorPickup;
  final int     floorDropoff;
  final bool    hasElevator;
  final int     requiresHelpers;
  final bool    heavyItems;
  final String  serviceOption;
  final String  paymentMethod;
  final MovingEstimateModel? estimate;
  final DateTime? scheduledAt;
  final String? notes;

  const _MovingConfirmDialog({
    required this.from,
    required this.to,
    required this.floorPickup,
    required this.floorDropoff,
    required this.hasElevator,
    required this.requiresHelpers,
    required this.heavyItems,
    required this.serviceOption,
    required this.paymentMethod,
    required this.estimate,
    this.scheduledAt,
    this.notes,
  });

  @override
  Widget build(BuildContext context) {
    final String payLabel = {
      'cash': AppLocalizations.of(context).cash,
      'wallet': AppLocalizations.of(context).wallet,
      'aba': AppLocalizations.of(context).abaPay,
      'acleda': AppLocalizations.of(context).acleda,
    }[paymentMethod] ?? paymentMethod;

    return Dialog(
      backgroundColor: context.appSurface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      insetPadding: EdgeInsets.symmetric(horizontal: 20, vertical: 40),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // ── Header ──────────────────────────────────────────────────────
          Container(
            width: double.infinity,
            padding: EdgeInsets.symmetric(vertical: 18),
            decoration: BoxDecoration(
              color: Color(0xFF00C853),
              borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
            ),
            child: Column(children: [
              Icon(Icons.local_shipping_outlined, color: Colors.white, size: 32),
              SizedBox(height: 6),
              Text(AppLocalizations.of(context).confirmMovingBooking,
                  style: TextStyle(
                      color: Colors.white,
                      fontSize: 16,
                      fontWeight: FontWeight.w800)),
            ]),
          ),

          // ── Body ────────────────────────────────────────────────────────
          Padding(
            padding: EdgeInsets.fromLTRB(20, 16, 20, 0),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [

              // Addresses
              _ConfirmRow(
                icon: Icons.location_on_outlined,
                iconColor: Color(0xFF00C853),
                label: AppLocalizations.of(context).from,
                value: from,
              ),
              SizedBox(height: 8),
              _ConfirmRow(
                icon: Icons.location_on,
                iconColor: AppTheme.danger,
                label: AppLocalizations.of(context).to,
                value: to,
              ),

              Divider(height: 20, color: context.appCardBg),

              // Building & helpers
              _ConfirmRow(
                icon: Icons.apartment_outlined,
                label: AppLocalizations.of(context).floors,
                value: AppLocalizations.of(context).floorsPickupDropoff(floorPickup, floorDropoff),
              ),
              const SizedBox(height: 6),
              _ConfirmRow(
                icon: hasElevator
                    ? Icons.elevator_outlined
                    : Icons.stairs_outlined,
                label: AppLocalizations.of(context).elevator,
                value: hasElevator ? AppLocalizations.of(context).yes : AppLocalizations.of(context).noStairsCarry,
              ),
              const SizedBox(height: 6),
              _ConfirmRow(
                icon: Icons.people_outline,
                label: AppLocalizations.of(context).helpers,
                value: AppLocalizations.of(context).drvHelpers(requiresHelpers,
                    heavyItems ? AppLocalizations.of(context).drvHeavyCarry : AppLocalizations.of(context).drvNormalCarry),
              ),
              const SizedBox(height: 6),
              _ConfirmRow(
                icon: Icons.flash_on_outlined,
                label: AppLocalizations.of(context).service,
                value: serviceOption == 'express' ? AppLocalizations.of(context).express : AppLocalizations.of(context).normal,
              ),
              const SizedBox(height: 6),
              _ConfirmRow(
                icon: Icons.payment_outlined,
                label: AppLocalizations.of(context).payment,
                value: payLabel,
              ),
              if (scheduledAt != null) ...[
                const SizedBox(height: 6),
                _ConfirmRow(
                  icon: Icons.schedule_outlined,
                  iconColor: AppTheme.warning,
                  label: AppLocalizations.of(context).scheduled,
                  value: '${scheduledAt!.day}/${scheduledAt!.month}/${scheduledAt!.year}'
                      '  ${scheduledAt!.hour.toString().padLeft(2,'0')}:'
                      '${scheduledAt!.minute.toString().padLeft(2,'0')}',
                ),
              ],
              if (notes != null && notes!.isNotEmpty) ...[
                SizedBox(height: 6),
                _ConfirmRow(
                  icon: Icons.notes_outlined,
                  label: AppLocalizations.of(context).notes,
                  value: notes!,
                ),
              ],

              // Fare
              if (estimate != null) ...[
                Divider(height: 20, color: context.appCardBg),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(AppLocalizations.of(context).estimatedFare,
                        style: TextStyle(
                            color: context.appTextSecondary, fontSize: 13)),
                    Text(AppTheme.khr(estimate!.total),
                        style: const TextStyle(
                            color: AppTheme.accent,
                            fontSize: 20,
                            fontWeight: FontWeight.w800)),
                  ],
                ),
              ],

              const SizedBox(height: 20),
            ]),
          ),

          // ── Buttons ─────────────────────────────────────────────────────
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
            child: Row(children: [
              Expanded(
                child: ElevatedButton(
                  onPressed: () => Navigator.pop(context, false),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFFE53935),
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12)),
                    elevation: 0,
                  ),
                  child: Text(AppLocalizations.of(context).noCancel,
                      style: TextStyle(fontWeight: FontWeight.w600)),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: ElevatedButton(
                  onPressed: () => Navigator.pop(context, true),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF1976D2),
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12)),
                    elevation: 0,
                  ),
                  child: Text(AppLocalizations.of(context).yesBookNow,
                      style: const TextStyle(fontWeight: FontWeight.w800)),
                ),
              ),
            ]),
          ),
        ],
      ),
    );
  }
}

class _ConfirmRow extends StatelessWidget {
  final IconData icon;
  final Color    iconColor;
  final String   label;
  final String   value;

  const _ConfirmRow({
    required this.icon,
    required this.label,
    required this.value,
    this.iconColor = AppTheme.textSecondary,
  });

  @override
  Widget build(BuildContext context) {
    return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Icon(icon, color: iconColor, size: 16),
      SizedBox(width: 8),
      SizedBox(
        width: 68,
        child: Text('$label:',
            style: TextStyle(
                color: context.appTextSecondary, fontSize: 12)),
      ),
      Expanded(
        child: Text(value,
            style: TextStyle(
                color: context.appTextPrimary,
                fontSize: 13,
                fontWeight: FontWeight.w600)),
      ),
    ]);
  }
}

// ── Reusable text field ───────────────────────────────────────────────────────

class _Field extends StatelessWidget {
  final String hint;
  final IconData icon;
  final TextEditingController controller;
  final TextInputType keyboardType;
  final List<TextInputFormatter>? inputFormatters;

  const _Field({
    required this.hint,
    required this.icon,
    required this.controller,
    this.keyboardType = TextInputType.text,
    this.inputFormatters,
  });

  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: controller,
      keyboardType: keyboardType,
      inputFormatters: inputFormatters,
      style: TextStyle(color: context.appTextPrimary),
      decoration: InputDecoration(
        hintText: hint,
        hintStyle: TextStyle(color: context.appTextSecondary),
        prefixIcon: Icon(icon, color: context.appTextSecondary, size: 20),
        filled: true,
        fillColor: context.appSurface,
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: const BorderSide(color: AppTheme.accent, width: 1.5),
        ),
      ),
    );
  }
}

