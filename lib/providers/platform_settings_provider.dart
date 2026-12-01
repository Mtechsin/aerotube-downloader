import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import '../models/app_settings.dart';
import '../services/ytdlp/ytdlp_tool_service.dart';
import '../services/ffmpeg/ffmpeg_tool_service.dart';
import '../services/cookie/cookie_service.dart';
import '../services/core/logging_service.dart';
import '../core/utils/platform_utils.dart';
import '../services/core/android_storage_service.dart';
import '../services/core/settings_service.dart';
import '../services/notification/notification_service.dart';

/// Platform-aware settings provider with Android-specific defaults
class PlatformSettingsProvider extends ChangeNotifier {
  static const MethodChannel _permissionsChannel =
      MethodChannel('com.aerotube.youtube_downloader/permissions');

  final SettingsService _settingsService;
  final YtdlpToolService _ytdlpService;
  final FfmpegToolService _ffmpegService;
  final CookieService _cookieService;
  final AndroidStorageService _androidStorageService = AndroidStorageService();

  bool _isInitialized = false;
  bool _isYtdlpAvailable = false;
  bool _isFfmpegAvailable = false;
  bool _hasCheckedTools = false;
  String? _ytdlpVersion;
  String? _ffmpegVersion;
  DateTime? _cookieFileLastModified;
  String? _cookieFileName;
  bool _isYouTubeLoggedIn = false;
  DateTime? _youTubeLoginTime;
  bool _isBatteryOptimizationIgnored = false;
  bool _isCheckingBatteryOptimization = false;
  String? _deviceManufacturer;
  Future<void> _persistChain = Future<void>.value();
  final Map<String, int> _fieldWriteGen = {};
  String? _lastSettingsError;

  String? get lastSettingsError => _lastSettingsError;

  Future<void> _runOrderedPersist({
    required String fieldKey,
    required AppSettings optimistic,
    required Future<void> Function() persist,
    required AppSettings Function(AppSettings current) rollbackField,
    VoidCallback? onApplied,
    VoidCallback? onRollback,
  }) {
    final gen = (_fieldWriteGen[fieldKey] ?? 0) + 1;
    _fieldWriteGen[fieldKey] = gen;
    _lastSettingsError = null;
    _settingsService.applyInMemory(optimistic);
    onApplied?.call();
    notifyListeners();

    final completer = Completer<void>();
    _persistChain = _persistChain.then((_) async {
      try {
        await persist();
        if (!completer.isCompleted) completer.complete();
      } catch (e, st) {
        LoggingService().error(
          'Failed to persist setting: $e',
          component: 'PlatformSettingsProvider',
          error: e,
          stackTrace: st,
        );
        _lastSettingsError = e.toString();
        if (_fieldWriteGen[fieldKey] == gen) {
          _settingsService.applyInMemory(
            rollbackField(_settingsService.settings),
          );
          onRollback?.call();
        }
        notifyListeners();
        if (!completer.isCompleted) completer.completeError(e, st);
      }
    });
    return completer.future;
  }

  PlatformSettingsProvider({
    required SettingsService settingsService,
    required YtdlpToolService ytdlpService,
    required FfmpegToolService ffmpegService,
    required CookieService cookieService,
  }) : _settingsService = settingsService,
       _ytdlpService = ytdlpService,
       _ffmpegService = ffmpegService,
       _cookieService = cookieService;

  AppSettings get settings => _settingsService.settings;
  bool get isInitialized => _isInitialized;
  bool get isYtdlpAvailable => _isYtdlpAvailable;
  bool get isFfmpegAvailable => _isFfmpegAvailable;
  /// Whether the async tool availability check has completed at least once.
  /// UI should only show "not found" banners when this is true.
  bool get hasCheckedTools => _hasCheckedTools;
  String? get ytdlpVersion => _ytdlpVersion;
  String? get ffmpegVersion => _ffmpegVersion;
  String get activeYtdlpPath => _ytdlpService.ytdlpPath;
  String? get activeFfmpegPath => _ffmpegService.ffmpegPath;

