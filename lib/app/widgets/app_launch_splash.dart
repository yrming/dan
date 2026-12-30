import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:dan/app/theme/theme.dart';
import 'package:dan/app/widgets/dan_logo.dart';
import 'package:dan/l10n/l10n.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// Displays an X-style circular cutout launch splash overlay that seamlessly
/// continues the native black launch screen and opens a circular portal
/// through the Dan mark once [isReady] turns `true`.
class AppLaunchSplash extends StatefulWidget {
  /// Creates a launch splash overlay wrapping [child].
  const new({required this.isReady, required this.child, super.key});

  /// Logical width and height of the centered launch mark.
  ///
  /// Kept fixed (unscaled by in-app font preferences) so the first Flutter
  /// frame aligns pixel-for-pixel with the native iOS and Android launch marks.
  static const double logoSize = 168;

  /// Total duration of the shrink-then-aperture-reveal exit animation.
  static const Duration exitDuration = Durations.long3;

  /// Key identifying the splash aperture mask layer.
  static const overlayKey = Key('app-launch-splash-overlay');

  /// Key identifying the animated launch mark.
  static const logoKey = Key('app-launch-splash-logo');

  /// Whether application startup has resolved and the splash may exit.
  final bool isReady;

  /// Underlying application tree revealed by the launch splash.
  final Widget child;

  @override
  State<AppLaunchSplash> createState() => _AppLaunchSplashState();
}

