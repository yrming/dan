import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';

/// Friction drag coefficient used for post-pan inertial deceleration, matching
/// Flutter's standard [InteractiveViewer] feel.
const _panFlingDrag = 0.015;

/// Minimum pointer release speed (logical px/s) that starts an inertial fling.
const _minimumFlingVelocity = 80.0;

/// Soft overscale factor allowed during an active pinch gesture before the
/// release bounce-back clamps back to `[minScale, maxScale]`.
const _minOverscaleFactor = 0.75;
const _maxOverscaleFactor = 1.25;

/// Duration of smooth zoom / bounce-back animations.
const _zoomAnimationDuration = Duration(milliseconds: 220);

/// Tolerance when checking whether the photo has reached a viewport edge.
const _edgeHitTolerance = 0.5;

/// Coordinates horizontal paging gesture handoff between an ancestor
/// [PageView] and descendant [InteractivePhotoCanvas] instances.
class InteractivePhotoGalleryScope extends InheritedWidget {
  /// Creates a gallery gesture scope for [axis].
  const new({required this.axis, required super.child, super.key});

  /// Scroll axis owned by the enclosing gallery [PageView].
  final Axis axis;

  /// Returns the nearest enclosing [InteractivePhotoGalleryScope], if any.
  static InteractivePhotoGalleryScope? maybeOf(BuildContext context) {
    return context
        .dependOnInheritedWidgetOfExactType<InteractivePhotoGalleryScope>();
  }

  @override
  bool updateShouldNotify(InteractivePhotoGalleryScope oldWidget) =>
      axis != oldWidget.axis;
}

/// Immutable transform snapshot for [InteractivePhotoController].
@immutable
final class InteractivePhotoValue {
  /// Creates a transform snapshot.
  const new({this.scale, this.position = Offset.zero});

  /// Current display scale, or `null` before the initial scale is applied.
  final double? scale;

  /// Current translation offset in logical viewport pixels.
  final Offset position;

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is InteractivePhotoValue &&
            other.scale == scale &&
            other.position == position;
  }

  @override
  int get hashCode => Object.hash(scale, position);
}

/// Controls the zoom scale and pan position of an [InteractivePhotoCanvas].
class InteractivePhotoController extends ChangeNotifier {
  InteractivePhotoValue _value = const InteractivePhotoValue();

  /// Current transform value.
  InteractivePhotoValue get value => _value;

  /// Current display scale, or `null` before initial layout.
  double? get scale => _value.scale;

  /// Updates [scale] and notifies listeners.
  set scale(double? newScale) {
    if (_value.scale == newScale) return;
    _value = InteractivePhotoValue(scale: newScale, position: _value.position);
    notifyListeners();
  }

  /// Current translation offset in logical viewport pixels.
  Offset get position => _value.position;

  /// Updates [position] and notifies listeners.
  set position(Offset newPosition) {
    if (_value.position == newPosition) return;
    _value = InteractivePhotoValue(scale: _value.scale, position: newPosition);
    notifyListeners();
  }

  /// Atomically updates both [scale] and [position].
  void setTransform({required double scale, required Offset position}) {
    if (_value.scale == scale && _value.position == position) return;
    _value = InteractivePhotoValue(scale: scale, position: position);
    notifyListeners();
  }

  /// Seeds the initial scale without notifying listeners during layout.
  void seedInitialScaleIfUnset(double scale) {
    if (_value.scale != null) return;
    _value = InteractivePhotoValue(scale: scale, position: _value.position);
  }

  /// Synchronizes transform during layout/resize without notifying listeners.
  void syncTransformSilently({
    required double scale,
    required Offset position,
  }) {
    if (_value.scale == scale && _value.position == position) return;
    _value = InteractivePhotoValue(scale: scale, position: position);
  }

  /// Resets the transform so the canvas returns to its initial fit state.
  void reset() {
    if (_value == const InteractivePhotoValue()) return;
    _value = const InteractivePhotoValue();
    notifyListeners();
  }
}

