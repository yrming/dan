import 'package:dan/video_gif/widgets/video_trim_timeline.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/helpers.dart';

void main() {
  group(VideoTrimTimeline, () {
    test('sizes tiles proportionally to video aspect ratio within bounds', () {
      // Portrait 9:16 video -> compact vertical tile (~36pt wide x 60pt tall).
      expect(VideoTrimTimeline.tileWidthForAspectRatio(9 / 16), equals(36));
      // Square 1:1 video -> square tile (60pt x 60pt).
      expect(VideoTrimTimeline.tileWidthForAspectRatio(1), equals(60));
      // Landscape 16:9 video -> wide tile capped at 68pt.
      expect(VideoTrimTimeline.tileWidthForAspectRatio(16 / 9), equals(68));
    });

    testWidgets('updates start and end when dragging trim handles', (
      tester,
    ) async {
      Duration? lastStart;
      Duration? lastEnd;
      var scrubEnded = false;

      await tester.pumpApp(
        Scaffold(
          body: Center(
            child: SizedBox(
              width: 332,
              child: VideoTrimTimeline(
                totalDuration: const Duration(seconds: 10),
                minSelectionDuration: const Duration(milliseconds: 500),
                maxSelectionDuration: const Duration(seconds: 5),
                start: const Duration(seconds: 1),
                end: const Duration(seconds: 5),
                playhead: const Duration(seconds: 1),
                thumbnailsBySlot: const {},
                thumbnailsLoading: false,
                enabled: true,
                startHandleLabel: 'start',
                endHandleLabel: 'end',
                moveSelectionLabel: 'move',
                onRangeChanged:
                    ({
                      required start,
                      required end,
                      required scrubPosition,
                      required isScrubbing,
                    }) {
                      lastStart = start;
                      lastEnd = end;
                    },
                onScrubEnd: () => scrubEnded = true,
              ),
            ),
          ),
        ),
      );

      // Inner width is 332 - 32 = 300px for 10s -> 30px per second.
      await tester.drag(
        find.byKey(const Key('video-trim-start-handle')),
        const Offset(30, 0),
      );
      await tester.pump();

      expect(lastStart, isNotNull);
      expect(lastStart!.inMilliseconds, greaterThan(1500));
      expect(lastEnd, equals(const Duration(seconds: 5)));
      expect(scrubEnded, isTrue);

      scrubEnded = false;
      await tester.drag(
        find.byKey(const Key('video-trim-end-handle')),
        const Offset(30, 0),
      );
      await tester.pump();

      expect(lastEnd, isNotNull);
      expect(lastEnd!.inMilliseconds, greaterThan(5500));
      expect(scrubEnded, isTrue);
    });

    testWidgets(
      'displays full <= 20s video without scrolling and shows overview for '
      '> 20s',
      (tester) async {
        await tester.pumpApp(
          Scaffold(
            body: Center(
              child: SizedBox(
                width: 332,
                child: VideoTrimTimeline(
                  totalDuration: const Duration(seconds: 18),
                  minSelectionDuration: const Duration(milliseconds: 500),
                  maxSelectionDuration: const Duration(seconds: 5),
                  start: Duration.zero,
                  end: const Duration(seconds: 5),
                  playhead: Duration.zero,
                  thumbnailsBySlot: const {},
                  thumbnailsLoading: false,
                  enabled: true,
                  startHandleLabel: 'start',
                  endHandleLabel: 'end',
                  moveSelectionLabel: 'move',
                  onRangeChanged: ({
                    required start,
                    required end,
                    required scrubPosition,
                    required isScrubbing,
                  }) {},
                  onScrubEnd: () {},
                ),
              ),
            ),
          ),
        );

        expect(find.byKey(const Key('video-trim-overview-bar')), findsNothing);
        expect(find.text('00:18'), findsOneWidget);

        await tester.pumpApp(
          Scaffold(
            body: Center(
              child: SizedBox(
                width: 332,
                child: VideoTrimTimeline(
                  totalDuration: const Duration(seconds: 45),
                  minSelectionDuration: const Duration(milliseconds: 500),
                  maxSelectionDuration: const Duration(seconds: 5),
                  start: Duration.zero,
                  end: const Duration(seconds: 5),
                  playhead: Duration.zero,
                  thumbnailsBySlot: const {},
                  thumbnailsLoading: false,
                  enabled: true,
                  startHandleLabel: 'start',
                  endHandleLabel: 'end',
                  moveSelectionLabel: 'move',
                  onRangeChanged: ({
                    required start,
                    required end,
                    required scrubPosition,
                    required isScrubbing,
                  }) {},
                  onScrubEnd: () {},
                ),
              ),
            ),
          ),
        );

        expect(
          find.byKey(const Key('video-trim-overview-bar')),
          findsOneWidget,
        );
        expect(find.text('00:45'), findsOneWidget);
      },
    );

    testWidgets(
      'requests high-DPI visible slots for portrait videos on initial layout',
      (tester) async {
        int? requestedSlots;
        int? requestedMaxHeight;

        await tester.pumpApp(
          Scaffold(
            body: Center(
              child: SizedBox(
                width: 332,
                child: VideoTrimTimeline(
                  totalDuration: const Duration(seconds: 12),
                  minSelectionDuration: const Duration(milliseconds: 500),
                  maxSelectionDuration: const Duration(seconds: 5),
                  start: Duration.zero,
                  end: const Duration(seconds: 5),
                  playhead: Duration.zero,
                  aspectRatio: 9 / 16,
                  thumbnailsBySlot: const {},
                  thumbnailsLoading: false,
                  enabled: true,
                  startHandleLabel: 'start',
                  endHandleLabel: 'end',
                  moveSelectionLabel: 'move',
                  onVisibleSlotsChanged:
                      ({
                        required totalSlots,
                        required firstSlot,
                        required lastSlot,
                        required maxHeight,
                      }) {
                        requestedSlots = totalSlots;
                        requestedMaxHeight = maxHeight;
                      },
                  onRangeChanged: ({
                    required start,
                    required end,
                    required scrubPosition,
                    required isScrubbing,
                  }) {},
                  onScrubEnd: () {},
                ),
              ),
            ),
          ),
        );
        await tester.pump();

        // 300px / 36px -> 9 crisp vertical tiles; height >= 160px.
        expect(requestedSlots, equals(9));
        expect(requestedMaxHeight, greaterThanOrEqualTo(160));
      },
    );

    testWidgets(
      'aligns trim handle grips flush at outer edges without overlap',
      (tester) async {
        await tester.pumpApp(
          Scaffold(
            body: Center(
              child: SizedBox(
                width: 332,
                child: VideoTrimTimeline(
                  totalDuration: const Duration(seconds: 5),
                  minSelectionDuration: const Duration(milliseconds: 500),
                  maxSelectionDuration: const Duration(seconds: 5),
                  start: Duration.zero,
                  end: const Duration(seconds: 5),
                  playhead: Duration.zero,
                  thumbnailsBySlot: const {},
                  thumbnailsLoading: false,
                  enabled: true,
                  startHandleLabel: 'start',
                  endHandleLabel: 'end',
                  moveSelectionLabel: 'move',
                  onRangeChanged: ({
                    required start,
                    required end,
                    required scrubPosition,
                    required isScrubbing,
                  }) {},
                  onScrubEnd: () {},
                ),
              ),
            ),
          ),
        );

        final timelineRect = tester.getRect(
          find.byKey(const Key('video-trim-timeline')),
        );
        final selectionRect = tester.getRect(
          find.byKey(const Key('video-trim-selection-body')),
        );
        final startGrip = tester.getRect(
          find
              .descendant(
                of: find.byKey(const Key('video-trim-start-handle')),
                matching: find.byType(Container),
              )
              .first,
        );
        final endGrip = tester.getRect(
          find
              .descendant(
                of: find.byKey(const Key('video-trim-end-handle')),
                matching: find.byType(Container),
              )
              .first,
        );

        expect(startGrip.left, closeTo(timelineRect.left, 0.01));
        expect(startGrip.right, closeTo(selectionRect.left, 0.01));
        expect(endGrip.left, closeTo(selectionRect.right, 0.01));
        expect(endGrip.right, closeTo(timelineRect.right, 0.01));
      },
    );

    testWidgets(
      'slides selection preserving duration when dragging center body',
      (tester) async {
        Duration? lastStart;
        Duration? lastEnd;
        var scrubEnded = false;

        await tester.pumpApp(
          Scaffold(
            body: Center(
              child: SizedBox(
                width: 332,
                child: VideoTrimTimeline(
                  totalDuration: const Duration(seconds: 10),
                  minSelectionDuration: const Duration(milliseconds: 500),
                  maxSelectionDuration: const Duration(seconds: 5),
                  start: const Duration(seconds: 1),
                  end: const Duration(seconds: 4),
                  playhead: const Duration(seconds: 1),
                  thumbnailsBySlot: const {},
                  thumbnailsLoading: false,
                  enabled: true,
                  startHandleLabel: 'start',
                  endHandleLabel: 'end',
                  moveSelectionLabel: 'move',
                  onRangeChanged:
                      ({
                        required start,
                        required end,
                        required scrubPosition,
                        required isScrubbing,
                      }) {
                        lastStart = start;
                        lastEnd = end;
                      },
                  onScrubEnd: () => scrubEnded = true,
                ),
              ),
            ),
          ),
        );

        await tester.drag(
          find.byKey(const Key('video-trim-selection-body')),
          const Offset(60, 0),
        );
        await tester.pump();

        expect(lastStart, isNotNull);
        expect(lastEnd, isNotNull);
        expect(lastStart!.inMilliseconds, greaterThan(1500));
        expect(lastEnd! - lastStart!, equals(const Duration(seconds: 3)));
        expect(scrubEnded, isTrue);
      },
    );

    testWidgets('scrolls long filmstrip and shifts selection window cleanly', (
      tester,
    ) async {
      Duration? lastStart;
      Duration? lastEnd;
      var scrubEnded = false;

      await tester.pumpApp(
        Scaffold(
          body: Center(
            child: SizedBox(
              width: 332,
              child: VideoTrimTimeline(
                totalDuration: const Duration(seconds: 60),
                minSelectionDuration: const Duration(milliseconds: 500),
                maxSelectionDuration: const Duration(seconds: 5),
                start: Duration.zero,
                end: const Duration(seconds: 5),
                playhead: Duration.zero,
                thumbnailsBySlot: const {},
                thumbnailsLoading: false,
                enabled: true,
                startHandleLabel: 'start',
                endHandleLabel: 'end',
                moveSelectionLabel: 'move',
                onRangeChanged:
                    ({
                      required start,
                      required end,
                      required scrubPosition,
                      required isScrubbing,
                    }) {
                      lastStart = start;
                      lastEnd = end;
                    },
                onScrubEnd: () => scrubEnded = true,
              ),
            ),
          ),
        ),
      );

      final timelineRect = tester.getRect(
        find.byKey(const Key('video-trim-timeline')),
      );
      await tester.dragFrom(
        Offset(timelineRect.right - 24, timelineRect.center.dy),
        const Offset(-90, 0),
      );
      await tester.pumpAndSettle();

      expect(lastStart, isNotNull);
      expect(lastEnd, isNotNull);
      expect(lastStart!.inMilliseconds, greaterThan(0));
      expect(lastEnd! - lastStart!, equals(const Duration(seconds: 5)));
      expect(scrubEnded, isTrue);
    });
  });
}
