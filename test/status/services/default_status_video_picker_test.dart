import 'package:dan/status/services/default_status_video_picker.dart';
import 'package:dan/status/services/status_video_picker.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';
import 'package:mocktail/mocktail.dart';

class _MockImagePicker extends Mock implements ImagePicker;

void main() {
  group(DefaultStatusVideoPicker, () {
    late ImagePicker imagePicker;
    late DefaultStatusVideoPicker subject;

    setUp(() {
      imagePicker = _MockImagePicker();
      subject = DefaultStatusVideoPicker(imagePicker);
    });

    test('returns null when user cancels gallery selection', () async {
      when(() => imagePicker.pickVideo(source: ImageSource.gallery))
          .thenAnswer((_) async => null);

      final result = await subject.pickVideo();

      expect(result, isNull);
    });

    test('returns picked video path when gallery selection succeeds', () async {
      when(() => imagePicker.pickVideo(source: ImageSource.gallery))
          .thenAnswer((_) async => XFile('/tmp/clip.mp4'));

      final result = await subject.pickVideo();

      expect(result, equals('/tmp/clip.mp4'));
    });

    test('throws $StatusVideoPickFailure when platform picker throws', () {
      when(() => imagePicker.pickVideo(source: ImageSource.gallery))
          .thenThrow(Exception('denied'));

      expect(() => subject.pickVideo(), throwsA(isA<StatusVideoPickFailure>()));
    });
  });
}