  ThemeMode get themeMode => settings.themeMode;
  /// Whether the pure-black AMOLED dark palette is enabled (only takes
  /// effect while the effective brightness is dark).
  bool get amoledDark => settings.amoledDark;
  DateTime? get cookieFileLastModified => _cookieFileLastModified;
  String? get cookieFileName => _cookieFileName;
  bool get isYouTubeLoggedIn => _isYouTubeLoggedIn;
  bool get isSidebarExpanded => settings.isSidebarExpanded;
  String? get youtubeProfileImageUrl => settings.youtubeProfileImageUrl;
  DateTime? get youTubeLoginTime => _youTubeLoginTime;
  CookieService get cookieService => _cookieService;
  YtdlpToolService get ytdlpService => _ytdlpService;
  FfmpegToolService get ffmpegService => _ffmpegService;
  bool get enableCookies => settings.enableCookies;
  bool get enableLogging => settings.enableLogging;
  bool get isBatteryOptimizationIgnored =>
      PlatformUtils.isAndroid ? _isBatteryOptimizationIgnored : true;
  bool get isCheckingBatteryOptimization =>
      PlatformUtils.isAndroid ? _isCheckingBatteryOptimization : false;
  String? get deviceManufacturer => _deviceManufacturer;

  bool get isAggressiveOem {
    if (!PlatformUtils.isAndroid) return false;
    final m = (_deviceManufacturer ?? '').toLowerCase();
    return m.contains('xiaomi') ||
        m.contains('redmi') ||
        m.contains('poco') ||
        m.contains('oppo') ||
        m.contains('realme') ||
        m.contains('oneplus') ||
        m.contains('vivo') ||
        m.contains('iqoo') ||
        m.contains('huawei') ||
        m.contains('honor');
  }

  String get cookieStatus {
    if (_isYouTubeLoggedIn) {
      return 'Signed in via WebView (Limited)';
    }
    if (settings.cookieBrowser != null &&
        settings.cookieBrowser!.isNotEmpty &&
        settings.cookieBrowser != 'none') {
      return 'Using ${settings.cookieBrowser![0].toUpperCase()}${settings.cookieBrowser!.substring(1)} browser';
    }
    if (settings.cookiePath != null) {
      return 'Using cookies.txt: ${cookieFileName ?? "File Loaded"}';
    }
    return 'None';
  }

  bool get isCookieActive =>
      settings.enableCookies &&
      (_isYouTubeLoggedIn ||
          (settings.cookieBrowser != null &&
              settings.cookieBrowser!.isNotEmpty &&
              settings.cookieBrowser != 'none') ||
          settings.cookiePath != null);

  /// Get default output path based on platform
  Future<String> getDefaultOutputPath() async {
    late final String defaultPath;
    if (PlatformUtils.isAndroid) {
      // Prefer public Downloads/AeroTube when writable; otherwise app-specific
      // storage (never force an unwritable public path).
      defaultPath = await _androidStorageService.getSafeDownloadDirectory();
    } else {
      // Desktop platforms use a dedicated aerotube folder inside Downloads.
      var homeDir =
          Platform.environment['USERPROFILE'] ??
          Platform.environment['HOME'] ??
          '';
      if (homeDir.isEmpty) {
        // USERPROFILE/HOME can be missing in stripped-down shells. Fall back
        // to a writable app directory rather than a relative path.
        try {
          homeDir = (await getApplicationSupportDirectory()).path;
        } catch (_) {
          try {
            homeDir = (await getApplicationDocumentsDirectory()).path;
          } catch (_) {
            homeDir = Directory.systemTemp.path;
          }
        }
        defaultPath = p.join(homeDir, 'aerotube');
      } else {
        defaultPath = p.join(homeDir, 'Downloads', 'aerotube');
      }
    }

    final dir = Directory(defaultPath);
    if (!await dir.exists()) {
      try {
        await dir.create(recursive: true);
      } catch (_) {}
    }
    return defaultPath;
  }