/// Native interactive photo canvas with pinch zoom, focal-point double-tap
/// zoom, real [FrictionSimulation] inertial pan fling, and edge-aware
/// [PageView] gesture handoff.
class InteractivePhotoCanvas extends StatefulWidget {
  /// Creates an interactive photo canvas.
  const new({
    required this.imageProvider,
    required this.imageSize,
    required this.initialScale,
    required this.minScale,
    required this.maxScale,
    required this.basePosition,
    required this.controller,
    this.hasError = false,
    this.semanticLabel,
    this.heroTag,
    this.heroFlightShuttleBuilder,
    this.disableGestures = false,
    this.filterQuality = FilterQuality.medium,
    this.loadingBuilder,
    this.errorBuilder,
    this.onTap,
    this.onDoubleTapAt,
    super.key,
  });

  /// Image source rendered by the canvas.
  final ImageProvider<Object> imageProvider;

  /// Decoded pixel dimensions of the image, or `null` while loading.
  final Size? imageSize;

  /// Whether image loading failed.
  final bool hasError;

  /// Fit scale applied when the image first appears or resets.
  final double initialScale;

  /// Minimum resting zoom scale.
  final double minScale;

  /// Maximum resting zoom scale.
  final double maxScale;

  /// Alignment anchor used for layout and transform pivoting.
  final Alignment basePosition;

  /// Controller storing the active scale and pan offset.
  final InteractivePhotoController controller;

  /// Semantic label forwarded to the rendered [Image].
  final String? semanticLabel;

  /// Optional Hero tag for shared-element transitions.
  final String? heroTag;

  /// Optional custom Hero flight shuttle builder (e.g. rounded dismiss).
  final HeroFlightShuttleBuilder? heroFlightShuttleBuilder;

  /// Disables interactive gestures while a dismissal transition is running.
  final bool disableGestures;

  /// Sampling quality used when painting the image.
  final FilterQuality filterQuality;

  /// Builder displayed while [imageSize] is `null` and [hasError] is `false`.
  final WidgetBuilder? loadingBuilder;

  /// Builder displayed when [hasError] is `true`.
  final WidgetBuilder? errorBuilder;

  /// Called on a single tap (after double-tap disambiguation).
  final VoidCallback? onTap;

  /// Called on a double tap with the tap location in local viewport
  /// coordinates.
  final ValueChanged<Offset>? onDoubleTapAt;

  @override
  State<InteractivePhotoCanvas> createState() => _InteractivePhotoCanvasState();
}

