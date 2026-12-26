import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:leviathan/app.dart';
import 'package:leviathan/core/auth/auth_service.dart';
import 'package:leviathan/core/data/home_cache_store.dart';
import 'package:leviathan/core/data/leviathan_repository.dart';
import 'package:leviathan/core/models/anime_detail_models.dart';
import 'package:leviathan/core/models/anime_models.dart';
import 'package:leviathan/core/models/user_profile_models.dart';
import 'package:leviathan/core/network/network_status_provider.dart';
import 'package:leviathan/core/network/leviathan_api_client.dart';
import 'package:leviathan/core/security/network_security_guard.dart';
import 'package:leviathan/core/theme/leviathan_theme.dart';
import 'package:leviathan/core/services/device_controls_service.dart';
import 'package:leviathan/core/widgets/liquid_glass.dart';
import 'package:leviathan/core/widgets/network_security_shield.dart';
import 'package:leviathan/core/widgets/leviathan_artwork.dart';
import 'package:leviathan/core/widgets/leviathan_offline_banner.dart';
import 'package:leviathan/core/widgets/leviathan_logogram.dart';
import 'package:leviathan/core/widgets/leviathan_refresh_pill.dart';
import 'package:leviathan/core/widgets/leviathan_shimmer.dart';
import 'package:leviathan/features/auth/onboarding_login_screen.dart';
import 'package:leviathan/features/auth/onboarding_slide_screen.dart';
import 'package:leviathan/features/auth/welcome_splash_screen.dart';
import 'package:leviathan/features/catalog/catalog_filter_screen.dart';
import 'package:leviathan/features/detail/anime_detail_screen.dart';
import 'package:leviathan/features/detail/providers/anime_detail_provider.dart';
import 'package:leviathan/features/downloads/downloads_screen.dart';
import 'package:leviathan/features/downloads/live_notif_preview_screen.dart';
import 'package:leviathan/features/downloads/providers/downloads_providers.dart';
import 'package:leviathan/features/home/home_shell.dart';
import 'package:leviathan/features/home/widgets/home_discover_view.dart';
import 'package:leviathan/features/latest/latest_episodes_screen.dart';
import 'package:leviathan/features/notifications/notifications_view.dart';
import 'package:leviathan/features/player/models/stream_models.dart';
import 'package:leviathan/features/player/providers/player_providers.dart';
import 'package:leviathan/features/player/stream_player_screen.dart';
import 'package:leviathan/features/player/widgets/floating_pip_overlay.dart';
import 'package:leviathan/features/player/widgets/player_overlays.dart';
import 'package:leviathan/features/player/widgets/player_stage_huds.dart';
import 'package:leviathan/features/profile/profile_view.dart';
import 'package:leviathan/features/profile/providers/profile_providers.dart';
import 'package:leviathan/features/schedule/schedule_view.dart';
import 'package:leviathan/features/schedule/widgets/schedule_preview_sheet.dart';
import 'package:leviathan/features/search/providers/search_providers.dart';
import 'package:leviathan/features/search/search_anime_screen.dart';
import 'package:leviathan/features/settings/app_settings_screen.dart';
import 'package:leviathan/features/settings/providers/settings_providers.dart';
import 'package:leviathan/features/trending/trending_popular_screen.dart';