  Future<void> init() async {
    await _settingsService.init();

    // Set or migrate the default output path.
    final currentOutputPath = settings.outputPath;
    if (currentOutputPath == null ||
        currentOutputPath.isEmpty ||
        _shouldMigrateAndroidOutputPath(currentOutputPath)) {      final defaultPath = await getDefaultOutputPath();
      if (currentOutputPath != null &&
          currentOutputPath.isNotEmpty &&
          _shouldMigrateAndroidOutputPath(currentOutputPath) &&
          currentOutputPath != defaultPath) {
        // Migrate any downloaded files from old /Android/data/ path to public directory
        try {
          final oldDir = Directory(currentOutputPath);
          if (await oldDir.exists()) {
            final targetDir = Directory(defaultPath);
            if (!await targetDir.exists()) {
              await targetDir.create(recursive: true);
            }
            await for (final entity in oldDir.list(recursive: false)) {
              if (entity is File) {
                final newFilePath = p.join(defaultPath, p.basename(entity.path));
                final newFile = File(newFilePath);
                if (!await newFile.exists()) {
                  try {
                    await entity.rename(newFilePath);
                  } catch (_) {
                    await entity.copy(newFilePath);
                    await entity.delete();
                  }
                  try {
                    await _androidStorageService.scanMediaFile(newFilePath);
                  } catch (_) {}
                }
              }
            }
          }
        } catch (e) {
          LoggingService().warning(
            'Failed to migrate files from $currentOutputPath to $defaultPath: $e',
            component: 'PlatformSettingsProvider',
          );
        }
      }
      await setOutputPath(defaultPath);
    } else if (PlatformUtils.isAndroid) {
      // A previously saved custom folder may be an SD-card pick (no SAF
      // grant) or otherwise unwritable. Validate on boot and fall back to
      // the public default instead of failing downloads later.
      try {
        final validation = await _androidStorageService
            .validateCustomDirectory(currentOutputPath);
        if (!validation.ok) {
          LoggingService().warning(
            'Saved download folder unusable (${validation.reason}); resetting to default.',
            component: 'PlatformSettingsProvider',
          );
          await setOutputPath(await getDefaultOutputPath());
        }
      } catch (_) {}
    }

    // Update services with saved paths
    if (settings.ytdlpPath != null) {
      _ytdlpService.ytdlpPath = settings.ytdlpPath!;
    }
    if (settings.ffmpegPath != null) {
      _ffmpegService.ffmpegPath = settings.ffmpegPath!;
      _ytdlpService.ffmpegPath = settings.ffmpegPath!;
    }
    if (settings.cookiePath != null) {
      _ytdlpService.cookiePath = settings.cookiePath;
      _updateCookieFileMetadata(settings.cookiePath!);
    }
    if (settings.cookieBrowser != null) {
      _ytdlpService.cookieBrowser = settings.cookieBrowser;
    }
    _ytdlpService.enableCookies = settings.enableCookies;
    // Sync notification toggle with the service on boot.
    try {
      NotificationService.systemNotificationsEnabled =
          settings.enableNotifications;
    } catch (_) {}

    _isInitialized = true;
    notifyListeners();

    // Warm tools and fetch availability after first paint instead of blocking init.
    Future.microtask(() async {
      await _initializeToolsAsync();
      await checkToolsAvailability();
      await refreshBatteryOptimizationStatus();
      await getDeviceManufacturer();

      if (_isFfmpegAvailable && settings.ffmpegPath == null) {
        _ytdlpService.ffmpegPath = _ffmpegService.ffmpegPath;
      }
    });

    // Check YouTube login status in background (don't block cold boot)
    Future.microtask(_checkYouTubeLoginAsync);
  }

  bool _shouldMigrateAndroidOutputPath(String path) {
    if (!PlatformUtils.isAndroid) return false;

    final normalized = path.replaceAll('\\', '/').toLowerCase();
    return normalized.contains('/android/data/');
  }

  @visibleForTesting
  bool shouldMigrateAndroidOutputPath(String path) =>
      _shouldMigrateAndroidOutputPath(path);

  /// True when the WebView user-data dir actually holds cookie material.
  /// A residual empty/partial profile directory is not a real login signal.
  Future<bool> _hasRealWebViewCookies(String webViewPath) async {
    try {
      final dir = Directory(webViewPath);
      if (!await dir.exists()) return false;
      final cookieDb = File(
        p.join(webViewPath, 'Default', 'Network', 'Cookies'),
      );
      if (await cookieDb.exists() && await cookieDb.length() > 0) {
        return true;
      }
      final legacy = File(p.join(webViewPath, 'Cookies'));
      if (await legacy.exists() && await legacy.length() > 0) {
        return true;
      }
      await for (final _ in dir.list(followLinks: false)) {
        return true;
      }
      return false;
    } catch (_) {
      return false;
    }
  }

