/// Environment-driven configuration supplied via `--dart-define`.
abstract final class AppConfig {
  static const String leviathanBaseUrl = String.fromEnvironment(
    'MIRAINIME_BASE_URL',
    defaultValue: 'https://mirainime.com',
  );

  /// Web Client ID from Firebase Console (Google Sign-In provider)
  /// used on Android to obtain an ID token accepted by Firebase Auth.
  static const String googleServerClientId = String.fromEnvironment(
    'GOOGLE_SERVER_CLIENT_ID',
    defaultValue:
        '965925090030-bnc4n5p3vr5jn87vbee24e00c3mrlbsa.apps.googleusercontent.com',
  );

  static bool get isApiConfigured {
    final uri = Uri.tryParse(leviathanBaseUrl.trim());
    return uri != null &&
        uri.scheme.toLowerCase() == 'https' &&
        uri.host.trim().isNotEmpty;
  }
}
