import 'dart:async';

import 'package:flutter/material.dart';

import '../../l10n/app_localizations.dart';
import '../../models/delivery_model.dart';
import '../../models/user_model.dart';
import '../../services/api_service.dart';
import '../../services/realtime_service.dart';
import '../../theme/app_theme.dart';
import '../passenger/charging_stations.dart';
import '../passenger/notifications_screen.dart';
import '../passenger/settings_screen.dart';
import '../passenger/wallet_screen.dart';
import '../shared/chat_screen.dart';
import 'driver_delivery_active_screen.dart';
import 'driver_history_screen.dart';
import 'driver_withdrawal_screen.dart';
import 'package_scan_screen.dart';
import 'verify_payment_sheet.dart';

/// Home for ROTEH staff drivers (salary, Partner packages only, assigned by
/// admin — no online/offline, no deposit). Tabs: Home · Packages ·
/// [Receive job = scan] · Wallet · Account.
class StaffHomeScreen extends StatefulWidget {
  /// The driver profile / account page (owned by DriverHomeScreen).
  final Widget profile;
  const StaffHomeScreen({super.key, required this.profile});

  @override
  State<StaffHomeScreen> createState() => _StaffHomeScreenState();
}

class _StaffHomeScreenState extends State<StaffHomeScreen> {
  int _tab = 0;
  int _packagesTab = 0;

  UserModel? _user;
  Map<String, dynamic>? _today;
  DateTime _statsDate = DateTime.now();
  List<Map<String, dynamic>> _active = const [];
  List<Map<String, dynamic>> _done = const [];
  bool _loading = true;
  bool _scanning = false;

