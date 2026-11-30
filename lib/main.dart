import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:provider/provider.dart';
import 'app.dart';
import 'services/ytdlp/ytdlp_service_windows.dart';
import 'services/ytdlp/ytdlp_service_android.dart';
import 'services/ytdlp/ytdlp_tool_service.dart';
import 'services/ffmpeg/ffmpeg_service_windows.dart';
import 'services/ffmpeg/ffmpeg_service_android.dart';
import 'services/ffmpeg/ffmpeg_tool_service.dart';
import 'services/core/settings_service.dart';
import 'services/cookie/cookie_service.dart';
import 'services/core/auth_service.dart';
import 'services/notification/notification_service.dart';
import 'services/core/logging_service.dart';
import 'services/service_factory.dart';

import 'providers/platform_settings_provider.dart';
import 'providers/video_provider.dart';
import 'providers/download_provider.dart';
import 'providers/mobile_download_provider.dart';
import 'providers/playlist_provider.dart';
import 'providers/update_provider.dart';
import 'providers/tool_update_provider.dart';
import 'providers/search_provider.dart';
import 'providers/navigation_provider.dart';
import 'core/utils/platform_utils.dart';

import 'package:hive_flutter/hive_flutter.dart';
import 'models/download_item.dart';
import 'models/video_info.dart';