class _AppLaunchSplashState extends State<AppLaunchSplash>
    with SingleTickerProviderStateMixin {
  static const double _anticipationScale = 0.84;
  static const double _anticipationEnd = 0.28;
  static const double _minExpandScale = 11;
  static const double _viewportClearScaleMargin = 1.15;
  static const double _innerFillFadeStart = 0.28;
  static const double _innerFillFadeEnd = 0.46;
  static const double _logoFadeStart = 0.55;
  static const double _logoFadeEnd = 0.88;
  static const double _backdropFadeStart = 0.9;
  static const double _backdropFadeEnd = 1;
  static const double _statusBarSwitchHeightFraction = 0.46;
  static const double _baseCircleRadius =
      AppLaunchSplash.logoSize * DanLogo.radiusFactor;

  late final AnimationController _controller;
  late final Animation<double> _innerFillOpacity;
  late final Animation<double> _logoOpacity;
  late final Animation<double> _backdropOpacity;

  bool _exitScheduled = false;
  bool _isExiting = false;
  bool _dismissed = false;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      duration: AppLaunchSplash.exitDuration,
      vsync: this,
    )..addStatusListener(_handleStatusChanged);

    _innerFillOpacity = Tween<double>(begin: 1, end: 0).animate(
      CurvedAnimation(
        parent: _controller,
        curve: const Interval(
          _innerFillFadeStart,
          _innerFillFadeEnd,
          curve: Easing.standardDecelerate,
        ),
      ),
    );

    _logoOpacity = Tween<double>(begin: 1, end: 0).animate(
      CurvedAnimation(
        parent: _controller,
        curve: const Interval(
          _logoFadeStart,
          _logoFadeEnd,
          curve: Easing.standard,
        ),
      ),
    );

    _backdropOpacity = Tween<double>(begin: 1, end: 0).animate(
      CurvedAnimation(
        parent: _controller,
        curve: const Interval(
          _backdropFadeStart,
          _backdropFadeEnd,
          curve: Easing.standardAccelerate,
        ),
      ),
    );

    if (widget.isReady) {
      _scheduleExit();
    }
  }

  @override
  void didUpdateWidget(covariant AppLaunchSplash oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isReady && !_exitScheduled && !_isExiting && !_dismissed) {
      _scheduleExit();
    }
  }

  void _scheduleExit() {
    _exitScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _isExiting || _dismissed) return;
      if (MediaQuery.disableAnimationsOf(context)) {
        setState(() {
          _dismissed = true;
        });
        return;
      }
      setState(() {
        _isExiting = true;
      });
      _controller.forward();
    });
  }

  void _handleStatusChanged(AnimationStatus status) {
    if (status == AnimationStatus.completed && mounted && !_dismissed) {
      setState(() {
        _dismissed = true;
      });
    }
  }

  double _scaleForViewport(Size viewportSize, double progress) {
    if (progress <= _anticipationEnd) {
      final t = Easing.standardDecelerate.transform(
        progress / _anticipationEnd,
      );
      return lerpDouble(1, _anticipationScale, t)!;
    }

    final halfDiagonal =
        math.sqrt(
          viewportSize.width * viewportSize.width +
              viewportSize.height * viewportSize.height,
        ) /
        2;
    final targetScale = math.max(
      (halfDiagonal / _baseCircleRadius) * _viewportClearScaleMargin,
      _minExpandScale,
    );
    final t = Easing.emphasizedAccelerate.transform(
      (progress - _anticipationEnd) / (1 - _anticipationEnd),
    );
    return lerpDouble(_anticipationScale, targetScale, t)!;
  }

  @override
  void dispose() {
    _controller
      ..removeStatusListener(_handleStatusChanged)
      ..dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.passthrough,
      children: [
        widget.child,
        if (!_dismissed)
          Positioned.fill(
            child: IgnorePointer(
              ignoring: _isExiting,
              child: ExcludeSemantics(
                excluding: _isExiting,
                child: RepaintBoundary(
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      final viewportSize = constraints.biggest;
                      return AnimatedBuilder(
                        animation: _controller,
                        builder: (context, logoChild) {
                          final progress = _controller.value;
                          final scale = _scaleForViewport(
                            viewportSize,
                            progress,
                          );
                          final holeRadius = _baseCircleRadius * scale;
                          final overlayStyle =
                              holeRadius <
                                  viewportSize.height *
                                      _statusBarSwitchHeightFraction
                              ? SystemUiOverlayStyle.light
                              : Theme.of(context)
                                        .appBarTheme
                                        .systemOverlayStyle ??
                                    SystemUiOverlayStyle.dark;
                          return AnnotatedRegion<SystemUiOverlayStyle>(
                            value: overlayStyle,
                            child: Stack(
                              fit: StackFit.expand,
                              children: [
                                Listener(
                                  behavior: HitTestBehavior.opaque,
                                  child: CustomPaint(
                                    key: AppLaunchSplash.overlayKey,
                                    painter: _LaunchApertureMaskPainter(
                                      holeRadius: holeRadius,
                                      color: AppColors.launchSplashBackground,
                                      outerOpacity: _backdropOpacity.value,
                                      innerFillOpacity: _innerFillOpacity.value,
                                    ),
                                  ),
                                ),
                                Center(
                                  child: Opacity(
                                    opacity: _logoOpacity.value,
                                    child: Transform.scale(
                                      key: AppLaunchSplash.logoKey,
                                      scale: scale,
                                      transformHitTests: false,
                                      child: logoChild,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          );
                        },
                        child: DanLogo(
                          color: AppColors.launchSplashForeground,
                          semanticLabel: context.l10n.loginBrandLogoLabel,
                          size: AppLaunchSplash.logoSize,
                          strokeWidthFactor: DanLogo.iconStrokeWidthFactor,
                        ),
                      );
                    },
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class _LaunchApertureMaskPainter extends CustomPainter {
  const new({
    required this.holeRadius,
    required this.color,
    required this.outerOpacity,
    required this.innerFillOpacity,
  });

  final double holeRadius;
  final Color color;
  final double outerOpacity;
  final double innerFillOpacity;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final circleRect = Rect.fromCircle(center: center, radius: holeRadius);

    if (outerOpacity > 0) {
      final maskPath = Path()
        ..fillType = PathFillType.evenOdd
        ..addRect(Offset.zero & size)
        ..addOval(circleRect);
      canvas.drawPath(
        maskPath,
        Paint()..color = color.withValues(alpha: outerOpacity),
      );
    }

    if (innerFillOpacity > 0) {
      canvas.drawOval(
        circleRect,
        Paint()..color = color.withValues(alpha: innerFillOpacity),
      );
    }
  }

  @override
  bool shouldRepaint(_LaunchApertureMaskPainter oldDelegate) =>
      oldDelegate.holeRadius != holeRadius ||
      oldDelegate.color != color ||
      oldDelegate.outerOpacity != outerOpacity ||
      oldDelegate.innerFillOpacity != innerFillOpacity;
}
