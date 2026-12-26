import 'dart:convert';
import 'dart:io';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart' show debugPrint, kDebugMode, kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app.dart';
import 'core/data/home_cache_store.dart';
import 'core/network/animein_api.dart';
import 'core/security/network_security_guard.dart';
import 'core/services/fcm_notification_service.dart';
import 'core/theme/leviathan_theme.dart';
import 'core/widgets/liquid_glass.dart';
import 'firebase_options.dart';

// SEMENTARA: hapus setelah dapat hasilnya.
Future<void> debugAnimein() async {
  try {
    final api = AnimeinApi.instance;

    for (final g in await api.genres()) {
      debugPrint('GENRE ${jsonEncode(g)}');
    }

    final home = await api.home();
    for (final s in (home['slider'] as List? ?? [])) {
      debugPrint('SLIDER ${jsonEncode(s)}');
    }

    // Ganti dengan judul donghua yang lo tahu ada di ANIMEIN.
    final rows = await api.movies(keyword: 'Ni Tian Zhizun');
    debugPrint('HASIL CARI ${rows.length}');
    if (rows.isNotEmpty) {
      final detail = await api.movie('${(rows.first as Map)['id']}');
      debugPrint('DETAIL ${jsonEncode(detail)}');
    }
  } catch (e) {
    debugPrint('DEBUG ERROR $e');
  }
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (kDebugMode) debugAnimein();
  if (!kIsWeb) {
    HttpOverrides.global = LeviathanSecureHttpOverrides();
    await SystemChrome.setPreferredOrientations(const <DeviceOrientation>[
      DeviceOrientation.portraitUp,
    ]);
  }
  NetworkSecurityService.ensureInitialized();
  SystemChrome.setSystemUIOverlayStyle(LeviathanTheme.systemOverlayStyle);

  // Inspect VPN/Proxy state BEFORE Firebase starts any Firestore gRPC connections.
  final initialSecurity = await NetworkSecurityService.checkNow();

  await Future.wait<void>([
    Firebase.initializeApp(
      options: DefaultFirebaseOptions.currentPlatform,
    ).then((_) async {
      if (!kIsWeb) {
        FirebaseMessaging.onBackgroundMessage(leviathanFcmBackgroundHandler);
        await FcmNotificationService.initialize();
      }
      if (initialSecurity.isBlocked) {
        await NetworkSecurityService.syncFirestoreNetworkState(true);
      }
    }).catchError((Object _) {}),
    HomeCacheStore.preload(),
    LiquidGlassShaderCache.ensureLoaded().then((_) {}),
  ]);

  runApp(
    const ProviderScope(
      child: LeviathanApp(),
    ),
  );
}