void main() {
  Animate.defaultCurve = Curves.easeOutCubic;
  final loggingService = LoggingService();

  // Run app in a guarded zone to catch all async errors
  runZonedGuarded<Future<void>>(
    () async {
      WidgetsFlutterBinding.ensureInitialized();

      FlutterError.onError = (details) {
        loggingService.error(
          'Flutter framework error: ${details.exception}',
          error: details.exception,
          stackTrace: details.stack,
        );
        FlutterError.presentError(details);
      };

      // Initialize services
      final settingsService = SettingsService();
      final authService = services.authService;

      // Batch all independent cold-start I/O in parallel
      await Future.wait([
        loggingService.init(),
        Hive.initFlutter(),
        settingsService.init(),
        services.initializeAll(),
      ]);

      // Register Hive adapters BEFORE any box is opened (fix typeId 33 crash).
      // Guarded so hot-restart / re-init does not throw duplicate registration.
      if (!Hive.isAdapterRegistered(0)) {
        Hive.registerAdapter(DownloadStatusAdapter());
      }
      if (!Hive.isAdapterRegistered(1)) {
        Hive.registerAdapter(DownloadItemAdapter());
      }
      if (!Hive.isAdapterRegistered(3)) {
        Hive.registerAdapter(AudioQualityAdapter());
      }

      loggingService.info('Application starting...', component: 'Main');
      loggingService.info(
        'Session ${loggingService.sessionId}',
        component: 'Main',
      );

      // Limit image cache to reduce memory usage
      PaintingBinding.instance.imageCache.maximumSize = 200;
      PaintingBinding.instance.imageCache.maximumSizeBytes =
          50 * 1024 * 1024; // 50MB

      // Platform-specific initialization
      final isAndroid = PlatformUtils.isAndroid;

      loggingService.info(
        'Platform detected: ${PlatformUtils.platformName}',
        component: 'Main',
      );
      loggingService.info('isAndroid = $isAndroid', component: 'Main');

      // Get platform-specific services
      final cookieService = services.cookieService;
      final notificationService = services.notificationService;

      // Only use WebView path if there's an active login (fetch in parallel on desktop)
      late final bool isLoggedIn;
      String? webViewPath;
      if (isAndroid) {
        isLoggedIn = await cookieService.isLoggedIn;
      } else {
        final results = await Future.wait<dynamic>([
          cookieService.isLoggedIn,
          cookieService.webViewPath,
        ]);
        isLoggedIn = results[0] as bool;
        webViewPath = results[1] as String?;
      }

      final effectiveWebViewPath = isLoggedIn ? webViewPath : null;

      // Create platform-specific yt-dlp and FFmpeg services
      final YtdlpToolService ytdlpService;
      final FfmpegToolService ffmpegService;

      if (isAndroid) {
        // Android: use yt-dlp binary service
        ytdlpService = YtdlpServiceAndroid(
          cookiePath: settingsService.settings.cookiePath,
          webViewPath: effectiveWebViewPath,
          notificationService: notificationService,
        );

        ffmpegService = FfmpegServiceAndroid();

        loggingService.info(
          'Using Android YtdlpServiceAndroid',
          component: 'Main',
        );
      } else {
        // Windows/Desktop: use Process-based yt-dlp service
        ytdlpService = YtdlpService(
          ytdlpPath: settingsService.settings.ytdlpPath,
          cookiePath: settingsService.settings.cookiePath,
          cookieBrowser: settingsService.settings.cookieBrowser,
          webViewPath: effectiveWebViewPath,
          notificationService: notificationService,
        );

        ffmpegService = FfmpegService(
          ffmpegPath: settingsService.settings.ffmpegPath,
        );

        loggingService.info('Using Windows services', component: 'Main');
      }

      // Platform-specific tool initialization:
      // - Desktop: warm yt-dlp via background isolate (offloads Process.run)
      // - Android: skip desktop Process.run probe and defer native init until
      //   after the first frame so cold start isn't contended.
      if (!isAndroid) {
        compute(YtdlpService.checkBinaryAvailable, ytdlpService.ytdlpPath)
            .then((version) {
              if (version != null) {
                ytdlpService.markReady(version);
              } else {
                return ytdlpService.initialize(); // fallback: try download
              }
            })
            .then((_) {
              loggingService.info(
                'yt-dlp service initialized',
                component: 'Main',
              );
            })
            .catchError((e) {
              loggingService.warning(
                'yt-dlp initialization failed: $e',
                component: 'Main',
              );
            });
      }

      runApp(
        MultiProvider(
          providers: [
            ChangeNotifierProvider(
              create: (_) => PlatformSettingsProvider(
                settingsService: settingsService,
                ytdlpService: ytdlpService,
                ffmpegService: ffmpegService,
                cookieService: cookieService,
              )..init(),
            ),
            ChangeNotifierProvider(create: (_) => VideoProvider(ytdlpService)),
            if (PlatformUtils.isMobile)
              ChangeNotifierProvider<MobileDownloadProvider>(
                create: (context) => MobileDownloadProvider(
                  ytdlpService: ytdlpService,
                  cookieService: cookieService,
                  settingsProvider: context.read<PlatformSettingsProvider>(),
                  notificationService: notificationService,
                )..initialize(),
              ),
            ChangeNotifierProvider<DownloadProvider>(
              create: (context) => DownloadProvider(
                ytdlpService,
                notificationService,
                context.read<PlatformSettingsProvider>(),
              ),
            ),
            ChangeNotifierProvider(
              create: (_) => PlaylistProvider(ytdlpService: ytdlpService),
            ),
            ChangeNotifierProvider(
              create: (_) => UpdateProvider(settingsService: settingsService),
            ),
            ChangeNotifierProvider(
              create: (context) => ToolUpdateProvider(
                ytdlpService: ytdlpService,
                ffmpegService: ffmpegService,
                settingsProvider: context.read<PlatformSettingsProvider>(),
              )..init(),
            ),
            ChangeNotifierProvider(
              create: (_) => SearchProvider(ytdlpService: ytdlpService),
            ),
            ChangeNotifierProvider(create: (_) => NavigationProvider()),
            Provider<CookieService>.value(value: cookieService),
            Provider<NotificationService>.value(value: notificationService),
            Provider<LoggingService>.value(value: loggingService),
            Provider<AuthService>.value(value: authService),
          ],
          child: const App(),
        ),
      );

      // Defer nonessential startup checks (Android native warm-up, environment
      // dump) until after the first usable frame is rendered.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (isAndroid) {
          unawaited(
            ytdlpService
                .initialize()
                .then((_) {
                  loggingService.info(
                    'Android yt-dlp service initialized',
                    component: 'Main',
                  );
                })
                .catchError((e) {
                  loggingService.warning(
                    'Android yt-dlp initialization failed: $e',
                    component: 'Main',
                  );
                }),
          );
        }
        Future<void>.delayed(const Duration(milliseconds: 500), () async {
          String appVersion = 'unknown';
          String buildNumber = '0';
          try {
            final info = await PackageInfo.fromPlatform();
            appVersion = info.version;
            buildNumber = info.buildNumber;
          } catch (_) {}
          unawaited(
            loggingService.logEnvironment(
              appVersion: appVersion,
              buildNumber: buildNumber,
              platform: PlatformUtils.platformName,
              ytdlpVersion: null,
              ffmpegVersion: null,
              locale: Platform.localeName,
              extra: {
                'ytdlp path': ytdlpService.ytdlpPath,
                'cookies on': '${settingsService.settings.enableCookies}',
              },
            ),
          );
        });
      });
    },
    (error, stackTrace) {
      // Global error handler for all uncaught async errors
      loggingService.error(
        'Uncaught async error: $error',
        error: error,
        stackTrace: stackTrace,
      );
    },
  );
}