  /// Check if user is logged into YouTube via WebView cookies
  Future<void> checkYouTubeLoginStatus() async {
    _isYouTubeLoggedIn = await _cookieService.isLoggedIn;
    _youTubeLoginTime = await _cookieService.lastLoginTime;

    // If logged in via WebView, configure ytdlp to use the WebView profile directly
    if (_isYouTubeLoggedIn) {
      final userAgent = await _cookieService.userAgent;
      final webViewPath = await _cookieService.webViewPath;
      if (!PlatformUtils.isAndroid && webViewPath != null) {
        final hasWebViewCookies = await _hasRealWebViewCookies(webViewPath);
        final hasUserCookieSource =
            settings.cookiePath != null ||
            (settings.cookieBrowser != null &&
                settings.cookieBrowser != 'none');
        if (hasUserCookieSource) {
          // H6: never wipe the user's explicit cookie file/browser preference
          // based on a residual WebView profile directory. yt-dlp prioritizes
          // webViewPath, so also leave it unset.
          LoggingService().info(
            'WebView login signal present; keeping explicit cookie file/browser preference',
            component: 'PlatformSettingsProvider',
          );
        } else if (hasWebViewCookies) {
          _ytdlpService.webViewPath = webViewPath;
          _ytdlpService.userAgent = userAgent;
          _ytdlpService.cookiePath = null;
          _ytdlpService.cookieBrowser = null;
          LoggingService().info(
            'YouTube WebView login detected',
            component: 'PlatformSettingsProvider',
          );
          LoggingService().debug(
            'WebView profile path: $webViewPath',
            component: 'PlatformSettingsProvider',
          );
          LoggingService().debug(
            'yt-dlp will use: --cookies-from-browser edge:$webViewPath',
            component: 'PlatformSettingsProvider',
          );
        } else {
          LoggingService().warning(
            'WebView login uncertain (no cookies under $webViewPath); leaving cookie settings unchanged',
            component: 'PlatformSettingsProvider',
          );
        }
      } else {
        _ytdlpService.userAgent = userAgent;
        LoggingService().info(
          'Android: Set user agent from WebView for yt-dlp',
          component: 'PlatformSettingsProvider',
        );
      }
    }

    notifyListeners();
  }

  /// Check YouTube login in background without blocking
  Future<void> _checkYouTubeLoginAsync() async {
    await checkYouTubeLoginStatus();
  }

  /// Called after successful YouTube login
  Future<void> onYouTubeLoginComplete() async {
    await checkYouTubeLoginStatus();
  }

  /// Logout from YouTube (clear saved cookies)
  Future<void> logoutFromYouTube() async {
    // Capture cookie paths BEFORE clearCookies(). On Android the
    // CookieService.cookieFilePath getter may return null after the login
    // state flips, which previously made cookies.txt cleanup unreachable.
    final cookieServicePath = await _cookieService.cookieFilePath;
    final settingsCookiePath = settings.cookiePath;
    final ytdlpCookiePath = _ytdlpService.cookiePath;
    final activeCookiePath =
        ytdlpCookiePath ?? settingsCookiePath ?? cookieServicePath;

    await _cookieService.clearCookies();
    _isYouTubeLoggedIn = false;
    _youTubeLoginTime = null;
    await setYoutubeProfileImageUrl(null);

    // Delete the WebView-exported Netscape cookies.txt (and any other
    // captured cookie path) if it is still on disk. clearCookies() on the
    // Android service also deletes known artifacts; this covers custom paths.
    if (activeCookiePath != null) {
      try {
        final cookieFile = File(activeCookiePath);
        if (await cookieFile.exists()) {
          await cookieFile.delete();
          LoggingService().info(
            'Deleted cookie file at $activeCookiePath on logout',
            component: 'PlatformSettingsProvider',
          );
        }
      } catch (e) {
        LoggingService().warning(
          'Failed to delete cookie file $activeCookiePath: $e',
          component: 'PlatformSettingsProvider',
          error: e,
        );
      }
    }

    // Always drop cookie configuration on logout — a stale path after
    // logout would keep sending dead cookies to yt-dlp.
    _ytdlpService.cookiePath = null;
    _ytdlpService.webViewPath = null;
    _ytdlpService.userAgent = null;
    _ytdlpService.enableCookies = false;
    await _settingsService.setCookiePath(null);
    await setEnableCookies(false);
    _cookieFileLastModified = null;
    _cookieFileName = null;

    notifyListeners();
  }

