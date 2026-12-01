import 'package:material_symbols_icons/symbols.dart';
import 'package:flutter/material.dart';
import 'dart:io';
import 'dart:collection';
import 'package:path/path.dart' as p;
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_win_floating/webview_win_floating.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';
import '../../providers/platform_settings_provider.dart';
import '../../core/utils/platform_utils.dart';
import '../../services/core/logging_service.dart';

class YoutubeLoginScreen extends StatefulWidget {
  const YoutubeLoginScreen({super.key});

  @override
  State<YoutubeLoginScreen> createState() => _YoutubeLoginScreenState();
}

class _YoutubeLoginScreenState extends State<YoutubeLoginScreen> {
  WinWebViewController? _windowsController;
  InAppWebViewController? _mobileWebViewController;
  bool _isInitialized = false;
  String? _errorMessage;
  String? _mobileError;

  static bool _isYouTubeHost(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null || uri.scheme != 'https') return false;
    final host = uri.host.toLowerCase();
    return host == 'youtube.com' || host.endsWith('.youtube.com');
  }

  static bool _isAllowedLoginNavigation(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null) return false;
    if (uri.scheme == 'about' && uri.path == 'blank') return true;
    if (uri.scheme != 'https') return false;
    final host = uri.host.toLowerCase();
    const allowedExact = {
      'youtube.com',
      'google.com',
      'gstatic.com',
      'googleusercontent.com',
      'ggpht.com',
    };
    return allowedExact.any(
      (domain) => host == domain || host.endsWith('.$domain'),
    );
  }

  static bool _isValidProfileImageUrl(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null || uri.scheme != 'https') return false;
    final host = uri.host.toLowerCase();
    return host == 'ggpht.com' ||
        host.endsWith('.ggpht.com') ||
        host == 'googleusercontent.com' ||
        host.endsWith('.googleusercontent.com');
  }

  static String _sanitizeCookieField(String value) =>
      value.replaceAll(RegExp(r'[\r\n\t]'), '');

  @override
  void initState() {
    super.initState();
    if (PlatformUtils.isMobile) {
      _initMobileWebView();
    } else {
      _initWindowsWebView();
    }
  }

  Future<void> _initWindowsWebView() async {
    try {
      _windowsController = WinWebViewController();
      await _windowsController!.setJavaScriptMode(JavaScriptMode.unrestricted);
      await _windowsController!.setNavigationDelegate(
        WinNavigationDelegate(
          onPageStarted: (url) {
            if (_isYouTubeHost(url)) {
              _extractProfilePicture();
            }
          },
          onNavigationRequest: (request) {
            if (_isAllowedLoginNavigation(request.url)) {
              return NavigationDecision.navigate;
            }
            return NavigationDecision.prevent;
          },
        ),
      );
      await _windowsController!.loadRequest(Uri.parse('https://m.youtube.com'));
      if (mounted) {
        setState(() => _isInitialized = true);
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _errorMessage =
              'Failed to initialize WebView: $e\n\n'
              'Make sure Microsoft Edge WebView2 Runtime is installed.';
        });
      }
    }
  }

  Future<void> _exportWindowsCookiesForYtdlp() async {
    if (_windowsController == null) return;

    try {
      // HttpOnly cookies (SID, HSID, SSID, LOGIN_INFO) cannot be read via
      // JavaScript document.cookie. Fall back to Edge browser cookies which
      // can access them through native APIs.
      final provider = context.read<PlatformSettingsProvider>();
      if (!provider.enableCookies) {
        await provider.setEnableCookies(true);
      }
      await provider.setCookieBrowser('edge');

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Will use Edge browser cookies for yt-dlp'),
            duration: Duration(seconds: 3),
          ),
        );
      }
    } catch (e) {
      LoggingService().error(
        'Failed to set up Windows cookie export: $e',
        component: 'YoutubeLoginScreen',
        error: e,
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Failed to configure cookie export'),
            duration: Duration(seconds: 3),
          ),
        );
      }
    }
  }

  Future<void> _extractProfilePicture() async {
    if (_windowsController == null) return;

    try {
      await Future.delayed(const Duration(seconds: 4));
      if (!mounted) return;

      final result = await _windowsController!.runJavaScriptReturningResult('''
        (function() {
          try {
            var img = document.querySelector('button#avatar-btn img') || document.querySelector('img#img.style-scope.yt-img-shadow');
            if (!img) {
               var images = document.querySelectorAll('img[src*="yt3.ggpht.com"]');
               for (var i=0; i<images.length; i++) {
                 if(images[i].width > 16 && images[i].height > 16) return images[i].src;
               }
            }
            if (!img) return null;
            return img.src;
          } catch(e) {
            return null;
          }
        })();
      ''');

      final rawAvatar = result.toString();
      if (_isValidProfileImageUrl(rawAvatar)) {
        if (mounted) {
          final provider = context.read<PlatformSettingsProvider>();
          if (provider.youtubeProfileImageUrl != rawAvatar) {
            provider.setYoutubeProfileImageUrl(rawAvatar);
          }
        }
      }
    } catch (e) {
      LoggingService().error(
        'Profile picture extraction failed: $e',
        component: 'YoutubeLoginScreen',
        error: e,
      );
    }
  }

  Future<void> _initMobileWebView() async {
    if (!mounted) return;
    _mobileError = null;

    try {
      setState(() => _isInitialized = true);
    } catch (e) {
      if (mounted) {
        setState(() {
          _mobileError = 'An error occurred during login: $e';
        });
      }
    }
  }

  Future<void> _exportMobileCookiesForYtdlp() async {
    if (_mobileWebViewController == null) return;

    try {
      final cookieManager = CookieManager.instance();

      final youtubeCookies = await cookieManager.getCookies(
        url: WebUri('https://.youtube.com'),
      );
      final googleCookies = await cookieManager.getCookies(
        url: WebUri('https://.google.com'),
      );

      final cookieMap = <String, Cookie>{};
      for (final cookie in [...youtubeCookies, ...googleCookies]) {
        if (cookie.name.isNotEmpty && cookie.value.isNotEmpty) {
          cookieMap[cookie.name] = cookie;
        }
      }

      final allCookies = cookieMap.values.toList();
      final cookieLines = <String>[];

      for (final cookie in allCookies) {
        if (cookie.name.isEmpty || cookie.value.isEmpty) continue;

        final rawDomain = _sanitizeCookieField(cookie.domain ?? '.youtube.com');
        final domain = rawDomain.startsWith('.') ? rawDomain : '.$rawDomain';
        final path = _sanitizeCookieField(cookie.path ?? '/');
        final name = _sanitizeCookieField(cookie.name);
        final value = _sanitizeCookieField(cookie.value);
        if (name.isEmpty || value.isEmpty) continue;
        final secure = (cookie.isSecure ?? false) ? 'TRUE' : 'FALSE';
        final expiry = cookie.expiresDate;
        int expirySeconds = 0;
        if (expiry != null) {
          expirySeconds = expiry ~/ 1000;
        }
        final expiryStr = expirySeconds.toString();

        cookieLines.add(
          '$domain\tTRUE\t$path\t$secure\t$expiryStr\t$name\t$value',
        );
      }

      final dir = await getApplicationSupportDirectory();
      final cookiePath = p.join(dir.path, 'cookies.txt');
      final cookieFile = File(cookiePath);

      final content = [
        '# Netscape HTTP Cookie File',
        '# https://curl.haxx.se/docs/http-cookies.html',
        '# This file was generated by youtube downloader',
        '# Exported at: ${DateTime.now().toIso8601String()}',
        '',
        ...cookieLines,
        '',
      ].join('\n');

      await cookieFile.writeAsString(content);

      if (!mounted) return;
      final provider = context.read<PlatformSettingsProvider>();
      await provider.setCookiePath(cookiePath);
      if (!provider.enableCookies) {
        await provider.setEnableCookies(true);
      }

      final criticalCookies = [
        'SID',
        'HSID',
        'SSID',
        'APISID',
        'SAPISID',
        '__Secure-3PSID',
      ];
      final foundCritical = criticalCookies
          .where((name) => cookieMap.containsKey(name))
          .toList();

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Exported ${cookieLines.length} cookies${foundCritical.isEmpty ? '\nMissing critical auth cookies' : ' ✓'}',
            ),
            duration: const Duration(seconds: 3),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Failed to export cookies: $e')));
      }
    }
  }

  Future<void> _extractMobileProfilePicture() async {
    try {
      if (_mobileWebViewController == null || !mounted) return;

      await Future.delayed(const Duration(seconds: 2));

      final result = await _mobileWebViewController!.evaluateJavascript(
        source: '''
        (function() {
          try {
            var img = document.querySelector('button#avatar-btn img') || document.querySelector('img#img.style-scope.yt-img-shadow');
            if (!img) {
               var images = document.querySelectorAll('img[src*="yt3.ggpht.com"]');
               for (var i=0; i<images.length; i++) {
                 if(images[i].width > 16 && images[i].height > 16) return images[i].src;
               }
            }
            if (!img) return null;
            return img.src;
          } catch(e) {
            return null;
          }
        })();
      ''',
      );

      if (result != null && result is String && _isValidProfileImageUrl(result)) {
        if (mounted) {
          final provider = context.read<PlatformSettingsProvider>();
          if (provider.youtubeProfileImageUrl != result) {
            provider.setYoutubeProfileImageUrl(result);
          }
        }
      }
    } catch (e) {
      LoggingService().error(
        'Profile picture extraction failed: $e',
        component: 'YoutubeLoginScreen',
        error: e,
      );
    }
  }

  @override
  void dispose() {
    _windowsController?.dispose();
    super.dispose();
  }

  Widget _buildErrorWidget() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32.0),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(Symbols.error_rounded, size: 64, color: Colors.orange),
            const SizedBox(height: 24),
            Text(
              _errorMessage ?? 'An error occurred',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodyLarge,
            ),
            const SizedBox(height: 24),
            ElevatedButton.icon(
              onPressed: () async {
                final url = Uri.parse(
                  'https://developer.microsoft.com/en-us/microsoft-edge/webview2/',
                );
                if (await canLaunchUrl(url)) {
                  await launchUrl(url);
                }
              },
              icon: const Icon(Symbols.download_rounded),
              label: const Text('Download WebView2 Runtime'),
            ),
            const SizedBox(height: 12),
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Go Back'),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isMobile = PlatformUtils.isMobile;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Login to YouTube'),
        actions: [
          if (isMobile)
            IconButton(
              icon: const Icon(Symbols.home_rounded),
              tooltip: 'Home',
              onPressed: () {
                Navigator.of(context).popUntil((route) => route.isFirst);
              },
            ),
          if (_isInitialized)
            TextButton(
              onPressed: () async {
                final ctx = context;
                if (isMobile) {
                  await _extractMobileProfilePicture();
                  await _exportMobileCookiesForYtdlp();
                } else {
                  await _extractProfilePicture();
                  await _exportWindowsCookiesForYtdlp();
                }
                if (ctx.mounted) {
                  Navigator.pop(ctx, true);
                }
              },
              child: const Text(
                'Done',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
            ),
        ],
      ),
      body: Builder(
        builder: (context) {
          if (isMobile) {
            if (_mobileError != null) {
              return Center(
                child: Padding(
                  padding: const EdgeInsets.all(32.0),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      const Icon(
                        Symbols.error_rounded,
                        size: 64,
                        color: Colors.orange,
                      ),
                      const SizedBox(height: 24),
                      Text(
                        _mobileError!,
                        textAlign: TextAlign.center,
                        style: Theme.of(context).textTheme.bodyLarge,
                      ),
                      const SizedBox(height: 24),
                      ElevatedButton.icon(
                        onPressed: _initMobileWebView,
                        icon: const Icon(Symbols.refresh_rounded),
                        label: const Text('Retry'),
                      ),
                      const SizedBox(height: 12),
                      TextButton(
                        onPressed: () => Navigator.pop(context, false),
                        child: const Text('Cancel'),
                      ),
                    ],
                  ),
                ),
              );
            } else if (_isInitialized) {
              return InAppWebView(
                initialUrlRequest: URLRequest(
                  url: WebUri('https://m.youtube.com'),
                ),
                initialSettings: InAppWebViewSettings(
                  javaScriptEnabled: true,
                  domStorageEnabled: true,
                  cacheEnabled: false,
                  useWideViewPort: true,
                  loadWithOverviewMode: true,
                  safeBrowsingEnabled: true,
                  mixedContentMode: MixedContentMode.MIXED_CONTENT_NEVER_ALLOW,
                  thirdPartyCookiesEnabled: true,
                  allowsInlineMediaPlayback: true,
                  mediaPlaybackRequiresUserGesture: false,
                  disableDefaultErrorPage: false,
                  supportMultipleWindows: false,
                  javaScriptCanOpenWindowsAutomatically: false,
                  userAgent:
                      'Mozilla/5.0 (Linux; Android 14; Pixel 7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0.0.0 Mobile Safari/537.36',
                ),
                initialUserScripts: UnmodifiableListView<UserScript>([
                  UserScript(
                    source: '''
                      (function() {
                        Object.defineProperty(navigator, 'webdriver', {
                          get: function() { return undefined; }
                        });
                        window.navigator.chrome = window.navigator.chrome || {};
                        Object.defineProperty(navigator, 'plugins', {
                          get: function() { return [1, 2, 3, 4, 5]; }
                        });
                        Object.defineProperty(navigator, 'languages', {
                          get: function() { return ['en-US', 'en']; }
                        });
                      })();
                    ''',
                    injectionTime: UserScriptInjectionTime.AT_DOCUMENT_START,
                  ),
                ]),
                onWebViewCreated: (controller) {
                  _mobileWebViewController = controller;
                },
                shouldOverrideUrlLoading: (controller, navigationAction) async {
                  final target = navigationAction.request.url?.toString() ?? '';
                  if (_isAllowedLoginNavigation(target)) {
                    return NavigationActionPolicy.ALLOW;
                  }
                  return NavigationActionPolicy.CANCEL;
                },
                onLoadStop: (controller, url) async {
                  if (url != null && _isYouTubeHost(url.toString())) {
                    _extractMobileProfilePicture();
                  }
                },
              );
            } else {
              return const Center(child: CircularProgressIndicator());
            }
          } else {
            return _errorMessage != null
                ? _buildErrorWidget()
                : _isInitialized && _windowsController != null
                ? WinWebViewWidget(controller: _windowsController!)
                : const Center(child: CircularProgressIndicator());
          }
        },
      ),
    );
  }
}
