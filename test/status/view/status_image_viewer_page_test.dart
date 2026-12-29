import 'dart:async';
import 'dart:ui' as ui;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:dan/app/navigation/routes.dart';
import 'package:dan/app/theme/theme.dart';
import 'package:dan/l10n/l10n.dart';
import 'package:dan/status/status.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mocktail/mocktail.dart';
import 'package:remixicon/remixicon.dart';
import 'package:status_repository/status_repository.dart' as repository;

import '../../helpers/helpers.dart';

class _MockStatusImageActionsService extends Mock
    implements StatusImageActionsService;

void main() {
  group(StatusImageViewerPage, () {
    late StatusImageActionsService imageActionsService;

    setUp(() {
      imageActionsService = _MockStatusImageActionsService();
      when(
        () => imageActionsService.share(
          any(),
          sharePositionOrigin: any(named: 'sharePositionOrigin'),
        ),
      ).thenAnswer((_) async {});
      when(() => imageActionsService.saveToGallery(any()))
          .thenAnswer((_) async {});
    });

    Future<void> pumpViewer(
      WidgetTester tester, {
      ImageProvider<Object>? imageProvider,
      String imageUrl = _imageUrl,
      StatusImageGallery? gallery,
      String? statusId,
    }) {
      return tester.pumpApp(
        RepositoryProvider<StatusImageActionsService>.value(
          value: imageActionsService,
          child: StatusImageViewerPage(
            imageUrl: imageUrl,
            heroTag: _heroTag,
            semanticLabel: _semanticLabel,
            imageProvider: imageProvider,
            gallery: gallery,
            statusId: statusId,
          ),
        ),
      );
    }

    group('album paging', () {
      late StatusImageGallery gallery;
      late ImageProvider<Object> imageProvider;

      setUp(() {
        gallery = StatusImageGallery(
          statuses: [
            for (final id in ['a', 'b', 'c']) _albumPhoto(id),
          ],
        );
      });

      Future<void> loadImage(WidgetTester tester) async {
        final image = await tester.runAsync(
          () => _createTestImage(width: 1600, height: 900),
        );
        imageProvider = _TestImageProvider(image!);
        addTearDown(imageProvider.evict);
      }

      Future<void> swipe(WidgetTester tester, double dx) async {
        await tester.drag(find.byType(PageView), Offset(dx, 0));
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
      }

      void expectPhoto(WidgetTester tester, String id) {
        final photo = tester.widget<InteractivePhotoCanvas>(
          find.byType(InteractivePhotoCanvas),
        );
        expect(photo.semanticLabel, 'photo $id');
        expect(
          photo.heroTag,
          statusPhotoHeroTag(
            scope: 'monthly-photos',
            statusId: id,
            imageUrl: _albumPhoto(id).photo!.origin,
          ),
        );
      }

      testWidgets(
        'starts at the selected photo and swipes in both directions',
        (tester) async {
          await loadImage(tester);
          await pumpViewer(
            tester,
            imageProvider: imageProvider,
            gallery: gallery,
            statusId: 'b',
          );
          await tester.pump();
          await tester.pump();
          expectPhoto(tester, 'b');

          await swipe(tester, -600);
          expectPhoto(tester, 'c');
          await swipe(tester, -600);
          expectPhoto(tester, 'c');
          await swipe(tester, 600);
          expectPhoto(tester, 'b');
          await swipe(tester, 600);
          expectPhoto(tester, 'a');
          await swipe(tester, 600);
          expectPhoto(tester, 'a');
          expect(tester.takeException(), isNull);
        },
      );

      for (final dx in [-500.0, 500.0]) {
        for (final cancel in [false, true]) {
          testWidgets(
            'keeps the current photo during a downward drag followed by '
            '$dx horizontal movement and restores paging after '
            '${cancel ? 'cancellation' : 'release'}',
            (tester) async {
              await loadImage(tester);
              await pumpViewer(
                tester,
                imageProvider: imageProvider,
                gallery: gallery,
                statusId: 'b',
              );
              await tester.pump();
              await tester.pump();
              final pageController = tester
                  .widget<PageView>(find.byType(PageView))
                  .controller!;
              final gesture = await tester.startGesture(
                tester.getCenter(find.byType(InteractivePhotoCanvas)),
              );
              await gesture.moveBy(const Offset(0, 10));
              await tester.pump();
              for (var move = 0; move < 5; move++) {
                await gesture.moveBy(Offset(dx / 5, 0));
                await tester.pump(const Duration(milliseconds: 16));
              }
              await tester.pump();

              expect(pageController.page, 1);
              expectPhoto(tester, 'b');

              if (cancel) {
                await gesture.cancel();
              } else {
                await tester.pump(const Duration(seconds: 1));
                await gesture.up();
              }
              await tester.pumpAndSettle();
              expectPhoto(tester, 'b');

              await swipe(tester, dx < 0 ? -600 : 600);
              expectPhoto(tester, dx < 0 ? 'c' : 'a');
              expect(tester.takeException(), isNull);
            },
          );
        }
      }

      testWidgets('floats date and details over the full photo viewport', (
        tester,
      ) async {
        tester.view.devicePixelRatio = 1;
        tester.view.padding = const FakeViewPadding(top: 44, bottom: 34);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPadding);
        await loadImage(tester);
        await pumpViewer(
          tester,
          imageProvider: imageProvider,
          gallery: gallery,
          statusId: 'b',
        );
        await tester.pump();
        await tester.pump();

        final viewport = Offset.zero & tester.view.physicalSize;
        expect(tester.getRect(find.byType(InteractivePhotoCanvas)), viewport);
        final date = tester.getRect(find.text('2026年10月12日'));
        final detailsLabel = tester
            .element(find.byType(InteractivePhotoCanvas))
            .l10n
            .statusImageViewerViewStatusLabel;
        final details = tester.getRect(
          find.widgetWithText(FilledButton, detailsLabel),
        );
        expect(date.center.dx, viewport.center.dx);
        expect(date.top, greaterThanOrEqualTo(44));
        expect(date.bottom, lessThan(viewport.height / 4));
        expect(details.left, greaterThan(viewport.width / 2));
        expect(details.top, greaterThan(viewport.height * 3 / 4));
        expect(details.bottom, lessThanOrEqualTo(viewport.bottom - 34));
        expect(details.right, lessThanOrEqualTo(viewport.right));
      });

      for (final date in ['2025-01-02', '', 'invalid']) {
        testWidgets('handles single album photo date $date', (tester) async {
          await loadImage(tester);
          await pumpViewer(
            tester,
            imageProvider: imageProvider,
            gallery: StatusImageGallery(
              statuses: [_albumPhoto('a').copyWith(createdAt: date)],
            ),
            statusId: 'a',
          );
          await tester.pump();
          expect(find.byType(PageView), findsNothing);
          expect(
            find.text('2025年1月2日'),
            date == '2025-01-02' ? findsOneWidget : findsNothing,
          );
          expect(find.text('invalid'), findsNothing);
          expect(tester.takeException(), isNull);
        });
      }

      testWidgets('pans a zoomed photo before switching pages', (tester) async {
        await loadImage(tester);
        await pumpViewer(
          tester,
          imageProvider: imageProvider,
          gallery: gallery,
          statusId: 'b',
        );
        await tester.pump();
        await tester.pump();
        final controller =
            tester
                .widget<InteractivePhotoCanvas>(
                  find.byType(InteractivePhotoCanvas),
                )
                .controller
              ..scale = 2;
        await tester.pump();

        await swipe(tester, -100);
        expectPhoto(tester, 'b');
        expect(controller.position.dx, lessThan(0));
        expect(tester.takeException(), isNull);
      });

      testWidgets('opens the current status and saves the current photo', (
        tester,
      ) async {
        await loadImage(tester);
        final router = _buildRouter(
          imageActionsService: imageActionsService,
          imageProvider: imageProvider,
          gallery: gallery,
        );
        addTearDown(router.dispose);
        await tester.pumpRouterApp(router);
        unawaited(router.push<void>('/viewer'));
        await tester.pump();
        await tester.pump();
        await swipe(tester, -600);
        expectPhoto(tester, 'c');

        final detailsLabel = tester
            .element(find.byType(InteractivePhotoCanvas))
            .l10n
            .statusImageViewerViewStatusLabel;
        await tester.tap(find.text(detailsLabel));
        await tester.pumpTransition();
        expect(find.text('status c'), findsOneWidget);
        expect(router.state.extra, same(gallery.statuses.last));
        router.pop();
        await tester.pumpTransition();

        await tester.longPress(find.byType(InteractivePhotoCanvas));
        await tester.pumpTransition();
        final context = tester.element(find.byType(InteractivePhotoCanvas));
        await tester.tap(find.text(context.l10n.statusImageViewerSaveLabel));
        await tester.pumpTransition();
        verify(
          () =>
              imageActionsService.saveToGallery(_albumPhoto('c').photo!.origin),
        ).called(1);
      });

      testWidgets('dismisses the gallery after swiping to another photo', (
        tester,
      ) async {
        await loadImage(tester);
        final router = _buildRouter(
          imageActionsService: imageActionsService,
          imageProvider: imageProvider,
          gallery: gallery,
        );
        addTearDown(router.dispose);
        await tester.pumpRouterApp(router);
        unawaited(router.push<void>('/viewer'));
        await tester.pump();
        await tester.pump();
        await swipe(tester, -600);
        await tester.drag(
          find.byType(InteractivePhotoCanvas),
          const Offset(0, 500),
        );
        await tester.pumpTransition();
        expect(find.text('timeline'), findsOneWidget);
        expect(find.byType(StatusImageViewerPage), findsNothing);
      });

      testWidgets(
        'falls back to the linked photo without a matching album item',
        (tester) async {
          await loadImage(tester);
          await pumpViewer(
            tester,
            imageProvider: imageProvider,
            gallery: gallery,
            statusId: 'missing',
          );
          await tester.pump();
          expect(find.byType(PageView), findsNothing);
          expect(
            tester
                .widget<InteractivePhotoCanvas>(
                  find.byType(InteractivePhotoCanvas),
                )
                .semanticLabel,
            _semanticLabel,
          );
        },
      );
    });

    testWidgets(
      'uses InteractivePhotoCanvas for Hero, zoom, and vertical slide out',
      (tester) async {
        await pumpViewer(tester);

        final canvas = tester.widget<InteractivePhotoCanvas>(
          find.byType(InteractivePhotoCanvas),
        );
        final imageProvider = canvas.imageProvider;
        expect(imageProvider, isA<CachedNetworkImageProvider>());
        expect((imageProvider as CachedNetworkImageProvider).url, _imageUrl);
        expect(canvas.semanticLabel, _semanticLabel);
        expect(canvas.heroTag, _heroTag);
        expect(canvas.heroFlightShuttleBuilder, isNull);
        expect(canvas.initialScale, 1.0);
        expect(canvas.minScale, 1.0);
        expect(canvas.maxScale, 4.0);
        expect(canvas.onTap, isNotNull);
        expect(find.byType(Dismissible), findsNothing);
        expect(find.byType(FilledButton), findsNothing);
        expect(find.byType(InteractivePhotoGalleryScope), findsNothing);
        expect(
          find.byKey(const Key('status-image-viewer-gesture-layer')),
          findsOneWidget,
        );
      },
    );

    testWidgets('scrolls a width-fitted long image vertically', (tester) async {
      final image = await tester.runAsync(
        () => _createTestImage(width: 100, height: 1000),
      );
      final imageProvider = _TestImageProvider(image!);
      addTearDown(() async {
        await imageProvider.evict();
      });
      await pumpViewer(tester, imageProvider: imageProvider);
      await tester.pump();
      await tester.pump();

      var canvas = tester.widget<InteractivePhotoCanvas>(
        find.byType(InteractivePhotoCanvas),
      );
      final controller = canvas.controller;

      expect(canvas.basePosition, Alignment.topCenter);
      expect(canvas.initialScale, moreOrLessEquals(8));
      expect(controller.position, Offset.zero);

      await tester.drag(
        find.byType(InteractivePhotoCanvas),
        const Offset(0, -300),
      );
      await tester.pump();
      await tester.pump(Durations.short1);

      canvas = tester.widget<InteractivePhotoCanvas>(
        find.byType(InteractivePhotoCanvas),
      );
      expect(canvas.disableGestures, isFalse);
      expect(controller.position.dy, lessThan(0));
    });

    testWidgets('flings smoothly with physics inertia when zoomed in', (
      tester,
    ) async {
      final image = await tester.runAsync(
        () => _createTestImage(width: 1600, height: 900),
      );
      final imageProvider = _TestImageProvider(image!);
      addTearDown(() async {
        await imageProvider.evict();
      });
      await pumpViewer(tester, imageProvider: imageProvider);
      await tester.pump();
      await tester.pump();

      final controller = tester
          .widget<InteractivePhotoCanvas>(find.byType(InteractivePhotoCanvas))
          .controller;

      await _doubleTap(tester);
      expect(controller.scale, moreOrLessEquals(1.25));

      // Fast leftward flick: drag distance is 100px, velocity is 2500 px/s.
      // With real FrictionSimulation inertia, total travel after release must
      // far exceed PhotoView's legacy 100px hard cap.
      await tester.fling(
        find.byType(InteractivePhotoCanvas),
        const Offset(-100, 0),
        2500,
      );
      final positionRightAfterDrag = controller.position.dx;
      await tester.pumpAndSettle();
      final finalPosition = controller.position.dx;

      expect(finalPosition, lessThan(positionRightAfterDrag - 200));
    });

    testWidgets('zooms on the first double-tap after the image is reloaded', (
      tester,
    ) async {
      final image1 = await tester.runAsync(
        () => _createTestImage(width: 1600, height: 900),
      );
      final image2 = await tester.runAsync(
        () => _createTestImage(width: 1600, height: 900),
      );
      final imageProvider1 = _TestImageProvider(image1!);
      final imageProvider2 = _TestImageProvider(image2!);
      addTearDown(() async {
        await imageProvider1.evict();
        await imageProvider2.evict();
      });

      Widget build(ImageProvider<Object> imageProvider) =>
          RepositoryProvider<StatusImageActionsService>.value(
            value: imageActionsService,
            child: StatusImageViewerPage(
              imageUrl: _imageUrl,
              heroTag: _heroTag,
              semanticLabel: _semanticLabel,
              imageProvider: imageProvider,
            ),
          );

      await tester.pumpApp(build(imageProvider1));
      await tester.pump();
      await tester.pump();

      // Reload the viewer with a different provider. This runs the reset path
      // that fires after the canvas has already been built.
      await tester.pumpApp(build(imageProvider2));
      await tester.pump();
      await tester.pump();
      await tester.pump();

      final canvas = tester.widget<InteractivePhotoCanvas>(
        find.byType(InteractivePhotoCanvas),
      );
      final controller = canvas.controller;

      await tester.tap(find.byType(InteractivePhotoCanvas));
      await tester.pump(const Duration(milliseconds: 60));
      await tester.tap(find.byType(InteractivePhotoCanvas));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(controller.scale, greaterThan(0.5));
    });

    testWidgets('double-tap toggles between zoomed-in and fit-to-screen', (
      tester,
    ) async {
      final image = await tester.runAsync(
        () => _createTestImage(width: 1600, height: 900),
      );
      final imageProvider = _TestImageProvider(image!);
      addTearDown(() async {
        await imageProvider.evict();
      });
      await pumpViewer(tester, imageProvider: imageProvider);
      await tester.pump();
      await tester.pump();

      final canvas = tester.widget<InteractivePhotoCanvas>(
        find.byType(InteractivePhotoCanvas),
      );
      final controller = canvas.controller;
      const fitScale = 0.5;
      const zoomedScale = fitScale * 2.5;

      // First double-tap zooms in by at least 2.5x.
      await _doubleTap(tester);
      expect(controller.scale, moreOrLessEquals(zoomedScale));

      // Second double-tap zooms back out to fit-to-screen.
      await _doubleTap(tester);
      expect(controller.scale, moreOrLessEquals(fitScale));
      expect(controller.position, Offset.zero);
    });

    testWidgets(
      'double-tap zooms a 9:16 portrait image and a narrow long image by 2.5x',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        for (final size in const [Size(1080, 1920), Size(320, 1200)]) {
          final image = await tester.runAsync(
            () => _createTestImage(
              width: size.width.toInt(),
              height: size.height.toInt(),
            ),
          );
          final imageProvider = _TestImageProvider(image!);
          addTearDown(() async {
            await imageProvider.evict();
          });

          await pumpViewer(tester, imageProvider: imageProvider);
          await tester.pump();
          await tester.pump();

          final canvas = tester.widget<InteractivePhotoCanvas>(
            find.byType(InteractivePhotoCanvas),
          );
          final controller = canvas.controller;
          final expectedFit = statusImageViewerInitialScaleFor(
            imageSize: size,
            viewportSize: const Size(390, 844),
          );

          await _doubleTap(tester);
          expect(controller.scale, moreOrLessEquals(expectedFit * 2.5));

          await _doubleTap(tester);
          expect(controller.scale, moreOrLessEquals(expectedFit));
        }
      },
    );

    testWidgets('double-tapping off-center zooms toward the tapped point', (
      tester,
    ) async {
      final image = await tester.runAsync(
        () => _createTestImage(width: 1600, height: 900),
      );
      final imageProvider = _TestImageProvider(image!);
      addTearDown(() async {
        await imageProvider.evict();
      });
      await pumpViewer(tester, imageProvider: imageProvider);
      await tester.pump();
      await tester.pump();

      final controller = tester
          .widget<InteractivePhotoCanvas>(find.byType(InteractivePhotoCanvas))
          .controller;

      // Double-tap near the top-left quadrant (viewport is 800x600).
      await _doubleTapAt(tester, const Offset(150, 150));
      expect(controller.scale, moreOrLessEquals(1.25));
      expect(controller.position.dx, greaterThan(0));
      expect(controller.position.dy, greaterThan(0));

      await _doubleTapAt(tester, const Offset(150, 150));
      expect(controller.scale, moreOrLessEquals(0.5));
      expect(controller.position, Offset.zero);
    });

    testWidgets('returns to the previous route after a downward slide', (
      tester,
    ) async {
      final image = await tester.runAsync(
        () => _createTestImage(width: 100, height: 1000),
      );
      final imageProvider = _TestImageProvider(image!);
      addTearDown(() async {
        await imageProvider.evict();
      });
      final router = _buildRouter(
        imageActionsService: imageActionsService,
        imageProvider: imageProvider,
      );
      await tester.pumpRouterApp(router);
      unawaited(router.push<void>('/viewer'));
      await tester.pump();

      expect(find.byType(StatusImageViewerPage), findsOneWidget);

      await tester.drag(
        find.byKey(const Key('status-image-viewer-gesture-layer')),
        const Offset(0, 500),
      );
      await tester.pump(Durations.medium2);
      await tester.pump(Durations.medium2);

      expect(find.text('timeline'), findsOneWidget);
      expect(find.byType(StatusImageViewerPage), findsNothing);
    });

    testWidgets(
      'uses the status photo corner radius when a single tap closes the viewer',
      (tester) async {
        final image = await tester.runAsync(
          () => _createTestImage(width: 1600, height: 900),
        );
        final imageProvider = _TestImageProvider(image!);
        addTearDown(() async {
          await imageProvider.evict();
        });
        final router = _buildRouter(
          imageActionsService: imageActionsService,
          imageProvider: imageProvider,
        );
        await tester.pumpRouterApp(router);
        unawaited(router.push<void>('/viewer'));
        await tester.pump();
        await tester.pump();

        expect(
          tester
              .widget<InteractivePhotoCanvas>(
                find.byType(InteractivePhotoCanvas),
              )
              .heroFlightShuttleBuilder,
          isNull,
        );

        await tester.tap(find.byType(InteractivePhotoCanvas));
        await tester.pump(kDoubleTapTimeout);

        final closingCanvas = tester.widget<InteractivePhotoCanvas>(
          find.byType(InteractivePhotoCanvas),
        );
        expect(closingCanvas.disableGestures, isTrue);
        expect(closingCanvas.heroFlightShuttleBuilder, isNotNull);
        final roundedPhoto = find.byKey(
          const Key('status-image-viewer-rounded-photo'),
        );
        expect(roundedPhoto, findsOneWidget);
        final clip = tester
            .widget<ClipRRect>(roundedPhoto)
            .clipper!
            .getClip(tester.getSize(roundedPhoto));
        expect(clip.tlRadiusX, xStatusPhotoBorderRadius);
        expect(clip.trRadiusX, clip.tlRadiusX);
        expect(clip.blRadiusX, clip.tlRadiusX);
        expect(clip.brRadiusX, clip.tlRadiusX);

        await tester.pump();

        expect(find.text('timeline'), findsOneWidget);
        expect(find.byType(StatusImageViewerPage), findsNothing);
      },
    );

    testWidgets('stays open after a short downward slide', (tester) async {
      final router = _buildRouter(imageActionsService: imageActionsService);
      await tester.pumpRouterApp(router);
      unawaited(router.push<void>('/viewer'));
      await tester.pump();

      await tester.drag(
        find.byKey(const Key('status-image-viewer-gesture-layer')),
        const Offset(0, 50),
      );
      await tester.pump(Durations.medium2);

      expect(find.byType(StatusImageViewerPage), findsOneWidget);
    });

    testWidgets('can start another downward slide while reset is animating', (
      tester,
    ) async {
      final router = _buildRouter(imageActionsService: imageActionsService);
      await tester.pumpRouterApp(router);
      unawaited(router.push<void>('/viewer'));
      await tester.pump(Durations.medium2);

      final gestureLayer = find.byKey(
        const Key('status-image-viewer-gesture-layer'),
      );
      final firstGesture = await tester.startGesture(
        tester.getCenter(gestureLayer),
      );
      await firstGesture.moveBy(const Offset(0, 50));
      await firstGesture.up();

      // Start the retry before the short-slide reset animation has had a
      // frame to complete. This used to be ignored by the viewer.
      final secondGesture = await tester.startGesture(
        tester.getCenter(gestureLayer),
      );
      await secondGesture.moveBy(const Offset(0, 300));
      await secondGesture.up();
      await tester.pump(Durations.medium2);
      await tester.pump(Durations.medium2);

      expect(find.text('timeline'), findsOneWidget);
      expect(find.byType(StatusImageViewerPage), findsNothing);
    });

    testWidgets('recognizes a downward slide with small directional jitter', (
      tester,
    ) async {
      final router = _buildRouter(imageActionsService: imageActionsService);
      await tester.pumpRouterApp(router);
      unawaited(router.push<void>('/viewer'));
      await tester.pump(Durations.medium2);

      final gestureLayer = find.byKey(
        const Key('status-image-viewer-gesture-layer'),
      );
      final gesture = await tester.startGesture(tester.getCenter(gestureLayer));
      for (var index = 0; index < 12; index++) {
        await gesture.moveBy(Offset(index.isEven ? 25 : -25, 20));
      }
      await gesture.up();
      await tester.pump(Durations.medium2);
      await tester.pump(Durations.medium2);

      expect(find.text('timeline'), findsOneWidget);
      expect(find.byType(StatusImageViewerPage), findsNothing);
    });

    testWidgets('uses the status photo corner radius while sliding downward', (
      tester,
    ) async {
      final image = await tester.runAsync(
        () => _createTestImage(width: 1600, height: 900),
      );
      final imageProvider = _TestImageProvider(image!);
      addTearDown(() async {
        await imageProvider.evict();
      });
      await pumpViewer(tester, imageProvider: imageProvider);
      await tester.pump();
      await tester.pump();

      final gesture = await tester.startGesture(
        tester.getCenter(
          find.byKey(const Key('status-image-viewer-gesture-layer')),
        ),
      );
      await gesture.moveBy(const Offset(0, 100));
      await tester.pump();

      expect(
        tester
            .widget<InteractivePhotoCanvas>(find.byType(InteractivePhotoCanvas))
            .heroFlightShuttleBuilder,
        isNotNull,
      );

      final roundedPhoto = find.byKey(
        const Key('status-image-viewer-rounded-photo'),
      );
      expect(roundedPhoto, findsOneWidget);
      final clip = tester
          .widget<ClipRRect>(roundedPhoto)
          .clipper!
          .getClip(tester.getSize(roundedPhoto));
      final scale = tester.widget<AnimatedScale>(
        find.ancestor(of: roundedPhoto, matching: find.byType(AnimatedScale)),
      );
      expect(
        clip.tlRadiusX * scale.scale,
        moreOrLessEquals(xStatusPhotoBorderRadius),
      );
      expect(clip.trRadiusX, clip.tlRadiusX);
      expect(clip.blRadiusX, clip.tlRadiusX);
      expect(clip.brRadiusX, clip.tlRadiusX);

      await gesture.up();
      await tester.pump(Durations.short2);
      await tester.pump(Durations.medium2);
    });

    testWidgets('shows a failure affordance when the image URL is empty', (
      tester,
    ) async {
      await pumpViewer(tester, imageUrl: ' ');

      expect(find.byType(InteractivePhotoCanvas), findsNothing);
      expect(find.byIcon(Icons.broken_image_outlined), findsOneWidget);
    });

    testWidgets('long-pressing the image opens the action sheet', (
      tester,
    ) async {
      await pumpViewer(tester);
      final context = tester.element(find.byType(InteractivePhotoCanvas));

      await tester.longPress(
        find.byKey(const Key('status-image-viewer-gesture-layer')),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const Key('status-image-viewer-action-sheet')),
        findsOneWidget,
      );
      expect(
        find.text(context.l10n.statusImageViewerShareLabel),
        findsOneWidget,
      );
      expect(
        find.text(context.l10n.statusImageViewerSaveLabel),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('status-image-viewer-save-action')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('status-image-viewer-share-action')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('status-image-viewer-action-group')),
        findsOneWidget,
      );
      expect(find.byIcon(RemixIcons.download_line), findsOneWidget);
      expect(find.byIcon(RemixIcons.share_box_line), findsOneWidget);
    });

    testWidgets('groups action items with a hairline divider', (tester) async {
      await pumpViewer(tester);

      await tester.longPress(
        find.byKey(const Key('status-image-viewer-gesture-layer')),
      );
      await tester.pumpAndSettle();

      final context = tester.element(
        find.byKey(const Key('status-image-viewer-action-sheet')),
      );
      final saveAction = find.byKey(
        const Key('status-image-viewer-save-action'),
      );
      final shareAction = find.byKey(
        const Key('status-image-viewer-share-action'),
      );
      final actionGroup = find.byKey(
        const Key('status-image-viewer-action-group'),
      );
      final divider = find.byKey(
        const Key('status-image-viewer-action-divider'),
      );
      final saveRect = tester.getRect(saveAction);
      final shareRect = tester.getRect(shareAction);
      final groupRect = tester.getRect(actionGroup);
      final dividerRect = tester.getRect(divider);
      final saveLabel = find.descendant(
        of: saveAction,
        matching: find.text(context.l10n.statusImageViewerSaveLabel),
      );
      final saveIcon = find.descendant(
        of: saveAction,
        matching: find.byIcon(RemixIcons.download_line),
      );
      final material = tester.widget<Material>(
        find.descendant(of: actionGroup, matching: find.byType(Material)).first,
      );
      final bottomSheet = tester.widget<BottomSheet>(find.byType(BottomSheet));

      expect(saveRect.height, AppLayout.actionSheetItemHeight);
      expect(shareRect.height, AppLayout.actionSheetItemHeight);
      expect(dividerRect.height, AppLayout.actionSheetDividerThickness);
      expect(dividerRect.width, groupRect.width);
      expect(dividerRect.top, saveRect.bottom);
      expect(shareRect.top, dividerRect.bottom);
      expect(
        groupRect.height,
        2 * AppLayout.actionSheetItemHeight +
            AppLayout.actionSheetDividerThickness,
      );
      expect(tester.getRect(saveLabel).left - saveRect.left, AppSpacing.md);
      expect(saveRect.right - tester.getRect(saveIcon).right, AppSpacing.md);
      expect(
        bottomSheet.backgroundColor,
        context.appColors.actionSheetBackground,
      );
      expect(material.color, context.appColors.bgBase);
      expect(
        material.borderRadius,
        BorderRadius.circular(AppLayout.actionSheetGroupRadius),
      );
    });

    testWidgets('shares the image from the action sheet', (tester) async {
      await pumpViewer(tester);

      await tester.longPress(
        find.byKey(const Key('status-image-viewer-gesture-layer')),
      );
      await tester.pumpAndSettle();
      final context = tester.element(
        find.byKey(const Key('status-image-viewer-action-sheet')),
      );
      await tester.tap(find.text(context.l10n.statusImageViewerShareLabel));
      await tester.pumpAndSettle();

      verify(
        () => imageActionsService.share(
          _imageUrl,
          sharePositionOrigin: any(
            named: 'sharePositionOrigin',
            that: isNotNull,
          ),
        ),
      ).called(1);
      expect(
        find.byKey(const Key('status-image-viewer-action-sheet')),
        findsNothing,
      );
    });

    testWidgets('saves the image to the gallery and confirms', (tester) async {
      await pumpViewer(tester);
      final context = tester.element(find.byType(InteractivePhotoCanvas));

      await tester.longPress(
        find.byKey(const Key('status-image-viewer-gesture-layer')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text(context.l10n.statusImageViewerSaveLabel));
      await tester.pumpAndSettle();

      verify(() => imageActionsService.saveToGallery(_imageUrl)).called(1);
      expect(
        find.text(context.l10n.statusImageViewerSavedToGalleryLabel),
        findsOneWidget,
      );
    });

    testWidgets('reports a failure when saving does not complete', (
      tester,
    ) async {
      when(() => imageActionsService.saveToGallery(any()))
          .thenAnswer((_) async => throw const StatusImageGallerySaveFailure());
      await pumpViewer(tester);
      final context = tester.element(find.byType(InteractivePhotoCanvas));

      await tester.longPress(
        find.byKey(const Key('status-image-viewer-gesture-layer')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text(context.l10n.statusImageViewerSaveLabel));
      await tester.pumpAndSettle();

      verify(() => imageActionsService.saveToGallery(_imageUrl)).called(1);
      expect(
        find.text(context.l10n.statusImageViewerActionFailureLabel),
        findsOneWidget,
      );
    });

    testWidgets('closes the action sheet without dispatching on scrim tap', (
      tester,
    ) async {
      await pumpViewer(tester);

      await tester.longPress(
        find.byKey(const Key('status-image-viewer-gesture-layer')),
      );
      await tester.pumpAndSettle();
      await tester.tapAt(const Offset(30, 50));
      await tester.pumpAndSettle();

      verifyNever(
        () => imageActionsService.share(
          any(),
          sharePositionOrigin: any(named: 'sharePositionOrigin'),
        ),
      );
      verifyNever(() => imageActionsService.saveToGallery(any()));
      expect(
        find.byKey(const Key('status-image-viewer-action-sheet')),
        findsNothing,
      );
    });

    testWidgets(
      'preserves zoom across animated GIF frames without resetting transform',
      (tester) async {
        final frame1 = await tester.runAsync(
          () => createTestImage(width: 800, height: 600),
        );
        final frame2 = await tester.runAsync(
          () => createTestImage(width: 800, height: 600),
        );
        addTearDown(frame1!.dispose);
        addTearDown(frame2!.dispose);
        final completer = _MultiFrameTestImageCompleter();
        final provider = _StreamTestImageProvider(completer);

        await pumpViewer(tester, imageProvider: provider);
        completer.emitFrame(frame1);
        await tester.pump();
        await tester.pump();

        final controller =
            tester
                .widget<InteractivePhotoCanvas>(
                  find.byType(InteractivePhotoCanvas),
                )
                .controller
              ..setTransform(scale: 2.5, position: const Offset(-50, 20));
        await tester.pump();

        // Subsequent GIF frames must not reset zoom/pan.
        completer.emitFrame(frame2);
        await tester.pump();

        expect(controller.scale, closeTo(2.5, 0.001));
        expect(controller.position, const Offset(-50, 20));
      },
    );

    testWidgets(
      'restores gallery paging when a downward drag returns to the top',
      (tester) async {
        final image = await tester.runAsync(
          () => createTestImage(width: 800, height: 600),
        );
        addTearDown(image!.dispose);
        final provider = _TestImageProvider(image);
        final gallery = StatusImageGallery(
          statuses: [
            for (final id in ['a', 'b', 'c']) _albumPhoto(id),
          ],
        );

        await pumpViewer(
          tester,
          imageProvider: provider,
          gallery: gallery,
          statusId: 'b',
        );
        await tester.pump();
        await tester.pump();

        final center = tester.getCenter(find.byType(InteractivePhotoCanvas));
        final gesture = await tester.startGesture(center);
        // Drag down past slop to activate slide-to-dismiss, then drag back up
        // to the origin so dismissProgress returns to 0 before release.
        await gesture.moveBy(const Offset(0, 60));
        await tester.pump();
        await gesture.moveBy(const Offset(0, -80));
        await tester.pump();
        await gesture.up();
        await tester.pumpAndSettle();

        // Horizontal paging must still work immediately without being locked.
        await tester.drag(find.byType(PageView), const Offset(-600, 0));
        await tester.pumpAndSettle();

        final pageController = tester
            .widget<PageView>(find.byType(PageView))
            .controller!;
        expect(pageController.page?.round(), 2);
      },
    );

    for (final style in StatusPhotoStyle.values) {
      testWidgets(
        'flies a Hero preview on first tap from a ${style.name} StatusPhoto '
        'before the full image decodes',
        (tester) async {
          final thumbImage = await tester.runAsync(
            () => _createTestImage(width: 400, height: 300),
          );
          addTearDown(thumbImage!.dispose);
          addTearDown(() {
            PaintingBinding.instance.imageCache.clear();
            PaintingBinding.instance.imageCache.clearLiveImages();
          });

          const feedUrl =
              'https://example.com/first-tap-hero-photo@596w_1l.jpg';
          const originUrl = 'https://example.com/first-tap-hero-photo.png';
          const heroTag = 'status-photo-home-first-tap-$originUrl';
          final dpr = tester.view.devicePixelRatio;
          final cacheWidth = style == StatusPhotoStyle.x
              ? tester.view.physicalSize.width.ceil()
              : null;
          final cacheHeight = style == StatusPhotoStyle.wechat
              ? (wechatStatusPhotoMaxHeight * dpr).ceil()
              : null;

          final thumbKey = await ResizeImage.resizeIfNeeded(
            cacheWidth,
            cacheHeight,
            const CachedNetworkImageProvider(feedUrl),
          ).obtainKey(ImageConfiguration.empty);
          PaintingBinding.instance.imageCache.putIfAbsent(
            thumbKey,
            () => OneFrameImageStreamCompleter(
              SynchronousFuture(ImageInfo(image: thumbImage.clone())),
            ),
          );

          final pendingCompleter = Completer<ImageInfo>();
          final fullKey = await const CachedNetworkImageProvider(originUrl)
              .obtainKey(ImageConfiguration.empty);
          PaintingBinding.instance.imageCache.putIfAbsent(
            fullKey,
            () => OneFrameImageStreamCompleter(pendingCompleter.future),
          );

          final router = GoRouter(
            routes: [
              GoRoute(
                path: '/',
                builder: (context, _) => Scaffold(
                  body: Align(
                    alignment: Alignment.topLeft,
                    child: SizedBox(
                      width: 240,
                      child: switch (style) {
                        StatusPhotoStyle.wechat => StatusPhoto.wechat(
                          imageUrl: feedUrl,
                          semanticLabel: _semanticLabel,
                          heroTag: heroTag,
                          onTap: () => unawaited(
                            context.pushNamed<void>(
                              AppRouteName.statusImageViewer,
                              queryParameters: {
                                'url': originUrl,
                                'previewUrl': feedUrl,
                                'heroTag': heroTag,
                              },
                            ),
                          ),
                        ),
                        StatusPhotoStyle.x => StatusPhoto.x(
                          imageUrl: feedUrl,
                          semanticLabel: _semanticLabel,
                          heroTag: heroTag,
                          onTap: () => unawaited(
                            context.pushNamed<void>(
                              AppRouteName.statusImageViewer,
                              queryParameters: {
                                'url': originUrl,
                                'previewUrl': feedUrl,
                                'heroTag': heroTag,
                              },
                            ),
                          ),
                        ),
                      },
                    ),
                  ),
                ),
              ),
              GoRoute(
                name: AppRouteName.statusImageViewer,
                path: '/status-image',
                pageBuilder: (_, state) => CustomTransitionPage<void>(
                  key: state.pageKey,
                  opaque: false,
                  transitionsBuilder: (_, animation, _, child) =>
                      FadeTransition(opacity: animation, child: child),
                  child: RepositoryProvider<StatusImageActionsService>.value(
                    value: imageActionsService,
                    child: StatusImageViewerPage(
                      imageUrl: state.uri.queryParameters['url'] ?? '',
                      previewImageUrl: state.uri.queryParameters['previewUrl'],
                      heroTag: state.uri.queryParameters['heroTag'] ?? '',
                    ),
                  ),
                ),
              ),
            ],
          );
          addTearDown(router.dispose);

          await tester.pumpRouterApp(router);
          await tester.pump();
          final thumbnailRect = tester.getRect(find.byType(StatusPhoto));

          final flyingImage = find.byElementPredicate((element) {
            if (element.widget is! CachedNetworkImage) return false;
            var insideHero = false;
            element.visitAncestorElements((ancestor) {
              if (ancestor.widget is Hero) insideHero = true;
              return !insideHero;
            });
            return !insideHero;
          });

          await tester.tap(find.byType(StatusPhoto));
          await tester.pump();
          await tester.pump(Durations.short2);

          // Hero shuttle flies immediately using the already-cached feed image
          // while the origin image is still loading.
          expect(flyingImage, findsOneWidget);
          final flyingWidget = tester.widget<CachedNetworkImage>(flyingImage);
          expect(flyingWidget.imageUrl, feedUrl);
          expect(flyingWidget.memCacheWidth, cacheWidth);
          expect(flyingWidget.memCacheHeight, cacheHeight);
          expect(flyingWidget.fit, BoxFit.contain);
          expect(flyingWidget.alignment, Alignment.center);
          expect(
            tester.getRect(flyingImage).width,
            greaterThan(thumbnailRect.width),
          );
        },
      );
    }

    testWidgets(
      'uses width-fit and top alignment on loading preview for tall images '
      'before the full image decodes',
      (tester) async {
        tester.view.physicalSize = const Size(390 * 3, 844 * 3);
        tester.view.devicePixelRatio = 3;
        addTearDown(tester.view.reset);

        final tallThumb = await tester.runAsync(
          () => _createTestImage(width: 400, height: 1400),
        );
        addTearDown(tallThumb!.dispose);
        addTearDown(() {
          PaintingBinding.instance.imageCache.clear();
          PaintingBinding.instance.imageCache.clearLiveImages();
        });

        const feedUrl = 'https://example.com/tall-collage@596w_1l.jpg';
        const originUrl = 'https://example.com/tall-collage.jpg';
        const heroTag = 'status-photo-home-tall-collage';
        final cacheWidth = tester.view.physicalSize.width.ceil();

        final thumbKey = await ResizeImage.resizeIfNeeded(
          cacheWidth,
          null,
          const CachedNetworkImageProvider(feedUrl),
        ).obtainKey(ImageConfiguration.empty);
        PaintingBinding.instance.imageCache.putIfAbsent(
          thumbKey,
          () => OneFrameImageStreamCompleter(
            SynchronousFuture(ImageInfo(image: tallThumb.clone())),
          ),
        );

        final pendingFull = Completer<ImageInfo>();
        final fullKey = await const CachedNetworkImageProvider(originUrl)
            .obtainKey(ImageConfiguration.empty);
        PaintingBinding.instance.imageCache.putIfAbsent(
          fullKey,
          () => OneFrameImageStreamCompleter(pendingFull.future),
        );

        await tester.pumpApp(
          RepositoryProvider<StatusImageActionsService>.value(
            value: imageActionsService,
            child: const StatusImageViewerPage(
              imageUrl: originUrl,
              previewImageUrl: feedUrl,
              heroTag: heroTag,
            ),
          ),
        );
        await tester.pump();

        final previewWidget = tester.widget<CachedNetworkImage>(
          find.byType(CachedNetworkImage),
        );
        expect(previewWidget.imageUrl, feedUrl);
        expect(previewWidget.fit, BoxFit.fitWidth);
        expect(previewWidget.alignment, Alignment.topCenter);
      },
    );

    testWidgets(
      'falls back to largeUrl when originUrl fails and saves the loaded URL',
      (tester) async {
        final fallbackImage = await tester.runAsync(
          () => _createTestImage(width: 400, height: 300),
        );
        addTearDown(fallbackImage!.dispose);
        addTearDown(() {
          PaintingBinding.instance.imageCache.clear();
          PaintingBinding.instance.imageCache.clearLiveImages();
        });

        const originUrl = 'https://example.com/broken-origin.jpg';
        const largeUrl = 'https://example.com/broken-origin.jpg@596w_1l.jpg';
        final originError = Completer<ImageInfo>();
        final originKey = await const CachedNetworkImageProvider(originUrl)
            .obtainKey(ImageConfiguration.empty);
        PaintingBinding.instance.imageCache.putIfAbsent(
          originKey,
          () => OneFrameImageStreamCompleter(originError.future),
        );
        final largeKey = await const CachedNetworkImageProvider(largeUrl)
            .obtainKey(ImageConfiguration.empty);
        PaintingBinding.instance.imageCache.putIfAbsent(
          largeKey,
          () => OneFrameImageStreamCompleter(
            SynchronousFuture(ImageInfo(image: fallbackImage.clone())),
          ),
        );
        when(() => imageActionsService.saveToGallery(largeUrl))
            .thenAnswer((_) async {});

        await tester.pumpApp(
          RepositoryProvider<StatusImageActionsService>.value(
            value: imageActionsService,
            child: const StatusImageViewerPage(
              imageUrl: originUrl,
              fallbackImageUrls: [originUrl, largeUrl],
              previewImageUrl: largeUrl,
              heroTag: 'fallback-hero',
            ),
          ),
        );

        originError.completeError(StateError('origin 404'));
        await tester.pump();
        await tester.pump();

        expect(find.byIcon(Icons.broken_image_outlined), findsNothing);
        final renderedImage = tester.widget<Image>(find.byType(Image));
        expect(renderedImage.image, const CachedNetworkImageProvider(largeUrl));

        await tester.longPress(find.byType(InteractivePhotoCanvas));
        await tester.pumpAndSettle();
        final l10n = tester.element(find.byType(StatusImageViewerView)).l10n;
        await tester.tap(find.text(l10n.statusImageViewerSaveLabel));
        await tester.pumpAndSettle();

        verify(() => imageActionsService.saveToGallery(largeUrl)).called(1);
      },
    );

    testWidgets('shows broken image only after all fallback URLs fail', (
      tester,
    ) async {
      addTearDown(() {
        PaintingBinding.instance.imageCache.clear();
        PaintingBinding.instance.imageCache.clearLiveImages();
      });

      const originUrl = 'https://example.com/all-fail-origin.jpg';
      const largeUrl = 'https://example.com/all-fail-origin.jpg@596w_1l.jpg';
      final originError = Completer<ImageInfo>();
      final largeError = Completer<ImageInfo>();
      final originKey = await const CachedNetworkImageProvider(originUrl)
          .obtainKey(ImageConfiguration.empty);
      PaintingBinding.instance.imageCache.putIfAbsent(
        originKey,
        () => OneFrameImageStreamCompleter(originError.future),
      );
      final largeKey = await const CachedNetworkImageProvider(largeUrl)
          .obtainKey(ImageConfiguration.empty);
      PaintingBinding.instance.imageCache.putIfAbsent(
        largeKey,
        () => OneFrameImageStreamCompleter(largeError.future),
      );

      await tester.pumpApp(
        RepositoryProvider<StatusImageActionsService>.value(
          value: imageActionsService,
          child: const StatusImageViewerPage(
            imageUrl: originUrl,
            fallbackImageUrls: [originUrl, largeUrl],
            heroTag: 'all-fail-hero',
          ),
        ),
      );

      originError.completeError(StateError('origin 404'));
      await tester.pump();
      await tester.pump();
      expect(find.byIcon(Icons.broken_image_outlined), findsNothing);

      largeError.completeError(StateError('large 404'));
      await tester.pump();
      await tester.pump();
      expect(find.byIcon(Icons.broken_image_outlined), findsOneWidget);
    });
  });

  group('statusImageViewerUsesWidthFitFor', () {
    test('returns true for an image taller than the viewport aspect ratio', () {
      expect(
        statusImageViewerUsesWidthFitFor(
          imageSize: const Size(1080, 4000),
          viewportSize: const Size(390, 844),
        ),
        isTrue,
      );
    });

    test('returns false for regular portrait and landscape images', () {
      expect(
        statusImageViewerUsesWidthFitFor(
          imageSize: const Size(1200, 1600),
          viewportSize: const Size(390, 844),
        ),
        isFalse,
      );
      expect(
        statusImageViewerUsesWidthFitFor(
          imageSize: const Size(1600, 900),
          viewportSize: const Size(390, 844),
        ),
        isFalse,
      );
    });

    test('returns false for invalid image or viewport dimensions', () {
      expect(
        statusImageViewerUsesWidthFitFor(
          imageSize: Size.zero,
          viewportSize: const Size(390, 844),
        ),
        isFalse,
      );
      expect(
        statusImageViewerUsesWidthFitFor(
          imageSize: const Size(1080, 4000),
          viewportSize: Size.zero,
        ),
        isFalse,
      );
    });
  });

  group('statusImageViewerInitialScaleFor', () {
    test('matches a long image to the full viewport width', () {
      final scale = statusImageViewerInitialScaleFor(
        imageSize: const Size(1080, 4000),
        viewportSize: const Size(390, 844),
      );

      expect(scale, moreOrLessEquals(390 / 1080));
      expect(1080 * scale, moreOrLessEquals(390));
    });

    test('fully contains a regular image in the viewport', () {
      final scale = statusImageViewerInitialScaleFor(
        imageSize: const Size(1600, 900),
        viewportSize: const Size(390, 844),
      );

      expect(scale, moreOrLessEquals(390 / 1600));
    });

    test('returns 1 for invalid image or viewport dimensions', () {
      expect(
        statusImageViewerInitialScaleFor(
          imageSize: Size.zero,
          viewportSize: const Size(390, 844),
        ),
        1,
      );
    });
  });

  group('statusImageViewerDoubleTapScaleFor', () {
    test('uses covering scale when it exceeds 2.5x initial scale', () {
      final scale = statusImageViewerDoubleTapScaleFor(
        imageSize: const Size(1600, 900),
        viewportSize: const Size(390, 844),
      );

      expect(scale, moreOrLessEquals(844 / 900));
    });

    test('guarantees at least 2.5x zoom for portrait and long images', () {
      const viewport = Size(390, 844);
      for (final imageSize in const [
        Size(1080, 1920), // 9:16 portrait
        Size(1170, 2532), // 9:19.5 screenshot
        Size(450, 1800), // narrow long image
        Size(320, 1200), // narrower than viewport
        Size(1080, 4000), // tall high-res image
      ]) {
        final fitScale = statusImageViewerInitialScaleFor(
          imageSize: imageSize,
          viewportSize: viewport,
        );
        final targetScale = statusImageViewerDoubleTapScaleFor(
          imageSize: imageSize,
          viewportSize: viewport,
        );
        expect(targetScale, moreOrLessEquals(fitScale * 2.5));
      }
    });

    test('returns 1 for invalid dimensions', () {
      expect(
        statusImageViewerDoubleTapScaleFor(
          imageSize: Size.zero,
          viewportSize: const Size(390, 844),
        ),
        1,
      );
    });
  });

  group('statusImageViewerZoomPositionFor', () {
    test('keeps the tapped point anchored and clamps to image bounds', () {
      final position = statusImageViewerZoomPositionFor(
        imageSize: const Size(1080, 1920),
        viewportSize: const Size(390, 844),
        basePosition: Alignment.center,
        fromScale: 390 / 1080,
        toScale: (390 / 1080) * 2.5,
        currentPosition: Offset.zero,
        focalPoint: Offset.zero,
      );

      // Clamped to top-left corner of the scaled image.
      const scaledWidth = 1080 * (390 / 1080) * 2.5;
      const scaledHeight = 1920 * (390 / 1080) * 2.5;
      expect(position.dx, moreOrLessEquals((scaledWidth - 390) / 2));
      expect(position.dy, moreOrLessEquals((scaledHeight - 844) / 2));
    });
  });

  group('statusImageViewerShouldPopForSlide', () {
    test('returns true after passing the distance threshold', () {
      expect(
        statusImageViewerShouldPopForSlide(
          distance: 200,
          viewportHeight: 800,
          velocity: 0,
        ),
        isTrue,
      );
    });

    test('returns true for a short fast downward fling', () {
      expect(
        statusImageViewerShouldPopForSlide(
          distance: 30,
          viewportHeight: 800,
          velocity: 1200,
        ),
        isTrue,
      );
    });

    test('returns false for a short slow downward drag', () {
      expect(
        statusImageViewerShouldPopForSlide(
          distance: 50,
          viewportHeight: 800,
          velocity: 200,
        ),
        isFalse,
      );
    });
  });
}

