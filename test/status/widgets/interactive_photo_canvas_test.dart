import 'dart:ui' as ui;

import 'package:dan/status/status.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/helpers.dart';

void main() {
  group('interactivePhotoPositionBoundsFor', () {
    test('returns zero bounds when the scaled image fits in viewport', () {
      final bounds = interactivePhotoPositionBoundsFor(
        imageSize: const Size(200, 100),
        viewportSize: const Size(400, 800),
        basePosition: Alignment.center,
        scale: 1,
      );

      expect(bounds.minX, 0);
      expect(bounds.maxX, 0);
      expect(bounds.minY, 0);
      expect(bounds.maxY, 0);
    });

    test('computes symmetric bounds for center alignment when zoomed', () {
      final bounds = interactivePhotoPositionBoundsFor(
        imageSize: const Size(400, 400),
        viewportSize: const Size(400, 400),
        basePosition: Alignment.center,
        scale: 2,
      );

      expect(bounds.minX, -200);
      expect(bounds.maxX, 200);
      expect(bounds.minY, -200);
      expect(bounds.maxY, 200);
    });

    test('anchors top edge at zero for topCenter width-fitted tall images', () {
      final bounds = interactivePhotoPositionBoundsFor(
        imageSize: const Size(400, 1200),
        viewportSize: const Size(400, 800),
        basePosition: Alignment.topCenter,
        scale: 1,
      );

      expect(bounds.minX, 0);
      expect(bounds.maxX, 0);
      expect(bounds.minY, -400);
      expect(bounds.maxY, 0);
    });
  });

  group('interactivePhotoClampPositionFor', () {
    test('clamps out-of-range coordinates to valid pan bounds', () {
      final clamped = interactivePhotoClampPositionFor(
        position: const Offset(500, -500),
        imageSize: const Size(400, 400),
        viewportSize: const Size(400, 400),
        basePosition: Alignment.center,
        scale: 2,
      );

      expect(clamped, const Offset(200, -200));
    });
  });

  group('interactivePhotoMaxScaleFor', () {
    test('returns multiplier for invalid dimensions', () {
      expect(
        interactivePhotoMaxScaleFor(
          imageSize: Size.zero,
          viewportSize: const Size(400, 800),
        ),
        4,
      );
      expect(
        interactivePhotoMaxScaleFor(
          imageSize: const Size(400, 800),
          viewportSize: Size.zero,
        ),
        4,
      );
    });

    test('returns 4x covering scale for valid dimensions', () {
      expect(
        interactivePhotoMaxScaleFor(
          imageSize: const Size(400, 200),
          viewportSize: const Size(400, 800),
        ),
        16,
      );
    });
  });

  group(InteractivePhotoController, () {
    late InteractivePhotoController controller;

    setUp(() {
      controller = InteractivePhotoController();
    });

    tearDown(() {
      controller.dispose();
    });

    test('seeds initial scale silently without notifying listeners', () {
      var notifications = 0;
      controller
        ..addListener(() => notifications++)
        ..seedInitialScaleIfUnset(1.5)
        ..seedInitialScaleIfUnset(2);

      expect(controller.scale, 1.5);
      expect(notifications, 0);
    });

    test('notifies listeners on transform updates and reset', () {
      var notifications = 0;
      controller
        ..addListener(() => notifications++)
        ..setTransform(scale: 2.5, position: const Offset(10, -20))
        ..setTransform(scale: 2.5, position: const Offset(10, -20));

      expect(controller.scale, 2.5);
      expect(controller.position, const Offset(10, -20));
      expect(notifications, 1);

      controller.reset();
      expect(controller.scale, isNull);
      expect(controller.position, Offset.zero);
      expect(notifications, 2);
    });
  });

  group(InteractivePhotoCanvas, () {
    late InteractivePhotoController controller;
    late ui.Image image;
    late ImageProvider<Object> imageProvider;

    setUp(() async {
      controller = InteractivePhotoController();
    });

    tearDown(() {
      controller.dispose();
    });

    Future<void> loadImage(
      WidgetTester tester, {
      int width = 800,
      int height = 600,
    }) async {
      image = (await tester.runAsync(
        () => _createSolidImage(width: width, height: height),
      ))!;
      imageProvider = _TestUiImageProvider(image);
      addTearDown(image.dispose);
    }

    testWidgets(
      'pinches to zoom and bounces back into [minScale, maxScale] on release',
      (tester) async {
        await loadImage(tester);
        await tester.pumpApp(
          Center(
            child: SizedBox(
              width: 400,
              height: 600,
              child: InteractivePhotoCanvas(
                imageProvider: imageProvider,
                imageSize: const Size(800, 600),
                initialScale: 0.5,
                minScale: 0.5,
                maxScale: 2,
                basePosition: Alignment.center,
                controller: controller,
              ),
            ),
          ),
        );

        final center = tester.getCenter(find.byType(InteractivePhotoCanvas));

        // Pinch outward well beyond maxScale (2.0).
        final pointer1 = await tester.startGesture(
          center + const Offset(-40, 0),
        );
        final pointer2 = await tester.startGesture(
          center + const Offset(40, 0),
        );
        await tester.pump();

        await pointer1.moveTo(center + const Offset(-220, 0));
        await pointer2.moveTo(center + const Offset(220, 0));
        await tester.pump();

        // Soft overscale allows transiently exceeding maxScale up to 1.25x.
        expect(controller.scale, greaterThan(2));
        expect(controller.scale, lessThanOrEqualTo(2.5));

        await pointer1.up();
        await pointer2.up();
        await tester.pumpAndSettle();

        // Release bounces cleanly back to maxScale.
        expect(controller.scale, closeTo(2, 0.001));

        // Pinch inward below minScale (0.5).
        final shrink1 = await tester.startGesture(
          center + const Offset(-160, 0),
        );
        final shrink2 = await tester.startGesture(
          center + const Offset(160, 0),
        );
        await tester.pump();

        await shrink1.moveTo(center + const Offset(-20, 0));
        await shrink2.moveTo(center + const Offset(20, 0));
        await tester.pump();

        expect(controller.scale, lessThan(0.5));

        await shrink1.up();
        await shrink2.up();
        await tester.pumpAndSettle();

        expect(controller.scale, closeTo(0.5, 0.001));
      },
    );

    testWidgets(
      'stops an active inertial fling immediately on the next pointer down',
      (tester) async {
        await loadImage(tester, width: 1200, height: 1200);
        controller.setTransform(scale: 1.5, position: Offset.zero);

        await tester.pumpApp(
          Center(
            child: SizedBox(
              width: 400,
              height: 600,
              child: InteractivePhotoCanvas(
                imageProvider: imageProvider,
                imageSize: const Size(1200, 1200),
                initialScale: 400 / 1200,
                minScale: 400 / 1200,
                maxScale: 4,
                basePosition: Alignment.center,
                controller: controller,
              ),
            ),
          ),
        );

        await tester.fling(
          find.byType(InteractivePhotoCanvas),
          const Offset(-80, 0),
          1800,
        );
        await tester.pump(const Duration(milliseconds: 50));
        final positionBeforeTouch = controller.position;

        final stopTouch = await tester.startGesture(
          tester.getCenter(find.byType(InteractivePhotoCanvas)),
        );
        await tester.pump(const Duration(milliseconds: 250));
        expect(controller.position, positionBeforeTouch);

        await stopTouch.up();
        await tester.pumpAndSettle();
      },
    );

    testWidgets(
      'claims interior pans while zoomed and hands off to PageView at the edge',
      (tester) async {
        await loadImage(tester);
        final pageController = PageController();
        addTearDown(pageController.dispose);
        final secondController = InteractivePhotoController();
        addTearDown(secondController.dispose);

        controller.setTransform(scale: 1.5, position: Offset.zero);

        await tester.pumpApp(
          Center(
            child: SizedBox(
              width: 400,
              height: 600,
              child: InteractivePhotoGalleryScope(
                axis: Axis.horizontal,
                child: PageView(
                  controller: pageController,
                  children: [
                    InteractivePhotoCanvas(
                      key: const ValueKey('page-0'),
                      imageProvider: imageProvider,
                      imageSize: const Size(800, 600),
                      initialScale: 0.5,
                      minScale: 0.5,
                      maxScale: 4,
                      basePosition: Alignment.center,
                      controller: controller,
                    ),
                    InteractivePhotoCanvas(
                      key: const ValueKey('page-1'),
                      imageProvider: imageProvider,
                      imageSize: const Size(800, 600),
                      initialScale: 0.5,
                      minScale: 0.5,
                      maxScale: 4,
                      basePosition: Alignment.center,
                      controller: secondController,
                    ),
                  ],
                ),
              ),
            ),
          ),
        );

        // Interior pan moves the zoomed image without switching pages.
        await tester.drag(
          find.byKey(const ValueKey('page-0')),
          const Offset(-120, 0),
        );
        await tester.pumpAndSettle();
        expect(controller.position.dx, lessThan(0));
        expect(pageController.page?.round(), 0);

        // Snap to the right boundary (minX = -(1200 - 400) / 2 = -400).
        controller.setTransform(scale: 1.5, position: const Offset(-400, 0));
        await tester.pump();

        // Dragging further left at the right boundary hands off to PageView.
        await tester.drag(
          find.byKey(const ValueKey('page-0')),
          const Offset(-260, 0),
        );
        await tester.pumpAndSettle();
        expect(pageController.page?.round(), 1);
      },
    );

    testWidgets(
      're-converges resting scale and clamps zoomed pan when viewport resizes',
      (tester) async {
        await loadImage(tester);
        var viewportSize = const Size(400, 600);
        late StateSetter rebuild;

        await tester.pumpApp(
          StatefulBuilder(
            builder: (context, setState) {
              rebuild = setState;
              final initialScale = statusImageViewerInitialScaleFor(
                imageSize: const Size(800, 600),
                viewportSize: viewportSize,
              );
              return Center(
                child: SizedBox(
                  width: viewportSize.width,
                  height: viewportSize.height,
                  child: InteractivePhotoCanvas(
                    imageProvider: imageProvider,
                    imageSize: const Size(800, 600),
                    initialScale: initialScale,
                    minScale: initialScale,
                    maxScale: 4,
                    basePosition: Alignment.center,
                    controller: controller,
                  ),
                ),
              );
            },
          ),
        );
        expect(controller.scale, closeTo(0.5, 0.001));

        // Rotate / resize viewport while at resting fit -> adopts new initialScale.
        rebuild(() => viewportSize = const Size(600, 400));
        await tester.pump();
        expect(controller.scale, closeTo(600 / 800, 0.001));
        expect(controller.position, Offset.zero);

        // Zoom in, pan to edge, then resize larger -> position is re-clamped.
        controller.setTransform(scale: 1.5, position: const Offset(-300, 0));
        await tester.pump();
        rebuild(() => viewportSize = const Size(800, 600));
        await tester.pump();
        final bounds = interactivePhotoPositionBoundsFor(
          imageSize: const Size(800, 600),
          viewportSize: const Size(800, 600),
          basePosition: Alignment.center,
          scale: 1.5,
        );
        expect(controller.position.dx, greaterThanOrEqualTo(bounds.minX));
        expect(controller.position.dx, lessThanOrEqualTo(bounds.maxX));
      },
    );

    testWidgets('closes on backdrop tap when image loading fails', (
      tester,
    ) async {
      await loadImage(tester);
      var tapped = false;

      await tester.pumpApp(
        Center(
          child: SizedBox(
            width: 400,
            height: 600,
            child: InteractivePhotoCanvas(
              imageProvider: imageProvider,
              imageSize: null,
              hasError: true,
              initialScale: 1,
              minScale: 1,
              maxScale: 4,
              basePosition: Alignment.center,
              controller: controller,
              errorBuilder: (_) => const Center(child: Icon(Icons.error)),
              onTap: () => tapped = true,
            ),
          ),
        ),
      );

      await tester.tapAt(
        tester.getTopLeft(find.byType(InteractivePhotoCanvas)) +
            const Offset(20, 20),
      );
      expect(tapped, isTrue);
    });
  });
}

Future<ui.Image> _createSolidImage({
  required int width,
  required int height,
}) async {
  final recorder = ui.PictureRecorder();
  ui.Canvas(recorder).drawRect(
    ui.Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
    ui.Paint()..color = const ui.Color(0xFF336699),
  );
  final picture = recorder.endRecording();
  try {
    return await picture.toImage(width, height);
  } finally {
    picture.dispose();
  }
}

class _TestUiImageProvider extends ImageProvider<_TestUiImageProvider> {
  const new(this.image);

  final ui.Image image;

  @override
  Future<_TestUiImageProvider> obtainKey(ImageConfiguration configuration) {
    return SynchronousFuture<_TestUiImageProvider>(this);
  }

  @override
  ImageStreamCompleter loadImage(
    _TestUiImageProvider key,
    ImageDecoderCallback decode,
  ) {
    return OneFrameImageStreamCompleter(
      SynchronousFuture<ImageInfo>(ImageInfo(image: image.clone())),
    );
  }
}
