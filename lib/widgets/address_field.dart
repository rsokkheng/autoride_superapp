import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:http/http.dart' as http;

import 'package:autoride_superapp/theme/app_theme.dart';
import '../l10n/app_localizations.dart';

// Android key is unrestricted for HTTP — safe to use on both platforms.
// The iOS key (in AppDelegate.swift) is SDK-only and cannot make HTTP calls.
const _kHttpApiKey = 'AIzaSyDdZwBODjZrztUHv-3aocywA8kpdULu5E8';

const _kDefaultCenter = LatLng(11.5564, 104.9282); // Phnom Penh

// Reject GPS positions outside Cambodia — prevents iOS simulator (SF) from
// hijacking the map when running outside the country.
bool _isInCambodia(LatLng p) =>
    p.latitude  >= 9.0  && p.latitude  <= 15.5 &&
    p.longitude >= 102.0 && p.longitude <= 108.0;

// ─────────────────────────────────────────────────────────────────────────────
// Public address field
// ─────────────────────────────────────────────────────────────────────────────

class AddressField extends StatefulWidget {
  final String hint;
  final IconData icon;
  final TextEditingController controller;

  /// Set to true when the field sits on a navy-blue (accent) background.
  /// All text, icons, and the field fill will switch to white-on-dark colours.
  final bool darkBackground;

  const AddressField({
    super.key,
    required this.hint,
    required this.icon,
    required this.controller,
    this.darkBackground = false,
  });

  @override
  State<AddressField> createState() => _AddressFieldState();
}

class _AddressFieldState extends State<AddressField> {
  Future<void> _open({required bool mapMode}) async {
    final result = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _PickerSheet(
        initial: widget.controller.text,
        startOnMap: mapMode,
      ),
    );
    if (result != null && result.isNotEmpty && mounted) {
      widget.controller.text = result;
    }
  }

  @override
  Widget build(BuildContext context) {
    final bool dark = widget.darkBackground;

    // Colours that flip based on background
    final Color textColor  = dark ? Colors.white : context.appTextPrimary;
    final Color hintColor  = dark ? Colors.white60 : context.appTextSecondary;
    final Color iconColor  = dark ? Colors.white70 : context.appTextSecondary;
    final Color mapIconColor = dark ? Colors.white : AppTheme.accent;
    final Color fillColor  = dark
        ? Colors.white.withValues(alpha: 0.12)  // translucent white on navy
        : context.appSurface;
    final Color focusBorderColor = dark ? Colors.white : AppTheme.accent;

    return TextField(
      controller: widget.controller,
      style: TextStyle(color: textColor),
      decoration: InputDecoration(
        hintText: widget.hint,
        hintStyle: TextStyle(color: hintColor),
        prefixIcon: Icon(widget.icon, color: iconColor, size: 20),
        suffixIcon: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            GestureDetector(
              onTap: () => _open(mapMode: false),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6),
                child: Icon(Icons.search, color: iconColor, size: 20),
              ),
            ),
            GestureDetector(
              onTap: () => _open(mapMode: true),
              child: Padding(
                padding: const EdgeInsets.only(left: 4, right: 12),
                child: Icon(Icons.map_outlined, color: mapIconColor, size: 20),
              ),
            ),
          ],
        ),
        filled: true,
        fillColor: fillColor,
        border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(14),
            borderSide: dark
                ? BorderSide(color: Colors.white.withValues(alpha: 0.25))
                : BorderSide.none),
        enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(14),
            borderSide: dark
                ? BorderSide(color: Colors.white.withValues(alpha: 0.25))
                : BorderSide.none),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: focusBorderColor, width: 1.5),
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Suggestion model
// ─────────────────────────────────────────────────────────────────────────────

class _Suggestion {
  final String placeId;
  final String mainText;
  final String secondaryText;
  const _Suggestion({
    required this.placeId,
    required this.mainText,
    required this.secondaryText,
  });
}

