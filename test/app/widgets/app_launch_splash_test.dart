import 'package:dan/app/theme/theme.dart';
import 'package:dan/app/widgets/widgets.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/helpers.dart';

void main() {
  group(AppLaunchSplash, () {
    group('rendering', () {
      testWidgets(
        'holds the launch overlay and blocks taps while isReady is false',
        (tester) async {
          var tapped = false;
          await tester.pumpApp(
            AppLaunchSplash(
              isReady: false,
              child: Center(
                child: FilledButton(
                  onPressed: () => tapped = true,
                  child: const Text('Start'),
                ),
              ),
            ),
          );
          await tester.pump();

          expect(find.byKey(AppLaunchSplash.overlayKey), findsOneWidget);
          expect(find.byKey(AppLaunchSplash.logoKey), findsOneWidget);

          final logo = tester.widget<DanLogo>(find.byType(DanLogo));
          expect(logo.color, AppColors.launchSplashForeground);
          expect(logo.size, AppLaunchSplash.logoSize);
          expect(logo.strokeWidthFactor, DanLogo.iconStrokeWidthFactor);

          await tester.tap(find.text('Start'), warnIfMissed: false);
          await tester.pump();
          expect(tapped, isFalse);
        },
      );
    });

    group('exit animation', () {
      testWidgets(
        'shrinks, expands circular aperture past viewport, allows taps while '
        'exiting, preserves child state, and unmounts when complete',
        (tester) async {
          var tapped = false;
          var childInitCount = 0;

          Widget buildSubject({required bool isReady}) {
            return AppLaunchSplash(
              isReady: isReady,
              child: _StatefulChild(
                onInit: () => childInitCount++,
                onTap: () => tapped = true,
              ),
            );
          }

          await tester.pumpApp(buildSubject(isReady: false));
          await tester.pump();
          expect(childInitCount, 1);

          await tester.pumpApp(buildSubject(isReady: true));
          // Post-frame callback starts the controller; next pump anchors t = 0.
          await tester.pump();

          // During the anticipation phase (first 28% of 550ms ≈ 154ms), the
          // logo shrinks below 1.0x.
          await tester.pump(const Duration(milliseconds: 150));
          final shrinkTransform = tester.widget<Transform>(
            find.byKey(AppLaunchSplash.logoKey),
          );
          expect(shrinkTransform.transform.storage[0], lessThan(1));

          // While exiting, pointer events pass through to the revealed UI.
          await tester.tap(find.text('Ready'));
          await tester.pump();
          expect(tapped, isTrue);

          // Late in the aperture reveal phase, the logo and circular portal
          // expand past the viewport edges and hand off the status bar style.
          await tester.pump(const Duration(milliseconds: 330));
          final zoomTransform = tester.widget<Transform>(
            find.byKey(AppLaunchSplash.logoKey),
          );
          expect(zoomTransform.transform.storage[0], greaterThan(5));
          final region = tester.widget<AnnotatedRegion<SystemUiOverlayStyle>>(
            find.descendant(
              of: find.byType(AppLaunchSplash),
              matching: find.byType(AnnotatedRegion<SystemUiOverlayStyle>),
            ),
          );
          expect(region.value, isNot(SystemUiOverlayStyle.light));

          // Finishing the animation unmounts the overlay without remounting
          // the underlying child.
          await tester.pump(const Duration(milliseconds: 120));
          await tester.pump();
          expect(find.byKey(AppLaunchSplash.overlayKey), findsNothing);
          expect(find.byKey(AppLaunchSplash.logoKey), findsNothing);
          expect(childInitCount, 1);
        },
      );

      testWidgets(
        'dismisses immediately when platform animations are disabled',
        (tester) async {
          await tester.pumpApp(
            const MediaQuery(
              data: MediaQueryData(disableAnimations: true),
              child: AppLaunchSplash(isReady: true, child: Text('Home')),
            ),
          );
          await tester.pump();
          await tester.pump();

          expect(find.byKey(AppLaunchSplash.overlayKey), findsNothing);
          expect(find.text('Home'), findsOneWidget);
        },
      );

      testWidgets('does not replay after dismissal if isReady toggles again', (
        tester,
      ) async {
        await tester.pumpApp(
          const AppLaunchSplash(isReady: true, child: Text('Home')),
        );
        await tester.pumpAndSettle();
        expect(find.byKey(AppLaunchSplash.overlayKey), findsNothing);

        await tester.pumpApp(
          const AppLaunchSplash(isReady: false, child: Text('Home')),
        );
        await tester.pump();
        expect(find.byKey(AppLaunchSplash.overlayKey), findsNothing);
      });
    });
  });
}

class _StatefulChild extends StatefulWidget {
  const new({required this.onInit, required this.onTap});

  final VoidCallback onInit;
  final VoidCallback onTap;

  @override
  State<_StatefulChild> createState() => _StatefulChildState();
}

class _StatefulChildState extends State<_StatefulChild> {
  @override
  void initState() {
    super.initState();
    widget.onInit();
  }

  @override
  Widget build(BuildContext context) {
    return Center(
      child: FilledButton(onPressed: widget.onTap, child: const Text('Ready')),
    );
  }
}