  RealtimeSubscription? _sub;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _load();
    _timer = Timer.periodic(const Duration(seconds: 60), (_) => _load());
    ApiService.getUserId().then((id) {
      if (!mounted || id == null) return;
      _sub = RealtimeService.instance.subscribe('driver.$id', (event, _) {
        if (event == 'staff.assigned' || event == 'staff.unassigned') _load();
      });
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    _sub?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final r = await Future.wait([
        ApiService.getMe(),
        ApiService.getStaffToday(date: _statsDate),
        ApiService.getStaffPackages(),
      ]);
      if (!mounted) return;
      final pk = r[2] as ({List<Map<String, dynamic>> active, List<Map<String, dynamic>> done});
      setState(() {
        _user = r[0] as UserModel;
        _today = r[1] as Map<String, dynamic>;
        _active = pk.active;
        _done = pk.done;
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  int _n(String k) => (_today?[k] as num?)?.toInt() ?? 0;

  // ── Actions ────────────────────────────────────────────────────────────────

  void _snack(String msg, {Color color = AppTheme.success, SnackBarAction? action}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(msg), backgroundColor: color, behavior: SnackBarBehavior.floating, action: action));
  }

  String _code(dynamic id) => 'PKG-${(id ?? 0).toString().padLeft(6, '0')}';

  /// Receive job: scan a package QR — pickup at the shop, or handover
  /// (→ verify payment) at the receiver. Works for several packages in a row.
  Future<void> _scan() async {
    if (_scanning) return;
    final l = AppLocalizations.of(context);
    setState(() => _scanning = true);
    try {
      final code = await Navigator.push<String>(context,
          MaterialPageRoute(builder: (_) => PackageScanScreen(title: l.stfNavScan), fullscreenDialog: true));
      if (code == null || !mounted) return;
      final r = await ApiService.scanDeliveryQr(code);
      final d = r['delivery'] as Map? ?? const {};
      final id = (d['id'] as num?)?.toInt();
      if (!mounted) return;

      if (r['action'] == 'pickup_confirmed') {
        // Pickup leg → bring to the office; delivery leg → out to the customer.
        _snack(r['leg'] == 'delivery' ? l.stfOutForDelivery(_code(id)) : l.stfPickedUp(_code(id)),
            action: SnackBarAction(label: l.stfScanNext, textColor: Colors.white, onPressed: _scan));
      } else if (r['action'] == 'office_received') {
        _snack(l.stfAtOfficeMsg(_code(id)), action: SnackBarAction(label: l.stfScanNext, textColor: Colors.white, onPressed: _scan));
      } else if (r['action'] == 'verify_payment' && id != null) {
        final res = await VerifyPaymentSheet.show(context,
            deliveryId: id,
            expectedKhr: (r['expected_khr'] as num?)?.toInt() ?? 0,
            khrPerUsd: (r['khr_per_usd'] as num?)?.toInt() ?? 4100);
        if (res != null) _snack(l.stfDeliveredMsg(_code(id)));
      } else {
        _snack(r['message']?.toString() ?? '', color: AppTheme.confirmBlue);
      }
    } on ApiException catch (e) {
      _snack(e.message, color: AppTheme.danger);
    } catch (_) {
      _snack(l.connectionErrorRetry, color: AppTheme.danger);
    } finally {
      if (mounted) setState(() => _scanning = false);
      _load();
    }
  }

  Future<void> _openPackage(Map<String, dynamic> json) async {
    await Navigator.push(context, MaterialPageRoute(
      builder: (_) => DriverDeliveryActiveScreen(
        delivery: DeliveryModel.fromJson(json),
        driverIdStr: _user?.id.toString() ?? 'unknown',
      ),
    ));
    _load();
  }

  void _openPackages(int tab) => setState(() { _packagesTab = tab; _tab = 1; });

  void _push(Widget w) => Navigator.push(context, MaterialPageRoute(builder: (_) => w));

  /// Map & route: the next package to deliver (or to pick up) with navigation.
  void _openMap() {
    final next = _active.where((p) => !const ['accepted', 'assigned'].contains(p['status'])).firstOrNull ?? _active.firstOrNull;
    if (next == null) {
      _snack(AppLocalizations.of(context).stfNoActive, color: AppTheme.confirmBlue);
      return;
    }
    _openPackage(next);
  }

  void _showRating() {
    final l = AppLocalizations.of(context);
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: context.appSurface,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(22))),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text(l.stfRatingTitle, style: TextStyle(color: ctx.appTextPrimary, fontSize: 16, fontWeight: FontWeight.w600)),
            const SizedBox(height: 12),
            Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              const Icon(Icons.star_rounded, color: AppTheme.gold, size: 40),
              const SizedBox(width: 6),
              Text((_user?.rating ?? 5).toStringAsFixed(2),
                  style: TextStyle(color: ctx.appTextPrimary, fontSize: 32, fontWeight: FontWeight.w800)),
            ]),
            const SizedBox(height: 4),
            Text(l.drvTripsCount(_user?.totalTrips ?? 0), style: TextStyle(color: ctx.appTextSecondary)),
          ]),
        ),
      ),
    );
  }

  Future<void> _pickStatsDate() async {
    final now = DateTime.now();
    final d = await showDatePicker(context: context, initialDate: _statsDate, firstDate: DateTime(now.year - 1), lastDate: now);
    if (d == null || !mounted) return;
    setState(() => _statsDate = d);
    _load();
  }

  // ── Build ──────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final pages = [
      _home(l),
      _StaffPackagesPage(
        key: ValueKey(_packagesTab),
        initialTab: _packagesTab,
        active: _active,
        done: _done,
        onOpen: _openPackage,
        onRefresh: _load,
      ),
      const WalletScreen(),
      widget.profile,
    ];

    return Scaffold(
      backgroundColor: context.appBackground,
      body: pages[_tab],
      bottomNavigationBar: Container(
        decoration: BoxDecoration(
          color: context.appSurface,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
          boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.08), blurRadius: 20, offset: const Offset(0, -4))],
        ),
        child: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(6, 8, 6, 8),
            child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
              _nav(Icons.home_rounded, l.stfNavHome, 0),
              _nav(Icons.assignment_outlined, l.stfNavPackages, 1, badge: _active.length),
              Expanded(child: _centerButton(l)),
              _nav(Icons.account_balance_wallet_outlined, l.stfNavWallet, 2),
              _nav(Icons.person_outline_rounded, l.stfNavAccount, 3),
            ]),
          ),
        ),
      ),
    );
  }

  Widget _nav(IconData icon, String label, int index, {int badge = 0}) {
    final on = _tab == index;
    final color = on ? AppTheme.accent : context.appTextSecondary;
    return Expanded(
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () => setState(() => _tab = index),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Badge(
              isLabelVisible: badge > 0,
              label: Text('$badge'),
              backgroundColor: AppTheme.danger,
              child: Icon(icon, color: color, size: 28),
            ),
            const SizedBox(height: 4),
            Text(label, maxLines: 1, overflow: TextOverflow.ellipsis,
                style: TextStyle(color: color, fontSize: 12, fontWeight: on ? FontWeight.w600 : FontWeight.w400)),
            const SizedBox(height: 3),
            Container(width: 22, height: 3,
                decoration: BoxDecoration(color: on ? AppTheme.accent : Colors.transparent, borderRadius: BorderRadius.circular(2))),
          ]),
        ),
      ),
    );
  }

  Widget _centerButton(AppLocalizations l) => GestureDetector(
        onTap: _scan,
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Transform.translate(
            offset: const Offset(0, -14),
            child: Container(
              width: 66, height: 66,
              decoration: BoxDecoration(
                color: AppTheme.accent,
                shape: BoxShape.circle,
                border: Border.all(color: context.appSurface, width: 4),
                boxShadow: [BoxShadow(color: AppTheme.accent.withValues(alpha: 0.4), blurRadius: 14, offset: const Offset(0, 5))],
              ),
              padding: const EdgeInsets.all(10),
              child: _scanning
                  ? const CircularProgressIndicator(color: Colors.white, strokeWidth: 2.5)
                  : Image.asset('assets/ride.png', color: Colors.white,
                      errorBuilder: (_, __, ___) => const Icon(Icons.qr_code_scanner_rounded, color: Colors.white, size: 30)),
            ),
          ),
          Transform.translate(
            offset: const Offset(0, -10),
            child: Text(l.stfNavScan, maxLines: 1, overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: AppTheme.accent, fontSize: 12, fontWeight: FontWeight.w600)),
          ),
        ]),
      );

  Widget _home(AppLocalizations l) {
    return RefreshIndicator(
      color: AppTheme.accent,
      onRefresh: _load,
      child: ListView(
        padding: EdgeInsets.zero,
        physics: const AlwaysScrollableScrollPhysics(),
        children: [
          Stack(children: [
            _header(l),
            Padding(padding: const EdgeInsets.fromLTRB(16, 150, 16, 0), child: _staffCard(l)),
          ]),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 20, 16, 24),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              _sectionTitle(l.stfQuickActions, action: l.seeAll, onAction: () => _openPackages(0)),
              const SizedBox(height: 10),
              Row(children: [
                _quick(Icons.add_box_rounded, l.stfNewPackages, const [Color(0xFFDCF7E8), Color(0xFFB8EBCD)], AppTheme.accent,
                    () => _openPackages(0), badge: _n('to_pick_up')),
                const SizedBox(width: 10),
                _quick(Icons.inventory_2_rounded, l.stfManagePackages, const [Color(0xFFDDEEFF), Color(0xFFBFDDFB)], AppTheme.confirmBlue,
                    () => _openPackages(1)),
                const SizedBox(width: 10),
                _quick(Icons.account_balance_wallet_rounded, l.stfWithdraw, const [Color(0xFFEDE4FF), Color(0xFFD9C8FF)], const Color(0xFF7C3AED),
                    () => _push(const DriverWithdrawalScreen())),
                const SizedBox(width: 10),
                _quick(Icons.qr_code_2_rounded, l.stfScanQr, const [Color(0xFFFFEEDC), Color(0xFFFFDAB5)], AppTheme.accentOrange, _scan),
              ]),
              const SizedBox(height: 22),
              Row(children: [
                Expanded(child: Text(l.stfTodayStats,
                    style: TextStyle(color: context.appTextPrimary, fontSize: 17, fontWeight: FontWeight.w700))),
                InkWell(
                  borderRadius: BorderRadius.circular(10),
                  onTap: _pickStatsDate,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      Icon(Icons.calendar_month_outlined, size: 18, color: context.appTextSecondary),
                      const SizedBox(width: 6),
                      Text('${_statsDate.day}/${_statsDate.month}/${_statsDate.year}',
                          style: TextStyle(color: context.appTextSecondary, fontSize: 13.5)),
                      Icon(Icons.keyboard_arrow_down_rounded, color: context.appTextSecondary),
                    ]),
                  ),
                ),
              ]),
              const SizedBox(height: 10),
              Row(children: [
                _statTile(Icons.check_circle_rounded, '${_n('assigned')}', l.stfReceived, AppTheme.success, const Color(0xFFE6F7EE)),
                const SizedBox(width: 10),
                _statTile(Icons.cancel_rounded, '${_n('failed')}', l.stfUnsuccessful, AppTheme.accentOrange, const Color(0xFFFFEEE3)),
              ]),
              const SizedBox(height: 10),
              Row(children: [
                _statTile(Icons.schedule_rounded, '${(_n('work_minutes') / 60).toStringAsFixed(1)}h', l.stfWorkHours,
                    const Color(0xFF7C3AED), const Color(0xFFF0E9FF)),
                const SizedBox(width: 10),
                _statTile(Icons.verified_rounded,
                    _today?['success_rate'] == null ? '—' : '${_n('success_rate')}%', l.stfSuccessRate,
                    AppTheme.confirmBlue, const Color(0xFFE3F1FF)),
              ]),
              const SizedBox(height: 22),
              _sectionTitle(l.stfOtherServices),
              const SizedBox(height: 10),
              GridView.count(
                crossAxisCount: 4,
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                mainAxisSpacing: 10,
                crossAxisSpacing: 10,
                childAspectRatio: 1.15,
                children: [
                  _service(Icons.location_on_rounded, l.stfMapRoute, AppTheme.accent, _openMap),
                  _service(Icons.local_gas_station_rounded, l.stfFuel, AppTheme.accentOrange,
                      () => _push(const ChargingStationsScreen(isDriver: true))),
                  _service(Icons.bar_chart_rounded, l.stfReports, const Color(0xFF7C3AED), () => _push(const DriverHistoryScreen())),
                  _service(Icons.star_rounded, l.stfRating, AppTheme.gold, _showRating),
                  _service(Icons.headset_mic_rounded, l.stfHelp, AppTheme.confirmBlue, () => _push(const ChatScreen(isDriver: true))),
                  _service(Icons.settings_rounded, l.stfSettings, const Color(0xFF475569), () => _push(const SettingsScreen())),
                ],
              ),
              const SizedBox(height: 22),
              _sectionTitle(l.stfRecent, action: l.seeAll, onAction: () => _openPackages(3)),
              const SizedBox(height: 8),
              if (_done.isEmpty)
                _card(Row(children: [
                  Icon(Icons.history_rounded, color: context.appTextSecondary),
                  const SizedBox(width: 10),
                  Expanded(child: Text(_loading ? '…' : l.stfNoRecent,
                      style: TextStyle(color: context.appTextSecondary, fontSize: 13))),
                ]))
              else
                for (final p in _done.take(5))
                  Padding(padding: const EdgeInsets.only(bottom: 8), child: _StaffPackageTile(p: p, onTap: null)),
            ]),
          ),
        ],
      ),
    );
  }

  Widget _header(AppLocalizations l) {
    final name = _user?.name ?? '';
    final initials = name.trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).take(2).map((w) => w.characters.first.toUpperCase()).join();
    return Container(
      height: 230,
      decoration: const BoxDecoration(
        gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter,
            colors: [Color(0xFF0EA55A), Color(0xFF2FC274), Color(0xFFE8F8EF)], stops: [0, 0.55, 1]),
      ),
      child: Stack(children: [
        // City skyline silhouette.
        Positioned(
          right: 70, top: 70,
          child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
            for (final (icon, size) in const [(Icons.park_rounded, 34.0), (Icons.location_city_rounded, 54.0),
                (Icons.temple_buddhist_rounded, 66.0), (Icons.apartment_rounded, 48.0), (Icons.park_rounded, 30.0)])
              Icon(icon, size: size, color: Colors.white.withValues(alpha: 0.22)),
          ]),
        ),
        SafeArea(
          bottom: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
            child: Row(children: [
              Container(
                width: 60, height: 60,
                decoration: BoxDecoration(shape: BoxShape.circle, color: const Color(0xFF0B8F4D),
                    border: Border.all(color: Colors.white, width: 3)),
                alignment: Alignment.center,
                child: Text(initials.isEmpty ? '?' : initials,
                    style: const TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.w700)),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(name.isEmpty ? '${l.hello}!' : l.drvGreeting(name), maxLines: 1, overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w600)),
                  const SizedBox(height: 2),
                  Row(children: [
                    const Icon(Icons.star_rounded, color: AppTheme.gold, size: 18),
                    const SizedBox(width: 3),
                    Text((_user?.rating ?? 5).toStringAsFixed(2),
                        style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600, fontSize: 13.5)),
                    Flexible(child: Text(' (${l.drvTripsCount(_user?.totalTrips ?? 0)})', maxLines: 1, overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: Colors.white.withValues(alpha: 0.9), fontSize: 13))),
                  ]),
                ]),
              ),
              _headerButton(Icons.chat_bubble_outline_rounded, () => _push(const ChatScreen(isDriver: true))),
              const SizedBox(width: 10),
              _headerButton(Icons.notifications_none_rounded, () => _push(const NotificationsScreen())),
            ]),
          ),
        ),
      ]),
    );
  }

  Widget _headerButton(IconData icon, VoidCallback onTap) => Material(
        color: Colors.white.withValues(alpha: 0.18),
        shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14), side: BorderSide(color: Colors.white.withValues(alpha: 0.55))),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: onTap,
          child: SizedBox(width: 48, height: 48, child: Icon(icon, color: Colors.white, size: 24)),
        ),
      );

  Widget _staffCard(AppLocalizations l) {
    Widget stat(IconData icon, String label, String value, Color color) => Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Icon(icon, size: 20, color: context.appTextSecondary),
              const SizedBox(width: 4),
              Expanded(child: Text(label, maxLines: 2, overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: context.appTextSecondary, fontSize: 10.5, height: 1.2))),
            ]),
            const SizedBox(height: 6),
            Center(
              child: FittedBox(fit: BoxFit.scaleDown,
                  child: Text(value, style: TextStyle(color: color, fontSize: 20, fontWeight: FontWeight.w700))),
            ),
          ]),
        );
    Widget divider() => Container(width: 1, height: 52, margin: const EdgeInsets.symmetric(horizontal: 6), color: context.appCardBg);

    return Container(
      decoration: BoxDecoration(
        color: context.appSurface,
        borderRadius: BorderRadius.circular(24),
        boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.08), blurRadius: 18, offset: const Offset(0, 6))],
      ),
      child: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 14, 14, 10),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Container(
              width: 84, height: 84,
              decoration: const BoxDecoration(color: Color(0xFFE8F8EF), shape: BoxShape.circle),
              padding: const EdgeInsets.all(12),
              child: Image.asset('assets/ride.png',
                  errorBuilder: (_, __, ___) => const Icon(Icons.electric_rickshaw, color: AppTheme.accent, size: 40)),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Expanded(child: Text(l.drvStaffTitle,
                      style: TextStyle(color: context.appTextPrimary, fontSize: 15, fontWeight: FontWeight.w700))),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(color: const Color(0xFFE6F7EE), borderRadius: BorderRadius.circular(20),
                        border: Border.all(color: AppTheme.success.withValues(alpha: 0.5))),
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      Text(l.stfActive, style: const TextStyle(color: AppTheme.success, fontSize: 12, fontWeight: FontWeight.w700)),
                      const SizedBox(width: 3),
                      const Icon(Icons.check_rounded, color: AppTheme.success, size: 15),
                    ]),
                  ),
                ]),
                const SizedBox(height: 4),
                Text(l.drvStaffSub, maxLines: 3,
                    style: TextStyle(color: context.appTextSecondary, fontSize: 12, height: 1.4)),
              ]),
            ),
          ]),
        ),
        Divider(height: 1, color: context.appCardBg, indent: 14, endIndent: 14),
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
          child: Row(children: [
            stat(Icons.local_shipping_outlined, l.stfNewPackages, '${_n('to_pick_up')}', AppTheme.accent),
            divider(),
            stat(Icons.inventory_2_outlined, l.stfOnTheWay, '${_n('on_the_way')}', context.appTextPrimary),
            divider(),
            stat(Icons.check_circle_outline_rounded, l.stfCompleted, '${_n('completed')}', context.appTextPrimary),
            divider(),
            stat(Icons.payments_outlined, l.stfCashToday, AppTheme.khr(_n('cash_khr')), AppTheme.accent),
          ]),
        ),
        Divider(height: 1, color: context.appCardBg, indent: 14, endIndent: 14),
        InkWell(
          borderRadius: const BorderRadius.vertical(bottom: Radius.circular(24)),
          onTap: () => setState(() => _tab = 2),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 12, 16),
            child: Row(children: [
              Icon(Icons.account_balance_wallet_outlined, color: context.appTextSecondary),
              const SizedBox(width: 10),
              Text('${l.stfBalance}: ', style: TextStyle(color: context.appTextSecondary, fontSize: 14)),
              Text(AppTheme.khr(_n('wallet_balance')),
                  style: TextStyle(color: context.appTextPrimary, fontSize: 15, fontWeight: FontWeight.w700)),
              const Spacer(),
              Icon(Icons.chevron_right_rounded, color: context.appTextSecondary),
            ]),
          ),
        ),
      ]),
    );
  }

  Widget _sectionTitle(String title, {String? action, VoidCallback? onAction}) => Row(children: [
        Expanded(child: Text(title, style: TextStyle(color: context.appTextPrimary, fontSize: 17, fontWeight: FontWeight.w700))),
        if (action != null)
          TextButton(
            onPressed: onAction,
            style: TextButton.styleFrom(foregroundColor: AppTheme.accent, padding: EdgeInsets.zero),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Text(action, style: const TextStyle(fontWeight: FontWeight.w500)),
              const Icon(Icons.chevron_right_rounded, size: 20),
            ]),
          ),
      ]);

  Widget _quick(IconData icon, String label, List<Color> bg, Color fg, VoidCallback onTap, {int badge = 0}) => Expanded(
        child: GestureDetector(
          onTap: onTap,
          child: Container(
            height: 100,
            decoration: BoxDecoration(
              gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: bg),
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: fg.withValues(alpha: 0.18)),
            ),
            child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
              Badge(
                isLabelVisible: badge > 0,
                label: Text('$badge'),
                backgroundColor: AppTheme.danger,
                child: Icon(icon, color: fg, size: 34),
              ),
              const SizedBox(height: 8),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: Text(label, maxLines: 2, textAlign: TextAlign.center, overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: context.appTextPrimary, fontSize: 12, fontWeight: FontWeight.w500, height: 1.2)),
              ),
            ]),
          ),
        ),
      );

  Widget _statTile(IconData icon, String value, String label, Color color, Color bg) => Expanded(
        child: Container(
          height: 82,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          decoration: BoxDecoration(
            gradient: LinearGradient(colors: [bg, bg.withValues(alpha: 0.55)]),
            borderRadius: BorderRadius.circular(18),
          ),
          child: Row(children: [
            Icon(icon, color: color, size: 40),
            const SizedBox(width: 12),
            Expanded(
              child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(value, style: TextStyle(color: color, fontSize: 22, fontWeight: FontWeight.w700)),
                Text(label, maxLines: 1, overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: context.appTextSecondary, fontSize: 12.5)),
              ]),
            ),
          ]),
        ),
      );

  Widget _service(IconData icon, String label, Color color, VoidCallback onTap) => Material(
        color: context.appSurface,
        borderRadius: BorderRadius.circular(16),
        elevation: 0.5,
        shadowColor: Colors.black12,
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: onTap,
          child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
            Icon(icon, color: color, size: 28),
            const SizedBox(height: 6),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: context.appTextPrimary, fontSize: 11.5)),
            ),
          ]),
        ),
      );

  Widget _card(Widget child) => Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(color: context.appSurface, borderRadius: BorderRadius.circular(16)),
        child: child,
      );
}

