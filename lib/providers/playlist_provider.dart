import 'dart:async';
import 'package:flutter/foundation.dart';
import '../models/playlist_info.dart';
import '../models/video_info.dart';
import '../services/ytdlp/ytdlp_tool_service.dart';
import '../services/core/logging_service.dart';
import '../core/utils/error_helper.dart';
import 'download_provider.dart';
import '../models/download_mode.dart';

class PlaylistProvider extends ChangeNotifier {
  final YtdlpToolService _ytdlpService;

  PlaylistProvider({required YtdlpToolService ytdlpService})
    : _ytdlpService = ytdlpService;

  bool _isLoading = false;
  String? _error;
  PlaylistInfo? _playlist;
  String? _loadingStatus;

  // Selection state
  final Set<String> _selectedIds = {};

  // Batch settings (Video)
  String _selectedFormatId = 'best';
  bool _audioOnly = false;
  AudioQuality _audioQuality = AudioQuality.high; // Default to High

  String? _currentUrl; // Track current URL

  // Getters
  bool get isLoading => _isLoading;
  String? get error => _error;
  PlaylistInfo? get playlist => _playlist;
  String? get loadingStatus => _loadingStatus;
  String? get currentUrl => _currentUrl;
  Set<String> get selectedIds => _selectedIds;
  int get selectedCount => _selectedIds.length;
  bool get isAllSelected {
    if (_playlist == null) return false;
    // M28: playlists can repeat a video; Set dedupes so length comparison
    // against videos.length never matches. Compare unique ids.
    final uniqueIds = _playlist!.videos.map((v) => v.id).toSet();
    return uniqueIds.isNotEmpty && _selectedIds.containsAll(uniqueIds);
  }

  String get selectedFormatId => _selectedFormatId;
  bool get audioOnly => _audioOnly;
  AudioQuality get audioQuality => _audioQuality;

  // VPN/clunkiness guards
  int _fetchGen = 0;
  DateTime _lastStatus = DateTime.fromMillisecondsSinceEpoch(0);
  static const Duration _throttle = Duration(milliseconds: 250);

  void _throttledStatus(String s) {
    _loadingStatus = s;
    final now = DateTime.now();
    if (now.difference(_lastStatus) >= _throttle) {
      _lastStatus = now;
      notifyListeners();
    }
  }

  bool _isVpnError(String m) => ErrorHelper.isVpnOrNetworkError(m);

  /// Cancel in-flight playlist fetch (Windows & Android).
  Future<void> cancelFetch() async {
    if (!_isLoading) return;
    _fetchGen++;
    _isLoading = false;
    _loadingStatus = null;
    try {
      await _ytdlpService.cancelFetch();
    } catch (_) {}
    LoggingService().info('Playlist fetch cancelled by user', component: 'PlaylistProvider');
    notifyListeners();
  }

  // Actions

  Future<void> fetchPlaylist(String url) async {
    if (url.isEmpty) return;
    final replacePrevious = _isLoading;
    final myGen = ++_fetchGen;

    _isLoading = true;
    _error = null;
    _playlist = null;
    _currentUrl = url;
    _selectedIds.clear();
    _loadingStatus = 'Initializing...';
    notifyListeners();
    _lastStatus = DateTime.now();

    if (replacePrevious) {
      try {
        await _ytdlpService.cancelFetch();
      } catch (_) {}
      if (myGen != _fetchGen || _isDisposed) return;
    }

    try {
      final future = _ytdlpService.getPlaylistInfo(
        url,
        onProgress: (status) {
          if (myGen != _fetchGen) return;
          _throttledStatus(status);
        },
      );
      // C3: service allows 6 minutes for large playlists. Provider must not
      // give up at 90s — that made every large playlist always fail.
      // Cancel the service on timeout so yt-dlp is not left as a zombie.
      final PlaylistInfo info;
      try {
        info = await future.timeout(
          const Duration(minutes: 7),
          onTimeout: () => throw TimeoutException(
            'Fetch timed out - VPN may be slowing connection, try again or disable VPN',
            const Duration(minutes: 7),
          ),
        );
      } on TimeoutException {
        if (myGen == _fetchGen) {
          try {
            await _ytdlpService.cancelFetch();
          } catch (_) {}
        }
        rethrow;
      }
      if (myGen != _fetchGen) return;

      _playlist = info;
      _selectedIds.addAll(info.videos.map((v) => v.id));
    } catch (e, stackTrace) {
      if (myGen != _fetchGen) return;
      // H29: user cancel is not an error.
      if (e.toString().contains('Cancelled')) {
        LoggingService().info(
          'Playlist fetch cancelled',
          component: 'PlaylistProvider',
        );
        return;
      }
      LoggingService().error(
        'Playlist fetch failed for $url: $e',
        component: 'PlaylistProvider',
        error: e,
        stackTrace: stackTrace,
      );
      var cleaned = ErrorHelper.clean(e.toString());
      if (e is TimeoutException || _isVpnError(cleaned)) {
        cleaned = ErrorHelper.enrichVpnTimeoutMessage(cleaned);
      }
      _error = cleaned;
    } finally {
      if (myGen == _fetchGen) {
        _isLoading = false;
        _loadingStatus = null;
        notifyListeners();
      }
    }
  }