void main() {
  testWidgets('LeviathanLogogram paints cleanly for outline and filled states',
      (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Row(
            children: [
              LeviathanLogogram(size: 48, strokeProgress: 0.7, fillProgress: 0.0),
              LeviathanLogogram(size: 64, strokeProgress: 0.0, fillProgress: 1.0),
            ],
          ),
        ),
      ),
    );

    expect(find.byType(LeviathanLogogram), findsNWidgets(2));
  });

  testWidgets('LeviathanApp opens directly on Google Onboarding without Dev Mode',
      (tester) async {
    await tester.pumpWidget(
      const ProviderScope(
        child: LeviathanApp(),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Masuk ke Leviathan'), findsOneWidget);
    expect(find.text('Masuk dengan Google'), findsOneWidget);
    expect(find.text('Dev Mode (Lewati Login)'), findsNothing);
  });

  testWidgets('OnboardingSlideScreen supports full swipe into Welcome and Home',
      (tester) async {
    final testRouter = GoRouter(
      initialLocation: '/slide',
      routes: [
        GoRoute(
          path: '/slide',
          builder: (_, _) => const OnboardingSlideScreen(),
        ),
        GoRoute(
          path: '/welcome',
          builder: (_, _) => const WelcomeSplashScreen(),
        ),
        GoRoute(
          path: '/home',
          builder: (_, _) => const HomeShell(),
        ),
      ],
    );

    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp.router(
          theme: LeviathanTheme.dark(),
          routerConfig: testRouter,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Geser untuk mulai'), findsOneWidget);

    // Halfway swipe (~50%) must spring back and NOT prematurely enter Welcome.
    await tester.drag(
      find.byIcon(Icons.keyboard_double_arrow_right_rounded),
      const Offset(340, 0),
    );
    await tester.pumpAndSettle();
    expect(find.text('Geser untuk mulai'), findsOneWidget);
    expect(find.text('Welcome to Leviathan'), findsNothing);

    // Full swipe to the right edge smoothly locks in and enters Welcome.
    await tester.drag(
      find.byIcon(Icons.keyboard_double_arrow_right_rounded),
      const Offset(720, 0),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 450));

    expect(find.text('Welcome to Leviathan'), findsOneWidget);

    await tester.pump(const Duration(milliseconds: 2600));
    await tester.pumpAndSettle();

    expect(find.text('Trending Minggu Ini'), findsOneWidget);
  });

  testWidgets('OnboardingLoginScreen opens Ketentuan & Privasi modal sheet',
      (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: LeviathanTheme.dark(),
          home: const OnboardingLoginScreen(),
        ),
      ),
    );

    expect(
      find.text(
        'Riwayat nonton dan daftar simpanmu bakal ikut tersimpan di akun Google.',
      ),
      findsOneWidget,
    );
    expect(find.text('Firebase Siap'), findsNothing);

    await tester.tap(find.text('Ketentuan & Privasi'));
    await tester.pumpAndSettle();

    expect(find.text('1. Data akun & sinkronisasi'), findsOneWidget);
    expect(find.text('Setuju'), findsOneWidget);
  });

  testWidgets('OnboardingSlideScreen renders Figcraft Swipe CTA copy',
      (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: LeviathanTheme.dark(),
          home: const OnboardingSlideScreen(),
        ),
      ),
    );

    expect(find.text('Akun sudah siap,\nyuk mulai nonton'), findsOneWidget);
    expect(find.text('Geser untuk mulai'), findsOneWidget);
  });







  testWidgets(
      'TrendingPopularScreen renders Figcraft 16 Trending & switches periods',
      (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: LeviathanTheme.dark(),
          home: const TrendingPopularScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Trending & Populer'), findsOneWidget);
    expect(find.text('Hari Ini'), findsOneWidget);
    expect(find.text('Mingguan'), findsAtLeastNWidgets(1));
    expect(find.text('Bulanan'), findsOneWidget);
    expect(find.text('Semua'), findsOneWidget);

    // Champion #1 + Podium #2 & #3
    expect(find.text('#1 MINGGU INI'), findsOneWidget);
    expect(find.text('Peringkat 2 & 3'), findsOneWidget);
    expect(find.text('#2'), findsOneWidget);
    expect(find.text('#3'), findsOneWidget);

    // Scroll to Peringkat 4+ leaderboard
    await tester.scrollUntilVisible(
      find.text('04'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('04'), findsOneWidget);

    // Switch period to Bulanan and verify badge updates live
    await tester.scrollUntilVisible(
      find.text('Bulanan'),
      -400,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('Bulanan'));
    await tester.pumpAndSettle();
    expect(find.text('#1 BULAN INI'), findsOneWidget);
  });

  testWidgets('LatestEpisodesScreen renders Figcraft 18 Episode Terbaru cleanly',
      (tester) async {
    bool openedSchedule = false;
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: LeviathanTheme.dark(),
          home: LatestEpisodesScreen(
            onOpenSchedule: () => openedSchedule = true,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Episode Terbaru'), findsOneWidget);
    expect(find.text('Urutan rilis terbaru · Sub Indo'), findsOneWidget);
    expect(find.text('Terbaru'), findsOneWidget);
    expect(find.textContaining('BARU · '), findsOneWidget);
    expect(find.text('Update Terbaru'), findsOneWidget);
    expect(find.text('Hari ini'), findsOneWidget);

    await tester.scrollUntilVisible(
      find.text('Episode Sebelumnya'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Episode Sebelumnya'), findsOneWidget);
    expect(find.text('Lihat jadwal ›'), findsOneWidget);

    await tester.tap(find.text('Lihat jadwal ›'));
    await tester.pumpAndSettle();
    expect(openedSchedule, isTrue);
  });





  testWidgets(
      'AppSettingsScreen renders Figcraft 15 Pengaturan & Konfirmasi Hapus Data',
      (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: LeviathanTheme.dark(),
          home: const AppSettingsScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Pengaturan'), findsOneWidget);
    expect(find.text('PEMUTARAN & UNDUHAN'), findsOneWidget);
    expect(find.text('Kualitas Video Default'), findsOneWidget);
    expect(find.text('Auto ›'), findsOneWidget);
    expect(find.text('NOTIFIKASI & JADWAL'), findsOneWidget);

    // Change default video quality to 1080p
    await tester.tap(find.text('Kualitas Video Default'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('1080p'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 2600));
    await tester.pumpAndSettle();
    expect(find.text('1080p ›'), findsOneWidget);

    // Scroll to Hapus Semua Data Lokal & open Overlay / Konfirmasi Hapus Data
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -450));
    await tester.pumpAndSettle();
    expect(find.text('CACHE & PENYIMPANAN PERANGKAT'), findsOneWidget);
    await tester.tap(find.text('Hapus Semua ›'));
    await tester.pumpAndSettle();

    expect(find.text('Hapus Data Lokal?'), findsOneWidget);
    expect(find.text('Ya, Hapus Data'), findsOneWidget);
    await tester.tap(find.text('Batal'));
    await tester.pumpAndSettle();

    // Scroll to Tentang Leviathan
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -400));
    await tester.pumpAndSettle();
    expect(find.text('TENTANG LEVIATHAN'), findsOneWidget);
    expect(find.text('LeviathanAnime v1.3.0'), findsOneWidget);
    expect(find.text('Baca ›'), findsOneWidget);
  });


  testWidgets(
      'LiveNotifPreviewScreen renders Figcraft 21 Android Live Notification showcase',
      (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: LeviathanTheme.dark(),
          home: const LiveNotifPreviewScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Mengunduh Episode (68%)'), findsOneWidget);
    expect(find.text('· Live Update'), findsOneWidget);
    expect(find.text('Daftar Unduhan ›'), findsOneWidget);
    expect(find.text('Selesai Offline'), findsOneWidget);
    expect(find.text('‹ Kembali ke Daftar Unduhan'), findsOneWidget);
  });

  testWidgets(
      'DownloadsNotifier creates and physically deletes offline files & folders on disk',
      (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final tempRoot = Directory.systemTemp.createTempSync('leviathan_dl_test_');
    DownloadsNotifier.testDownloadsRootOverride = tempRoot;
    addTearDown(() {
      DownloadsNotifier.testDownloadsRootOverride = null;
      if (tempRoot.existsSync()) {
        tempRoot.deleteSync(recursive: true);
      }
    });

    await tester.runAsync(() async {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      final notifier = container.read(downloadsProvider.notifier);
      notifier.enqueue(
        animeId: 'yowaki-max',
        animeTitle: 'Yowaki MAX',
        episodeNumber: 1,
        qualityLabel: '480p SD',
        totalMb: 95.0,
      );
      notifier.togglePause('yowaki-max_ep_1');
      await Future<void>.delayed(const Duration(milliseconds: 120));

      final partFile = File(
        '${tempRoot.path}/leviathan_downloads/yowaki-max/yowaki-max_ep_1.part',
      );
      expect(partFile.existsSync(), isTrue);

      await notifier.removeItem('yowaki-max_ep_1');
      expect(partFile.existsSync(), isFalse);
      expect(
        Directory('${tempRoot.path}/leviathan_downloads/yowaki-max').existsSync(),
        isFalse,
      );
    });
  });

  testWidgets('SearchAnimeScreen includes LeviathanRefreshGlassPill and supports pull-to-refresh',
      (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: LeviathanTheme.dark(),
          home: const SearchAnimeScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(LeviathanRefreshGlassPill), findsOneWidget);

    await tester.drag(find.byType(CustomScrollView).first, const Offset(0, 120));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 700));
    await tester.pumpAndSettle();

    expect(find.byType(SearchAnimeScreen), findsOneWidget);
  });

  testWidgets(
      'HomeShell presents Ketentuan & Privasi then Izin Notifikasi & Penyimpanan on fresh install',
      (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    HomeShell.suppressFirstRunOnboarding = false;
    const notifChannel = MethodChannel('com.leviathan.app/notifications');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      notifChannel,
      (call) async {
        if (call.method == 'hasPermission') return false;
        if (call.method == 'requestPermission') return true;
        return false;
      },
    );
    addTearDown(() {
      HomeShell.suppressFirstRunOnboarding = false;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        notifChannel,
        null,
      );
    });

    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: LeviathanTheme.dark(),
          home: const HomeShell(),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 450));
    await tester.pumpAndSettle();

    expect(find.text('Ketentuan & Privasi'), findsOneWidget);
    await tester.ensureVisible(find.text('Setuju'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Setuju'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pumpAndSettle();

    expect(find.text('Ketentuan & Privasi'), findsNothing);
    expect(find.text('Izin Notifikasi & Penyimpanan'), findsOneWidget);
    await tester.ensureVisible(find.text('Nanti Saja'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Nanti Saja'));
    await tester.pumpAndSettle();

    expect(find.text('Izin Notifikasi & Penyimpanan'), findsNothing);
  });

  testWidgets(
      'LeviathanRefreshGlassPill loops empty -> full -> reverse -> empty cleanly',
      (tester) async {
    final pullOffset = ValueNotifier<double>(0.0);
    addTearDown(pullOffset.dispose);

    await tester.pumpWidget(
      MaterialApp(
        theme: LeviathanTheme.dark(),
        home: Scaffold(
          body: Stack(
            children: [
              LeviathanRefreshGlassPill(
                pullOffsetListenable: pullOffset,
                triggerOffset: 68.0,
                isRefreshing: true,
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pump();

    LeviathanLogogram readLogo() =>
        tester.widget<LeviathanLogogram>(find.byType(LeviathanLogogram));

    // Start: empty
    final start = readLogo();
    expect(start.strokeProgress, 0.0);
    expect(start.fillProgress, 0.0);

    // Mid-forward (~400ms): drawing stroke cleanly with fill still 0
    await tester.pump(const Duration(milliseconds: 400));
    final midDraw = readLogo();
    expect(midDraw.strokeProgress, greaterThan(0.1));
    expect(midDraw.strokeProgress, lessThan(1.0));
    expect(midDraw.fillProgress, 0.0);

    // Reaches full (980ms): full logo
    await tester.pump(const Duration(milliseconds: 580));
    final reachedFull = readLogo();
    expect(reachedFull.strokeProgress, 1.0);
    expect(reachedFull.fillProgress, 1.0);

    // Stays full during peak pause (+500ms -> 1480ms, into reverse hold window)
    await tester.pump(const Duration(milliseconds: 500));
    final heldFull = readLogo();
    expect(heldFull.strokeProgress, 1.0);
    expect(heldFull.fillProgress, 1.0);

    // Reverse phase: unfill (+450ms -> 1930ms)
    await tester.pump(const Duration(milliseconds: 450));
    final unfill = readLogo();
    expect(unfill.strokeProgress, 1.0);
    expect(unfill.fillProgress, greaterThan(0.0));
    expect(unfill.fillProgress, lessThan(1.0));

    // Further reverse: undraw stroke back toward empty (+420ms -> 2350ms)
    await tester.pump(const Duration(milliseconds: 420));
    final undraw = readLogo();
    expect(undraw.fillProgress, 0.0);
    expect(undraw.strokeProgress, greaterThan(0.05));
    expect(undraw.strokeProgress, lessThan(0.95));

    // End of round-trip (total 2700ms): cleanly back to empty
    await tester.pump(const Duration(milliseconds: 350));
    final backToEmpty = readLogo();
    expect(backToEmpty.strokeProgress, 0.0);
    expect(backToEmpty.fillProgress, 0.0);
  });

  test('HomeCacheStore persists and restores AnimeDetail SWR cache on disk',
      () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await HomeCacheStore.clearAll();

    const detail = AnimeDetail(
      id: 'argonavis-axia',
      title: 'Argonavis AXIA',
      type: 'Movie',
      status: 'Completed',
      duration: '82 menit',
      studio: 'SANZIGEN',
      genres: <String>['Music', 'Adult Cast'],
      episodes: <AnimeEpisode>[
        AnimeEpisode(
          episodeNumber: 1,
          title: 'Movie Sub Indo',
          episodeId: 'argonavis-axia-1',
        ),
      ],
      isFullDetailLoaded: true,
    );

    await HomeCacheStore.writeAnimeDetail(detail);
    final hit = await HomeCacheStore.readAnimeDetail('argonavis-axia');

    expect(hit, isNotNull);
    expect(hit!.data.title, 'Argonavis AXIA');
    expect(hit.data.episodes.length, 1);
    expect(hit.data.episodes.first.episodeId, 'argonavis-axia-1');
    expect(hit.data.studio, 'SANZIGEN');
    expect(hit.data.isFullDetailLoaded, isTrue);

    await HomeCacheStore.clearAll();
  });

  testWidgets(
      'AnimeDetailScreen displays inline Coba Lagi error card when seedItem exists and episode load fails',
      (tester) async {
    const seed = AnimeItem(
      id: 'argonavis-axia',
      title: 'Argonavis AXIA',
      type: 'Movie',
      status: 'Completed',
      genres: <String>['Music', 'Adult Cast'],
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          animeDetailProvider.overrideWith(_FailingAnimeDetailNotifier.new),
        ],
        child: MaterialApp(
          theme: LeviathanTheme.dark(),
          home: const AnimeDetailScreen(
            animeId: 'argonavis-axia',
            seedItem: seed,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Argonavis AXIA'), findsOneWidget);
    expect(find.text('Gagal memuat daftar episode'), findsOneWidget);
    expect(find.text('Daftar episode belum berhasil dimuat'), findsOneWidget);
    expect(find.text('Coba Lagi'), findsOneWidget);
    expect(find.text('Memuat daftar episode · Sub Indo'), findsNothing);
  });

  test(
      'EpisodeStreamData.fromJson parses only real API qualities and data.skip_times (OP + ED)',
      () {
    final parsed = EpisodeStreamData.fromJson(
      <String, dynamic>{
        'episode_id': 'sbr-ep-12',
        'title': 'Episode 12',
        'episode_number': 12,
        'skip_times': <String, dynamic>{
          'op': <String, dynamic>{'start': 85, 'end': 170},
          'ed': <String, dynamic>{'start_time': 1310.0, 'end_time': 1400.0},
        },
        'streams': <Map<String, dynamic>>[
          <String, dynamic>{
            'server': 'CDN Jakarta',
            'quality': '720p',
            'url': 'https://cdn.example.com/sbr-12-720.m3u8',
          },
          <String, dynamic>{
            'server': 'Mirror Embed',
            'quality': '480p',
            'url': 'https://embed.example.com/watch/12',
          },
        ],
      },
      episodeId: 'sbr-ep-12',
    );

    expect(parsed.hasPlayableStream, isTrue);
    expect(parsed.servers.length, 2);
    expect(parsed.servers.first.isDirectVideo, isTrue);
    expect(parsed.servers.last.isDirectVideo, isFalse);
    // Must strictly expose ONLY qualities present in API (no fabricated 1080p/360p)
    expect(parsed.qualities.map((q) => q.label).toList(), ['720p', '480p']);
    // Must parse data.skip_times OP and ED intervals accurately
    expect(parsed.introSkip?.startSeconds, 85);
    expect(parsed.introSkip?.endSeconds, 170);
    expect(parsed.endingSkip?.startSeconds, 1310);
    expect(parsed.endingSkip?.endSeconds, 1400);

    // Also verify AniSkip list shape & null when skip_times omitted
    final parsedNoSkip = EpisodeStreamData.fromJson(
      <String, dynamic>{
        'episode_id': 'ep-no-skip',
        'streams': <Map<String, dynamic>>[
          <String, dynamic>{
            'quality': '360p',
            'url': 'https://cdn.example.com/ep-360.mp4',
          },
        ],
      },
      episodeId: 'ep-no-skip',
    );
    expect(parsedNoSkip.qualities.map((q) => q.label).toList(), ['360p']);
    expect(parsedNoSkip.introSkip, isNull);
    expect(parsedNoSkip.endingSkip, isNull);
  });



  test(
      'LeviathanRepository.fetchAnimeDetail and fetchEpisodeStream resolve without whenComplete deadlock and coalesce concurrent calls',
      () async {
    var detailHits = 0;
    var streamHits = 0;

    final dio = Dio(BaseOptions(baseUrl: 'https://mock.mirainime.test'));
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) async {
          await Future<void>.delayed(const Duration(milliseconds: 20));
          if (options.path == '/anime/detail') {
            detailHits += 1;
            return handler.resolve(
              Response<dynamic>(
                requestOptions: options,
                statusCode: 200,
                data: <String, dynamic>{
                  'data': <String, dynamic>{
                    'id': 'goblin-test',
                    'title': 'Tensei Goblin Test',
                    'episodes': <Map<String, dynamic>>[
                      <String, dynamic>{
                        'episode_id': 'goblin-test-ep-10',
                        'episode_number': 10,
                        'title': 'Episode 10',
                      },
                    ],
                  },
                },
              ),
            );
          }
          if (options.path == '/anime/episode') {
            streamHits += 1;
            return handler.resolve(
              Response<dynamic>(
                requestOptions: options,
                statusCode: 200,
                data: <String, dynamic>{
                  'data': <String, dynamic>{
                    'episode_id': 'goblin-test-ep-10',
                    'episode_number': 10,
                    'skip_times': <String, dynamic>{
                      'op': <String, dynamic>{'start': 0, 'end': 90},
                    },
                    'streams': <Map<String, dynamic>>[
                      <String, dynamic>{
                        'name': 'CDN 1',
                        'quality': '720p',
                        'url': 'https://cdn.example.com/ep10-720p.m3u8',
                      },
                    ],
                  },
                },
              ),
            );
          }
          return handler.reject(DioException(requestOptions: options));
        },
      ),
    );

    final repo = LeviathanRepository(dio);

    // Fire 2 concurrent detail calls + 2 concurrent episode calls and ensure
    // all resolve quickly (no Future.whenComplete self-await deadlock) and coalesce to 1 HTTP hit each.
    final details = await Future.wait<AnimeDetail>([
      repo.fetchAnimeDetail('goblin-test'),
      repo.fetchAnimeDetail('goblin-test'),
    ]).timeout(const Duration(seconds: 2));

    expect(detailHits, 1);
    expect(details[0].episodes.length, 1);
    expect(details[1].episodes.first.episodeId, 'goblin-test-ep-10');

    final streams = await Future.wait<EpisodeStreamData>([
      repo.fetchEpisodeStream('goblin-test-ep-10'),
      repo.fetchEpisodeStream('goblin-test-ep-10'),
    ]).timeout(const Duration(seconds: 2));

    expect(streamHits, 1);
    expect(streams[0].qualities.map((q) => q.label).toList(), ['720p']);
    expect(streams[1].introSkip?.endSeconds, 90);
  });

  testWidgets(
      'SearchAnimeScreen uses real synopses, avoids flashing random similar items while loading, and removes See All glow shadow',
      (tester) async {
    final similarCompleter = Completer<List<AnimeItem>>();
    const queryItem = AnimeItem(
      id: 'gotoubun-test-1',
      title: 'Gotoubun no Hanayome',
      status: 'Completed',
      type: 'TV',
      rating: '9.0',
      currentEpisode: 12,
      genres: <String>['Comedy', 'School', 'Harem'],
    );
    const similarItem = AnimeItem(
      id: 'bokuben-test-1',
      title: 'Bokutachi wa Benkyou ga Dekinai',
      status: 'Completed',
      type: 'TV',
      rating: '8.1',
      currentEpisode: 13,
      genres: <String>['Comedy', 'School', 'Romance'],
      synopsis: 'Nariyuki Yuiga membimbing para siswi jenius di sekolahnya.',
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          searchResultsProvider(
            const SearchQueryRequest(query: 'gotoubun'),
          ).overrideWith((ref) async => const <AnimeItem>[queryItem]),
          searchSimilarProvider('gotoubun-test-1')
              .overrideWith((ref) => similarCompleter.future),
          animeSynopsisProvider('gotoubun-test-1').overrideWith(
            (ref) async =>
                'Fuutarou Uesugi menjadi guru privat lima saudari kembar Nakano.',
          ),
        ],
        child: MaterialApp(
          theme: LeviathanTheme.dark(),
          home: const SearchAnimeScreen(initialQuery: 'gotoubun'),
        ),
      ),
    );

    // Pump initial frames: search results & synopsis settle, while similar is still loading.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    // 1. Real synopsis is displayed; generic placeholder text must NOT appear.
    expect(
      find.text(
        'Fuutarou Uesugi menjadi guru privat lima saudari kembar Nakano.',
      ),
      findsOneWidget,
    );
    expect(
      find.text('Streaming anime Sub Indo HD di Leviathan'),
      findsNothing,
    );

    // 2. While /anime/similar is still loading, NO random local fallback anime should flash.
    expect(find.text('Serupa dengan pencarianmu'), findsOneWidget);
    expect(find.text('Bokutachi wa Benkyou ga Dekinai'), findsNothing);
    expect(find.text('Tonikaku Kawaii'), findsNothing);

    // Complete /anime/similar -> real similar anime renders cleanly with its synopsis.
    similarCompleter.complete(const <AnimeItem>[similarItem]);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text('Bokutachi wa Benkyou ga Dekinai'), findsOneWidget);
    expect(
      find.text('Nariyuki Yuiga membimbing para siswi jenius di sekolahnya.'),
      findsOneWidget,
    );

    // 3. Switch to typing suggestions and verify "Lihat semua hasil" pill has NO glow boxShadow.
    await tester.enterText(find.byType(TextField), 'gotou');
    await tester.pump(const Duration(milliseconds: 320));
    await tester.pumpAndSettle();

    final seeAllText = find.text('Lihat semua hasil untuk "gotou"');
    expect(seeAllText, findsOneWidget);
    final seeAllContainer = tester.widget<Container>(
      find.ancestor(of: seeAllText, matching: find.byType(Container)).first,
    );
    final decoration = seeAllContainer.decoration as BoxDecoration?;
    expect(decoration?.boxShadow, isNull);
  });




  testWidgets('ScheduleView converts schedule clocks using app timezone setting',
      (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appSettingsProvider.overrideWith(
            () => _FixedAppSettingsNotifier(
              const AppSettingsState(timezone: ScheduleTimezoneOption.wita),
            ),
          ),
        ],
        child: MaterialApp(
          theme: LeviathanTheme.dark(),
          home: const Scaffold(
            body: ScheduleView(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('WITA · UTC+8'), findsOneWidget);
    expect(find.text('16:43 WITA'), findsOneWidget);
    expect(find.text('22:00 WITA'), findsOneWidget);

    await tester.drag(find.byType(CustomScrollView), const Offset(0, -350));
    await tester.pumpAndSettle();
    expect(find.text('23:33'), findsOneWidget);
  });




  testWidgets(
      'AppSettingsScreen and HomeShell use floating iOS 26 LeviathanGlassSheetFrame, Blurred 16:9 poster backdrop fills cleanly, and OS PiP toggles full-bleed mode',
      (tester) async {
    // 1. Settings pickers & destructive sheet use LeviathanGlassSheetFrame
    await tester.pumpWidget(
      ProviderScope(
        key: const ValueKey<String>('glass_settings_sheets'),
        child: MaterialApp(
          theme: LeviathanTheme.dark(),
          home: const AppSettingsScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Kualitas Video Default'));
    await tester.pumpAndSettle();
    expect(find.byType(LeviathanGlassSheetFrame), findsOneWidget);
    expect(find.text('Resolusi bawaan saat memutar episode baru'), findsOneWidget);
    await tester.tap(find.text('Tutup'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Zona Waktu Jadwal'));
    await tester.pumpAndSettle();
    expect(find.byType(LeviathanGlassSheetFrame), findsOneWidget);
    await tester.tap(find.text('Tutup'));
    await tester.pumpAndSettle();

    // 2. Blurred 16:9 backdrop renders Gaussian blur background when poster == banner
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 320,
            height: 180,
            child: LeviathanBlurredVideoBackdrop(
              posterUrl: null,
              bannerUrl: null,
              assetPoster: 'assets/images/home/trending_1.jpg',
              assetBanner: null,
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.byType(ImageFiltered), findsOneWidget);

    // 3. FloatingPipOverlay shows out-of-app PiP button & switches to full-bleed when OS PiP is active
    final pipContainer = ProviderContainer();
    addTearDown(() {
      DeviceControlsService.inSystemPipMode.value = false;
      pipContainer.dispose();
    });
    pipContainer.read(floatingPipProvider.notifier).enterPip(
          const FloatingPipSession(
            animeId: 'tensei-kizoku',
            animeTitle: 'Tensei Kizoku',
            episodeNumber: 11,
            assetPoster: 'assets/images/home/trending_1.jpg',
            positionSeconds: 120,
          ),
        );

    await tester.pumpWidget(
      UncontrolledProviderScope(
        key: const ValueKey<String>('pip_expand_test'),
        container: pipContainer,
        child: MaterialApp(
          theme: LeviathanTheme.dark(),
          home: const Scaffold(
            body: Stack(
              children: [
                FloatingPipOverlay(),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.byIcon(LucideIcons.external_link), findsOneWidget);

    DeviceControlsService.inSystemPipMode.value = true;
    await tester.pump();
    expect(find.byIcon(LucideIcons.external_link), findsNothing);
    expect(find.text('EP 11 · Tensei Kizoku'), findsOneWidget);
    DeviceControlsService.inSystemPipMode.value = false;
    pipContainer.read(floatingPipProvider.notifier).closePip();
    await tester.pump();

    // 4. HomeShell Logout confirmation sheet uses floating iOS 26 LeviathanGlassSheetFrame
    final prevSuppress = HomeShell.suppressFirstRunOnboarding;
    HomeShell.suppressFirstRunOnboarding = true;
    addTearDown(() => HomeShell.suppressFirstRunOnboarding = prevSuppress);
    await tester.pumpWidget(
      ProviderScope(
        key: const ValueKey<String>('glass_home_logout_sheet'),
        child: MaterialApp(
          theme: LeviathanTheme.dark(),
          home: const HomeShell(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Profile'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Keluar dari Akun'),
      250,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Keluar dari Akun'));
    await tester.pumpAndSettle();
    expect(find.byType(LeviathanGlassSheetFrame), findsOneWidget);
    expect(find.text('Keluar dari Leviathan?'), findsOneWidget);
    await tester.tap(find.text('Tutup'));
    await tester.pumpAndSettle();
  });

  testWidgets(
      'LeviathanOfflineBanner & AnimeDetailScreen display clear offline messaging and secondary sheets use LeviathanGlassSheetFrame',
      (tester) async {
    // 1. Global Liquid Glass offline banner shows clear no-internet message, collapses, and shows reconnected pill
    await tester.pumpWidget(
      ProviderScope(
        key: const ValueKey<String>('offline_banner_test'),
        overrides: [
          networkStatusProvider.overrideWith(
            () => _FixedNetworkStatusNotifier(
              const NetworkStatusState(isOnline: false),
            ),
          ),
        ],
        child: MaterialApp(
          theme: LeviathanTheme.dark(),
          home: const Scaffold(
            body: Stack(
              children: [
                LeviathanOfflineBanner(),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Anda tidak terhubung ke internet'), findsOneWidget);
    expect(find.text('Coba Lagi'), findsOneWidget);
    expect(find.text('Buka Unduhan'), findsOneWidget);

    await tester.tap(find.byIcon(LucideIcons.chevron_up));
    await tester.pumpAndSettle();
    expect(find.text('Tidak ada koneksi internet'), findsOneWidget);

    // Reconnected confirmation pill
    await tester.pumpWidget(
      ProviderScope(
        key: const ValueKey<String>('reconnected_banner_test'),
        overrides: [
          networkStatusProvider.overrideWith(
            () => _FixedNetworkStatusNotifier(
              const NetworkStatusState(isOnline: true, justReconnected: true),
            ),
          ),
        ],
        child: MaterialApp(
          theme: LeviathanTheme.dark(),
          home: const Scaffold(
            body: Stack(
              children: [
                LeviathanOfflineBanner(),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Kembali terhubung ke internet'), findsOneWidget);

    // 2. AnimeDetailScreen shows explicit offline copy when offline & episode load fails
    const seed = AnimeItem(
      id: 'goblin-offline',
      title: 'Tensei Goblin Offline',
      type: 'TV',
      status: 'Ongoing',
      rating: '9.8',
      genres: <String>['Action', 'Adventure'],
    );
    await tester.pumpWidget(
      ProviderScope(
        key: const ValueKey<String>('detail_offline_error'),
        overrides: [
          networkStatusProvider.overrideWith(
            () => _FixedNetworkStatusNotifier(
              const NetworkStatusState(isOnline: false),
            ),
          ),
          animeDetailProvider.overrideWith(_FailingAnimeDetailNotifier.new),
        ],
        child: MaterialApp(
          theme: LeviathanTheme.dark(),
          home: const AnimeDetailScreen(
            animeId: 'goblin-offline',
            seedItem: seed,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Tidak ada koneksi internet'), findsOneWidget);
    expect(find.text('Anda tidak terhubung ke internet'), findsOneWidget);

    // 3. Secondary sheets (Catalog sort & Detail download) use floating iOS 26 LeviathanGlassSheetFrame
    await tester.pumpWidget(
      ProviderScope(
        key: const ValueKey<String>('catalog_glass_sort'),
        child: MaterialApp(
          theme: LeviathanTheme.dark(),
          home: const CatalogFilterScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Terpopuler ↕'));
    await tester.pumpAndSettle();
    expect(find.byType(LeviathanGlassSheetFrame), findsOneWidget);
    expect(find.text('Urutkan Katalog'), findsOneWidget);
    await tester.tap(find.text('Tutup'));
    await tester.pumpAndSettle();
  });

  test('Dio rejects outgoing API requests when VPN or Proxy is active', () async {
    addTearDown(() => NetworkSecurityService.setTestOverride(null));
    NetworkSecurityService.setTestOverride(
      const NetworkSecurityStatus(
        isBlocked: true,
        isVpnDetected: true,
        isProxyDetected: true,
        vpnDetail: 'TRANSPORT_VPN, iface:tun0',
        proxyDetail: '127.0.0.1:9000',
      ),
    );
    final container = ProviderContainer();
    addTearDown(container.dispose);

    final dio = container.read(leviathanDioProvider);
    Object? caughtError;
    try {
      await dio.get<dynamic>('/anime/home');
    } on DioException catch (e) {
      caughtError = e.error;
    }
    expect(caughtError, isA<NetworkSecurityBlockedException>());
  });

  testWidgets(
      'NetworkSecurityShield blocks VPN/Proxy, System PiP open expands to StreamPlayerScreen, and SchedulePreviewSheet blends seamlessly',
      (tester) async {
    addTearDown(() {
      NetworkSecurityService.setTestOverride(null);
      DeviceControlsService.inSystemPipMode.value = false;
    });

    // 1. VPN/Proxy detection displays full-screen Liquid Glass shield
    NetworkSecurityService.setTestOverride(
      const NetworkSecurityStatus(
        isBlocked: true,
        isVpnDetected: true,
        isProxyDetected: true,
        vpnDetail: 'TRANSPORT_VPN, iface:tun0',
        proxyDetail: '127.0.0.1:9000',
      ),
    );
    final secContainer = ProviderContainer();
    addTearDown(secContainer.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: secContainer,
        child: MaterialApp(
          theme: LeviathanTheme.dark(),
          home: const Scaffold(
            body: Stack(
              children: [
                NetworkSecurityShield(),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.text('VPN & Proxy Terdeteksi'), findsOneWidget);
    expect(find.text('VPN / Tunnel Aktif'), findsOneWidget);
    expect(find.text('Proxy Aktif'), findsOneWidget);
    expect(find.text('Periksa Ulang'), findsOneWidget);

    // Clear override -> shield disappears cleanly
    NetworkSecurityService.setTestOverride(NetworkSecurityStatus.safe);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('VPN & Proxy Terdeteksi'), findsNothing);

    // 2. Dispatching 'open' PiP action (from Android System PiP Zoom or Notification 'Buka')
    //    expands FloatingPipOverlay directly back into StreamPlayerScreen instead of staying on Home
    final pipContainer = ProviderContainer();
    addTearDown(pipContainer.dispose);
    pipContainer.read(floatingPipProvider.notifier).enterPip(
          const FloatingPipSession(
            animeId: 'frieren-s2',
            animeTitle: 'Sousou no Frieren S2',
            episodeNumber: 9,
            assetPoster: 'assets/images/home/trending_1.jpg',
            positionSeconds: 210,
            seedItem: AnimeItem(
              id: 'frieren-s2',
              title: 'Sousou no Frieren S2',
              currentEpisode: 9,
            ),
          ),
        );

    await tester.pumpWidget(
      UncontrolledProviderScope(
        key: const ValueKey<String>('pip_expand_test'),
        container: pipContainer,
        child: MaterialApp(
          theme: LeviathanTheme.dark(),
          home: const Scaffold(
            body: Stack(
              children: [
                Center(child: Text('Home Placeholder')),
                FloatingPipOverlay(),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.byType(StreamPlayerScreen), findsNothing);

    DeviceControlsService.dispatchPipAction('open');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(StreamPlayerScreen), findsOneWidget);
    expect(find.textContaining('Episode 9 · Sousou no Frieren S2'), findsWidgets);

    // 3. SchedulePreviewSheet uses seamless ShaderMask blending inside LeviathanGlassSheetFrame
    await tester.pumpWidget(
      ProviderScope(
        key: const ValueKey<String>('schedule_preview_seamless_glass'),
        child: MaterialApp(
          theme: LeviathanTheme.dark(),
          home: Scaffold(
            body: Builder(
              builder: (ctx) => Center(
                child: FilledButton(
                  onPressed: () {
                    showSchedulePreviewSheet(
                      ctx,
                      item: const ScheduleItem(
                        id: 'cheat-mage',
                        title: 'The Laid-Off Cheat-Granting Mage',
                        airTime: '22:53 WIB',
                        episode: 9,
                        type: 'TV',
                        genres: <String>['Action', 'Fantasy', 'Comedy'],
                      ),
                      daySpec: const ScheduleDaySpec(
                        weekday: DateTime.tuesday,
                        slug: 'selasa',
                        label: 'Selasa',
                        shortLabel: 'Sel',
                      ),
                      onOpenDetail: () {},
                      onWatch: () {},
                    );
                  },
                  child: const Text('Open Preview'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.tap(find.text('Open Preview'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));

    expect(find.byType(LeviathanGlassSheetFrame), findsOneWidget);
    expect(find.byType(ShaderMask), findsWidgets);
    expect(find.text('Tonton Ep 9'), findsOneWidget);
  });

  test('StreamUrlSecurity blocks cleartext, LAN/metadata IPs, and suffix hijacks',
      () {
    expect(
      StreamUrlSecurity.isSafeExternalMediaUri(
        Uri.parse('https://cdn.megacloud.blog/hls/master.m3u8'),
      ),
      isTrue,
    );
    expect(
      StreamUrlSecurity.isSafeExternalMediaUri(
        Uri.parse('http://cdn.megacloud.blog/hls/master.m3u8'),
      ),
      isFalse,
    );
    expect(
      StreamUrlSecurity.isSafeExternalMediaUri(
        Uri.parse('javascript:alert(1)'),
      ),
      isFalse,
    );
    expect(
      StreamUrlSecurity.isSafeExternalMediaUri(
        Uri.parse('https://trusted.com@evil.com/player'),
      ),
      isFalse,
    );
    expect(
      StreamUrlSecurity.isSafeExternalMediaUri(
        Uri.parse('https://127.0.0.1/stream.m3u8'),
      ),
      isFalse,
    );
    expect(
      StreamUrlSecurity.isSafeExternalMediaUri(
        Uri.parse('https://169.254.169.254/latest/meta-data/'),
      ),
      isFalse,
    );
    expect(
      StreamUrlSecurity.isSafeExternalMediaUri(
        Uri.parse('https://192.168.1.50/video.mp4'),
      ),
      isFalse,
    );
    expect(
      StreamUrlSecurity.isSafeExternalMediaUri(
        Uri.parse('https://[::ffff:127.0.0.1]/video.mp4'),
      ),
      isFalse,
    );

    expect(
      StreamUrlSecurity.isDisallowedPayloadUri(
        Uri.parse('https://cdn.example.com/update.apk'),
      ),
      isTrue,
    );
    expect(
      StreamUrlSecurity.isDisallowedPayloadUri(
        Uri.parse('https://cdn.example.com/embed/ep-1'),
      ),
      isFalse,
    );

    expect(
      StreamUrlSecurity.isSameOriginOrSubdomain(
        'cdn.megacloud.blog',
        'megacloud.blog',
      ),
      isTrue,
    );
    expect(
      StreamUrlSecurity.isSameOriginOrSubdomain(
        'cdn.megacloud.blog',
        'embed.megacloud.blog',
      ),
      isFalse,
    );
    expect(
      StreamUrlSecurity.isSameOriginOrSubdomain(
        'evil.co.id',
        'player.example.co.id',
      ),
      isFalse,
    );
    expect(
      StreamUrlSecurity.isSameOriginOrSubdomain(
        'cdn.example.co.id',
        'player.example.co.id',
      ),
      isFalse,
    );
    expect(
      StreamUrlSecurity.isSameOriginOrSubdomain(
        'evil.blogspot.com',
        'goodplayer.blogspot.com',
      ),
      isFalse,
    );
    expect(
      StreamUrlSecurity.isSameOriginOrSubdomain(
        'evil.github.io',
        'mirainime.github.io',
      ),
      isFalse,
    );

    final parsed = EpisodeStreamData.fromJson(
      <String, dynamic>{
        'servers': [
          {'name': 'Cleartext', 'url': 'http://insecure.example.com/a.mp4'},
          {'name': 'Localhost', 'url': 'https://127.0.0.1/b.mp4'},
          {'name': 'ApkPayload', 'url': 'https://cdn.example.com/drop.apk'},
          {'name': 'SafeHttps', 'url': 'https://cdn.example.com/video.m3u8'},
        ],
      },
      episodeId: 'test-ep-1',
    );
    expect(parsed.servers.length, 1);
    expect(parsed.servers.first.name, 'SafeHttps');
    expect(AuthService.isGoogleAuthenticatedUser(null), isFalse);
  });

  test('DownloadsNotifier prevents hydrate resurrection and orphan file races',
      () async {
    final tempRoot = await Directory.systemTemp.createTemp('leviathan_dl_race_');
    DownloadsNotifier.testDownloadsRootOverride = tempRoot;
    addTearDown(() async {
      DownloadsNotifier.testDownloadsRootOverride = null;
      if (await tempRoot.exists()) {
        await tempRoot.delete(recursive: true);
      }
    });

    // Seed pre-existing downloads in SharedPreferences before initializing provider.
    SharedPreferences.setMockInitialValues(<String, Object>{
      'leviathan_downloads_v1': jsonEncode(<Map<String, dynamic>>[
        <String, dynamic>{
          'id': 'old-item_ep_1',
          'animeId': 'old-item',
          'animeTitle': 'Old Seeded Item',
          'episodeNumber': 1,
          'qualityLabel': '720p',
          'totalMb': 100.0,
          'downloadedMb': 100.0,
          'status': 'completed',
          'createdAtMs': 1000,
        },
      ]),
    });

    final container = ProviderContainer();
    addTearDown(container.dispose);

    // Trigger build() (which starts async _hydrate) then immediately clearAll()
    // before _hydrate completes.
    container.read(downloadsProvider);
    await container.read(downloadsProvider.notifier).clearAll();
    await Future<void>.delayed(const Duration(milliseconds: 80));
    expect(container.read(downloadsProvider), isEmpty);

    // Enqueue then immediately remove before async disk sync completes.
    final added = container.read(downloadsProvider.notifier).enqueue(
          animeId: 'race-anime',
          animeTitle: 'Race Anime',
          episodeNumber: 3,
          qualityLabel: '1080p',
          totalMb: 250,
        );
    expect(added, isTrue);
    await container.read(downloadsProvider.notifier).removeItem('race-anime_ep_3');
    await Future<void>.delayed(const Duration(milliseconds: 120));

    expect(container.read(downloadsProvider), isEmpty);
    final downloadsDir = Directory('${tempRoot.path}/leviathan_downloads');
    if (await downloadsDir.exists()) {
      expect(await downloadsDir.list(recursive: true).toList(), isEmpty);
    }
  });

}

class _FixedNetworkStatusNotifier extends NetworkStatusNotifier {
  _FixedNetworkStatusNotifier(this._initial);

  final NetworkStatusState _initial;

  @override
  NetworkStatusState build() => _initial;
}

class _FixedAppSettingsNotifier extends AppSettingsNotifier {
  _FixedAppSettingsNotifier(this._initial);

  final AppSettingsState _initial;

  @override
  AppSettingsState build() => _initial;
}

class _FailingAnimeDetailNotifier extends AnimeDetailNotifier {
  @override
  Future<AnimeDetail> build(AnimeDetailArgs arg) async {
    throw StateError('Simulated timeout');
  }
}
