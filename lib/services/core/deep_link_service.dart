import 'dart:async';

import 'package:flutter/services.dart';

import '../../core/utils/url_validator.dart';

class DeepLinkService {
  static const MethodChannel _channel = MethodChannel(
    'com.aerotube.youtube_downloader/deep_links',
  );
  static const EventChannel _eventsChannel = EventChannel(
    'com.aerotube.youtube_downloader/deep_links/events',
  );

  static const int _maxRecursionDepth = 5;

  Stream<String> get links => _eventsChannel
      .receiveBroadcastStream()
      .where((event) => event is String && event.trim().isNotEmpty)
      .cast<String>();

  Future<String?> getInitialLink() async {
    final link = await _channel.invokeMethod<String>('getInitialLink');
    if (link == null || link.trim().isEmpty) return null;
    return link;
  }

  String? normalizeMediaUrl(String link) {
    return _normalizeMediaUrlWithDepth(link, 0);
  }

  String? _normalizeMediaUrlWithDepth(String link, int depth) {
    if (depth > _maxRecursionDepth) return null;

    final trimmed = link.trim();
    if (trimmed.isEmpty || RegExp(r'[\x00-\x1f\x7f]').hasMatch(trimmed)) {
      return null;
    }

    final uri = Uri.tryParse(trimmed);
    if (uri == null) return null;

    if (uri.scheme == 'aerotube') {
      final nestedUrl = uri.queryParameters['url'];
      if (nestedUrl == null || nestedUrl.trim().isEmpty) return null;
      return _normalizeMediaUrlWithDepth(nestedUrl, depth + 1);
    }

    // Accept any public http(s) media URL — yt-dlp supports hundreds of extractors.
    final scheme = uri.scheme.toLowerCase();
    final host = uri.host.toLowerCase();
    if ((scheme == 'http' || scheme == 'https') &&
        host.isNotEmpty &&
        host.contains('.') &&
        !UrlValidator.isDisallowedLocalOrPrivateHost(host)) {
      return uri.toString();
    }

    return null;
  }
}
