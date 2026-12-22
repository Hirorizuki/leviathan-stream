/// Environment-driven configuration supplied via `--dart-define`.
abstract final class AppConfig {
  static const String leviathanBaseUrl = String.fromEnvironment(
    'OMNIFY_BASE_URL',
    defaultValue: 'https://leviathan-proxy.vercel.app',
  );

  /// Nobar langsung ke Omnify: proxy Vercel tidak meneruskan WebSocket.
  static const String nobarBaseUrl = String.fromEnvironment(
    'NOBAR_BASE_URL',
    defaultValue: 'https://anime.omnifylabs.sbs',
  );

  /// App ID khusus Nobar.
  static const String nobarAppId = 'app_c81517baa1f9';

  /// Optional legacy identifier; unused when routing through `leviathan-proxy`.
  static const String leviathanAppId = String.fromEnvironment(
    'OMNIFY_APP_ID',
    defaultValue: '',
  );

  /// Web Client ID from Firebase Console (Google Sign-In provider)
  /// used on Android to obtain an ID token accepted by Firebase Auth & proxy.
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
