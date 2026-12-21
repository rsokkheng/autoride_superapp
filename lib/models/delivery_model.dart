import 'user_model.dart';
import 'vehicle_model.dart';

class DeliveryModel {
  final int id;
  final int senderId;
  final int? driverId;
  final int? vehicleId;
  final String? senderName;
  final String? recipientName;
  final String? recipientPhone;
  final String? packageSize;
  final int?    packageAmount;
  /// Set for Partner packages — delivered by ROTEH staff drivers on a salary.
  final int?    partnerId;
  /// Partner packages via the office: 'pickup' (shop → office) or
  /// 'delivery' (office → customer); null for direct jobs.
  final String? leg;
  /// This driver's route for the leg (staff list payload): where to collect, where to go.
  final ({String address, double? lat, double? lng})? routeFrom;
  final ({String address, double? lat, double? lng})? routeTo;
  final String pickupAddress;
  final String dropoffAddress;
  final String? scheduledAt;
  final String status;
  final String? cancelledBy;        // sender | driver | admin
  final String? cancellationReason;
  final String packageDetails;
  final int fee;
  final String paymentBy;
  final String paymentMethod;
  final String paymentStatus; // unpaid | prepaid | awaiting_payment | paid
  final String? notes;
  final String createdAt;
  final String updatedAt;
  final UserModel? sender;
  final UserModel? driver;
  final VehicleModel? vehicle;
  final double? rating;
  final String? ratingComment;

  // ── Moving-specific fields ────────────────────────────────────────────────
  final String? serviceType;      // 'delivery' | 'moving'
  final int?    floorPickup;
  final int?    floorDropoff;
  final bool?   hasElevator;
  final bool?   needsStairsCarry;
  final bool?   heavyItems;
  final bool?   packingService;
  final int?    requiresHelpers;  // 1–4
  final String? helperType;       // 'normal' | 'heavy'
  // Coordinates
  final double? pickupLat;
  final double? pickupLng;
  final double? dropoffLat;
  final double? dropoffLng;
  // Vehicle type (delivery-specific)
  final String? vehicleType;      // 'motorbike' | 'small_car' | 'van' | 'truck'
  // Payment model (moving-specific)
  final String? paymentModel;     // 'customer' | 'partner' | 'split' | 'sponsored'
  final String? partnerCode;      // for 'partner' and 'split'
  final int?    splitPercent;     // customer's share 0–100, for 'split'

  // ── Driver payout ─────────────────────────────────────────────────────────
  // Only populated on driver-facing responses. All three are optional and the
  // backend may send any one of them, so `netDriverFee` derives from whichever
  // arrived rather than assuming a fixed commission rate.
  final int?    commissionAmount;   // platform's cut, in KHR
  final double? commissionPercent;  // platform's cut as a % of `fee`
  final int?    driverNetFee;       // fee minus commission, as settled server-side

  const DeliveryModel({
    required this.id,
    required this.senderId,
    this.driverId,
    this.vehicleId,
    this.senderName,
    this.recipientName,
    this.recipientPhone,
    this.packageSize,
    this.packageAmount,
    this.partnerId,
    this.leg,
    this.routeFrom,
    this.routeTo,
    required this.pickupAddress,
    required this.dropoffAddress,
    this.scheduledAt,
    required this.status,
    this.cancelledBy,
    this.cancellationReason,
    required this.packageDetails,
    required this.fee,
    this.paymentBy     = 'sender',
    this.paymentMethod = 'cash',
    this.paymentStatus = 'unpaid',
    this.notes,
    required this.createdAt,
    required this.updatedAt,
    this.sender,
    this.driver,
    this.vehicle,
    this.rating,
    this.ratingComment,
    this.pickupLat,
    this.pickupLng,
    this.dropoffLat,
    this.dropoffLng,
    // delivery vehicle
    this.vehicleType,
    // moving
    this.serviceType,
    this.floorPickup,
    this.floorDropoff,
    this.hasElevator,
    this.needsStairsCarry,
    this.heavyItems,
    this.packingService,
    this.requiresHelpers,
    this.helperType,
    this.paymentModel,
    this.partnerCode,
    this.splitPercent,
    // driver payout
    this.commissionAmount,
    this.commissionPercent,
    this.driverNetFee,
  });

