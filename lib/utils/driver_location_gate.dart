import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../l10n/app_localizations.dart';
import '../theme/app_theme.dart';

const _kAgreedPref = 'driver_bg_location_agreed';

Future<bool>? _running;

/// Everything a driver needs before going online or starting a job: a one-time
/// explanation that location is also used in the background (Google Play wants
/// this before the system prompt), the permission itself, precise accuracy,
/// and the phone's location switch. Explains what is missing and returns false
/// if the driver can't be tracked.
Future<bool> ensureDriverLocation(BuildContext context) =>
    _running ??= _ensure(context).whenComplete(() => _running = null);

Future<bool> _ensure(BuildContext context) async {
  final prefs = await SharedPreferences.getInstance();
  if (!context.mounted) return false;
  final l = AppLocalizations.of(context); // after the await: callers include initState
  if (!(prefs.getBool(_kAgreedPref) ?? false)) {
    final agreed = await _ask(context, l.bglTitle, l.bglBody, l.bglAgree);
    if (!agreed) return false;
    await prefs.setBool(_kAgreedPref, true);
  }

  if (!await Geolocator.isLocationServiceEnabled()) {
    if (context.mounted && await _ask(context, l.bglNeedTitle, l.bglServiceOff, l.bglSettings)) {
      await Geolocator.openLocationSettings();
    }
    return false;
  }

  var perm = await Geolocator.checkPermission();
  if (perm == LocationPermission.denied) {
    try {
      perm = await Geolocator.requestPermission();
    } catch (_) {
      return false; // another request is already on screen
    }
  }
  final granted = perm == LocationPermission.whileInUse || perm == LocationPermission.always;
  if (granted) {
    LocationAccuracyStatus accuracy;
    try {
      accuracy = await Geolocator.getLocationAccuracy();
    } catch (_) {
      accuracy = LocationAccuracyStatus.unknown;
    }
    if (accuracy != LocationAccuracyStatus.reduced) return true;
  }
  if (context.mounted &&
      await _ask(context, l.bglNeedTitle, granted ? l.bglPrecise : l.bglDenied, l.bglSettings)) {
    await Geolocator.openAppSettings();
  }
  return false;
}

Future<bool> _ask(BuildContext context, String title, String body, String action) async {
  final l = AppLocalizations.of(context);
  return await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (ctx) => AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
          icon: const Icon(Icons.my_location_rounded, color: AppTheme.accent, size: 40),
          title: Text(title, textAlign: TextAlign.center),
          content: SingleChildScrollView(child: Text(body)),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(l.bglNotNow)),
            ElevatedButton(
              onPressed: () => Navigator.pop(ctx, true),
              style: AppTheme.confirmButtonStyle(),
              child: Text(action),
            ),
          ],
        ),
      ) ??
      false;
}
