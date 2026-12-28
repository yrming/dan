import 'package:status_repository/status_repository.dart';
import 'package:test/test.dart';

void main() {
  group(StatusPhotoUrls, () {
    test('supports value equality', () {
      expect(
        const StatusPhotoUrls(
          thumbnailUrl: 'https://example.com/photo-thumb.png',
          imageUrl: 'https://example.com/photo.png',
          largeUrl: 'https://example.com/photo-large.png',
          originUrl: 'https://example.com/photo-origin.png',
        ),
        equals(
          const StatusPhotoUrls(
            thumbnailUrl: 'https://example.com/photo-thumb.png',
            imageUrl: 'https://example.com/photo.png',
            largeUrl: 'https://example.com/photo-large.png',
            originUrl: 'https://example.com/photo-origin.png',
          ),
        ),
      );
    });

    test('returns the thumbnail URL for thumbnail size', () {
      const photo = StatusPhotoUrls(
        thumbnailUrl: 'https://example.com/photo-thumb.png',
        imageUrl: 'https://example.com/photo.png',
        largeUrl: 'https://example.com/photo-large.png',
        originUrl: 'https://example.com/photo-origin.png',
      );

      expect(photo.thumbnail, 'https://example.com/photo-thumb.png');
    });

    test('returns the regular image URL for image size', () {
      const photo = StatusPhotoUrls(
        thumbnailUrl: 'https://example.com/photo-thumb.png',
        imageUrl: 'https://example.com/photo.png',
        largeUrl: 'https://example.com/photo-large.png',
        originUrl: 'https://example.com/photo-origin.png',
      );

      expect(photo.image, 'https://example.com/photo.png');
    });

    test('returns the large URL for large size', () {
      const photo = StatusPhotoUrls(
        thumbnailUrl: 'https://example.com/photo-thumb.png',
        imageUrl: 'https://example.com/photo.png',
        largeUrl: 'https://example.com/photo-large.png',
        originUrl: 'https://example.com/photo-origin.png',
      );

      expect(photo.large, 'https://example.com/photo-large.png');
    });

    test('prefers the origin URL for origin size', () {
      const photo = StatusPhotoUrls(
        thumbnailUrl: 'https://example.com/photo-thumb.png',
        imageUrl: 'https://example.com/photo.png',
        largeUrl: 'https://example.com/photo-large.png',
        originUrl: 'https://example.com/photo-origin.png',
      );

      expect(photo.origin, 'https://example.com/photo-origin.png');
    });

    test('falls back to largeUrl when originUrl is absent', () {
      const photo = StatusPhotoUrls(
        thumbnailUrl: 'https://example.com/photo-thumb.png',
        imageUrl: 'https://example.com/photo.png',
        largeUrl: 'https://example.com/photo-large.png',
      );

      expect(photo.origin, 'https://example.com/photo-large.png');
    });

    test(
      'returns deduplicated fallbackChain ordered from origin to thumbnail',
      () {
        const photo = StatusPhotoUrls(
          thumbnailUrl: 'https://example.com/photo-thumb.png',
          imageUrl: 'https://example.com/photo.png',
          largeUrl: 'https://example.com/photo-large.png',
          originUrl: 'https://example.com/photo-large.png',
        );

        expect(photo.fallbackChain, [
          'https://example.com/photo-large.png',
          'https://example.com/photo.png',
          'https://example.com/photo-thumb.png',
        ]);
        expect(photo.fallbackChain.clear, throwsUnsupportedError);
      },
    );
  });
}
