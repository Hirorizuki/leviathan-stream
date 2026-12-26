import 'package:firebase_core/firebase_core.dart' show FirebaseOptions;
import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb;

/// Firebase options generated from `android/app/google-services.json` for the
/// Leviathan project.
///
/// These values are public by design. A Firebase client API key identifies the
/// project, it does not grant admin access. If you fork this app, run
/// `flutterfire configure` to generate your own copy before building. Never put a
/// service account key or any real secret in this file.
abstract final class DefaultFirebaseOptions {
  /// Web Client ID (OAuth client_type 3) dari `google-services.json`, dipakai
  /// sebagai `serverClientId` Google Sign-In agar mendapat ID token Firebase.
  static const String webClientId =
      '965925090030-bnc4n5p3vr5jn87vbee24e00c3mrlbsa.apps.googleusercontent.com';

  static FirebaseOptions get currentPlatform {
    if (kIsWeb) {
      throw UnsupportedError(
        'DefaultFirebaseOptions belum dikonfigurasi untuk Web.',
      );
    }
    switch (defaultTargetPlatform) {
      case TargetPlatform.android:
        return android;
      default:
        throw UnsupportedError(
          'DefaultFirebaseOptions hanya dikonfigurasi untuk Android.',
        );
    }
  }

  static const FirebaseOptions android = FirebaseOptions(
    apiKey: 'AIzaSyCBaeCIGiiovkHgmLRy2Ea6nmTRQUq_EH8',
    appId: '1:965925090030:android:0e7fd8fcbebe8b92aef9ff',
    messagingSenderId: '965925090030',
    projectId: 'leviathan-stream',
    storageBucket: 'leviathan-stream.firebasestorage.app',
  );
}