GoRouter _buildRouter({
  required StatusImageActionsService imageActionsService,
  ImageProvider<Object>? imageProvider,
  StatusImageGallery? gallery,
}) {
  return GoRouter(
    initialLocation: '/timeline',
    routes: [
      GoRoute(
        path: '/timeline',
        builder: (_, _) => const Scaffold(body: Text('timeline')),
      ),
      GoRoute(
        path: '/viewer',
        pageBuilder: (_, state) => NoTransitionPage<void>(
          key: state.pageKey,
          child: RepositoryProvider<StatusImageActionsService>.value(
            value: imageActionsService,
            child: StatusImageViewerPage(
              imageUrl: _imageUrl,
              heroTag: _heroTag,
              semanticLabel: _semanticLabel,
              imageProvider: imageProvider,
              gallery: gallery,
              statusId: gallery == null ? null : 'b',
            ),
          ),
        ),
      ),
      GoRoute(
        name: AppRouteName.statusDetail,
        path: '/status/:userId/:statusId',
        builder: (_, state) =>
            Scaffold(body: Text('status ${state.pathParameters['statusId']}')),
      ),
    ],
  );
}

repository.Status _albumPhoto(String id) => repository.Status(
  id: id,
  text: 'photo $id',
  createdAt: '2026-10-12',
  author: const repository.StatusAuthor(
    id: 'user-a',
    name: 'User A',
    screenName: 'user_a',
  ),
  photo: repository.StatusPhotoUrls(
    imageUrl: 'https://example.com/$id.png',
    largeUrl: 'https://example.com/$id-large.png',
  ),
);

