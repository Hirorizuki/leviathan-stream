import 'dart:async';

import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'core/auth/auth_service.dart';
import 'core/models/anime_models.dart';
import 'core/services/fcm_notification_service.dart';
import 'core/services/system_notification_service.dart';
import 'core/theme/leviathan_theme.dart';
import 'core/widgets/network_security_shield.dart';
import 'core/widgets/leviathan_offline_banner.dart';
import 'features/auth/onboarding_login_screen.dart';
import 'features/auth/onboarding_slide_screen.dart';
import 'features/auth/welcome_splash_screen.dart';
import 'features/catalog/catalog_filter_screen.dart';
import 'features/detail/anime_detail_screen.dart';
import 'features/donghua/donghua_catalog_screen.dart';
import 'features/downloads/downloads_screen.dart';
import 'features/downloads/live_notif_preview_screen.dart';
import 'features/home/home_shell.dart';
import 'features/latest/latest_episodes_screen.dart';
import 'core/widgets/maintenance_gate.dart';
import 'features/community/widgets/title_watcher.dart';
import 'features/nobar/models/nobar_models.dart';
import 'features/nobar/nobar_player_screen.dart';
import 'features/nobar/nobar_rooms_screen.dart';
import 'features/notifications/notifications_view.dart';
import 'features/player/models/stream_models.dart';
import 'features/player/stream_player_screen.dart';
import 'features/player/widgets/floating_pip_overlay.dart';
import 'features/search/search_anime_screen.dart';
import 'features/settings/app_settings_screen.dart';
import 'features/trending/trending_popular_screen.dart';
import 'features/upcoming/upcoming_anime_screen.dart';

bool _isAllowedNotificationRoute(String raw) =>
    FcmNotificationService.isAllowedRoute(raw.trim());

bool _isAuthRoute(String location) =>
    location == '/onboarding' || location == '/slide' || location == '/welcome';

final RouteObserver<ModalRoute<void>> leviathanRouteObserver =
    RouteObserver<ModalRoute<void>>();