class _InteractivePhotoCanvasState extends State<InteractivePhotoCanvas>
    with TickerProviderStateMixin {
  late final AnimationController _snapController;
  late final CurvedAnimation _snapCurve;
  Ticker? _flingTicker;

  Animation<double>? _snapScaleAnimation;
  Animation<Offset>? _snapPositionAnimation;

  FrictionSimulation? _flingX;
  FrictionSimulation? _flingY;
  Size _viewportSize = Size.zero;
  Size? _lastViewportSize;
  double? _lastInitialScale;
  Alignment? _lastBasePosition;

  double _gestureStartScale = 1;
  Offset _gestureStartPosition = Offset.zero;
  Offset _gestureStartFocalPoint = Offset.zero;
  bool _isScalingGesture = false;
  Offset? _pendingDoubleTapPosition;

  @override
  void initState() {
    super.initState();
    _snapController = AnimationController(
      vsync: this,
      duration: _zoomAnimationDuration,
    )..addListener(_handleSnapTick);
    _snapCurve = CurvedAnimation(
      parent: _snapController,
      curve: Curves.easeOutCubic,
    );
    widget.controller.addListener(_handleControllerChanged);
  }

  @override
  void didUpdateWidget(covariant InteractivePhotoCanvas oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.controller != oldWidget.controller) {
      oldWidget.controller.removeListener(_handleControllerChanged);
      widget.controller.addListener(_handleControllerChanged);
    }
    if (widget.disableGestures && !oldWidget.disableGestures) {
      _stopAnimations();
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_handleControllerChanged);
    _stopFling();
    _snapController.removeListener(_handleSnapTick);
    _snapCurve.dispose();
    _snapController.dispose();
    super.dispose();
  }

  double get _effectiveScale {
    final scale = widget.controller.scale;
    if (scale != null && scale.isFinite && scale > 0) return scale;
    return widget.initialScale;
  }

  void _handleControllerChanged() {
    // External reset sets scale to null; re-sync initial scale on next read.
    if (widget.controller.scale == null) {
      _stopAnimations();
    }
  }

  void _syncLayoutTransform(Size viewportSize) {
    final imageSize = widget.imageSize;
    if (imageSize == null || viewportSize.isEmpty) {
      _lastViewportSize = viewportSize;
      _lastInitialScale = widget.initialScale;
      _lastBasePosition = widget.basePosition;
      return;
    }

    final previousViewportSize = _lastViewportSize;
    final previousInitialScale = _lastInitialScale;
    final previousBasePosition = _lastBasePosition;
    _lastViewportSize = viewportSize;
    _lastInitialScale = widget.initialScale;
    _lastBasePosition = widget.basePosition;

    final currentScale = widget.controller.scale;
    if (currentScale == null || !currentScale.isFinite || currentScale <= 0) {
      widget.controller.seedInitialScaleIfUnset(widget.initialScale);
      return;
    }

    final layoutChanged =
        (previousViewportSize != null &&
            previousViewportSize != viewportSize) ||
        (previousInitialScale != null &&
            previousInitialScale != widget.initialScale) ||
        (previousBasePosition != null &&
            previousBasePosition != widget.basePosition);
    if (!layoutChanged) return;

    _stopAnimations();

    final wasAtRestingFit =
        previousInitialScale != null &&
        (currentScale - previousInitialScale).abs() <= 0.01;
    final nextScale = wasAtRestingFit
        ? widget.initialScale
        : currentScale.clamp(widget.minScale, widget.maxScale);
    final nextPosition =
        wasAtRestingFit && widget.basePosition == Alignment.center
        ? Offset.zero
        : interactivePhotoClampPositionFor(
            position: widget.controller.position,
            imageSize: imageSize,
            viewportSize: viewportSize,
            basePosition: widget.basePosition,
            scale: nextScale,
          );
    widget.controller.syncTransformSilently(
      scale: nextScale,
      position: nextPosition,
    );
  }

  void _stopAnimations() {
    _snapController.stop();
    _stopFling();
  }

  void _stopFling() {
    _flingTicker?.dispose();
    _flingTicker = null;
    _flingX = null;
    _flingY = null;
  }

  void _handleSnapTick() {
    final scaleAnim = _snapScaleAnimation;
    final posAnim = _snapPositionAnimation;
    if (scaleAnim == null || posAnim == null) return;
    widget.controller.setTransform(
      scale: scaleAnim.value,
      position: posAnim.value,
    );
  }

  void _animateTo({required double scale, required Offset position}) {
    _stopFling();
    _snapScaleAnimation = Tween<double>(
      begin: _effectiveScale,
      end: scale,
    ).animate(_snapCurve);
    _snapPositionAnimation = Tween<Offset>(
      begin: widget.controller.position,
      end: position,
    ).animate(_snapCurve);
    _snapController.forward(from: 0);
  }

  bool _shouldClaimGesture(Offset delta, Axis? galleryAxis) {
    if (widget.disableGestures) return false;
    final imageSize = widget.imageSize;
    if (imageSize == null || _viewportSize.isEmpty) return false;

    final scale = _effectiveScale;
    final bounds = interactivePhotoPositionBoundsFor(
      imageSize: imageSize,
      viewportSize: _viewportSize,
      basePosition: widget.basePosition,
      scale: scale,
    );
    final position = widget.controller.position;

    bool canPanHorizontally() {
      if (bounds.maxX - bounds.minX <= 0) return false;
      if (delta.dx < 0 && position.dx > bounds.minX + _edgeHitTolerance) {
        return true;
      }
      if (delta.dx > 0 && position.dx < bounds.maxX - _edgeHitTolerance) {
        return true;
      }
      return false;
    }

    bool canPanVertically() {
      if (bounds.maxY - bounds.minY <= 0) return false;
      if (delta.dy < 0 && position.dy > bounds.minY + _edgeHitTolerance) {
        return true;
      }
      if (delta.dy > 0 && position.dy < bounds.maxY - _edgeHitTolerance) {
        return true;
      }
      return false;
    }

    if (galleryAxis == Axis.horizontal) {
      // Allow vertical scrolling of zoomed or width-fitted tall images without
      // fighting the horizontal PageView.
      if (delta.dy.abs() > delta.dx.abs()) {
        return canPanVertically();
      }
      return canPanHorizontally();
    }

    if (galleryAxis == Axis.vertical) {
      if (delta.dx.abs() > delta.dy.abs()) {
        return canPanHorizontally();
      }
      return canPanVertically();
    }

    return canPanHorizontally() || canPanVertically();
  }

  void _handleScaleStart(ScaleStartDetails details) {
    if (widget.disableGestures) return;
    _stopAnimations();
    _gestureStartScale = _effectiveScale;
    _gestureStartPosition = widget.controller.position;
    _gestureStartFocalPoint = details.localFocalPoint;
    _isScalingGesture = details.pointerCount > 1;
  }

  void _handleScaleUpdate(ScaleUpdateDetails details) {
    if (widget.disableGestures) return;
    final imageSize = widget.imageSize;
    if (imageSize == null || _viewportSize.isEmpty) return;

    if (details.pointerCount > 1 || (details.scale - 1.0).abs() > 0.001) {
      _isScalingGesture = true;
    }

    final targetScale = _isScalingGesture
        ? (_gestureStartScale * details.scale).clamp(
            widget.minScale * _minOverscaleFactor,
            widget.maxScale * _maxOverscaleFactor,
          )
        : _gestureStartScale;

    final anchor = _anchorOffset(_viewportSize, widget.basePosition);
    final scaleRatio = targetScale / _gestureStartScale;
    final rawPosition =
        details.localFocalPoint -
        anchor +
        (_gestureStartPosition - (_gestureStartFocalPoint - anchor)) *
            scaleRatio;

    final clampedPosition = interactivePhotoClampPositionFor(
      position: rawPosition,
      imageSize: imageSize,
      viewportSize: _viewportSize,
      basePosition: widget.basePosition,
      scale: targetScale,
    );

    widget.controller.setTransform(
      scale: targetScale,
      position: clampedPosition,
    );
  }

  void _handleScaleEnd(ScaleEndDetails details) {
    if (widget.disableGestures) return;
    final imageSize = widget.imageSize;
    if (imageSize == null || _viewportSize.isEmpty) return;

    final currentScale = _effectiveScale;
    final currentPosition = widget.controller.position;

    if (currentScale > widget.maxScale || currentScale < widget.minScale) {
      final clampedScale = currentScale.clamp(widget.minScale, widget.maxScale);
      final clampedPosition = interactivePhotoClampPositionFor(
        position: currentPosition * (clampedScale / currentScale),
        imageSize: imageSize,
        viewportSize: _viewportSize,
        basePosition: widget.basePosition,
        scale: clampedScale,
      );
      _animateTo(scale: clampedScale, position: clampedPosition);
      return;
    }

    if (_isScalingGesture) return;

    final velocity = details.velocity.pixelsPerSecond;
    if (velocity.distance < _minimumFlingVelocity) return;

    final bounds = interactivePhotoPositionBoundsFor(
      imageSize: imageSize,
      viewportSize: _viewportSize,
      basePosition: widget.basePosition,
      scale: currentScale,
    );
    final canFlingX = bounds.maxX - bounds.minX > 0 && velocity.dx.abs() > 1;
    final canFlingY = bounds.maxY - bounds.minY > 0 && velocity.dy.abs() > 1;
    if (!canFlingX && !canFlingY) return;

    _startFling(
      startPosition: currentPosition,
      velocity: velocity,
      scale: currentScale,
      bounds: bounds,
    );
  }

  void _startFling({
    required Offset startPosition,
    required Offset velocity,
    required double scale,
    required InteractivePhotoPositionBounds bounds,
  }) {
    _stopFling();
    _flingX = bounds.maxX - bounds.minX > 0
        ? FrictionSimulation(_panFlingDrag, startPosition.dx, velocity.dx)
        : null;
    _flingY = bounds.maxY - bounds.minY > 0
        ? FrictionSimulation(_panFlingDrag, startPosition.dy, velocity.dy)
        : null;

    _flingTicker = createTicker((elapsed) {
      final t = elapsed.inMicroseconds / Duration.microsecondsPerSecond;
      final simX = _flingX;
      final simY = _flingY;

      var xDone = true;
      var nextX = startPosition.dx;
      if (simX != null) {
        final rawX = simX.x(t);
        final clampedX = rawX.clamp(bounds.minX, bounds.maxX);
        nextX = clampedX;
        final hitBoundaryX =
            (rawX <= bounds.minX && simX.dx(t) <= 0) ||
            (rawX >= bounds.maxX && simX.dx(t) >= 0);
        xDone = simX.isDone(t) || hitBoundaryX;
      }

      var yDone = true;
      var nextY = startPosition.dy;
      if (simY != null) {
        final rawY = simY.x(t);
        final clampedY = rawY.clamp(bounds.minY, bounds.maxY);
        nextY = clampedY;
        final hitBoundaryY =
            (rawY <= bounds.minY && simY.dx(t) <= 0) ||
            (rawY >= bounds.maxY && simY.dx(t) >= 0);
        yDone = simY.isDone(t) || hitBoundaryY;
      }

      widget.controller.setTransform(
        scale: scale,
        position: Offset(nextX, nextY),
      );

      if (xDone && yDone) {
        _stopFling();
      }
    })..start();
  }

  void _handleDoubleTap() {
    _stopAnimations();
    final tapPoint =
        _pendingDoubleTapPosition ??
        Offset(_viewportSize.width / 2, _viewportSize.height / 2);
    widget.onDoubleTapAt?.call(tapPoint);
  }

  @override
  Widget build(BuildContext context) {
    final galleryAxis = InteractivePhotoGalleryScope.maybeOf(context)?.axis;

    return LayoutBuilder(
      builder: (context, constraints) {
        _viewportSize = constraints.biggest;
        _syncLayoutTransform(_viewportSize);

        if (widget.hasError) {
          final errorWidget =
              widget.errorBuilder?.call(context) ?? const SizedBox.expand();
          if (widget.disableGestures || widget.onTap == null) {
            return errorWidget;
          }
          return GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: widget.onTap,
            child: errorWidget,
          );
        }
        final imageSize = widget.imageSize;
        if (imageSize == null) {
          final loading =
              widget.loadingBuilder?.call(context) ?? const SizedBox.expand();
          if (widget.disableGestures || widget.onTap == null) {
            return loading;
          }
          return GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: widget.onTap,
            child: loading,
          );
        }

        final content = ListenableBuilder(
          listenable: widget.controller,
          builder: (context, _) {
            final scale = _effectiveScale;
            final position = widget.controller.position;
            final scaledWidth = imageSize.width * scale;
            final scaledHeight = imageSize.height * scale;

            Widget image = Image(
              image: widget.imageProvider,
              semanticLabel: widget.semanticLabel,
              width: scaledWidth,
              height: scaledHeight,
              fit: BoxFit.contain,
              gaplessPlayback: true,
              filterQuality: widget.filterQuality,
            );

            final heroTag = widget.heroTag;
            if (heroTag != null && heroTag.isNotEmpty) {
              image = Hero(
                tag: heroTag,
                transitionOnUserGestures: true,
                flightShuttleBuilder: widget.heroFlightShuttleBuilder,
                child: image,
              );
            }

            return ClipRect(
              child: Transform.translate(
                offset: position,
                child: CustomSingleChildLayout(
                  delegate: _BasePositionLayoutDelegate(
                    basePosition: widget.basePosition,
                    childSize: Size(scaledWidth, scaledHeight),
                  ),
                  child: image,
                ),
              ),
            );
          },
        );

        // Always keep _EdgeAwareScaleGestureRecognizer mounted so a transient
        // disableGestures toggle (such as slight downward drift before the
        // second pinch finger lands) does not drop tracked pointers mid-pinch.
        final gestures = <Type, GestureRecognizerFactory>{
          if (!widget.disableGestures && widget.onTap != null)
            TapGestureRecognizer:
                GestureRecognizerFactoryWithHandlers<TapGestureRecognizer>(
                  () => TapGestureRecognizer(debugOwner: this),
                  (instance) {
                    instance.onTap = widget.onTap;
                  },
                ),
          if (!widget.disableGestures && widget.onDoubleTapAt != null)
            DoubleTapGestureRecognizer:
                GestureRecognizerFactoryWithHandlers<
                  DoubleTapGestureRecognizer
                >(() => DoubleTapGestureRecognizer(debugOwner: this), (
                  instance,
                ) {
                  instance
                    ..onDoubleTapDown = (details) {
                      _pendingDoubleTapPosition = details.localPosition;
                    }
                    ..onDoubleTap = _handleDoubleTap;
                }),
          _EdgeAwareScaleGestureRecognizer:
              GestureRecognizerFactoryWithHandlers<
                _EdgeAwareScaleGestureRecognizer
              >(
                () => _EdgeAwareScaleGestureRecognizer(
                  debugOwner: this,
                  galleryAxis: galleryAxis,
                  shouldClaimGesture: _shouldClaimGesture,
                ),
                (instance) {
                  instance
                    ..galleryAxis = galleryAxis
                    ..shouldClaimGesture = _shouldClaimGesture
                    ..dragStartBehavior = DragStartBehavior.start
                    ..onStart = _handleScaleStart
                    ..onUpdate = _handleScaleUpdate
                    ..onEnd = _handleScaleEnd;
                },
              ),
        };

        return Listener(
          behavior: HitTestBehavior.opaque,
          onPointerDown: widget.disableGestures
              ? null
              : (_) => _stopAnimations(),
          child: RawGestureDetector(
            behavior: HitTestBehavior.opaque,
            gestures: gestures,
            child: SizedBox.expand(child: content),
          ),
        );
      },
    );
  }
}