Future<void> _doubleTap(WidgetTester tester) async {
  await tester.tap(find.byType(InteractivePhotoCanvas));
  await tester.pump(const Duration(milliseconds: 60));
  await tester.tap(find.byType(InteractivePhotoCanvas));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
}

Future<void> _doubleTapAt(WidgetTester tester, Offset position) async {
  await tester.tapAt(position);
  await tester.pump(const Duration(milliseconds: 60));
  await tester.tapAt(position);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
}

Future<ui.Image> _createTestImage({
  required int width,
  required int height,
}) async {
  final recorder = ui.PictureRecorder();
  Canvas(recorder).drawColor(Colors.white, BlendMode.src);
  return await recorder.endRecording().toImage(width, height);
}

class _TestImageProvider extends ImageProvider<_TestImageProvider> {
  const new(this.image);

  final ui.Image image;

  @override
  Future<_TestImageProvider> obtainKey(ImageConfiguration configuration) {
    return SynchronousFuture(this);
  }

  @override
  ImageStreamCompleter loadImage(
    _TestImageProvider key,
    ImageDecoderCallback decode,
  ) {
    return OneFrameImageStreamCompleter(
      SynchronousFuture(ImageInfo(image: image.clone())),
    );
  }
}

class _MultiFrameTestImageCompleter extends ImageStreamCompleter {
  void emitFrame(ui.Image image) {
    setImage(ImageInfo(image: image.clone()));
  }
}

class _StreamTestImageProvider extends ImageProvider<_StreamTestImageProvider> {
  const new(this.completer);

  final ImageStreamCompleter completer;

  @override
  Future<_StreamTestImageProvider> obtainKey(ImageConfiguration configuration) {
    return SynchronousFuture(this);
  }

  @override
  ImageStreamCompleter loadImage(
    _StreamTestImageProvider key,
    ImageDecoderCallback decode,
  ) {
    return completer;
  }
}

const _imageUrl = 'https://example.com/status-photo-large.png';
const _heroTag = 'status-photo-home-status-a';
const _semanticLabel = 'status photo';
