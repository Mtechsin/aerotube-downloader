class UrlValidator {
  /// YouTube hosts — used for YouTube-specific features (login, cookies,
  /// search, player-client fallbacks). yt-dlp itself supports far more.
  static const Set<String> youtubeHosts = {
    'youtube.com',
    'www.youtube.com',
    'm.youtube.com',
    'music.youtube.com',
    'youtu.be',
    'www.youtu.be',
  };

  /// Legacy alias kept for any external callers.
  static const Set<String> allowedHosts = youtubeHosts;

  /// Validates that [url] is a well-formed http(s) URL yt-dlp can attempt.
  /// Any host is accepted — yt-dlp supports hundreds of extractors.
  static String validate(String url) {
    final trimmed = url.trim();
    if (trimmed.isEmpty) throw UrlValidationException('URL must not be empty');
    if (trimmed.startsWith('-')) {
      throw UrlValidationException('URL must not start with a dash');
    }
    if (RegExp(r'[\x00-\x1f\x7f]').hasMatch(trimmed)) {
      throw UrlValidationException('URL contains invalid control characters');
    }

    // Allow scheme-less input by prepending https:// so users can paste
    // "vimeo.com/123" or "youtube.com/watch?v=…" without typing the scheme.
    final candidate = _looksLikeSchemelessHost(trimmed) ? 'https://$trimmed' : trimmed;

    final uri = Uri.tryParse(candidate);
    if (uri == null || !uri.hasScheme || !uri.hasAuthority || uri.host.isEmpty) {
      throw UrlValidationException('Invalid URL: $trimmed');
    }
    final scheme = uri.scheme.toLowerCase();
    if (scheme != 'http' && scheme != 'https') {
      throw UrlValidationException('URL must use http or https scheme');
    }
    // Basic host sanity: at least one dot, no spaces, and block loopback/private/link-local IPs.
    final host = uri.host.toLowerCase();
    if (!host.contains('.') || host.contains(' ') || isDisallowedLocalOrPrivateHost(host)) {
      throw UrlValidationException('Invalid URL host: $host');
    }
    // Return the normalized form (with scheme) so yt-dlp always gets a full URL.
    return candidate;
  }

  /// Returns true if [host] is localhost, loopback, private RFC1918, or link-local IP.
  static bool isDisallowedLocalOrPrivateHost(String host) {
    final h = host.toLowerCase().trim();
    if (h == 'localhost' || h.endsWith('.localhost') || h == '::1' || h == '[::1]') {
      return true;
    }
    final ipv4Match = RegExp(r'^(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})$').firstMatch(h);
    if (ipv4Match != null) {
      final a = int.tryParse(ipv4Match.group(1)!) ?? -1;
      final b = int.tryParse(ipv4Match.group(2)!) ?? -1;
      final c = int.tryParse(ipv4Match.group(3)!) ?? -1;
      final d = int.tryParse(ipv4Match.group(4)!) ?? -1;
      if (a > 255 || b > 255 || c > 255 || d > 255) return true;
      if (a == 0 || a == 10 || a == 127) return true;
      if (a == 169 && b == 254) return true; // link-local / cloud metadata
      if (a == 172 && b >= 16 && b <= 31) return true;
      if (a == 192 && b == 168) return true;
    }
    return false;
  }

  static bool _looksLikeSchemelessHost(String input) {
    if (input.contains('://')) return false;
    // e.g. "youtube.com/watch?v=x", "vimeo.com/123", "youtu.be/abc"
    final first = input.split('/').first;
    return first.contains('.') && !first.contains(' ');
  }

  /// Checks whether a given string is a valid YouTube URL (with or without scheme).
  static bool isYouTubeUrl(String url) {
    final trimmed = url.trim();
    if (trimmed.isEmpty) return false;
    final uri = Uri.tryParse(trimmed);
    if (uri != null && uri.hasAuthority && youtubeHosts.contains(uri.host.toLowerCase())) {
      return true;
    }
    // Also try with a scheme prepended for scheme-less input.
    final withScheme = Uri.tryParse('https://$trimmed');
    if (withScheme != null && youtubeHosts.contains(withScheme.host.toLowerCase())) {
      return true;
    }
    return false;
  }

  static const Set<String> _trackingQueryParams = {
    'si',
    'feature',
    'pp',
    'ab_channel',
    'utm_source',
    'utm_medium',
    'utm_campaign',
    'utm_term',
    'utm_content',
    'fbclid',
    'gclid',
    't',
  };

  /// Extracts a YouTube video ID from any supported YouTube URL form, or null.
  static String? extractYouTubeVideoId(String url) {
    final trimmed = url.trim();
    if (trimmed.isEmpty) return null;
    final candidate = _looksLikeSchemelessHost(trimmed)
        ? 'https://$trimmed'
        : trimmed;
    final uri = Uri.tryParse(candidate);
    if (uri == null || !youtubeHosts.contains(uri.host.toLowerCase())) {
      return null;
    }

    final host = uri.host.toLowerCase();
    final segments = uri.pathSegments.where((s) => s.isNotEmpty).toList();

    if (host == 'youtu.be' || host == 'www.youtu.be') {
      if (segments.isNotEmpty && segments.first.isNotEmpty) {
        return segments.first;
      }
      return null;
    }

    // Standard watch?v=<id>
    final vParam = uri.queryParameters['v'];
    if (vParam != null && vParam.isNotEmpty) {
      return vParam;
    }

    // /shorts/<id>, /live/<id>, /embed/<id>, /v/<id>
    if (segments.length >= 2 &&
        const {'shorts', 'live', 'embed', 'v'}.contains(segments.first)) {
      return segments[1];
    }

    return null;
  }

  /// Normalizes equivalent video URLs to a canonical form for caching and
  /// in-flight request deduplication.
  static String normalizeVideoUrl(String url) {
    final trimmed = url.trim();
    if (trimmed.isEmpty) return trimmed;

    final candidate = _looksLikeSchemelessHost(trimmed)
        ? 'https://$trimmed'
        : trimmed;
    final uri = Uri.tryParse(candidate);
    if (uri == null || !uri.hasAuthority) return trimmed;

    final videoId = extractYouTubeVideoId(candidate);
    if (videoId != null) {
      return 'https://www.youtube.com/watch?v=$videoId';
    }

    // Canonicalize YouTube playlist URLs when there is no video ID.
    if (youtubeHosts.contains(uri.host.toLowerCase())) {
      final listId = uri.queryParameters['list'];
      if (listId != null &&
          listId.isNotEmpty &&
          uri.pathSegments.contains('playlist')) {
        return 'https://www.youtube.com/playlist?list=$listId';
      }
    }

    // Generic normalization for non-YouTube URLs: lowercase scheme/host,
    // drop fragment, strip common tracking params, sort remaining query params.
    final cleanedParams = <String, String>{};
    final keys = uri.queryParameters.keys
        .where((k) => !_trackingQueryParams.contains(k.toLowerCase()))
        .toList()
      ..sort();
    for (final k in keys) {
      cleanedParams[k] = uri.queryParameters[k] ?? '';
    }

    var path = uri.path;
    if (path.length > 1 && path.endsWith('/')) {
      path = path.substring(0, path.length - 1);
    }

    return Uri(
      scheme: uri.scheme.toLowerCase(),
      userInfo: uri.userInfo,
      host: uri.host.toLowerCase(),
      port: uri.hasPort ? uri.port : null,
      path: path,
      queryParameters: cleanedParams.isEmpty ? null : cleanedParams,
    ).toString();
  }

  /// True when [url] looks like a playlist (YouTube `list=` param or a
  /// `/playlist` path segment used by several sites).
  /// M1: require a real playlist signal — a non-empty `list` query param
  /// or a `/playlist` path segment — not a bare `list=` substring match.
  static bool looksLikePlaylist(String url) {
    final lower = url.trim().toLowerCase();
    if (lower.isEmpty) return false;
    if (_hasPlaylistPathSegment(lower)) return true;
    return _hasNonEmptyListParam(lower);
  }

  static bool _hasPlaylistPathSegment(String lower) {
    final uri = Uri.tryParse(
      lower.contains('://') ? lower : 'https://$lower',
    );
    if (uri != null && uri.pathSegments.contains('playlist')) {
      return true;
    }
    // Fallback for unparseable input: require /playlist as a path-ish segment.
    return lower.contains('/playlist');
  }

  static bool _hasNonEmptyListParam(String lower) {
    final uri = Uri.tryParse(
      lower.contains('://') ? lower : 'https://$lower',
    );
    if (uri != null) {
      final list = uri.queryParameters['list'];
      return list != null && list.isNotEmpty;
    }
    // Last resort: real `list=<value>` (not just the substring `list=`).
    final match = RegExp(r'[?&]list=([^&#\s]+)').firstMatch(lower);
    return match != null && match.group(1)!.isNotEmpty;
  }
}

class UrlValidationException implements Exception {
  final String message;
  UrlValidationException(this.message);
  @override
  String toString() => 'UrlValidationException: $message';
}