/// Packages tab: To pick up · On the way · To bring back · Finished today.
class _StaffPackagesPage extends StatelessWidget {
  final int initialTab;
  final List<Map<String, dynamic>> active;
  final List<Map<String, dynamic>> done;
  final ValueChanged<Map<String, dynamic>> onOpen;
  final Future<void> Function() onRefresh;
  const _StaffPackagesPage({super.key, required this.initialTab, required this.active, required this.done,
      required this.onOpen, required this.onRefresh});

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final pickUp = active.where((p) => const ['accepted', 'assigned'].contains(p['status'])).toList();
    final back = active.where((p) => p['status'] == 'delivery_failed').toList();
    final onTheWay = active.where((p) => !pickUp.contains(p) && !back.contains(p)).toList();
    final lists = [pickUp, onTheWay, back, done];

    return DefaultTabController(
      length: 4,
      initialIndex: initialTab.clamp(0, 3),
      child: Scaffold(
        backgroundColor: context.appBackground,
        appBar: AppBar(
          automaticallyImplyLeading: false,
          title: Text(l.drvMyPackages),
          bottom: TabBar(
            isScrollable: true,
            labelColor: AppTheme.accent,
            indicatorColor: AppTheme.accent,
            unselectedLabelColor: context.appTextSecondary,
            tabs: [
              Tab(text: '${l.drvToPickUp} (${pickUp.length})'),
              Tab(text: '${l.drvOnTheWay} (${onTheWay.length})'),
              Tab(text: '${l.drvToReturn} (${back.length})'),
              Tab(text: '${l.drvFinishedToday} (${done.length})'),
            ],
          ),
        ),
        body: TabBarView(children: [
          for (var i = 0; i < 4; i++)
            RefreshIndicator(
              color: AppTheme.accent,
              onRefresh: onRefresh,
              child: lists[i].isEmpty
                  ? ListView(physics: const AlwaysScrollableScrollPhysics(), children: [
                      const SizedBox(height: 100),
                      Icon(Icons.inventory_2_outlined, size: 52, color: context.appTextSecondary.withValues(alpha: 0.5)),
                      const SizedBox(height: 10),
                      Text(l.drvNoPackagesAssigned, textAlign: TextAlign.center,
                          style: TextStyle(color: context.appTextSecondary)),
                    ])
                  : ListView.separated(
                      physics: const AlwaysScrollableScrollPhysics(),
                      padding: const EdgeInsets.all(16),
                      itemCount: lists[i].length,
                      separatorBuilder: (_, __) => const SizedBox(height: 8),
                      itemBuilder: (_, j) => _StaffPackageTile(p: lists[i][j], onTap: i == 3 ? null : () => onOpen(lists[i][j])),
                    ),
            ),
        ]),
      ),
    );
  }
}