  void toggleSelection(String videoId) {
    if (_selectedIds.contains(videoId)) {
      _selectedIds.remove(videoId);
    } else {
      _selectedIds.add(videoId);
    }
    notifyListeners();
  }

  void setSelection(String videoId, bool selected) {
    if (selected) {
      _selectedIds.add(videoId);
    } else {
      _selectedIds.remove(videoId);
    }
    notifyListeners();
  }

  void selectAll() {
    if (_playlist == null) return;
    _selectedIds.addAll(_playlist!.videos.map((v) => v.id));
    notifyListeners();
  }

  void deselectAll() {
    _selectedIds.clear();
    notifyListeners();
  }

  void toggleSelectAll() {
    if (_playlist == null) return;

    if (isAllSelected) {
      deselectAll();
    } else {
      selectAll();
    }
  }

  /// Release all playlist data from memory
  void clear() {
    _fetchGen++;
    _isLoading = false;
    unawaited(
      Future<void>.microtask(() async {
        try {
          await _ytdlpService.cancelFetch();
        } catch (_) {}
      }),
    );
    _playlist = null;
    _selectedIds.clear();
    _error = null;
    _currentUrl = null;
    _loadingStatus = null;
    notifyListeners();
  }

  void updateBatchSettings({
    String? formatId,
    bool? audioOnly,
    AudioQuality? audioQuality,
  }) {
    if (formatId != null) _selectedFormatId = formatId;
    if (audioOnly != null) _audioOnly = audioOnly;
    if (audioQuality != null) _audioQuality = audioQuality;
    notifyListeners();
  }

  Future<void> downloadSelected(
    DownloadProvider downloadProvider,
    String outputPath, {
    Map<String, String>? itemQualityOverrides,
  }) async {
    if (_playlist == null || _selectedIds.isEmpty) return;

    final videosToDownload = _playlist!.videos
        .where((v) => _selectedIds.contains(v.id))
        .toList();
    if (videosToDownload.isEmpty) return;

    if (itemQualityOverrides == null || itemQualityOverrides.isEmpty) {
      // PF10 fix: single Hive write + single notify via batched API.
      final videoInfos = videosToDownload
          .map(_createMinimalVideoInfo)
          .toList(growable: false);

      await downloadProvider.startDownloadsBatch(
        videos: videoInfos,
        outputPath: outputPath,
        mode: _audioOnly ? DownloadMode.audioOnly : DownloadMode.videoWithAudio,
        targetHeight: _parseTargetHeight(_selectedFormatId),
        audioQuality: _audioQuality.ytdlpValue,
      );
      return;
    }

    // Group videos by their effective quality override so each group still
    // benefits from batched Hive writes.
    final groups = <String, List<PlaylistVideoItem>>{};
    for (final v in videosToDownload) {
      final effective = itemQualityOverrides[v.id] ?? _selectedFormatId;
      groups.putIfAbsent(effective, () => []).add(v);
    }

    for (final entry in groups.entries) {
      final qualityKey = entry.key;
      final isAudioOverride = qualityKey == 'audio';
      final useAudioOnly = _audioOnly || isAudioOverride;
      final videoInfos = entry.value
          .map(_createMinimalVideoInfo)
          .toList(growable: false);
      await downloadProvider.startDownloadsBatch(
        videos: videoInfos,
        outputPath: outputPath,
        mode: useAudioOnly
            ? DownloadMode.audioOnly
            : DownloadMode.videoWithAudio,
        targetHeight: useAudioOnly ? null : _parseTargetHeight(qualityKey),
        audioQuality: _audioQuality.ytdlpValue,
      );
    }
  }

  VideoInfo _createMinimalVideoInfo(PlaylistVideoItem item) {
    return VideoInfo(
      id: item.id,
      title: item.title,
      channel: item.channel,
      channelUrl: '', // Not available in flat playlist
      thumbnailUrl: item.thumbnailUrl ?? '',
      duration: item.duration,
      description: '', // Not available
      viewCount: item.viewCount ?? 0,
      uploadDate: item.uploadDate ?? '',
      formats: [], // Not available
      url: item.url,
      subtitles: [],
    );
  }

  int? _parseTargetHeight(String formatId) {
    if (formatId == 'best') return null;
    return int.tryParse(formatId);
  }

  bool _isDisposed = false;

  @override
  void notifyListeners() {
    if (!_isDisposed) {
      super.notifyListeners();
    }
  }

  @override
  void dispose() {
    _isDisposed = true;
    super.dispose();
  }
}
