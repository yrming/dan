import 'package:dan/video_gif/video_gif.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mocktail/mocktail.dart';
import 'package:video_gif_repository/video_gif_repository.dart';

import '../../helpers/helpers.dart';

class _MockVideoGifRepository extends Mock implements VideoGifRepository;

void main() {
  group(VideoGifEditorPage, () {
    late VideoGifRepository repository;

    setUpAll(() {
      registerFallbackValue(Duration.zero);
    });

    setUp(() {
      repository = _MockVideoGifRepository();
      when(() => repository.loadVideoInfo('/clip.mp4')).thenAnswer(
        (_) async => const VideoClipInfo(
          path: '/clip.mp4',
          duration: Duration(seconds: 8),
          width: 1080,
          height: 1920,
          frameRate: 30,
        ),
      );
      when(
        () => repository.loadThumbnails(
          videoPath: any(named: 'videoPath'),
          duration: any(named: 'duration'),
          count: any(named: 'count'),
          maxHeight: any(named: 'maxHeight'),
        ),
      ).thenAnswer((_) async => const []);
    });

    testWidgets('provides $VideoGifEditorCubit and loads video metadata', (
      tester,
    ) async {
      await tester.pumpApp(
        RepositoryProvider.value(
          value: repository,
          child: VideoGifEditorPage(
            videoPath: '/clip.mp4',
            previewBuilder: (_, _) =>
                const SizedBox(key: Key('page-test-preview')),
          ),
        ),
      );
      await tester.pump();

      expect(find.byKey(const Key('page-test-preview')), findsOneWidget);
      expect(find.byType(VideoTrimTimeline), findsOneWidget);
      expect(find.text('00:00.0 – 00:05.0'), findsOneWidget);
      verify(() => repository.loadVideoInfo('/clip.mp4')).called(1);
    });
  });
}