// ─────────────────────────────────────────────────────────────────────────────
// Picker sheet
// ─────────────────────────────────────────────────────────────────────────────

class _PickerSheet extends StatefulWidget {
  final String initial;
  final bool startOnMap;
  const _PickerSheet({required this.initial, required this.startOnMap});

  @override
  State<_PickerSheet> createState() => _PickerSheetState();
}

class _PickerSheetState extends State<_PickerSheet>
    with SingleTickerProviderStateMixin {
  late final TabController _tabs;

  // ── Search ────────────────────────────────────────────────────────────────
  late final TextEditingController _searchCtrl;
  Timer? _debounce;
  List<_Suggestion> _suggestions = [];
  bool _searching = false;
  String _searchError = '';

  // ── Map ───────────────────────────────────────────────────────────────────
  GoogleMapController? _mapCtrl;

  // Tracked separately from notifiers so onCameraMove never calls setState.
  LatLng _mapCenter = _kDefaultCenter;
  double _mapZoom   = 15;

  // Race-condition guard: each geocode call gets a token; if a newer call
  // starts before an older one finishes, the older result is silently dropped.
  int _geocodeToken = 0;

  // ── Notifiers (only the address card + button listen to these) ────────────
  //
  // _confirmedAddress: the most recent SUCCESSFULLY geocoded address.
  //   Button is enabled whenever this is non-empty — even while loading.
  //
  // _pendingAddress: address currently being fetched (shown in the card while
  //   the previous confirmed address stays on the button).
  //
  // _geocoding: true while an HTTP geocode request is in flight.
  final _confirmedAddress = ValueNotifier<String>('');
  final _geocoding        = ValueNotifier<bool>(false);

  @override
  void initState() {
    super.initState();
    _tabs = TabController(
        length: 2, vsync: this, initialIndex: widget.startOnMap ? 1 : 0);
    _searchCtrl = TextEditingController(text: widget.initial);
    if (widget.initial.isNotEmpty) _fetchSuggestions(widget.initial);
  }

  @override
  void dispose() {
    _tabs.dispose();
    _searchCtrl.dispose();
    _debounce?.cancel();
    _mapCtrl?.dispose();
    _confirmedAddress.dispose();
    _geocoding.dispose();
    super.dispose();
  }

  // ── Location ──────────────────────────────────────────────────────────────

  Future<LatLng?> _getPosition() async {
    try {
      var perm = await Geolocator.checkPermission();
      if (perm == LocationPermission.denied) {
        perm = await Geolocator.requestPermission();
      }
      if (perm == LocationPermission.deniedForever) return null;
      final pos = await Geolocator.getCurrentPosition(
          desiredAccuracy: LocationAccuracy.high, forceAndroidLocationManager: true);
      return LatLng(pos.latitude, pos.longitude);
    } catch (_) {
      return null;
    }
  }

  Future<void> _jumpToMyLocation() async {
    final ll = await _getPosition();
    if (ll == null || !mounted) return;
    if (!_isInCambodia(ll)) return;
    _mapCenter = ll;
    _mapCtrl?.animateCamera(CameraUpdate.newLatLngZoom(ll, 16));
    _reverseGeocode(ll);
  }

  // ── Places autocomplete ───────────────────────────────────────────────────

  void _onSearchChanged(String q) {
    setState(() => _searchError = '');
    _debounce?.cancel();
    if (q.trim().isEmpty) {
      setState(() => _suggestions = []);
      return;
    }
    _debounce =
        Timer(const Duration(milliseconds: 400), () => _fetchSuggestions(q));
  }

  Future<void> _fetchSuggestions(String q) async {
    if (!mounted) return;
    setState(() { _searching = true; _searchError = ''; });
    try {
      final uri = Uri.https(
        'maps.googleapis.com',
        '/maps/api/place/autocomplete/json',
        {
          'input': q,
          'key': _kHttpApiKey,
          'components': 'country:kh',
        },
      );
      final res = await http.get(uri).timeout(const Duration(seconds: 8));
      if (!mounted) return;

      final data   = jsonDecode(res.body) as Map<String, dynamic>;
      final status = data['status'] as String? ?? '';

      if (status != 'OK' && status != 'ZERO_RESULTS') {
        setState(() {
          _searching = false;
          _searchError = data['error_message'] as String? ?? status;
        });
        return;
      }

      final preds = data['predictions'] as List? ?? [];
      setState(() {
        _suggestions = preds.map((p) {
          final sf = p['structured_formatting'] as Map<String, dynamic>?;
          return _Suggestion(
            placeId:       p['place_id'] as String? ?? '',
            mainText:      sf?['main_text'] as String?
                           ?? p['description'] as String? ?? '',
            secondaryText: sf?['secondary_text'] as String? ?? '',
          );
        }).toList();
        _searching = false;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _searching = false;
          _searchError = AppLocalizations.of(context).trNetworkErrorCheck;
        });
      }
    }
  }

  Future<void> _selectSuggestion(_Suggestion s) async {
    if (s.placeId.isEmpty) {
      if (mounted) Navigator.pop(context, s.mainText);
      return;
    }
    try {
      final uri = Uri.https(
        'maps.googleapis.com',
        '/maps/api/place/details/json',
        {
          'place_id': s.placeId,
          'fields':   'formatted_address,geometry',
          'key':      _kHttpApiKey,
        },
      );
      final res    = await http.get(uri).timeout(const Duration(seconds: 8));
      final data   = jsonDecode(res.body) as Map<String, dynamic>;
      final result = data['result'] as Map<String, dynamic>?;
      final addr   = result?['formatted_address'] as String?
          ?? '${s.mainText}, ${s.secondaryText}'
              .trim()
              .replaceAll(RegExp(r',\s*$'), '');
      if (mounted) Navigator.pop(context, addr);
    } catch (_) {
      if (mounted) {
        final fallback =
            '${s.mainText}, ${s.secondaryText}'.trim().replaceAll(RegExp(r',\s*$'), '');
        Navigator.pop(context, fallback);
      }
    }
  }

  // ── Reverse geocode ───────────────────────────────────────────────────────
  //
  // Each call increments _geocodeToken. If, when the response arrives, the
  // token no longer matches, another drag happened in between → discard.

  Future<void> _reverseGeocode(LatLng ll) async {
    final myToken = ++_geocodeToken;
    _geocoding.value = true;

    try {
      final uri = Uri.https(
        'maps.googleapis.com',
        '/maps/api/geocode/json',
        {
          'latlng':   '${ll.latitude},${ll.longitude}',
          'key':      _kHttpApiKey,
          'language': 'en',
        },
      );
      final res = await http.get(uri).timeout(const Duration(seconds: 8));

      // Discard if a newer drag started while we were waiting.
      if (myToken != _geocodeToken || !mounted) return;

      final data    = jsonDecode(res.body) as Map<String, dynamic>;
      final results = data['results'] as List? ?? [];

      if (results.isNotEmpty) {
        _confirmedAddress.value =
            results.first['formatted_address'] as String? ?? '';
      } else {
        // Fallback: coordinates — button always enables after first map load.
        _confirmedAddress.value =
            '${ll.latitude.toStringAsFixed(5)}, ${ll.longitude.toStringAsFixed(5)}';
      }
    } catch (_) {
      if (myToken != _geocodeToken || !mounted) return;
      // Network error fallback — never leave button disabled.
      _confirmedAddress.value =
          '${ll.latitude.toStringAsFixed(5)}, ${ll.longitude.toStringAsFixed(5)}';
    } finally {
      if (myToken == _geocodeToken && mounted) {
        _geocoding.value = false;
      }
    }
  }

  // ── Build ─────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    return Container(
      height: MediaQuery.of(context).size.height * 0.92,
      decoration: BoxDecoration(
        color: AppTheme.primary,
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      child: Column(children: [
        Container(
          margin: EdgeInsets.symmetric(vertical: 12),
          width: 40, height: 4,
          decoration: BoxDecoration(
              color: context.appCardBg, borderRadius: BorderRadius.circular(2)),
        ),
        Padding(
          padding: EdgeInsets.symmetric(horizontal: 20),
          child: Container(
            decoration: BoxDecoration(
                color: context.appCardBg,
                borderRadius: BorderRadius.circular(12)),
            child: TabBar(
              controller: _tabs,
              labelColor: Colors.white,
              unselectedLabelColor: context.appTextSecondary,
              indicator: BoxDecoration(
                  color: AppTheme.accent,
                  borderRadius: BorderRadius.circular(10)),
              indicatorSize: TabBarIndicatorSize.tab,
              dividerColor: Colors.transparent,
              padding: EdgeInsets.all(4),
              tabs: [
                Tab(icon: Icon(Icons.search, size: 18), text: AppLocalizations.of(context).trSearch),
                Tab(icon: Icon(Icons.map_outlined, size: 18), text: AppLocalizations.of(context).trMap),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        Expanded(
          child: TabBarView(
            controller: _tabs,
            children: [_buildSearchTab(), _buildMapTab()],
          ),
        ),
      ]),
    );
  }

  // ── Search tab ────────────────────────────────────────────────────────────

  Widget _buildSearchTab() {
    return Column(children: [
      Padding(
        padding: EdgeInsets.symmetric(horizontal: 20),
        child: TextField(
          controller: _searchCtrl,
          autofocus: !widget.startOnMap,
          style: TextStyle(color: context.appTextPrimary),
          onChanged: _onSearchChanged,
          decoration: InputDecoration(
            hintText: AppLocalizations.of(context).trSearchAddressHint,
            hintStyle: TextStyle(color: context.appTextSecondary),
            prefixIcon: Icon(Icons.search,
                color: context.appTextSecondary, size: 20),
            suffixIcon: _searching
                ? Padding(
                    padding: EdgeInsets.all(14),
                    child: SizedBox(
                        width: 16, height: 16,
                        child: CircularProgressIndicator(
                            strokeWidth: 2, color: AppTheme.accent)))
                : _searchCtrl.text.isNotEmpty
                    ? IconButton(
                        icon: Icon(Icons.clear,
                            size: 18, color: context.appTextSecondary),
                        onPressed: () {
                          _searchCtrl.clear();
                          setState(() {
                            _suggestions = [];
                            _searchError  = '';
                          });
                        })
                    : null,
            filled: true,
            fillColor: context.appSurface,
            border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide: BorderSide.none),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(14),
              borderSide: const BorderSide(color: AppTheme.accent, width: 1.5),
            ),
          ),
        ),
      ),

      if (_searchError.isNotEmpty)
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: AppTheme.danger.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(10),
              border:
                  Border.all(color: AppTheme.danger.withValues(alpha: 0.3)),
            ),
            child: Row(children: [
              const Icon(Icons.error_outline,
                  color: AppTheme.danger, size: 16),
              const SizedBox(width: 8),
              Expanded(
                  child: Text(_searchError,
                      style: const TextStyle(
                          color: AppTheme.danger, fontSize: 12))),
            ]),
          ),
        ),

      // Use current location shortcut
      InkWell(
        onTap: () async {
          final ll = await _getPosition();
          if (ll == null || !mounted) return;
          _mapCenter = ll;
          _geocoding.value = true;
          await _reverseGeocode(ll);
          if (mounted && _confirmedAddress.value.isNotEmpty) {
            Navigator.pop(context, _confirmedAddress.value);
          }
        },
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: 20, vertical: 12),
          child: Row(children: [
            Container(
              width: 38, height: 38,
              decoration: BoxDecoration(
                  color: AppTheme.accent.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(10)),
              child: Icon(Icons.my_location,
                  color: AppTheme.accent, size: 20),
            ),
            SizedBox(width: 14),
            Expanded(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(AppLocalizations.of(context).trUseMyLocation,
                        style: TextStyle(
                            color: context.appTextPrimary,
                            fontWeight: FontWeight.w600,
                            fontSize: 14)),
                    Text(AppLocalizations.of(context).trDetectedViaGps,
                        style: TextStyle(
                            color: context.appTextSecondary, fontSize: 12)),
                  ]),
            ),
            Icon(Icons.chevron_right,
                color: context.appTextSecondary, size: 20),
          ]),
        ),
      ),

      Divider(
          height: 1, color: context.appCardBg, indent: 20, endIndent: 20),

      Expanded(
        child: _searching
            ? Center(
                child: CircularProgressIndicator(color: AppTheme.accent))
            : _suggestions.isEmpty
                ? Center(
                    child: Column(mainAxisSize: MainAxisSize.min, children: [
                      Icon(
                          _searchCtrl.text.isEmpty
                              ? Icons.location_on_outlined
                              : Icons.search_off,
                          color: context.appCardBg,
                          size: 48),
                      const SizedBox(height: 8),
                      Text(
                          _searchCtrl.text.isEmpty
                              ? AppLocalizations.of(context).trTypeToSearchPlace
                              : AppLocalizations.of(context).trNoResultsFor(_searchCtrl.text),
                          style: TextStyle(
                              color: context.appTextSecondary, fontSize: 13)),
                    ]),
                  )
                : ListView.separated(
                    padding: EdgeInsets.symmetric(
                        horizontal: 20, vertical: 4),
                    itemCount: _suggestions.length,
                    separatorBuilder: (_, __) =>
                        Divider(height: 1, color: context.appCardBg),
                    itemBuilder: (_, i) {
                      final s = _suggestions[i];
                      return InkWell(
                        onTap: () => _selectSuggestion(s),
                        borderRadius: BorderRadius.circular(10),
                        child: Padding(
                          padding: EdgeInsets.symmetric(vertical: 12),
                          child: Row(children: [
                            Icon(Icons.location_on_outlined,
                                color: AppTheme.accent, size: 20),
                            SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.start,
                                  children: [
                                    Text(s.mainText,
                                        style: TextStyle(
                                            color: context.appTextPrimary,
                                            fontWeight: FontWeight.w600,
                                            fontSize: 14)),
                                    if (s.secondaryText.isNotEmpty)
                                      Text(s.secondaryText,
                                          style: TextStyle(
                                              color: context.appTextSecondary,
                                              fontSize: 12)),
                                  ]),
                            ),
                            Icon(Icons.north_west,
                                color: context.appTextSecondary, size: 14),
                          ]),
                        ),
                      );
                    },
                  ),
      ),
    ]);
  }

  // ── Map tab ───────────────────────────────────────────────────────────────

  Widget _buildMapTab() {
    return Stack(children: [
      // ── Google Map ────────────────────────────────────────────────────────
      // onCameraMove NEVER calls setState — it only mutates plain fields and
      // ValueNotifiers.  This is critical: setState during a drag frame
      // triggers a widget rebuild that resets the GestureRecognizer chain,
      // making the map feel stuck or unresponsive.
      GoogleMap(
        initialCameraPosition:
            CameraPosition(target: _mapCenter, zoom: _mapZoom),
        onMapCreated: (ctrl) {
          _mapCtrl = ctrl;
          // Geocode the default center so the button becomes active
          // as soon as the map loads.
          _reverseGeocode(_mapCenter);
        },
        onCameraMove: (pos) {
          // Plain field mutation only — zero widget-tree impact.
          _mapCenter = pos.target;
          _mapZoom   = pos.zoom;
          // Signal loading via ValueNotifier (does NOT rebuild GoogleMap).
          _geocoding.value = true;
        },
        // onCameraIdle fires once the camera fully stops.
        // At this point _mapCenter holds the final drag position.
        onCameraIdle: () => _reverseGeocode(_mapCenter),
        myLocationEnabled: true,
        myLocationButtonEnabled: false,
        zoomControlsEnabled: false,
        mapToolbarEnabled: false,
      ),

      // ── Center pin ────────────────────────────────────────────────────────
      // IgnorePointer is mandatory: without it the Center layout widget
      // (which fills the Stack) absorbs touch events before GoogleMap sees them.
      IgnorePointer(
        child: Center(
          child: Transform.translate(
            offset: Offset(0, -20),
            child: Icon(Icons.location_on,
                color: AppTheme.danger, size: 40),
          ),
        ),
      ),

      // ── Address card ──────────────────────────────────────────────────────
      Positioned(
        top: 0, left: 16, right: 16,
        child: ValueListenableBuilder<bool>(
          valueListenable: _geocoding,
          builder: (_, loading, __) => ValueListenableBuilder<String>(
            valueListenable: _confirmedAddress,
            builder: (_, addr, __) => Card(
              elevation: 4,
              color: context.appSurface,
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14)),
              child: Padding(
                padding: EdgeInsets.symmetric(
                    horizontal: 14, vertical: 12),
                child: Row(children: [
                  Icon(Icons.location_on_outlined,
                      color: AppTheme.accent, size: 20),
                  SizedBox(width: 10),
                  Expanded(
                    child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (loading)
                            LinearProgressIndicator(
                                color: AppTheme.accent,
                                backgroundColor: context.appCardBg,
                                minHeight: 2)
                          else
                            Text(
                              addr.isEmpty
                                  ? AppLocalizations.of(context).trMoveTheMapToSet
                                  : addr,
                              style: TextStyle(
                                color: addr.isEmpty
                                    ? context.appTextSecondary
                                    : context.appTextPrimary,
                                fontSize: 13,
                                fontWeight: FontWeight.w500,
                              ),
                              maxLines: 2,
                            ),
                          if (loading && addr.isNotEmpty) ...[
                            SizedBox(height: 4),
                            Text(addr,
                                style: TextStyle(
                                    color: context.appTextSecondary,
                                    fontSize: 11),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis),
                          ],
                        ]),
                  ),
                ]),
              ),
            ),
          ),
        ),
      ),

      // ── My-location FAB ───────────────────────────────────────────────────
      Positioned(
        bottom: 90, right: 16,
        child: FloatingActionButton.small(
          heroTag: 'addrPickerMyLoc',
          backgroundColor: context.appSurface,
          elevation: 3,
          onPressed: _jumpToMyLocation,
          child: const Icon(Icons.my_location,
              color: AppTheme.accent, size: 20),
        ),
      ),

      // ── Confirm button ────────────────────────────────────────────────────
      // Enabled as soon as _confirmedAddress is non-empty (i.e. after the
      // first geocode, even while subsequent geocodes are loading).
      // This means the user can ALWAYS tap it once the map has loaded.
      Positioned(
        bottom: 20, left: 20, right: 20,
        child: SafeArea(
          top: false,
          child: ValueListenableBuilder<String>(
            valueListenable: _confirmedAddress,
            builder: (_, addr, __) {
              final canConfirm = addr.isNotEmpty;
              return ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor:
                      canConfirm ? AppTheme.accent : context.appCardBg,
                  foregroundColor: Colors.white,
                  minimumSize: const Size.fromHeight(52),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14)),
                  elevation: canConfirm ? 2 : 0,
                ),
                icon: const Icon(Icons.check_circle_outline),
                label: Text(AppLocalizations.of(context).trUseThisLocation,
                    style: TextStyle(
                        fontWeight: FontWeight.w700, fontSize: 15)),
                onPressed: canConfirm
                    ? () => Navigator.pop(context, addr)
                    : null,
              );
            },
          ),
        ),
      ),
    ]);
  }
}
