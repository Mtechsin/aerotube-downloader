import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:provider/provider.dart';
import 'core/theme/app_theme.dart';
import 'core/theme/app_motion.dart';
import 'core/theme/tokens/colors.dart';
import 'providers/download_provider.dart';
import 'providers/platform_settings_provider.dart';
import 'providers/navigation_provider.dart';
import 'services/notification/notification_service.dart';
import 'services/deep_link_handler.dart';
import 'ui/screens/home_screen.dart';
import 'ui/screens/search_screen.dart';
import 'ui/screens/downloads_screen.dart';
import 'ui/screens/settings_screen.dart';
import 'ui/screens/youtube_login_screen.dart';
import 'ui/screens/mobile_home_layout.dart';
import 'ui/screens/onboarding_screen.dart';
import 'ui/widgets/update_dialog.dart';
import 'ui/widgets/navigation/app_navigation_rail.dart';
import 'ui/widgets/floating_progress_overlay.dart';
import 'core/utils/platform_utils.dart';
import 'providers/update_provider.dart';
import 'ui/components/components.dart';

class App extends StatefulWidget {
  const App({super.key});
  @override
  State<App> createState() => _AppState();
}

class _AppState extends State<App> with TickerProviderStateMixin {
  bool _hasAnimatedIn = false;
  bool _onboardingComplete = false;
  bool _hasCheckedUpdates = false;
  late final AnimationController _entranceController;
  final _navigatorKey = GlobalKey<NavigatorState>();
  final _deepLinkHandler = DeepLinkHandler();
  static const _screens = [
    HomeScreen(),
    SearchScreen(),
    DownloadsScreen(),
    SettingsScreen(),
  ];
  @override
  void initState() {
    super.initState();
    _entranceController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 200),
    );
    if (PlatformUtils.isAndroid) {
      _onboardingComplete = context
          .read<PlatformSettingsProvider>()
          .onboardingComplete;
    } else {
      _onboardingComplete = true;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (!_hasAnimatedIn) {
        _entranceController.forward();
        _hasAnimatedIn = true;
      }
      if (_onboardingComplete) {
        _deepLinkHandler.init(context, navigatorKey: _navigatorKey);
      }
    });
  }

  @override
  void dispose() {
    _deepLinkHandler.dispose();
    _entranceController.dispose();
    super.dispose();
  }

  Future<void> _checkForUpdates() async {
    if (!mounted) return;
    final updateProvider = context.read<UpdateProvider>();
    await updateProvider.checkOnStartup();
    if (!mounted) return;
    final navContext = _navigatorKey.currentContext;
    if (updateProvider.hasUpdate && navContext != null && navContext.mounted) {
      showDialog(
        context: navContext,
        barrierDismissible: false,
        builder: (_) => const UpdateDialog(),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final notificationService = context.read<NotificationService>();
    final themeMode = context.select<PlatformSettingsProvider, ThemeMode>(
      (p) => p.themeMode,
    );
    final amoledDark = context.select<PlatformSettingsProvider, bool>(
      (p) => p.amoledDark,
    );
    final needsOnboarding =
        PlatformUtils.isAndroid &&
        context.select<PlatformSettingsProvider, bool>(
          (p) => !p.onboardingComplete && !_onboardingComplete,
        );
    return MaterialApp(
      navigatorKey: _navigatorKey,
      scaffoldMessengerKey: notificationService.scaffoldMessengerKey,
      title: 'AeroTube',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.lightTheme,
      darkTheme:
          amoledDark && themeMode != ThemeMode.light
              ? AppTheme.amoledDarkTheme
              : AppTheme.darkTheme,
      themeMode: themeMode,
      // Flutter 3.47's Windows AccessibilityBridge (ui::AXTree) crashes with
      // 0xc0000005 on dynamic tree mutations (sidebar collapse, tool-check
      // overlays). ExcludeSemantics keeps the Windows AXTree empty and stable.
      builder: PlatformUtils.isWindows
          ? (context, child) =>
                ExcludeSemantics(child: child ?? const SizedBox.shrink())
          : null,
      routes: {'/youtube_login': (context) => const YoutubeLoginScreen()},
      home: needsOnboarding
          ? OnboardingScreen(
              onComplete: () async {
                await context
                    .read<PlatformSettingsProvider>()
                    .setOnboardingComplete(true);
                if (mounted) {
                  setState(() => _onboardingComplete = true);
                  _deepLinkHandler.init(
                    this.context,
                    navigatorKey: _navigatorKey,
                  );
                }
              },
            )
          : Builder(
              builder: (context) {
                if (!_hasCheckedUpdates) {
                  WidgetsBinding.instance.addPostFrameCallback((_) {
                    if (!mounted || _hasCheckedUpdates) return;
                    _hasCheckedUpdates = true;
                    _checkForUpdates();
                  });
                }
                if (PlatformUtils.isMobile) {
                  return Stack(
                    children: [
                      const MobileShell(
                        screens: [
                          MobileHomeLayout(),
                          SearchScreen(),
                          DownloadsScreen(),
                          SettingsScreen(),
                        ],
                      ),
                      // PF8: RepaintBoundary isolates overlay repaints from main scaffold
                      // Hide when SettingsScreen is active (local overlay already handles it)
                      Selector<NavigationProvider, int>(
                        selector: (_, p) => p.currentIndex,
                        builder: (context, idx, _) => idx == 3
                            ? const SizedBox.shrink()
                            : const RepaintBoundary(
                                child: FloatingProgressOverlay(),
                              ),
                      ),
                    ],
                  );
                }
                final isCompactDesktop =
                    MediaQuery.sizeOf(context).width < 600;
                return Stack(
                  children: [
                    CallbackShortcuts(
                      bindings: <ShortcutActivator, VoidCallback>{
                        const SingleActivator(
                          LogicalKeyboardKey.digit1,
                          control: true,
                        ): () {
                          context.read<NavigationProvider>().switchToHome();
                        },
                        const SingleActivator(
                          LogicalKeyboardKey.digit2,
                          control: true,
                        ): () {
                          context.read<NavigationProvider>().switchToSearch();
                        },
                        const SingleActivator(
                          LogicalKeyboardKey.keyF,
                          control: true,
                        ): () {
                          context.read<NavigationProvider>().switchToSearch();
                        },
                        const SingleActivator(
                          LogicalKeyboardKey.digit3,
                          control: true,
                        ): () {
                          context.read<NavigationProvider>().switchToLibrary();
                        },
                        const SingleActivator(
                          LogicalKeyboardKey.digit4,
                          control: true,
                        ): () {
                          context.read<NavigationProvider>().switchToSettings();
                        },
                        const SingleActivator(
                          LogicalKeyboardKey.comma,
                          control: true,
                        ): () {
                          context.read<NavigationProvider>().switchToSettings();
                        },
                        const SingleActivator(
                          LogicalKeyboardKey.keyB,
                          control: true,
                        ): () {
                          final sp = context.read<PlatformSettingsProvider>();
                          if (MediaQuery.sizeOf(context).width >=
                              AppNavigationRail.wideWindowBreakpoint) {
                            sp.setSidebarExpanded(!sp.isSidebarExpanded);
                          }
                        },
                      },
                      child: Focus(
                        autofocus: true,
                        child: Scaffold(
                          backgroundColor: Theme.of(
                            context,
                          ).scaffoldBackgroundColor,
                          bottomNavigationBar: isCompactDesktop
                              ? const _CompactDesktopBottomBar()
                              : null,
                          body: Row(
                            children: [
                              if (!isCompactDesktop)
                                AppNavigationRail(
                                  entranceController: _entranceController,
                                ),
                              Expanded(
                                child: RepaintBoundary(
                                  child: Selector<NavigationProvider, int>(
                                    selector: (_, p) => p.currentIndex,
                                    builder: (context, currentIndex, _) {
                                      return Column(
                                        children: [
                                          // 56 px top strip with breadcrumb and readiness pill
                                          AeroDesktopTopStrip(
                                            currentIndex: currentIndex,
                                          ),
                                          Expanded(
                                            child: Center(
                                              child: ConstrainedBox(
                                                constraints:
                                                    const BoxConstraints(
                                                      maxWidth: 1100,
                                                    ),
                                                child: AeroTabTransitionStack(
                                                  index: currentIndex,
                                                  duration: appMotionDuration(
                                                    context,
                                                    AppMotion.medium,
                                                  ),
                                                  children: _screens,
                                                ),
                                              ),
                                            ),
                                          ),
                                          // Mini download tray docked at bottom of content
                                          const MiniDownloadTray(),
                                        ],
                                      );
                                    },
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    // PF8: RepaintBoundary isolates overlay repaints from main scaffold
                    Selector<NavigationProvider, int>(
                      selector: (_, p) => p.currentIndex,
                      builder: (context, idx, _) => idx == 3
                          ? const SizedBox.shrink()
                          : const RepaintBoundary(
                              child: FloatingProgressOverlay(
                                showDownloadProgress: false,
                              ),
                            ),
                    ),
                  ],
                );
              },
            ),
    );
  }
}

/// Bottom navigation bar shown on desktop when the window is narrower than
/// 600 px so the full width remains available for content.
class _CompactDesktopBottomBar extends StatelessWidget {
  const _CompactDesktopBottomBar();

  @override
  Widget build(BuildContext context) {
    final colors = context.aero;
    final currentIndex = context.select<NavigationProvider, int>(
      (p) => p.currentIndex,
    );
    final activeCount = context.select<DownloadProvider, int>(
      (p) => p.activeCount,
    );

    return Container(
      decoration: BoxDecoration(
        color: colors.surface1,
        border: Border(top: BorderSide(color: colors.outline)),
      ),
      child: NavigationBar(
        height: 62,
        backgroundColor: Colors.transparent,
        elevation: 0,
        selectedIndex: currentIndex,
        onDestinationSelected: (i) =>
            context.read<NavigationProvider>().setIndex(i),
        destinations: [
          const NavigationDestination(
            icon: Icon(Symbols.home_rounded),
            selectedIcon: Icon(Symbols.home_rounded, fill: 1),
            label: 'Home',
          ),
          const NavigationDestination(
            icon: Icon(Symbols.search_rounded),
            selectedIcon: Icon(Symbols.search_rounded, fill: 1),
            label: 'Search',
          ),
          NavigationDestination(
            icon: Badge(
              isLabelVisible: activeCount > 0,
              label: Text(activeCount > 99 ? '99+' : '$activeCount'),
              child: const Icon(Symbols.download_rounded),
            ),
            selectedIcon: Badge(
              isLabelVisible: activeCount > 0,
              label: Text(activeCount > 99 ? '99+' : '$activeCount'),
              child: const Icon(Symbols.download_rounded, fill: 1),
            ),
            label: 'Library',
          ),
          const NavigationDestination(
            icon: Icon(Symbols.settings_rounded),
            selectedIcon: Icon(Symbols.settings_rounded, fill: 1),
            label: 'Settings',
          ),
        ],
      ),
    );
  }
}
