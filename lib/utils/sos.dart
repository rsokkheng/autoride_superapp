import 'dart:async';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import '../l10n/app_localizations.dart';
import '../services/api_service.dart';
import '../theme/app_theme.dart';
import 'app_log.dart';

const _police    = '117';
const _ambulance = '119';

/// SOS: dials Cambodia's emergency services from the phone itself, and logs an
/// incident for the operations team. The call never waits on the network, and
/// nothing here claims that someone was notified — only the call is certain.
Future<void> showSosDialog(BuildContext context, {int? rideId}) async {
  final number = await showDialog<String>(
    context: context,
    builder: (ctx) {
      final l = AppLocalizations.of(ctx);
      Widget call(String number, IconData icon, String label) => Padding(
            padding: const EdgeInsets.only(top: 12),
            child: SizedBox(
              width: double.infinity,
              child: ElevatedButton.icon(
                onPressed: () => Navigator.pop(ctx, number),
                style: AppTheme.confirmButtonStyle(background: AppTheme.danger),
                icon: Icon(icon, size: 20),
                label: Text('$label · $number'),
              ),
            ),
          );
      return AlertDialog(
        backgroundColor: ctx.appSurface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Text(l.emergencySos,
            style: const TextStyle(color: AppTheme.danger, fontWeight: FontWeight.w800)),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(l.sosCallPrompt, style: TextStyle(color: ctx.appTextSecondary, fontSize: 14)),
          call(_police, Icons.local_police_outlined, l.sosPolice),
          call(_ambulance, Icons.medical_services_outlined, l.sosAmbulance),
        ]),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(l.cancel, style: TextStyle(color: ctx.appTextSecondary)),
          ),
        ],
      );
    },
  );
  if (number == null) return;

  unawaited(ApiService.reportSafetyIncident(
    type: 'sos',
    description: 'SOS pressed in the app (dialling $number).',
    rideId: rideId,
  ).catchError((Object e) => AppLog.w('SOS', 'incident not logged: $e')));

  var opened = false;
  try {
    opened = await launchUrl(Uri(scheme: 'tel', path: number));
  } catch (e) {
    AppLog.w('SOS', 'dialler failed: $e');
  }
  if (!opened && context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(AppLocalizations.of(context).sosDialManually(number)),
      backgroundColor: AppTheme.danger,
      behavior: SnackBarBehavior.floating,
    ));
  }
}