  Future<void> checkToolsAvailability() async {
    _isYtdlpAvailable = await _ytdlpService.isAvailable();
    _isFfmpegAvailable = _ffmpegService.isAvailable;

    if (_isYtdlpAvailable) {
      _ytdlpVersion = await _ytdlpService.getVersion();
    }
    if (_isFfmpegAvailable) {
      _ffmpegVersion = await _ffmpegService.getVersion();
    }

    _hasCheckedTools = true;
    notifyListeners();
  }

  /// Initialize tools in background without blocking
  Future<void> _initializeToolsAsync() async {
    try {
      await _ytdlpService.initialize();
      await _ffmpegService.initialize();
    } catch (e, stackTrace) {
      LoggingService().warning(
        'Background tool initialization encountered an issue: $e',
        component: 'PlatformSettingsProvider',
        error: e,
        stackTrace: stackTrace,
      );
    }
  }

  Future<void> setThemeMode(ThemeMode mode) {
    final prev = settings.themeMode;
    return _runOrderedPersist(
      fieldKey: 'themeMode',
      optimistic: settings.copyWith(themeMode: mode),
      persist: () => _settingsService.setThemeMode(mode, updateInMemory: false),
      rollbackField: (c) => c.copyWith(themeMode: prev),
    );
  }

  Future<void> setAmoledDark(bool value) {
    final prev = settings.amoledDark;
    return _runOrderedPersist(
      fieldKey: 'amoledDark',
      optimistic: settings.copyWith(amoledDark: value),
      persist: () =>
          _settingsService.setAmoledDark(value, updateInMemory: false),
      rollbackField: (c) => c.copyWith(amoledDark: prev),
    );
  }

  Future<void> setYtdlpPath(String? path) async {
    await _settingsService.setYtdlpPath(path);
    if (path != null) {
      _ytdlpService.ytdlpPath = path;
    } else {
      // Re-initialize to restore managed path
      await _ytdlpService.initialize(force: true);
    }
    await checkToolsAvailability();
  }

  Future<void> setFfmpegPath(String? path) async {
    await _settingsService.setFfmpegPath(path);
    _ffmpegService.ffmpegPath = path;
    _ytdlpService.ffmpegPath = path;
    await checkToolsAvailability();
  }

  Future<void> setOutputPath(String path) async {
    await _settingsService.setOutputPath(path);
    notifyListeners();
  }

  Future<void> setCookiePath(String? path) async {
    await _settingsService.setCookiePath(path);
    _ytdlpService.cookiePath = path;
    if (path != null) {
      // H5: an explicit cookies file wins over any browser preference.
      await _settingsService.setCookieBrowser(null);
      _ytdlpService.cookieBrowser = null;
      _updateCookieFileMetadata(path);
    } else {
      _cookieFileLastModified = null;
      _cookieFileName = null;
    }
    notifyListeners();
  }

  void _updateCookieFileMetadata(String path) {
    try {
      final file = File(path);
      if (file.existsSync()) {
        _cookieFileLastModified = file.lastModifiedSync();
        _cookieFileName = file.path.split(Platform.pathSeparator).last;
      }
    } catch (e) {
      LoggingService().error(
        'Failed to get cookie file metadata: $e',
        component: 'PlatformSettingsProvider',
      );
    }
  }

  Future<void> setCookieBrowser(String? browser) async {
    await _settingsService.setCookieBrowser(browser);
    _ytdlpService.cookieBrowser = browser;
    if (browser != null && browser != 'none') {
      // H5: clear and persist cookiePath=null so a stale file path does not
      // come back on restart and fight the browser preference.
      await _settingsService.setCookiePath(null);
      _ytdlpService.cookiePath = null;
      _cookieFileLastModified = null;
      _cookieFileName = null;
    }
    notifyListeners();
  }

  Future<void> setYoutubeProfileImageUrl(String? url) async {
    await _settingsService.setYoutubeProfileImageUrl(url);
    notifyListeners();
  }