class _StaffPackageTile extends StatelessWidget {
  final Map<String, dynamic> p;
  final VoidCallback? onTap;
  const _StaffPackageTile({required this.p, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final status = p['status']?.toString() ?? '';
    final leg = p['leg']?.toString();
    final atOffice = p['brought_to_office'] == true || status == 'at_office';
    final (label, color, icon) = atOffice ? (l.drvAtOffice, AppTheme.textSecondary, Icons.warehouse_rounded) : switch (status) {
      'accepted' || 'assigned' when leg == 'delivery' => (l.drvCollectAtOffice, AppTheme.warning, Icons.warehouse_rounded),
      'picked_up' when leg == 'pickup'                => (l.drvBringToOffice, AppTheme.confirmBlue, Icons.local_shipping_rounded),
      'accepted' || 'assigned'   => (l.drvToPickUp, AppTheme.warning, Icons.storefront_rounded),
      'delivery_failed'          => (l.drvToReturn, AppTheme.danger, Icons.assignment_return_rounded),
      'returned' || 'at_roteh'   => (l.drvAtRoteh, AppTheme.textSecondary, Icons.warehouse_rounded),
      'completed' || 'delivered' => (l.delivered, AppTheme.success, Icons.check_circle_rounded),
      _                          => (l.drvOnTheWay, AppTheme.accentOrange, Icons.local_shipping_rounded),
    };
    final pickUp = status == 'accepted' || status == 'assigned';
    final cod = (num.tryParse('${p['package_amount'] ?? 0}') ?? 0).round();
    return Material(
      color: context.appSurface,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(children: [
            Container(
              width: 42, height: 42,
              decoration: BoxDecoration(color: color.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(12)),
              child: Icon(icon, color: color, size: 22),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Text('PKG-${(p['id'] ?? 0).toString().padLeft(6, '0')}',
                      style: TextStyle(color: context.appTextPrimary, fontWeight: FontWeight.w600, fontSize: 13)),
                  const SizedBox(width: 6),
                  Flexible(child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: color, fontSize: 11.5, fontWeight: FontWeight.w600))),
                ]),
                const SizedBox(height: 2),
                Text(
                  // Where to go next for this leg (shop / office / customer).
                  atOffice
                      ? '${p['recipient_name'] ?? ''} · ${p['dropoff_address'] ?? ''}'
                      : pickUp
                          ? (leg == 'delivery'
                              ? (p['collect_from']?['address'] ?? '').toString()
                              : '${p['shop_name'] ?? p['sender_name'] ?? ''} · ${p['pickup_address'] ?? ''}')
                          : leg == 'pickup'
                              ? (p['destination']?['address'] ?? '').toString()
                              : '${p['recipient_name'] ?? ''} · ${p['dropoff_address'] ?? ''}',
                  maxLines: 1, overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: context.appTextSecondary, fontSize: 12),
                ),
              ]),
            ),
            if (cod > 0)
              Text(AppTheme.khr(cod), style: TextStyle(color: context.appTextPrimary, fontSize: 12.5, fontWeight: FontWeight.w600)),
            if (onTap != null) Icon(Icons.chevron_right_rounded, color: context.appTextSecondary),
          ]),
        ),
      ),
    );
  }
}
