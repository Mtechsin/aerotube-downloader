import 'video_display_item.dart';

class PlaylistInfo {
  final String id;
  final String title;
  final String uploader;
  final String? description;
  final int videoCount;
  final List<PlaylistVideoItem> videos;

  PlaylistInfo({
    this.id = '',
    required this.title,
    this.uploader = '',
    this.description,
    this.videoCount = 0,
    this.videos = const [],
  });
  
  int get selectedCount => videos.where((v) => v.isSelected).length;

  factory PlaylistInfo.fromJson(Map<String, dynamic> json) {
    final entries = json['entries'];
    return PlaylistInfo(
      id: json['id']?.toString() ?? '',
      title: json['title']?.toString() ?? 'Unknown Playlist',
      uploader:
          json['uploader']?.toString() ?? json['uploader_id']?.toString() ?? '',
      description: json['description']?.toString(),
      videoCount: entries is List ? entries.length : 0,
      videos: [], // Populated separately normally
    );
  }
}

class PlaylistVideoItem with VideoDisplayItem {
  @override
  final String id;
  @override
  final String title;
  @override
  final String channel;
  final int duration;
  @override
  final String? thumbnailUrl;
  @override
  final String url;
  @override
  final int? viewCount;
  @override
  final String? uploadDate;
  
  bool isSelected = true; // Default to selected

  @override
  String get author => channel;

  @override
  int? get durationSeconds => duration;

  PlaylistVideoItem({
    required this.id,
    required this.title,
    this.channel = '',
    this.duration = 0,
    this.thumbnailUrl,
    required this.url,
    this.viewCount,
    this.uploadDate,
    this.isSelected = true,
  });
  
  String get uploader => channel;

  factory PlaylistVideoItem.fromJson(Map<String, dynamic> json) {
    final rawThumbs = json['thumbnails'];
    String? thumbUrl;
    if (rawThumbs is List && rawThumbs.isNotEmpty) {
      final last = rawThumbs.last;
      if (last is Map) {
        thumbUrl = last['url']?.toString();
      }
    }
    thumbUrl ??= json['thumbnail']?.toString();

    final rawViews = json['view_count'];
    final viewCount = rawViews is int
        ? rawViews
        : (rawViews is num
              ? rawViews.toInt()
              : int.tryParse(rawViews?.toString() ?? ''));

    final idStr = json['id']?.toString() ?? '';
    return PlaylistVideoItem(
      id: idStr,
      title: json['title']?.toString() ?? 'Unknown Title',
      channel: json['uploader']?.toString() ?? json['channel']?.toString() ?? '',
      duration: json['duration'] is num
          ? (json['duration'] as num).toInt()
          : (double.tryParse(json['duration']?.toString() ?? '0')?.toInt() ?? 0),
      thumbnailUrl: thumbUrl,
      url: json['url']?.toString() ??
          json['webpage_url']?.toString() ??
          'https://youtube.com/watch?v=$idStr',
      viewCount: viewCount,
      uploadDate: json['upload_date']?.toString(),
    );
  }

  @override
  String get formattedDuration {
    final hours = duration ~/ 3600;
    final minutes = (duration % 3600) ~/ 60;
    final seconds = duration % 60;
    
    if (hours > 0) {
      return '${hours.toString().padLeft(2, '0')}:${minutes.toString().padLeft(2, '0')}:${seconds.toString().padLeft(2, '0')}';
    }
    return '${minutes.toString().padLeft(2, '0')}:${seconds.toString().padLeft(2, '0')}';
  }
}