  Future<void> setDefaultQuality(String quality) {
    final prev = settings.defaultQuality;
    return _runOrderedPersist(
      fieldKey: 'defaultQuality',
      optimistic: settings.copyWith(defaultQuality: quality),
      persist: () =>
          _settingsService.setDefaultQuality(quality, updateInMemory: false),
      rollbackField: (c) => c.copyWith(defaultQuality: prev),
    );
  }

  Future<void> setEmbedThumbnail(bool value) {
    final prev = settings.embedThumbnail;
    return _runOrderedPersist(
      fieldKey: 'embedThumbnail',
      optimistic: settings.copyWith(embedThumbnail: value),
      persist: () =>
          _settingsService.setEmbedThumbnail(value, updateInMemory: false),
      rollbackField: (c) => c.copyWith(embedThumbnail: prev),
    );
  }

  Future<void> setEmbedMetadata(bool value) {
    final prev = settings.embedMetadata;
    return _runOrderedPersist(
      fieldKey: 'embedMetadata',
      optimistic: settings.copyWith(embedMetadata: value),
      persist: () =>
          _settingsService.setEmbedMetadata(value, updateInMemory: false),
      rollbackField: (c) => c.copyWith(embedMetadata: prev),
    );
  }

  Future<void> setEnableCookies(bool value) {
    final prev = settings.enableCookies;
    return _runOrderedPersist(
      fieldKey: 'enableCookies',
      optimistic: settings.copyWith(enableCookies: value),
      persist: () =>
          _settingsService.setEnableCookies(value, updateInMemory: false),
      rollbackField: (c) => c.copyWith(enableCookies: prev),
      onApplied: () => _ytdlpService.enableCookies = value,
      onRollback: () => _ytdlpService.enableCookies = prev,
    );
  }

  Future<void> refreshBatteryOptimizationStatus() async {
    if (!PlatformUtils.isAndroid) {
      _isBatteryOptimizationIgnored = true;
      return;
    }

    _isCheckingBatteryOptimization = true;
    notifyListeners();

    try {
      final ignored = await _permissionsChannel
          .invokeMethod<bool>('isIgnoringBatteryOptimizations');
      _isBatteryOptimizationIgnored = ignored ?? false;
    } catch (e, stackTrace) {
      LoggingService().warning(
        'Failed to check battery optimization status: $e',
        component: 'PlatformSettingsProvider',
        error: e,
        stackTrace: stackTrace,
      );
      _isBatteryOptimizationIgnored = false;
    } finally {
      _isCheckingBatteryOptimization = false;
      notifyListeners();
    }
  }

  /// Opens the system "Allow unrestricted battery?" dialog and waits for
  /// the user's response. Returns true when the exemption is granted.
  Future<bool> requestBatteryOptimizationExemption() async {
    if (!PlatformUtils.isAndroid) return false;

    _isCheckingBatteryOptimization = true;
    notifyListeners();

    try {
      // The native side uses registerForActivityResult — this Future
      // completes only after the user taps Allow or Deny.
      final granted = await _permissionsChannel
          .invokeMethod<bool>('requestIgnoreBatteryOptimizations');
      _isBatteryOptimizationIgnored = granted ?? false;
      return _isBatteryOptimizationIgnored;
    } catch (e, stackTrace) {
      LoggingService().warning(
        'Failed to request battery optimization exemption: $e',
        component: 'PlatformSettingsProvider',
        error: e,
        stackTrace: stackTrace,
      );
      // Re-check in case the state changed despite the error.
      try {
        final ignored = await _permissionsChannel
            .invokeMethod<bool>('isIgnoringBatteryOptimizations');
        _isBatteryOptimizationIgnored = ignored ?? false;
      } catch (_) {}
      return _isBatteryOptimizationIgnored;
    } finally {
      _isCheckingBatteryOptimization = false;
      notifyListeners();
    }
  }

  /// Opens Android's battery-optimization list page so the user can set the
  /// app to "Unrestricted" manually (needed on OEMs that suppress the direct
  /// dialog). Returns true when the page was opened.
  Future<bool> openBatteryOptimizationSettings() async {
    if (!PlatformUtils.isAndroid) return false;

    try {
      final opened = await _permissionsChannel
          .invokeMethod<bool>('openBatteryOptimizationSettings');
      return opened ?? false;
    } catch (e, stackTrace) {
      LoggingService().warning(
        'Failed to open battery optimization settings: $e',
        component: 'PlatformSettingsProvider',
        error: e,
        stackTrace: stackTrace,
      );
      return false;
    }
  }