  bool get isMoving => serviceType == 'moving';

  /// What the platform keeps out of [fee], in KHR. Null when the response
  /// carried no payout information at all — callers must not fall back to a
  /// hard-coded rate, since the commission is configured server-side.
  bool get isPartnerPackage => partnerId != null;
  bool get isPickupLeg   => leg == 'pickup';
  bool get isDeliveryLeg => leg == 'delivery';

  static ({String address, double? lat, double? lng})? _route(dynamic v) {
    if (v is! Map) return null;
    double? d(dynamic x) => x == null ? null : double.tryParse(x.toString());
    return (address: v['address']?.toString() ?? '', lat: d(v['lat']), lng: d(v['lng']));
  }

  /// Cash the driver collects from the receiver: COD, plus the delivery fee
  /// when the receiver pays it in cash.
  int get cashToCollect {
    final cod = packageAmount ?? 0;
    // Partner packages: the fee is charged to the Partner — receiver pays only the COD.
    if (isPartnerPackage) return cod;
    final fee = paymentBy == 'recipient' && paymentMethod == 'cash' ? this.fee : 0;
    return cod + fee;
  }

  int? get platformCommission {
    if (commissionAmount != null) return commissionAmount!.clamp(0, fee);
    if (driverNetFee != null)     return (fee - driverNetFee!).clamp(0, fee);
    if (commissionPercent != null) {
      return (fee * commissionPercent! / 100).round().clamp(0, fee);
    }
    return null;
  }

  /// What the driver actually keeps out of [fee], in KHR. Null when the
  /// response carried no payout information.
  int? get netDriverFee {
    if (driverNetFee != null) return driverNetFee!.clamp(0, fee);
    final cut = platformCommission;
    return cut == null ? null : (fee - cut).clamp(0, fee);
  }

  factory DeliveryModel.fromJson(Map<String, dynamic> json) {
    return DeliveryModel(
      id:             json['id'] as int,
      senderId:       json['sender_id'] as int,
      driverId:       json['driver_id'] as int?,
      vehicleId:      json['vehicle_id'] as int?,
      senderName:     json['sender_name'] as String?,
      recipientName:  json['recipient_name'] as String?,
      recipientPhone: json['recipient_phone'] as String?,
      packageSize:    json['package_size'] as String?,
      packageAmount:  json['package_amount'] != null ? _toInt(json['package_amount']) : (json['package_price'] != null ? _toInt(json['package_price']) : null),
      partnerId:      json['partner_id'] == null ? null : _toInt(json['partner_id']),
      leg:            json['leg']?.toString(),
      routeFrom:      _route(json['collect_from']),
      routeTo:        _route(json['destination']),
      pickupAddress:  json['pickup_address'] as String,
      dropoffAddress: json['dropoff_address'] as String,
      scheduledAt:    json['scheduled_at'] as String?,
      status:         json['status'] as String,
      cancelledBy:    json['cancelled_by']?.toString(),
      cancellationReason: (json['cancellation_reason']?.toString().trim().isEmpty ?? true)
          ? null : json['cancellation_reason'].toString().trim(),
      packageDetails: json['package_details'] as String? ?? '',
      fee:            _toInt(json['fee']),
      paymentBy:      json['payment_by']?.toString()     ?? 'sender',
      paymentMethod:  json['payment_method']?.toString() ?? 'cash',
      paymentStatus:  json['payment_status']?.toString() ?? 'unpaid',
      notes:          json['notes']?.toString(),
      createdAt:      json['created_at']?.toString() ?? '',
      updatedAt:      json['updated_at']?.toString() ?? '',
      sender: json['sender'] != null
          ? UserModel.fromJson(json['sender'] as Map<String, dynamic>)
          : null,
      driver: json['driver'] != null
          ? UserModel.fromJson(json['driver'] as Map<String, dynamic>)
          : null,
      vehicle: json['vehicle'] != null
          ? VehicleModel.fromJson(json['vehicle'] as Map<String, dynamic>)
          : null,
      rating:        json['rating'] == null ? null : (json['rating'] as num).toDouble(),
      ratingComment: json['rating_comment'] as String?,
      pickupLat:     json['pickup_lat']  == null ? null : (json['pickup_lat']  as num).toDouble(),
      pickupLng:     json['pickup_lng']  == null ? null : (json['pickup_lng']  as num).toDouble(),
      dropoffLat:    json['dropoff_lat'] == null ? null : (json['dropoff_lat'] as num).toDouble(),
      dropoffLng:    json['dropoff_lng'] == null ? null : (json['dropoff_lng'] as num).toDouble(),
      // delivery vehicle
      vehicleType:      json['vehicle_type'] as String?,
      // moving
      serviceType:      json['service_type'] as String?,
      floorPickup:      json['floor_pickup'] as int?,
      floorDropoff:     json['floor_dropoff'] as int?,
      hasElevator:      json['has_elevator'] == null ? null : _toBool(json['has_elevator']),
      needsStairsCarry: json['needs_stairs_carry'] == null ? null : _toBool(json['needs_stairs_carry']),
      heavyItems:       json['heavy_items'] == null ? null : _toBool(json['heavy_items']),
      packingService:   json['packing_service'] == null ? null : _toBool(json['packing_service']),
      requiresHelpers:  json['requires_helpers'] as int?,
      helperType:       json['helper_type'] as String?,
      paymentModel:     json['payment_model'] as String?,
      partnerCode:      json['partner_code'] as String?,
      splitPercent:     json['split_percent'] as int?,
      // driver payout — key naming varies across the delivery, moving and
      // driver-job endpoints, so accept every spelling the API has used.
      commissionAmount: _optInt(json['commission_amount'] ??
          json['commission'] ?? json['platform_fee']),
      commissionPercent: _optDouble(json['commission_percent'] ??
          json['commission_pct'] ?? json['commission_rate']),
      driverNetFee: _optInt(json['driver_net_fee'] ??
          json['net_fee'] ?? json['driver_earning'] ?? json['driver_amount']),
    );
  }

