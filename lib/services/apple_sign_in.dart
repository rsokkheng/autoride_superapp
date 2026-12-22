import 'dart:convert';
import 'dart:math';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:sign_in_with_apple/sign_in_with_apple.dart';
import '../models/user_model.dart';
import 'api_service.dart';

/// Sign in with Apple (iPhone/iPad only — App Store guideline 4.8 asks for it
/// next to Google sign-in; Android has no such rule).
abstract class AppleSignIn {
  /// Switched off for now. To turn it on: set this to true and add
  /// com.apple.developer.applesignin = [Default] to ios/Runner/Runner.entitlements.
  static const enabled = false;

  static bool get supported => enabled && !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

  /// Google may only be offered on iOS next to Apple sign-in (guideline 4.8), so
  /// it is hidden there while Apple sign-in is off. Other platforms always have it.
  static bool get googleAllowed => kIsWeb || defaultTargetPlatform != TargetPlatform.iOS || enabled;

  /// Null when the user closes Apple's sheet.
  static Future<({UserModel user, String token})?> signIn() async {
    // Apple signs the hash of a one-time value; the server checks it against the
    // raw value, so a captured token can't be replayed.
    final rng   = Random.secure();
    final nonce = base64Url.encode(List.generate(32, (_) => rng.nextInt(256)));

    final AuthorizationCredentialAppleID cred;
    try {
      cred = await SignInWithApple.getAppleIDCredential(
        scopes: [AppleIDAuthorizationScopes.email, AppleIDAuthorizationScopes.fullName],
        nonce: sha256.convert(utf8.encode(nonce)).toString(),
      );
    } on SignInWithAppleAuthorizationException catch (e) {
      if (e.code == AuthorizationErrorCode.canceled) return null;
      rethrow;
    }

    final token = cred.identityToken;
    if (token == null) throw Exception('Apple returned no identity token.');
    // Apple gives the name on the very first sign-in only.
    final name = [cred.givenName, cred.familyName]
        .whereType<String>().map((s) => s.trim()).where((s) => s.isNotEmpty).join(' ');

    return ApiService.socialLogin(
      provider: 'apple',
      providerToken: token,
      nonce: nonce,
      authorizationCode: cred.authorizationCode,
      name: name.isEmpty ? null : name,
    );
  }
}