  /// Query device manufacturer from native layer.
  Future<String?> getDeviceManufacturer() async {
    if (!PlatformUtils.isAndroid) return null;
    if (_deviceManufacturer != null) return _deviceManufacturer;
    try {
      final m = await _permissionsChannel
          .invokeMethod<String>('getDeviceManufacturer');
      _deviceManufacturer = m;
      notifyListeners();
      return m;
    } catch (e, stackTrace) {
      LoggingService().warning(
        'Failed to get device manufacturer: $e',
        component: 'PlatformSettingsProvider',
        error: e,
        stackTrace: stackTrace,
      );
      return null;
    }
  }

  /// Launch OEM autostart / battery management activity.
  Future<bool> openOemAutostartSettings() async {
    if (!PlatformUtils.isAndroid) return false;
    try {
      final opened = await _permissionsChannel
          .invokeMethod<bool>('openOemAutostartSettings');
      return opened ?? false;
    } catch (e, stackTrace) {
      LoggingService().warning(
        'Failed to open OEM autostart settings: $e',
        component: 'PlatformSettingsProvider',
        error: e,
        stackTrace: stackTrace,
      );
      return false;
    }
  }

  // Getters for new settings
  bool get isYtdlpManaged => settings.isYtdlpManaged;
  String? get outputPath => settings.outputPath;
  int get maxConcurrentDownloads => settings.maxConcurrentDownloads;
  String get defaultQuality => settings.defaultQuality;
  bool get embedThumbnail => settings.embedThumbnail;
  bool get embedMetadata => settings.embedMetadata;
  bool get autoMergeStreams => settings.autoMergeStreams;
  String get defaultSubtitleLanguage => settings.defaultSubtitleLanguage;

  Color? get accentColor => settings.accentColorValue != null
      ? Color(settings.accentColorValue!)
      : null;
  bool get enableAnimations => settings.enableAnimations;

  bool get enableNotifications => settings.enableNotifications;
  bool get autoCheckUpdates => settings.autoCheckUpdates;
  bool get sponsorBlockEnabled => settings.sponsorBlockEnabled;
  bool get useDownloadArchive => settings.useDownloadArchive;
  bool get onboardingComplete => settings.onboardingComplete;
  bool get ytdlpAutoUpdated => settings.ytdlpAutoUpdated;

  // New Setters
  Future<void> setIsYtdlpManaged(bool value) async {
    await _settingsService.setIsYtdlpManaged(value);
    notifyListeners();
  }

  Future<void> setMaxConcurrentDownloads(int value) {
    if (settings.maxConcurrentDownloads == value) return Future.value();
    final prev = settings.maxConcurrentDownloads;
    return _runOrderedPersist(
      fieldKey: 'maxConcurrentDownloads',
      optimistic: settings.copyWith(maxConcurrentDownloads: value),
      persist: () => _settingsService.setMaxConcurrentDownloads(
        value,
        updateInMemory: false,
      ),
      rollbackField: (c) => c.copyWith(maxConcurrentDownloads: prev),
    );
  }

  Future<void> setAutoMergeStreams(bool value) {
    final prev = settings.autoMergeStreams;
    return _runOrderedPersist(
      fieldKey: 'autoMergeStreams',
      optimistic: settings.copyWith(autoMergeStreams: value),
      persist: () =>
          _settingsService.setAutoMergeStreams(value, updateInMemory: false),
      rollbackField: (c) => c.copyWith(autoMergeStreams: prev),
    );
  }

  Future<void> setDefaultSubtitleLanguage(String languageCode) {
    final prev = settings.defaultSubtitleLanguage;
    return _runOrderedPersist(
      fieldKey: 'defaultSubtitleLanguage',
      optimistic: settings.copyWith(defaultSubtitleLanguage: languageCode),
      persist: () => _settingsService.setDefaultSubtitleLanguage(
        languageCode,
        updateInMemory: false,
      ),
      rollbackField: (c) => c.copyWith(defaultSubtitleLanguage: prev),
    );
  }