/// Horizontal and vertical translation limits for a scaled photo inside a
/// viewport.
@immutable
final class InteractivePhotoPositionBounds {
  /// Creates translation bounds.
  const new({
    required this.minX,
    required this.maxX,
    required this.minY,
    required this.maxY,
  });

  /// Minimum horizontal offset (right edge aligned with viewport right).
  final double minX;

  /// Maximum horizontal offset (left edge aligned with viewport left).
  final double maxX;

  /// Minimum vertical offset (bottom edge aligned with viewport bottom).
  final double minY;

  /// Maximum vertical offset (top edge aligned with viewport top).
  final double maxY;
}

/// Computes valid pan offset bounds for [imageSize] at [scale] inside
/// [viewportSize] anchored by [basePosition].
InteractivePhotoPositionBounds interactivePhotoPositionBoundsFor({
  required Size imageSize,
  required Size viewportSize,
  required Alignment basePosition,
  required double scale,
}) {
  final widthDiff = imageSize.width * scale - viewportSize.width;
  final heightDiff = imageSize.height * scale - viewportSize.height;

  final minX = widthDiff <= 0
      ? 0.0
      : -((basePosition.x - 1).abs() / 2) * widthDiff;
  final maxX = widthDiff <= 0
      ? 0.0
      : ((basePosition.x + 1).abs() / 2) * widthDiff;
  final minY = heightDiff <= 0
      ? 0.0
      : -((basePosition.y - 1).abs() / 2) * heightDiff;
  final maxY = heightDiff <= 0
      ? 0.0
      : ((basePosition.y + 1).abs() / 2) * heightDiff;

  return InteractivePhotoPositionBounds(
    minX: minX,
    maxX: maxX,
    minY: minY,
    maxY: maxY,
  );
}

