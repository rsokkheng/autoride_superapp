import 'package:flutter/material.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:url_launcher/url_launcher.dart';
import '../l10n/app_localizations.dart';
import '../theme/app_theme.dart';

/// Privacy Policy / Terms links. The addresses come from PRIVACY_URL and
/// TERMS_URL in .env; a link without an address is not shown, so the app never
/// points at a page that isn't published yet.
class LegalLinks extends StatelessWidget {
  const LegalLinks({super.key});

  static Uri? _url(String key) {
    final v = dotenv.isInitialized ? (dotenv.env[key] ?? '').trim() : '';
    final uri = Uri.tryParse(v);
    return uri != null && uri.isScheme('https') ? uri : null;
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final links = [
      (l.privacyPolicy, _url('PRIVACY_URL')),
      (l.termsOfService, _url('TERMS_URL')),
    ].where((e) => e.$2 != null).toList();
    if (links.isEmpty) return const SizedBox.shrink();

    return Wrap(alignment: WrapAlignment.center, children: [
      for (final (label, url) in links)
        TextButton(
          onPressed: () => launchUrl(url!, mode: LaunchMode.externalApplication),
          child: Text(label, style: TextStyle(
              color: context.appTextSecondary, fontSize: 12, decoration: TextDecoration.underline)),
        ),
    ]);
  }
}
