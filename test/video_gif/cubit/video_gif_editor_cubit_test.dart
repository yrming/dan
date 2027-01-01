import 'dart:async';
import 'dart:typed_data';

import 'package:bloc_test/bloc_test.dart';
import 'package:dan/video_gif/cubit/video_gif_editor_cubit.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:video_gif_repository/video_gif_repository.dart';

class _MockVideoGifRepository extends Mock implements VideoGifRepository;

void main() {
  group(VideoGifEditorCubit, () {
    late VideoGifRepository repository;

    const longClip = VideoClipInfo(
      path: '/clip.mp4',
      duration: Duration(seconds: 12),
      width: 1080,
      height: 1920,
      frameRate: 30,
    );

    const shortClip = VideoClipInfo(
      path: '/short.mp4',
      duration: Duration(seconds: 3),
      width: 720,
      height: 720,
      frameRate: 24,
    );

    setUpAll(() {
      registerFallbackValue(longClip);
      registerFallbackValue(Duration.zero);
    });

    setUp(() {
      repository = _MockVideoGifRepository();
      when(
        () => repository.loadThumbnailsAtTimestamps(
          videoPath: any(named: 'videoPath'),
          timestamps: any(named: 'timestamps'),
          maxHeight: any(named: 'maxHeight'),
        ),
      ).thenAnswer((_) async => const []);
    });

    VideoGifEditorCubit buildSubject({String path = '/clip.mp4'}) {
      return VideoGifEditorCubit(
        videoGifRepository: repository,
        videoPath: path,
      );
    }

    group('load', () {
      blocTest<VideoGifEditorCubit, VideoGifEditorState>(
        'caps initial selection to 5 seconds for longer videos',
        setUp: () {
          when(() => repository.loadVideoInfo('/clip.mp4'))
              .thenAnswer((_) async => longClip);
        },
        build: buildSubject,
        act: (cubit) => cubit.load(),
        expect: () => [
          VideoGifEditorState(status: VideoGifEditorStatus.loading),
          VideoGifEditorState(
            status: VideoGifEditorStatus.ready,
            videoInfo: longClip,
            end: const Duration(seconds: 5),
            isPlaying: true,
          ),
        ],
      );

      blocTest<VideoGifEditorCubit, VideoGifEditorState>(
        'selects entire video when duration is shorter than 5 seconds',
        setUp: () {
          when(() => repository.loadVideoInfo('/short.mp4'))
              .thenAnswer((_) async => shortClip);
        },
        build: () => buildSubject(path: '/short.mp4'),
        act: (cubit) => cubit.load(),
        expect: () => [
          VideoGifEditorState(status: VideoGifEditorStatus.loading),
          VideoGifEditorState(
            status: VideoGifEditorStatus.ready,
            videoInfo: shortClip,
            end: const Duration(seconds: 3),
            isPlaying: true,
          ),
        ],
      );

      blocTest<VideoGifEditorCubit, VideoGifEditorState>(
        'emits failure when metadata loading fails',
        setUp: () {
          when(() => repository.loadVideoInfo('/clip.mp4'))
              .thenThrow(const VideoGifLoadFailure('corrupt'));
        },
        build: buildSubject,
        act: (cubit) => cubit.load(),
        expect: () => [
          VideoGifEditorState(status: VideoGifEditorStatus.loading),
          VideoGifEditorState(status: VideoGifEditorStatus.failure),
        ],
        errors: () => [isA<VideoGifLoadFailure>()],
      );
    });

    group('ensureThumbnailsLoaded', () {
      blocTest<VideoGifEditorCubit, VideoGifEditorState>(
        'lazily loads only missing visible slots and caches them by slot index',
        setUp: () {
          when(
            () => repository.loadThumbnailsAtTimestamps(
              videoPath: '/clip.mp4',
              timestamps: any(named: 'timestamps'),
            ),
          ).thenAnswer((invocation) async {
            final timestamps =
                invocation.namedArguments[#timestamps] as List<Duration>;
            return [
              for (final ts in timestamps)
                VideoTimelineThumbnail(
                  timestamp: ts,
                  bytes: Uint8List.fromList([1, 2, 3]),
                ),
            ];
          });
        },
        build: buildSubject,
        seed: () => VideoGifEditorState(
          status: VideoGifEditorStatus.ready,
          videoInfo: longClip,
          end: const Duration(seconds: 5),
          isPlaying: true,
        ),
        act: (cubit) async {
          await cubit.ensureThumbnailsLoaded(
            totalSlots: 10,
            firstSlot: 0,
            lastSlot: 1,
            maxHeight: 220,
          );
          await cubit.ensureThumbnailsLoaded(
            totalSlots: 10,
            firstSlot: 0,
            lastSlot: 1,
            maxHeight: 220,
          );
        },
        verify: (cubit) {
          expect(
            cubit.state.thumbnailsBySlot.keys,
            containsAll([0, 1, 2, 3, 4, 5]),
          );
          expect(cubit.state.thumbnailsLoading, isFalse);
          verify(
            () => repository.loadThumbnailsAtTimestamps(
              videoPath: '/clip.mp4',
              timestamps: any(named: 'timestamps'),
            ),
          ).called(1);
        },
      );

      blocTest<VideoGifEditorCubit, VideoGifEditorState>(
        're-requests overlapping uncached slots when a newer scroll supersedes '
        'an in-flight thumbnail batch',
        setUp: () {
          var callIndex = 0;
          when(
            () => repository.loadThumbnailsAtTimestamps(
              videoPath: '/clip.mp4',
              timestamps: any(named: 'timestamps'),
              maxHeight: any(named: 'maxHeight'),
            ),
          ).thenAnswer((invocation) async {
            callIndex += 1;
            final timestamps =
                invocation.namedArguments[#timestamps]! as List<Duration>;
            if (callIndex == 1) {
              // Simulate native cancelling the superseded first batch early.
              return const [];
            }
            return [
              for (final ts in timestamps)
                VideoTimelineThumbnail(
                  timestamp: ts,
                  bytes: Uint8List.fromList([0xFF, 0xD8, 0xFF]),
                ),
            ];
          });
        },
        build: buildSubject,
        seed: () => VideoGifEditorState(
          status: VideoGifEditorStatus.ready,
          videoInfo: longClip,
          end: const Duration(seconds: 5),
        ),
        act: (cubit) async {
          final first = cubit.ensureThumbnailsLoaded(
            totalSlots: 20,
            firstSlot: 0,
            lastSlot: 2,
            maxHeight: 220,
          );
          final second = cubit.ensureThumbnailsLoaded(
            totalSlots: 20,
            firstSlot: 2,
            lastSlot: 5,
            maxHeight: 220,
          );
          await Future.wait([first, second]);
        },
        verify: (cubit) {
          expect(
            cubit.state.thumbnailsBySlot.keys,
            containsAll([0, 1, 2, 3, 4, 5, 6, 7, 8, 9]),
          );
          expect(cubit.state.thumbnailsLoading, isFalse);
        },
      );
    });

    group('updateRange', () {
      blocTest<VideoGifEditorCubit, VideoGifEditorState>(
        'clamps range to at most 5 seconds and pauses while scrubbing',
        build: buildSubject,
        seed: () => VideoGifEditorState(
          status: VideoGifEditorStatus.ready,
          videoInfo: longClip,
          end: const Duration(seconds: 5),
          isPlaying: true,
        ),
        act: (cubit) => cubit.updateRange(
          start: const Duration(seconds: 2),
          end: const Duration(seconds: 9),
          scrubPosition: const Duration(seconds: 7),
          isScrubbing: true,
        ),
        expect: () => [
          VideoGifEditorState(
            status: VideoGifEditorStatus.ready,
            videoInfo: longClip,
            start: const Duration(seconds: 2),
            end: const Duration(seconds: 7),
            playhead: const Duration(seconds: 7),
            isScrubbing: true,
          ),
        ],
      );

      blocTest<VideoGifEditorCubit, VideoGifEditorState>(
        'enforces minimum segment duration of 500ms',
        build: buildSubject,
        seed: () => VideoGifEditorState(
          status: VideoGifEditorStatus.ready,
          videoInfo: longClip,
          end: const Duration(seconds: 5),
          isPlaying: true,
        ),
        act: (cubit) => cubit.updateRange(
          start: const Duration(seconds: 3),
          end: const Duration(milliseconds: 3100),
          isScrubbing: true,
        ),
        expect: () => [
          VideoGifEditorState(
            status: VideoGifEditorStatus.ready,
            videoInfo: longClip,
            start: const Duration(seconds: 3),
            end: const Duration(milliseconds: 3500),
            playhead: const Duration(seconds: 3),
            isScrubbing: true,
          ),
        ],
      );
    });

    group('finishScrubbing, updatePlayhead, and togglePlayback', () {
      blocTest<VideoGifEditorCubit, VideoGifEditorState>(
        'finishes scrubbing by snapping playhead to start and resuming '
        'playback',
        build: buildSubject,
        seed: () => VideoGifEditorState(
          status: VideoGifEditorStatus.ready,
          videoInfo: longClip,
          start: const Duration(seconds: 2),
          end: const Duration(seconds: 6),
          playhead: const Duration(seconds: 5),
          isScrubbing: true,
        ),
        act: (cubit) {
          cubit
            ..finishScrubbing()
            ..finishScrubbing(resumePlayback: false);
        },
        expect: () => [
          VideoGifEditorState(
            status: VideoGifEditorStatus.ready,
            videoInfo: longClip,
            start: const Duration(seconds: 2),
            end: const Duration(seconds: 6),
            playhead: const Duration(seconds: 2),
            isPlaying: true,
          ),
          VideoGifEditorState(
            status: VideoGifEditorStatus.ready,
            videoInfo: longClip,
            start: const Duration(seconds: 2),
            end: const Duration(seconds: 6),
            playhead: const Duration(seconds: 2),
          ),
        ],
      );

      blocTest<VideoGifEditorCubit, VideoGifEditorState>(
        'ignores finishScrubbing when videoInfo is absent or exporting',
        build: buildSubject,
        seed: () => VideoGifEditorState(
          status: VideoGifEditorStatus.ready,
          videoInfo: longClip,
          end: const Duration(seconds: 5),
          exportStatus: VideoGifExportStatus.exporting,
          isScrubbing: true,
        ),
        act: (cubit) => cubit.finishScrubbing(),
        expect: () => const <VideoGifEditorState>[],
      );

      blocTest<VideoGifEditorCubit, VideoGifEditorState>(
        'clamps playhead to [start, end] and ignores duplicate positions',
        build: buildSubject,
        seed: () => VideoGifEditorState(
          status: VideoGifEditorStatus.ready,
          videoInfo: longClip,
          start: const Duration(seconds: 2),
          end: const Duration(seconds: 6),
          playhead: const Duration(seconds: 2),
          isPlaying: true,
        ),
        act: (cubit) {
          cubit
            ..updatePlayhead(const Duration(seconds: 1))
            ..updatePlayhead(const Duration(seconds: 4))
            ..updatePlayhead(const Duration(seconds: 4))
            ..updatePlayhead(const Duration(seconds: 9));
        },
        expect: () => [
          VideoGifEditorState(
            status: VideoGifEditorStatus.ready,
            videoInfo: longClip,
            start: const Duration(seconds: 2),
            end: const Duration(seconds: 6),
            playhead: const Duration(seconds: 4),
            isPlaying: true,
          ),
          VideoGifEditorState(
            status: VideoGifEditorStatus.ready,
            videoInfo: longClip,
            start: const Duration(seconds: 2),
            end: const Duration(seconds: 6),
            playhead: const Duration(seconds: 6),
            isPlaying: true,
          ),
        ],
      );

      blocTest<VideoGifEditorCubit, VideoGifEditorState>(
        'ignores updatePlayhead while scrubbing',
        build: buildSubject,
        seed: () => VideoGifEditorState(
          status: VideoGifEditorStatus.ready,
          videoInfo: longClip,
          end: const Duration(seconds: 5),
          isScrubbing: true,
        ),
        act: (cubit) => cubit.updatePlayhead(const Duration(seconds: 3)),
        expect: () => const <VideoGifEditorState>[],
      );

      blocTest<VideoGifEditorCubit, VideoGifEditorState>(
        'toggles playback when ready and ignores while scrubbing or exporting',
        build: buildSubject,
        seed: () => VideoGifEditorState(
          status: VideoGifEditorStatus.ready,
          videoInfo: longClip,
          end: const Duration(seconds: 5),
          isPlaying: true,
        ),
        act: (cubit) {
          cubit
            ..togglePlayback()
            ..togglePlayback();
        },
        expect: () => [
          VideoGifEditorState(
            status: VideoGifEditorStatus.ready,
            videoInfo: longClip,
            end: const Duration(seconds: 5),
          ),
          VideoGifEditorState(
            status: VideoGifEditorStatus.ready,
            videoInfo: longClip,
            end: const Duration(seconds: 5),
            isPlaying: true,
          ),
        ],
      );

      blocTest<VideoGifEditorCubit, VideoGifEditorState>(
        'ignores togglePlayback while scrubbing',
        build: buildSubject,
        seed: () => VideoGifEditorState(
          status: VideoGifEditorStatus.ready,
          videoInfo: longClip,
          end: const Duration(seconds: 5),
          isScrubbing: true,
        ),
        act: (cubit) => cubit.togglePlayback(),
        expect: () => const <VideoGifEditorState>[],
      );
    });

    group('exportGif', () {
      final result = VideoGifResult(
        filePath: '/tmp/out.gif',
        bytes: Uint8List.fromList([0x47, 0x49, 0x46, 0x38, 0x39, 0x61]),
        width: 480,
        height: 270,
        frameCount: 45,
        duration: const Duration(seconds: 3),
      );

      blocTest<VideoGifEditorCubit, VideoGifEditorState>(
        'emits [exporting, success] with generated $VideoGifResult',
        setUp: () {
          when(
            () => repository.generateGif(
              videoInfo: longClip,
              start: const Duration(seconds: 1),
              end: const Duration(seconds: 4),
              isCancelled: any(named: 'isCancelled'),
            ),
          ).thenAnswer((_) async => result);
        },
        build: buildSubject,
        seed: () => VideoGifEditorState(
          status: VideoGifEditorStatus.ready,
          videoInfo: longClip,
          start: const Duration(seconds: 1),
          end: const Duration(seconds: 4),
          isPlaying: true,
        ),
        act: (cubit) => cubit.exportGif(),
        expect: () => [
          VideoGifEditorState(
            status: VideoGifEditorStatus.ready,
            exportStatus: VideoGifExportStatus.exporting,
            videoInfo: longClip,
            start: const Duration(seconds: 1),
            end: const Duration(seconds: 4),
          ),
          VideoGifEditorState(
            status: VideoGifEditorStatus.ready,
            exportStatus: VideoGifExportStatus.success,
            videoInfo: longClip,
            start: const Duration(seconds: 1),
            end: const Duration(seconds: 4),
            generatedGif: result,
          ),
        ],
      );

      blocTest<VideoGifEditorCubit, VideoGifEditorState>(
        'emits sizeLimitExceeded when GIF exceeds Fanfou limit',
        setUp: () {
          when(
            () => repository.generateGif(
              videoInfo: longClip,
              start: Duration.zero,
              end: const Duration(seconds: 5),
              isCancelled: any(named: 'isCancelled'),
            ),
          ).thenThrow(const VideoGifSizeLimitExceededFailure());
        },
        build: buildSubject,
        seed: () => VideoGifEditorState(
          status: VideoGifEditorStatus.ready,
          videoInfo: longClip,
          end: const Duration(seconds: 5),
        ),
        act: (cubit) => cubit.exportGif(),
        expect: () => [
          VideoGifEditorState(
            status: VideoGifEditorStatus.ready,
            exportStatus: VideoGifExportStatus.exporting,
            videoInfo: longClip,
            end: const Duration(seconds: 5),
          ),
          VideoGifEditorState(
            status: VideoGifEditorStatus.ready,
            exportStatus: VideoGifExportStatus.sizeLimitExceeded,
            videoInfo: longClip,
            end: const Duration(seconds: 5),
          ),
        ],
        errors: () => [isA<VideoGifSizeLimitExceededFailure>()],
      );

      blocTest<VideoGifEditorCubit, VideoGifEditorState>(
        'emits failure when GIF encoding throws an unexpected error',
        setUp: () {
          when(
            () => repository.generateGif(
              videoInfo: longClip,
              start: Duration.zero,
              end: const Duration(seconds: 5),
              isCancelled: any(named: 'isCancelled'),
            ),
          ).thenThrow(StateError('encode failed'));
        },
        build: buildSubject,
        seed: () => VideoGifEditorState(
          status: VideoGifEditorStatus.ready,
          videoInfo: longClip,
          end: const Duration(seconds: 5),
        ),
        act: (cubit) => cubit.exportGif(),
        expect: () => [
          VideoGifEditorState(
            status: VideoGifEditorStatus.ready,
            exportStatus: VideoGifExportStatus.exporting,
            videoInfo: longClip,
            end: const Duration(seconds: 5),
          ),
          VideoGifEditorState(
            status: VideoGifEditorStatus.ready,
            exportStatus: VideoGifExportStatus.failure,
            videoInfo: longClip,
            end: const Duration(seconds: 5),
          ),
        ],
        errors: () => [isA<StateError>()],
      );
    });

    group('cancelExport', () {
      final firstResult = VideoGifResult(
        filePath: '/tmp/first.gif',
        bytes: Uint8List.fromList([0x47, 0x49, 0x46, 0x38, 0x39, 0x61]),
        width: 480,
        height: 270,
        frameCount: 30,
        duration: const Duration(seconds: 2),
      );
      final secondResult = VideoGifResult(
        filePath: '/tmp/second.gif',
        bytes: Uint8List.fromList([0x47, 0x49, 0x46, 0x38, 0x39, 0x61, 0x01]),
        width: 480,
        height: 270,
        frameCount: 45,
        duration: const Duration(seconds: 3),
      );

      blocTest<VideoGifEditorCubit, VideoGifEditorState>(
        'does nothing when no export is in progress',
        build: buildSubject,
        seed: () => VideoGifEditorState(
          status: VideoGifEditorStatus.ready,
          videoInfo: longClip,
          end: const Duration(seconds: 5),
        ),
        act: (cubit) => cubit.cancelExport(),
        expect: () => const <VideoGifEditorState>[],
      );

      blocTest<VideoGifEditorCubit, VideoGifEditorState>(
        'cancels active export, resumes playback, and ignores late completion',
        build: buildSubject,
        seed: () => VideoGifEditorState(
          status: VideoGifEditorStatus.ready,
          videoInfo: longClip,
          end: const Duration(seconds: 5),
          isPlaying: true,
        ),
        act: (cubit) async {
          final completer = Completer<VideoGifResult>();
          bool Function()? capturedIsCancelled;
          when(
            () => repository.generateGif(
              videoInfo: longClip,
              start: Duration.zero,
              end: const Duration(seconds: 5),
              isCancelled: any(named: 'isCancelled'),
            ),
          ).thenAnswer((invocation) {
            capturedIsCancelled =
                invocation.namedArguments[#isCancelled] as bool Function()?;
            return completer.future;
          });

          final exportFuture = cubit.exportGif();
          expect(capturedIsCancelled?.call(), isFalse);
          cubit.cancelExport();
          expect(capturedIsCancelled?.call(), isTrue);

          completer.complete(firstResult);
          await exportFuture;
        },
        expect: () => [
          VideoGifEditorState(
            status: VideoGifEditorStatus.ready,
            exportStatus: VideoGifExportStatus.exporting,
            videoInfo: longClip,
            end: const Duration(seconds: 5),
          ),
          VideoGifEditorState(
            status: VideoGifEditorStatus.ready,
            videoInfo: longClip,
            end: const Duration(seconds: 5),
            isPlaying: true,
          ),
        ],
      );

      blocTest<VideoGifEditorCubit, VideoGifEditorState>(
        'ignores late errors from a cancelled export',
        build: buildSubject,
        seed: () => VideoGifEditorState(
          status: VideoGifEditorStatus.ready,
          videoInfo: longClip,
          end: const Duration(seconds: 5),
        ),
        act: (cubit) async {
          final completer = Completer<VideoGifResult>();
          when(
            () => repository.generateGif(
              videoInfo: longClip,
              start: Duration.zero,
              end: const Duration(seconds: 5),
              isCancelled: any(named: 'isCancelled'),
            ),
          ).thenAnswer((_) => completer.future);

          final exportFuture = cubit.exportGif();
          cubit.cancelExport();
          completer.completeError(const VideoGifEncodeFailure('cancelled'));
          await exportFuture;
        },
        expect: () => [
          VideoGifEditorState(
            status: VideoGifEditorStatus.ready,
            exportStatus: VideoGifExportStatus.exporting,
            videoInfo: longClip,
            end: const Duration(seconds: 5),
          ),
          VideoGifEditorState(
            status: VideoGifEditorStatus.ready,
            videoInfo: longClip,
            end: const Duration(seconds: 5),
            isPlaying: true,
          ),
        ],
      );

      blocTest<VideoGifEditorCubit, VideoGifEditorState>(
        'isolates a new export from a previously cancelled export',
        build: buildSubject,
        seed: () => VideoGifEditorState(
          status: VideoGifEditorStatus.ready,
          videoInfo: longClip,
          end: const Duration(seconds: 5),
        ),
        act: (cubit) async {
          final firstCompleter = Completer<VideoGifResult>();
          final secondCompleter = Completer<VideoGifResult>();
          var calls = 0;
          when(
            () => repository.generateGif(
              videoInfo: longClip,
              start: Duration.zero,
              end: const Duration(seconds: 5),
              isCancelled: any(named: 'isCancelled'),
            ),
          ).thenAnswer((_) {
            calls++;
            return calls == 1 ? firstCompleter.future : secondCompleter.future;
          });

          final firstFuture = cubit.exportGif();
          cubit.cancelExport();
          final secondFuture = cubit.exportGif();

          firstCompleter.complete(firstResult);
          await firstFuture;
          secondCompleter.complete(secondResult);
          await secondFuture;
        },
        expect: () => [
          VideoGifEditorState(
            status: VideoGifEditorStatus.ready,
            exportStatus: VideoGifExportStatus.exporting,
            videoInfo: longClip,
            end: const Duration(seconds: 5),
          ),
          VideoGifEditorState(
            status: VideoGifEditorStatus.ready,
            videoInfo: longClip,
            end: const Duration(seconds: 5),
            isPlaying: true,
          ),
          VideoGifEditorState(
            status: VideoGifEditorStatus.ready,
            exportStatus: VideoGifExportStatus.exporting,
            videoInfo: longClip,
            end: const Duration(seconds: 5),
          ),
          VideoGifEditorState(
            status: VideoGifEditorStatus.ready,
            exportStatus: VideoGifExportStatus.success,
            videoInfo: longClip,
            end: const Duration(seconds: 5),
            generatedGif: secondResult,
          ),
        ],
      );
    });
  });
}
