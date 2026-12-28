import 'package:dan/video_gif/widgets/video_gif_preview.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:video_player/video_player.dart';

import '../../helpers/helpers.dart';

class _FakeVideoPlayerController extends ValueNotifier<VideoPlayerValue>
    implements VideoPlayerController {
  new({this.failOnInitialize = false})
    : super(const VideoPlayerValue.uninitialized());

  final bool failOnInitialize;
  final List<Duration> seekCalls = [];
  int initializeCalls = 0;
  int playCalls = 0;
  int pauseCalls = 0;
  int disposeCalls = 0;
  double? volume;

  @override
  Future<void> initialize() async {
    initializeCalls += 1;
    if (failOnInitialize) {
      throw StateError('decoder unavailable');
    }
    value = const VideoPlayerValue(
      duration: Duration(seconds: 10),
      size: Size(1280, 720),
      isInitialized: true,
    );
  }

  @override
  Future<void> setVolume(double volume) async {
    this.volume = volume;
  }

  @override
  Future<void> seekTo(Duration position) async {
    seekCalls.add(position);
    value = value.copyWith(position: position);
  }

  @override
  Future<void> play() async {
    playCalls += 1;
    value = value.copyWith(isPlaying: true);
  }

  @override
  Future<void> pause() async {
    pauseCalls += 1;
    value = value.copyWith(isPlaying: false);
  }

  @override
  Future<void> dispose() async {
    disposeCalls += 1;
    super.dispose();
  }

  @override
  int get playerId => 1;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  group(VideoGifPreview, () {
    testWidgets(
      'initializes muted at start, plays, toggles playback, and loops at end',
      (tester) async {
        final fakeController = _FakeVideoPlayerController();
        var toggleCount = 0;
        final reportedPositions = <Duration>[];

        await tester.pumpApp(
          VideoGifPreview(
            videoPath: '/clip.mp4',
            aspectRatio: 16 / 9,
            start: const Duration(seconds: 1),
            end: const Duration(seconds: 4),
            playhead: const Duration(seconds: 1),
            isPlaying: true,
            isScrubbing: false,
            isExporting: false,
            onTogglePlayback: () => toggleCount += 1,
            onPositionChanged: reportedPositions.add,
            controllerFactory: (_) => fakeController,
            videoSurfaceBuilder: (_) =>
                const SizedBox.expand(key: Key('fake-video-surface')),
          ),
        );
        await tester.pump();

        expect(fakeController.initializeCalls, 1);
        expect(fakeController.volume, 0);
        expect(fakeController.seekCalls, [const Duration(seconds: 1)]);
        expect(fakeController.playCalls, 1);

        // Emit an in-range playback position -> forwarded to onPositionChanged.
        fakeController.value = fakeController.value.copyWith(
          position: const Duration(seconds: 2),
          isPlaying: true,
        );
        await tester.pump();
        expect(reportedPositions, [
          const Duration(seconds: 1),
          const Duration(seconds: 2),
        ]);

        // Reaching end loops back to start.
        fakeController.value = fakeController.value.copyWith(
          position: const Duration(seconds: 4),
          isPlaying: true,
        );
        await tester.pump();
        expect(fakeController.seekCalls.last, const Duration(seconds: 1));

        // Player completion slightly before end PTS also loops back to start.
        fakeController.value = fakeController.value.copyWith(
          position: const Duration(milliseconds: 3950),
          isPlaying: false,
          isCompleted: true,
        );
        await tester.pump();
        expect(fakeController.seekCalls.last, const Duration(seconds: 1));

        // Tapping preview surface triggers playback toggle.
        await tester.tap(find.byKey(const Key('video-gif-preview-surface')));
        expect(toggleCount, 1);
      },
    );

    testWidgets(
      'pauses and seeks while scrubbing, then resumes at start when done',
      (tester) async {
        final fakeController = _FakeVideoPlayerController();
        var isScrubbing = false;
        var playhead = const Duration(seconds: 1);
        late StateSetter rebuild;

        await tester.pumpApp(
          StatefulBuilder(
            builder: (context, setState) {
              rebuild = setState;
              return VideoGifPreview(
                videoPath: '/clip.mp4',
                aspectRatio: 16 / 9,
                start: const Duration(seconds: 1),
                end: const Duration(seconds: 5),
                playhead: playhead,
                isPlaying: true,
                isScrubbing: isScrubbing,
                isExporting: false,
                onTogglePlayback: () {},
                onPositionChanged: (_) {},
                controllerFactory: (_) => fakeController,
                videoSurfaceBuilder: (_) =>
                    const SizedBox.expand(key: Key('fake-video-surface')),
              );
            },
          ),
        );
        await tester.pump();

        rebuild(() {
          isScrubbing = true;
          playhead = const Duration(seconds: 3);
        });
        await tester.pump();
        expect(fakeController.pauseCalls, 1);
        expect(fakeController.seekCalls.last, const Duration(seconds: 3));

        rebuild(() {
          isScrubbing = false;
          playhead = const Duration(seconds: 1);
        });
        await tester.pump();
        expect(fakeController.seekCalls.last, const Duration(seconds: 1));
        expect(fakeController.playCalls, greaterThanOrEqualTo(2));
      },
    );

    testWidgets(
      'shows retry control on initialization failure and recovers on tap',
      (tester) async {
        var attempt = 0;
        final controllers = <_FakeVideoPlayerController>[];

        await tester.pumpApp(
          VideoGifPreview(
            videoPath: '/broken.mp4',
            aspectRatio: 16 / 9,
            start: Duration.zero,
            end: const Duration(seconds: 3),
            playhead: Duration.zero,
            isPlaying: true,
            isScrubbing: false,
            isExporting: false,
            onTogglePlayback: () {},
            onPositionChanged: (_) {},
            controllerFactory: (_) {
              attempt += 1;
              final controller = _FakeVideoPlayerController(
                failOnInitialize: attempt == 1,
              );
              controllers.add(controller);
              return controller;
            },
            videoSurfaceBuilder: (_) =>
                const SizedBox.expand(key: Key('fake-video-surface')),
          ),
        );
        await tester.pump();

        expect(
          find.byKey(const Key('video-gif-preview-retry')),
          findsOneWidget,
        );
        expect(controllers.first.disposeCalls, 1);

        await tester.tap(find.byKey(const Key('video-gif-preview-retry')));
        await tester.pump();

        expect(find.byKey(const Key('video-gif-preview-retry')), findsNothing);
        expect(controllers.length, 2);
        expect(controllers.last.playCalls, 1);
      },
    );
  });
}