/// Clamps [position] to the valid pan bounds for [imageSize] at [scale].
Offset interactivePhotoClampPositionFor({
  required Offset position,
  required Size imageSize,
  required Size viewportSize,
  required Alignment basePosition,
  required double scale,
}) {
  final bounds = interactivePhotoPositionBoundsFor(
    imageSize: imageSize,
    viewportSize: viewportSize,
    basePosition: basePosition,
    scale: scale,
  );
  return Offset(
    position.dx.clamp(bounds.minX, bounds.maxX),
    position.dy.clamp(bounds.minY, bounds.maxY),
  );
}

Offset _anchorOffset(Size viewportSize, Alignment basePosition) {
  return Offset(
    (basePosition.x + 1) / 2 * viewportSize.width,
    (basePosition.y + 1) / 2 * viewportSize.height,
  );
}

class _BasePositionLayoutDelegate extends SingleChildLayoutDelegate {
  const new({required this.basePosition, required this.childSize});

  final Alignment basePosition;
  final Size childSize;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) {
    return BoxConstraints.tight(childSize);
  }

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    return basePosition.alongOffset(
      Offset(size.width - childSize.width, size.height - childSize.height),
    );
  }

  @override
  bool shouldRelayout(covariant _BasePositionLayoutDelegate oldDelegate) {
    return oldDelegate.basePosition != basePosition ||
        oldDelegate.childSize != childSize;
  }
}

