/// Environment-driven configuration supplied via `--dart-define`.
abstract final class AppConfig {
  static const String leviathanBaseUrl = 'https://api.animeverse.id/api/v1';

  /// Passphrase Animeverse, dari GitHub secret `ANIMEVERSE_KEY`.
  static const String animeverseKey = String.fromEnvironment('ANIMEVERSE_KEY');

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
        uri.host.trim().isNotEmpty &&
        animeverseKey.isNotEmpty;
  }
}