  static int? _optInt(dynamic v) => v == null ? null : _toInt(v);

  static double? _optDouble(dynamic v) => v == null
      ? null
      : v is num ? v.toDouble() : double.tryParse(v.toString());

  static int _toInt(dynamic v) =>
      v == null ? 0 : v is int ? v : (v is num ? v.round() : int.tryParse(v.toString()) ?? 0);

  static bool _toBool(dynamic v) =>
      v == true || v == 1 || v.toString() == 'true' || v.toString() == '1';

  bool get isRequested  => status == 'requested';
  bool get isAccepted   => status == 'accepted';
  // Everything between "accepted" and the final state, for both delivery
  // (picked_up, in_progress) and moving (arrived, loading, in_transit) jobs.
  bool get isInProgress => status == 'in_progress' ||
      status == 'picked_up' ||
      status == 'arrived' ||
      status == 'loading' ||
      status == 'in_transit';
  bool get isCompleted  => status == 'completed' || status == 'delivered';
  bool get isCancelled  => status == 'cancelled';
  bool get isPending    => status == 'pending';
  bool get isRated      => rating != null;
}

// ─── Nearby driver (for GET /deliveries/nearby-drivers) ──────────────────────

class NearbyDriverModel {
  final int id;
  final String name;
  final String phone;
  final double rating;
  final int totalRatings;
  final double distanceKm;
  final double score;
  final VehicleModel? vehicle;

  const NearbyDriverModel({
    required this.id,
    required this.name,
    required this.phone,
    required this.rating,
    required this.totalRatings,
    required this.distanceKm,
    required this.score,
    this.vehicle,
  });

  factory NearbyDriverModel.fromJson(Map<String, dynamic> json) {
    return NearbyDriverModel(
      id:           json['id'] as int,
      name:         json['name']?.toString() ?? '',
      phone:        json['phone']?.toString() ?? '',
      rating:       (json['rating'] as num?)?.toDouble() ?? 0.0,
      totalRatings: json['total_ratings'] as int? ?? 0,
      distanceKm:   (json['distance_km'] as num?)?.toDouble() ?? 0.0,
      score:        (json['score'] as num?)?.toDouble() ?? 0.0,
      vehicle: json['vehicle'] != null
          ? VehicleModel.fromJson(json['vehicle'] as Map<String, dynamic>)
          : null,
    );
  }
}

