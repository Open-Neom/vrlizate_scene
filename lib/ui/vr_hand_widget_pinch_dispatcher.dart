import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../src/vr_hand_laser.dart';
import 'vr_hand_hold_visual_state.dart';

/// Metadata tag placed on the 3D scene's background touch-drag listener
/// (`StereoSceneView`) so [VrHandWidgetPinchDispatcher] can distinguish
/// interactive Flutter UI widgets/menus layered above the 3D scene from the
/// bare background 3D viewport (preventing double-firing on 3D objects).
const Object vrSceneBackgroundSurfaceMarker = _VrSceneBackgroundSurfaceMarker();

final class _VrSceneBackgroundSurfaceMarker {
  const _VrSceneBackgroundSurfaceMarker();
}

/// Converts tracked **Index Pinch** taps into real Flutter widget clicks
/// (`PointerDownEvent` + `PointerUpEvent`) whenever an interactive Flutter HUD
/// widget, button, toggle, or menu item sits underneath the hand's pinch cursor.
///
/// When the pinch cursor points at open 3D space (no Flutter widget above the
/// 3D scene), no synthetic widget tap is emitted so 3D object/menu raycasting
/// handles the pinch cleanly without double triggers.
class VrHandWidgetPinchDispatcher {
  VrHandWidgetPinchDispatcher({
    this.cooldown = const Duration(milliseconds: 260),
    this.pointerDeviceId = 0x56520042,
  }) : _nextPointer = pointerDeviceId;

  final Duration cooldown;
  final int pointerDeviceId;

  // A lost hand or newly opened panel must observe an open hand before it
  // can begin a click. Releasing the hold that opened a menu is not a click.
  bool _wasPinching = false;
  bool _needsOpen = true;
  int? _lastCapture;
  int? _began;
  Offset? _origin;
  RenderObject? _target;

  bool indexDown(double strength) =>
      strength.isFinite &&
      strength >=
          (_wasPinching
              ? VrHandLaserAim.openStrength
              : VrHandLaserAim.closeStrength);

  DateTime? _lastTapAt;
  bool _deviceAdded = false;
  int _nextPointer;

  /// Returns `true` when [globalPosition] hits an interactive Flutter widget
  /// layered above the 3D scene background.
  bool hasInteractiveWidgetAt(Offset globalPosition, {int? viewId}) {
    return _targetAt(globalPosition, viewId) != null;
  }

  RenderObject? _targetAt(Offset position, int? viewId) {
    final binding = WidgetsBinding.instance;
    final resolved = viewId ?? binding.platformDispatcher.implicitView?.viewId;
    if (resolved == null) return null;
    final result = HitTestResult();
    binding.hitTestInView(result, position, resolved);
    RenderObject? hit;
    for (final entry in result.path) {
      final target = entry.target;
      if (target is RenderMetaData &&
          identical(target.metaData, vrSceneBackgroundSurfaceMarker))
        return null;
      if (target is RenderPointerListener &&
          (target.onPointerDown != null || target.onPointerUp != null)) {
        hit ??= target;
      } else if (target is RenderSemanticsGestureHandler &&
          target.onTap != null) {
        hit ??= target;
      }
    }
    return hit;
  }

  /// Returns true only when a short, stationary index pinch opens over the
  /// same Flutter control. The caller may pass the sensor's monotonic time.
  bool updatePinch({
    required bool isPinching,
    required Offset? globalPosition,
    bool suppressed = false,
    bool enableHaptics = true,
    int? viewId,
    DateTime? now,
    int? captureTimestampMicros,
  }) {
    if (suppressed) {
      reset();
      return false;
    }
    final ts = now ?? DateTime.now();
    final stamp = captureTimestampMicros ?? ts.microsecondsSinceEpoch;
    final previous = _lastCapture;
    if (captureTimestampMicros != null && previous != null) {
      if (stamp <= previous) return false;
      if (stamp - previous >= 250000) reset();
    }
    _lastCapture = stamp;
    final wasDown = _wasPinching;
    _wasPinching = isPinching;
    if (_needsOpen) {
      _needsOpen = isPinching;
      return false;
    }
    if (!wasDown && isPinching) {
      _target = globalPosition == null
          ? null
          : _targetAt(globalPosition, viewId);
      _origin = globalPosition;
      _began = stamp;
      return false;
    }
    final target = _target;
    if (!wasDown || target == null) return false;
    if (globalPosition == null ||
        stamp - _began! >= vrHandIndexHoldDuration.inMicroseconds ||
        (globalPosition - _origin!).distanceSquared > kTouchSlop * kTouchSlop ||
        !identical(_targetAt(globalPosition, viewId), target)) {
      _target = null;
      return false;
    }
    if (isPinching) return false;
    _target = null;
    if (_lastTapAt != null && ts.difference(_lastTapAt!) < cooldown)
      return false;
    _lastTapAt = ts;
    _dispatchSyntheticTap(globalPosition, viewId: viewId);
    if (enableHaptics) unawaited(HapticFeedback.selectionClick());
    return true;
  }

  void reset() {
    _wasPinching = false;
    _needsOpen = true;
    _lastCapture = null;
    _target = null;
    _origin = null;
    _began = null;
  }

  void _dispatchSyntheticTap(Offset globalPosition, {int? viewId}) {
    final binding = GestureBinding.instance;
    final resolvedViewId =
        viewId ??
        WidgetsBinding.instance.platformDispatcher.implicitView?.viewId ??
        0;
    final stamp = Duration(microseconds: DateTime.now().microsecondsSinceEpoch);
    if (!_deviceAdded) {
      _deviceAdded = true;
      binding.handlePointerEvent(
        PointerAddedEvent(
          viewId: resolvedViewId,
          timeStamp: stamp,
          device: pointerDeviceId,
          kind: PointerDeviceKind.touch,
          position: globalPosition,
        ),
      );
    }
    final pointer = _nextPointer++;
    binding.handlePointerEvent(
      PointerDownEvent(
        viewId: resolvedViewId,
        timeStamp: stamp,
        pointer: pointer,
        device: pointerDeviceId,
        kind: PointerDeviceKind.touch,
        position: globalPosition,
      ),
    );
    binding.handlePointerEvent(
      PointerUpEvent(
        viewId: resolvedViewId,
        timeStamp: stamp + const Duration(milliseconds: 16),
        pointer: pointer,
        device: pointerDeviceId,
        kind: PointerDeviceKind.touch,
        position: globalPosition,
      ),
    );
  }
}
