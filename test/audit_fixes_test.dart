import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:youtube_downloader/core/utils/url_sanitizer.dart';
import 'package:youtube_downloader/core/utils/url_validator.dart';
import 'package:youtube_downloader/models/playlist_info.dart';
import 'package:youtube_downloader/models/video_info.dart';
import 'package:youtube_downloader/services/core/certificate_pinning_service.dart';

Uint8List _tlv(int tag, List<int> content) {
  assert(content.length < 128);
  return Uint8List.fromList([tag, content.length, ...content]);
}

void main() {
  group('UrlValidator security', () {
    test('rejects spoofed YouTube paths on third-party hosts', () {
      expect(
        UrlValidator.isYouTubeUrl('https://evil.com/youtube.com/watch?v=dQw4w9WgXcQ'),
        isFalse,
      );
      expect(
        UrlValidator.isYouTubeUrl('https://evil.com/youtu.be/dQw4w9WgXcQ'),
        isFalse,
      );
      expect(
        UrlValidator.isYouTubeUrl('https://www.youtube.com/watch?v=dQw4w9WgXcQ'),
        isTrue,
      );
      expect(
        UrlValidator.isYouTubeUrl('youtu.be/dQw4w9WgXcQ'),
        isTrue,
      );
    });

    test('rejects control characters, leading dashes, and local/private hosts', () {
      expect(
        () => UrlValidator.validate('https://youtube.com/watch?v=1\r\n--exec=calc'),
        throwsA(isA<UrlValidationException>()),
      );
      expect(
        () => UrlValidator.validate('-o evil'),
        throwsA(isA<UrlValidationException>()),
      );
      expect(
        () => UrlValidator.validate('http://127.0.0.1:8080/video'),
        throwsA(isA<UrlValidationException>()),
      );
      expect(
        () => UrlValidator.validate('http://169.254.169.254/latest/meta-data'),
        throwsA(isA<UrlValidationException>()),
      );
      expect(
        () => UrlValidator.validate('http://192.168.1.10/media'),
        throwsA(isA<UrlValidationException>()),
      );
      expect(
        () => UrlValidator.validate('http://10.0.0.5/media'),
        throwsA(isA<UrlValidationException>()),
      );
      expect(
        UrlValidator.validate('https://www.youtube.com/watch?v=dQw4w9WgXcQ'),
        'https://www.youtube.com/watch?v=dQw4w9WgXcQ',
      );
    });
  });

  group('UrlSanitizer', () {
    test('strips userInfo and sensitive query/fragment parameters', () {
      final sanitized = UrlSanitizer.sanitize(
        'Fetching https://user:secretpass@example.com/path?v=123&access_token=abc#token=xyz',
      );
      expect(sanitized, isNot(contains('secretpass')));
      expect(sanitized, isNot(contains('user:')));
      expect(sanitized, isNot(contains('access_token=abc')));
      expect(sanitized, isNot(contains('token=xyz')));
      expect(sanitized, contains('v=123'));
    });

    test('redacts raw Bearer/Cookie/refresh_token outside URLs', () {
      final sanitized = UrlSanitizer.sanitize(
        'Authorization: Bearer secret_jwt_token_value; Cookie: SID=abc123; refresh_token=rt_secret',
      );
      expect(sanitized, isNot(contains('secret_jwt_token_value')));
      expect(sanitized, isNot(contains('abc123')));
      expect(sanitized, isNot(contains('rt_secret')));
      expect(sanitized, contains('[REDACTED]'));
    });
  });

  group('CertificatePinningService SPKI extraction', () {
    test('extracts exact SubjectPublicKeyInfo from synthetic v3 DER certificate', () {
      final version = _tlv(0xA0, _tlv(0x02, [0x02])); // v3
      final serial = _tlv(0x02, [0x01]);
      final sigAlg = _tlv(0x30, [0x06, 0x01, 0x00]);
      final issuer = _tlv(0x30, []);
      final validity = _tlv(0x30, []);
      final subject = _tlv(0x30, []);
      final spki = _tlv(0x30, [0x30, 0x00, 0x03, 0x02, 0x00, 0xAB]);
      final tbs = _tlv(0x30, [
        ...version,
        ...serial,
        ...sigAlg,
        ...issuer,
        ...validity,
        ...subject,
        ...spki,
      ]);
      final cert = _tlv(0x30, [...tbs, ...sigAlg, 0x03, 0x02, 0x00, 0x00]);

      final extracted = CertificatePinningService.extractSubjectPublicKeyInfoForTest(cert);
      expect(extracted, equals(spki));
    });
  });

  group('VideoInfo and PlaylistInfo safe parsing & audio selection', () {
    test('handles string numeric fields, dynamic maps, and malformed thumbnails', () {
      final video = VideoInfo.fromJson({
        'id': 'abc123',
        'title': 'Test Video',
        'duration': '125.5',
        'view_count': '42000',
        'formats': [
          <Object?, Object?>{
            'format_id': '140',
            'ext': 'm4a',
            'acodec': 'mp4a.40.2',
            'vcodec': 'none',
            'abr': '128.4',
            'filesize': '1048576',
          },
        ],
        'subtitles': <Object?, Object?>{
          'en': [
            <Object?, Object?>{'name': 'English', 'ext': 'vtt'},
          ],
        },
      });
      expect(video.duration, 125);
      expect(video.viewCount, 42000);
      expect(video.formats.length, 1);
      expect(video.formats.first.audioBitrate, 128);
      expect(video.formats.first.filesize, 1048576);
      expect(video.subtitles.first.languageCode, 'en');

      final playlistItem = PlaylistVideoItem.fromJson({
        'id': 'v1',
        'title': 'Item 1',
        'thumbnails': ['not_a_map'],
        'thumbnail': 'https://i.ytimg.com/vi/v1/hqdefault.jpg',
        'view_count': 1500.0,
      });
      expect(playlistItem.thumbnailUrl, 'https://i.ytimg.com/vi/v1/hqdefault.jpg');
      expect(playlistItem.viewCount, 1500);
    });

    test('getBestAudioForQuality prefers original track and ignores null bitrate on low', () {
      final video = VideoInfo(
        id: 'vid',
        title: 'Test',
        channel: 'Ch',
        channelUrl: '',
        thumbnailUrl: '',
        duration: 60,
        description: '',
        viewCount: 0,
        uploadDate: '',
        url: 'https://youtube.com/watch?v=vid',
        subtitles: const [],
        formats: List.unmodifiable([
          FormatInfo(
            formatId: 'dub_hi',
            hasAudio: true,
            hasVideo: false,
            audioBitrate: 256,
            language: 'es',
          ),
          FormatInfo(
            formatId: 'orig_hi',
            hasAudio: true,
            hasVideo: false,
            audioBitrate: 192,
          ),
          FormatInfo(
            formatId: 'orig_null',
            hasAudio: true,
            hasVideo: false,
            audioBitrate: null,
          ),
          FormatInfo(
            formatId: 'orig_lo',
            hasAudio: true,
            hasVideo: false,
            audioBitrate: 48,
          ),
        ]),
      );

      expect(video.getBestAudioForQuality(AudioQuality.high)?.formatId, 'orig_hi');
      expect(video.getBestAudioForQuality(AudioQuality.low)?.formatId, 'orig_lo');

      // applyProbedSize must not throw even when constructed from an unmodifiable list
      video.applyProbedSize('orig_hi', 999999);
      expect(
        video.formats.firstWhere((f) => f.formatId == 'orig_hi').knownFilesize,
        999999,
      );
    });
  });
}