final goRouterProvider = Provider<GoRouter>((ref) {
  final authService = ref.read(authServiceProvider);
  final isSignedIn = authService.currentUser != null;
  final authRefresh = ValueNotifier<int>(0);
  StreamSubscription<dynamic>? authSub;
  if (authService.isFirebaseReady) {
    authSub = authService.authStateChanges().listen((_) {
      authRefresh.value++;
    });
  }
  ref.onDispose(() {
    authSub?.cancel();
    authRefresh.dispose();
  });

  final router = GoRouter(
    initialLocation: isSignedIn ? '/home' : '/onboarding',
    observers: <NavigatorObserver>[leviathanRouteObserver],
    refreshListenable: authRefresh,
    redirect: (context, state) {
      // Only enforce auth redirects when Firebase Auth is initialized so
      // headless widget tests without Firebase remain unaffected.
      if (!authService.isFirebaseReady) return null;
      if (authService.currentUser == null && !_isAuthRoute(state.matchedLocation)) {
        return '/onboarding';
      }
      return null;
    },
    routes: [
      GoRoute(
        path: '/onboarding',
        pageBuilder: (context, state) => _fadePage(
          state: state,
          child: const OnboardingLoginScreen(),
        ),
      ),
      GoRoute(
        path: '/slide',
        pageBuilder: (context, state) => _fadePage(
          state: state,
          child: const OnboardingSlideScreen(),
        ),
      ),
      GoRoute(
        path: '/welcome',
        pageBuilder: (context, state) => _fadePage(
          state: state,
          child: const WelcomeSplashScreen(),
        ),
      ),
      GoRoute(
        path: '/home',
        pageBuilder: (context, state) => _fadePage(
          state: state,
          child: const HomeShell(),
        ),
      ),
      GoRoute(
        path: '/trending',
        pageBuilder: (context, state) => _slideFadePage(
          state: state,
          child: const TrendingPopularScreen(),
        ),
      ),
      GoRoute(
        path: '/latest',
        pageBuilder: (context, state) => _slideFadePage(
          state: state,
          child: const LatestEpisodesScreen(),
        ),
      ),
      GoRoute(
        path: '/donghua',
        pageBuilder: (context, state) => _slideFadePage(
          state: state,
          child: const DonghuaCatalogScreen(),
        ),
      ),
      GoRoute(
        path: '/upcoming',
        pageBuilder: (context, state) => _slideFadePage(
          state: state,
          child: const UpcomingAnimeScreen(),
        ),
      ),
      GoRoute(
        path: '/search',
        pageBuilder: (context, state) {
          final q = state.uri.queryParameters['q'];
          final genre = state.uri.queryParameters['genre'];
          return _slideFadePage(
            state: state,
            child: SearchAnimeScreen(
              initialQuery: q,
              initialGenre: genre,
            ),
          );
        },
      ),
      GoRoute(
        path: '/catalog',
        pageBuilder: (context, state) {
          final genre = state.uri.queryParameters['genre'];
          final category = state.uri.queryParameters['category'];
          return _slideFadePage(
            state: state,
            child: CatalogFilterScreen(
              initialGenre: genre,
              initialCategory: category,
            ),
          );
        },
      ),
      GoRoute(
        path: '/settings',
        pageBuilder: (context, state) => _slideFadePage(
          state: state,
          child: const AppSettingsScreen(),
        ),
      ),
      GoRoute(
        path: '/downloads',
        pageBuilder: (context, state) => _slideFadePage(
          state: state,
          child: const DownloadsScreen(),
        ),
      ),
      GoRoute(
        path: '/notifications',
        pageBuilder: (context, state) => _slideFadePage(
          state: state,
          child: Scaffold(
            backgroundColor: const Color(0xFF0A0D16),
            body: NotificationsView(
              showBackButton: true,
              onOpenScheduleTab: () => Navigator.of(context).pop('open_schedule'),
              onOpenMoviesTab: () => Navigator.of(context).pop('open_movies'),
            ),
          ),
        ),
      ),
      GoRoute(
        path: '/nobar',
        pageBuilder: (context, state) => _slideFadePage(
          state: state,
          child: const NobarRoomsScreen(),
        ),
      ),
      GoRoute(
        path: '/nobar/room/:code',
        redirect: (context, state) => state.extra is NobarPlayerArgs ? null : '/nobar',
        pageBuilder: (context, state) {
          final args = state.extra! as NobarPlayerArgs;
          return _slideFadePage(
            state: state,
            child: NobarPlayerScreen(args: args),
          );
        },
      ),
      if (kDebugMode)
        GoRoute(
          path: '/live-notif-preview',
          pageBuilder: (context, state) => _slideFadePage(
            state: state,
            child: const LiveNotifPreviewScreen(),
          ),
        ),
      GoRoute(
        path: '/anime/:id',
        pageBuilder: (context, state) {
          final rawId = state.pathParameters['id'] ?? '';
          final animeId = Uri.decodeComponent(rawId);
          final seedItem =
              state.extra is AnimeItem ? state.extra! as AnimeItem : null;
          return _slideFadePage(
            state: state,
            child: AnimeDetailScreen(
              animeId: animeId,
              seedItem: seedItem,
            ),
          );
        },
      ),
      GoRoute(
        path: '/watch/:animeId',
        pageBuilder: (context, state) {
          final rawId = state.pathParameters['animeId'] ?? '';
          final animeId = Uri.decodeComponent(rawId);
          final epParam = int.tryParse(state.uri.queryParameters['ep'] ?? '');
          final episodeIdParam = state.uri.queryParameters['episodeId'];
          final args = state.extra is StreamPlayerArgs
              ? state.extra! as StreamPlayerArgs
              : StreamPlayerArgs(
                  animeId: animeId,
                  episodeNumber: epParam ?? 1,
                  episodeId: episodeIdParam,
                );
          return _slideFadePage(
            state: state,
            child: StreamPlayerScreen(args: args),
          );
        },
      ),
    ],
  );

  String? pendingRoute;
  String? lastDispatchedRoute;
  DateTime? lastDispatchedAt;

  void dispatchPendingRoute() {
    final route = pendingRoute;
    if (route == null || authService.currentUser == null) return;
    if (router.routerDelegate.currentConfiguration.isEmpty ||
        _isAuthRoute(router.state.matchedLocation)) {
      return;
    }
    pendingRoute = null;
    // Deduplicate MainActivity.onNewIntent and FirebaseMessaging.onMessageOpenedApp firing together.
    final now = DateTime.now();
    if (lastDispatchedRoute == route &&
        lastDispatchedAt != null &&
        now.difference(lastDispatchedAt!) < const Duration(milliseconds: 1500)) {
      return;
    }
    lastDispatchedRoute = route;
    lastDispatchedAt = now;
    router.push(route);
  }

  void schedulePendingRoute() {
    if (pendingRoute == null) return;
    // Defer push until the first frame mounts so cold-start notification taps are never dropped.
    WidgetsBinding.instance.addPostFrameCallback((_) => dispatchPendingRoute());
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void handleNotificationRoute(String route) {
    final clean = route.trim();
    if (!_isAllowedNotificationRoute(clean)) return;
    pendingRoute = clean;
    schedulePendingRoute();
  }

  router.routerDelegate.addListener(schedulePendingRoute);
  SystemNotificationService.setOpenRouteHandler(handleNotificationRoute);
  FcmNotificationService.setOpenRouteHandler(handleNotificationRoute);
  ref.onDispose(() {
    pendingRoute = null;
    router.routerDelegate.removeListener(schedulePendingRoute);
    SystemNotificationService.setOpenRouteHandler(null);
    FcmNotificationService.setOpenRouteHandler(null);
  });

  return router;
});

CustomTransitionPage<void> _slideFadePage({
  required GoRouterState state,
  required Widget child,
}) {
  return CustomTransitionPage<void>(
    key: state.pageKey,
    child: child,
    transitionDuration: const Duration(milliseconds: 300),
    reverseTransitionDuration: const Duration(milliseconds: 240),
    transitionsBuilder: (context, animation, secondaryAnimation, child) {
      final curved = CurvedAnimation(
        parent: animation,
        curve: const Cubic(0.22, 1.0, 0.36, 1.0),
      );
      return FadeTransition(
        opacity: curved,
        child: SlideTransition(
          position: Tween<Offset>(
            begin: const Offset(0.08, 0.0),
            end: Offset.zero,
          ).animate(curved),
          child: child,
        ),
      );
    },
  );
}

CustomTransitionPage<void> _fadePage({
  required GoRouterState state,
  required Widget child,
}) {
  return CustomTransitionPage<void>(
    key: state.pageKey,
    child: child,
    transitionDuration: const Duration(milliseconds: 380),
    transitionsBuilder: (context, animation, secondaryAnimation, child) {
      return FadeTransition(
        opacity: CurvedAnimation(
          parent: animation,
          curve: Curves.easeInOutCubic,
        ),
        child: child,
      );
    },
  );
}

class LeviathanApp extends ConsumerWidget {
  const LeviathanApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final router = ref.watch(goRouterProvider);

    return MaterialApp.router(
      title: 'Leviathan',
      debugShowCheckedModeBanner: false,
      theme: LeviathanTheme.dark(),
      routerConfig: router,
      builder: (context, child) {
        return MaintenanceGate(
          child: Stack(
            children: [
              ?child,
              const LeviathanOfflineBanner(),
              const FloatingPipOverlay(),
              const NetworkSecurityShield(),
              const TitleWatcher(),
            ],
          ),
        );
      },
    );
  }
}