// ─── Estimate (for POST /deliveries/estimate) ─────────────────────────────────

class DeliveryEstimateModel {
  final int estimatedFee;
  final String currency;
  final int baseFee;
  final double distanceKm;
  final int perKmRate;
  final int surcharge;

  const DeliveryEstimateModel({
    required this.estimatedFee,
    required this.currency,
    required this.baseFee,
    required this.distanceKm,
    required this.perKmRate,
    required this.surcharge,
  });

  factory DeliveryEstimateModel.fromJson(Map<String, dynamic> json) {
    final data = (json['data'] as Map<String, dynamic>?) ?? json;
    final breakdown = data['breakdown'] as Map<String, dynamic>? ?? {};
    return DeliveryEstimateModel(
      estimatedFee: _toInt(data['estimated_fee']),
      currency:     data['currency']?.toString() ?? 'KHR',
      baseFee:      _toInt(breakdown['base_fee']),
      distanceKm:   (breakdown['distance_km'] as num?)?.toDouble() ?? 0.0,
      perKmRate:    _toInt(breakdown['per_km_rate']),
      surcharge:    _toInt(breakdown['surcharge']),
    );
  }

  static int _toInt(dynamic v) =>
      v == null ? 0 : v is int ? v : (v is num ? v.round() : int.tryParse(v.toString()) ?? 0);
}

// ─── Moving estimate (POST /movings/estimate) ────────────────────────────────

class MovingEstimateModel {
  final int total;
  final int baseFee;
  final int distanceFee;
  final int helperFee;
  final int floorFee;

  const MovingEstimateModel({
    required this.total,
    required this.baseFee,
    required this.distanceFee,
    required this.helperFee,
    required this.floorFee,
  });

  static int _i(dynamic v) =>
      v == null ? 0 : v is int ? v : (v is num ? v.round() : int.tryParse(v.toString()) ?? 0);

  factory MovingEstimateModel.fromJson(Map<String, dynamic> json) {
    final data = (json['data'] as Map<String, dynamic>?) ?? json;
    final fare = (data['fare'] as Map<String, dynamic>?) ?? {};
    return MovingEstimateModel(
      total:       _i(fare['total']),
      baseFee:     _i(fare['base_fee']),
      distanceFee: _i(fare['distance_fee']),
      helperFee:   _i(fare['helper_fee']),
      floorFee:    _i(fare['floor_fee']),
    );
  }
}

// ─── Tracking (for POST /deliveries/{id}/track) ───────────────────────────────

class DeliveryTrackingModel {
  final DeliveryModel delivery;
  final String status;
  final int etaMinutes;
  final int? driverId;
  final String? driverName;
  final String? driverPhone;

  const DeliveryTrackingModel({
    required this.delivery,
    required this.status,
    required this.etaMinutes,
    this.driverId,
    this.driverName,
    this.driverPhone,
  });

  factory DeliveryTrackingModel.fromJson(Map<String, dynamic> json) {
    final data     = (json['data'] as Map<String, dynamic>?) ?? json;
    final tracking = data['tracking'] as Map<String, dynamic>? ?? {};
    final driver   = tracking['driver'] as Map<String, dynamic>?;
    return DeliveryTrackingModel(
      delivery:    DeliveryModel.fromJson(data['delivery'] as Map<String, dynamic>),
      status:      tracking['status']?.toString() ?? '',
      etaMinutes:  _toInt(tracking['eta_minutes']),
      driverId:    driver == null ? null : _toInt(driver['id']),
      driverName:  driver?['name']?.toString(),
      driverPhone: driver?['phone']?.toString(),
    );
  }

  static int _toInt(dynamic v) =>
      v == null ? 0 : v is int ? v : (v is num ? v.round() : int.tryParse(v.toString()) ?? 0);
}
