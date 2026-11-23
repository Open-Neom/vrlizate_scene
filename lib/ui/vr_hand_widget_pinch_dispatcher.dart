import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// Metadata tag placed on the 3D scene's background touch-drag listener
/// (`StereoSceneView`) so [VrHandWidgetPinchDispatcher] can distinguish
/// interactive Flutter UI widgets/menus layered above the 3D scene from the
/// bare background 3D viewport (preventing double-firing on 3D objects).
const Object vrSceneBackgroundSurfaceMarker =
    _VrSceneBackgroundSurfaceMarker();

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

  bool _wasPinching = false;
  DateTime? _lastTapAt;
  bool _deviceAdded = false;
  int _nextPointer;

  /// Returns `true` when [globalPosition] hits an interactive Flutter widget
  /// layered above the 3D scene background.
  bool hasInteractiveWidgetAt(
    Offset globalPosition, {
    int? viewId,
  }) {
    final binding = WidgetsBinding.instance;
    final resolvedViewId =
        viewId ?? binding.platformDispatcher.implicitView?.viewId;
    if (resolvedViewId == null) return false;
    final result = HitTestResult();
    binding.hitTestInView(result, globalPosition, resolvedViewId);
    var foundListener = false;
    for (final entry in result.path) {
      final target = entry.target;
      if (target is RenderMetaData &&
          identical(target.metaData, vrSceneBackgroundSurfaceMarker)) {
        // Reached the marked 3D viewport background without hitting an
        // interactive Flutter widget layered above it.
        return false;
      }
      if (target is RenderPointerListener &&
          (target.onPointerDown != null || target.onPointerUp != null)) {
        foundListener = true;
      } else if (target is RenderSemanticsGestureHandler &&
          target.onTap != null) {
        foundListener = true;
      }
    }
    return foundListener;
  }

  /// Processes a frame's pinch state. Returns `true` if a synthetic Flutter
  /// widget tap was dispatched at [globalPosition].
  bool updatePinch({
    required bool isPinching,
    required Offset? globalPosition,
    bool suppressed = false,
    bool enableHaptics = true,
    int? viewId,
    DateTime? now,
  }) {
    if (suppressed || globalPosition == null) {
      _wasPinching = isPinching;
      return false;
    }
    final risingEdge = isPinching && !_wasPinching;
    _wasPinching = isPinching;
    if (!risingEdge) return false;

    final ts = now ?? DateTime.now();
    if (_lastTapAt != null && ts.difference(_lastTapAt!) < cooldown) {
      return false;
    }
    if (!hasInteractiveWidgetAt(globalPosition, viewId: viewId)) {
      return false;
    }
    _lastTapAt = ts;
    _dispatchSyntheticTap(globalPosition, viewId: viewId);
    if (enableHaptics) {
      unawaited(HapticFeedback.selectionClick());
    }
    return true;
  }

  void reset() {
    _wasPinching = false;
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