typedef _EdgeClaimPredicate = bool Function(Offset delta, Axis? galleryAxis);

/// [ScaleGestureRecognizer] that yields edge drags to an enclosing gallery
/// [PageView] while claiming interior pans and multi-touch pinches.
class _EdgeAwareScaleGestureRecognizer extends ScaleGestureRecognizer {
  new({
    required this.galleryAxis,
    required this.shouldClaimGesture,
    super.debugOwner,
  });

  Axis? galleryAxis;
  _EdgeClaimPredicate shouldClaimGesture;

  final _pointerLocations = <int, Offset>{};
  Offset? _initialFocalPoint;
  Offset? _currentFocalPoint;
  bool _isAccepted = false;

  @override
  void addAllowedPointer(PointerDownEvent event) {
    _pointerLocations[event.pointer] = event.position;
    _updateFocalPoint();
    _initialFocalPoint ??= _currentFocalPoint;
    super.addAllowedPointer(event);
  }

  @override
  void acceptGesture(int pointer) {
    _isAccepted = true;
    super.acceptGesture(pointer);
  }

  @override
  void handleEvent(PointerEvent event) {
    if (event is PointerMoveEvent && !event.synthesized) {
      _pointerLocations[event.pointer] = event.position;
    } else if (event is PointerUpEvent || event is PointerCancelEvent) {
      _pointerLocations.remove(event.pointer);
    }
    _updateFocalPoint();

    if (!_isAccepted && event is PointerMoveEvent) {
      if (_pointerLocations.length > 1) {
        resolve(GestureDisposition.accepted);
      } else {
        final initial = _initialFocalPoint;
        final current = _currentFocalPoint;
        if (initial != null && current != null) {
          final totalDelta = current - initial;
          // Resolve strictly before PageView's HorizontalDragGestureRecognizer
          // hits kTouchSlop (18px) while preserving tap and two-finger jitter
          // tolerance.
          final claimSlop = computeHitSlop(event.kind, gestureSettings) * 0.75;
          if (totalDelta.distance > claimSlop) {
            if (shouldClaimGesture(totalDelta, galleryAxis)) {
              resolve(GestureDisposition.accepted);
            } else {
              resolve(GestureDisposition.rejected);
              return;
            }
          }
        }
      }
    }
    super.handleEvent(event);
  }

  @override
  void didStopTrackingLastPointer(int pointer) {
    _isAccepted = false;
    _pointerLocations.clear();
    _initialFocalPoint = null;
    _currentFocalPoint = null;
    super.didStopTrackingLastPointer(pointer);
  }

  void _updateFocalPoint() {
    if (_pointerLocations.isEmpty) {
      _currentFocalPoint = null;
      return;
    }
    var sum = Offset.zero;
    for (final location in _pointerLocations.values) {
      sum += location;
    }
    _currentFocalPoint = sum / _pointerLocations.length.toDouble();
  }
}

/// Computes the maximum scale boundary matching 4x covering scale.
double interactivePhotoMaxScaleFor({
  required Size imageSize,
  required Size viewportSize,
  double multiplier = 4.0,
}) {
  if (imageSize.width <= 0 ||
      imageSize.height <= 0 ||
      viewportSize.width <= 0 ||
      viewportSize.height <= 0) {
    return multiplier;
  }
  final coveringScale = math.max(
    viewportSize.width / imageSize.width,
    viewportSize.height / imageSize.height,
  );
  return coveringScale * multiplier;
}
