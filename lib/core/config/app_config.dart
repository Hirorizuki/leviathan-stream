/// Environment-driven configuration supplied via `--dart-define`.
abstract final class AppConfig {
  static const String animeinBaseUrl = 'https://alpha-api.animein.net';
  static const String animeinAssetBaseUrl = 'https://xyz-api.animein.net';
  static const String animeinAppId = 'animein-apk';
  static const String animeinPackageName = 'okeko.animein.stream';

  /// Build-time credentials. These are embedded in the APK and are NOT secret
  /// from someone who can inspect the installed application.
  static const String animeinUsername =
      String.fromEnvironment('ANIMEIN_USERNAME');
  static const String animeinEmail = String.fromEnvironment('ANIMEIN_EMAIL');
  static const String animeinPassword =
      String.fromEnvironment('ANIMEIN_PASSWORD');

  static const String googleServerClientId = String.fromEnvironment(
    'GOOGLE_SERVER_CLIENT_ID',
    defaultValue:
        '965925090030-bnc4n5p3vr5jn87vbee24e00c3mrlbsa.apps.googleusercontent.com',
  );

  static bool get hasAnimeinCredentials =>
      (animeinEmail.isNotEmpty || animeinUsername.isNotEmpty) &&
      animeinPassword.isNotEmpty;
}