  Future<void> setAccentColor(Color? color) {
    final prev = settings.accentColorValue;
    return _runOrderedPersist(
      fieldKey: 'accentColorValue',
      optimistic: settings.copyWith(accentColorValue: color?.toARGB32()),
      persist: () => _settingsService.setAccentColor(
        color?.toARGB32(),
        updateInMemory: false,
      ),
      rollbackField: (c) => c.copyWith(accentColorValue: prev),
    );
  }

  Future<void> setEnableAnimations(bool value) {
    final prev = settings.enableAnimations;
    return _runOrderedPersist(
      fieldKey: 'enableAnimations',
      optimistic: settings.copyWith(enableAnimations: value),
      persist: () =>
          _settingsService.setEnableAnimations(value, updateInMemory: false),
      rollbackField: (c) => c.copyWith(enableAnimations: prev),
    );
  }

  Future<void> setEnableNotifications(bool value) {
    final prev = settings.enableNotifications;
    return _runOrderedPersist(
      fieldKey: 'enableNotifications',
      optimistic: settings.copyWith(enableNotifications: value),
      persist: () => _settingsService.setEnableNotifications(
        value,
        updateInMemory: false,
      ),
      rollbackField: (c) => c.copyWith(enableNotifications: prev),
      onApplied: () {
        try {
          NotificationService.systemNotificationsEnabled = value;
        } catch (_) {}
      },
      onRollback: () {
        try {
          NotificationService.systemNotificationsEnabled = prev;
        } catch (_) {}
      },
    );
  }

  Future<void> setAutoCheckUpdates(bool value) {
    final prev = settings.autoCheckUpdates;
    return _runOrderedPersist(
      fieldKey: 'autoCheckUpdates',
      optimistic: settings.copyWith(autoCheckUpdates: value),
      persist: () =>
          _settingsService.setAutoCheckUpdates(value, updateInMemory: false),
      rollbackField: (c) => c.copyWith(autoCheckUpdates: prev),
    );
  }

  Future<void> setSponsorBlockEnabled(bool value) {
    final prev = settings.sponsorBlockEnabled;
    return _runOrderedPersist(
      fieldKey: 'sponsorBlockEnabled',
      optimistic: settings.copyWith(sponsorBlockEnabled: value),
      persist: () =>
          _settingsService.setSponsorBlockEnabled(value, updateInMemory: false),
      rollbackField: (c) => c.copyWith(sponsorBlockEnabled: prev),
    );
  }

  Future<void> setEnableLogging(bool value) {
    final prev = settings.enableLogging;
    return _runOrderedPersist(
      fieldKey: 'enableLogging',
      optimistic: settings.copyWith(enableLogging: value),
      persist: () async {
        await _settingsService.setEnableLogging(value, updateInMemory: false);
        await LoggingService().setEnabled(value);
      },
      rollbackField: (c) => c.copyWith(enableLogging: prev),
    );
  }

  Future<void> setUseDownloadArchive(bool value) {
    final prev = settings.useDownloadArchive;
    return _runOrderedPersist(
      fieldKey: 'useDownloadArchive',
      optimistic: settings.copyWith(useDownloadArchive: value),
      persist: () =>
          _settingsService.setUseDownloadArchive(value, updateInMemory: false),
      rollbackField: (c) => c.copyWith(useDownloadArchive: prev),
    );
  }

  Future<void> setOnboardingComplete(bool value) async {
    await _settingsService.setOnboardingComplete(value);
    notifyListeners();
  }

  Future<void> setSidebarExpanded(bool value) async {
    final future = _settingsService.setSidebarExpanded(value);
    notifyListeners();
    await future;
  }

  Future<void> setYtdlpAutoUpdated(bool value) async {
    await _settingsService.setYtdlpAutoUpdated(value);
    notifyListeners();
  }


  /// Get Android storage info
  Future<Map<String, dynamic>> getAndroidStorageInfo() async {
    if (!PlatformUtils.isAndroid) {
      return {'platform': 'Not Android'};
    }
    return await _androidStorageService.getStorageInfo();
  }

  bool _isDisposed = false;

  @override
  void notifyListeners() {
    if (_isDisposed) return;
    super.notifyListeners();
  }

  @override
  void dispose() {
    _isDisposed = true;
    super.dispose();
  }

  /// Check if running on mobile
  bool get isMobile => PlatformUtils.isMobile;

  /// Check if running on Android
  bool get isAndroid => PlatformUtils.isAndroid;
}
