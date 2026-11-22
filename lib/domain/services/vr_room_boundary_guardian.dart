import 'dart:math' as math;

import 'package:flutter/painting.dart' show Color;
import 'package:vector_math/vector_math.dart' as vm;

/// A physical surface detected by ARCore / ARKit visual-inertial SLAM.
final class VrRoomPlane {
  const VrRoomPlane({
    required this.id,
    required this.isVertical,
    required this.center,
    required this.extentX,
    required this.extentZ,
    required this.normal,
  });

  final String id;
  final bool isVertical;
  final vm.Vector3 center;
  final double extentX;
  final double extentZ;
  final vm.Vector3 normal;
}

/// Environmental HDR room lighting estimate from ARCore / ARKit while
/// passthrough is active, enabling virtual objects to match real room warmth
/// and main light direction.
final class VrRoomLightEstimate {
  const VrRoomLightEstimate({
    required this.mainLightDirection,
    required this.mainLightIntensity,
    required this.ambientColor,
    required this.valid,
  });

  static final VrRoomLightEstimate neutral = VrRoomLightEstimate(
    mainLightDirection: vm.Vector3(-0.35, -0.85, -0.38).normalized(),
    mainLightIntensity: 1.0,
    ambientColor: const Color(0xFF6B7280),
    valid: false,
  );

  final vm.Vector3 mainLightDirection;
  final double mainLightIntensity;
  final Color ambientColor;
  final bool valid;
}

/// Real-time evaluation snapshot produced by [VrRoomBoundaryGuardian].
final class VrRoomBoundaryState {
  const VrRoomBoundaryState({
    required this.floorY,
    required this.nearestWallMeters,
    required this.warningOpacity,
    required this.isCritical,
    required this.planeCount,
    required this.verticalPlaneCount,
    required this.lightEstimate,
  });

  final double? floorY;
  final double nearestWallMeters;
  final double warningOpacity;
  final bool isCritical;
  final int planeCount;
  final int verticalPlaneCount;
  final VrRoomLightEstimate lightEstimate;

  bool get hasWarning => warningOpacity > 0.02;
}

/// Guardian & real-room surface alignment engine powered by ARCore / ARKit
/// horizontal and vertical planes + Environmental HDR light estimation.
///
/// - Tracks the lowest reliable horizontal plane as the physical room floor
///   (`floorY`) so virtual floors align seamlessly with reality.
/// - Monitors horizontal distance to detected vertical walls/desks and raises
///   a soft translucent guardian boundary warning (`warningOpacity 0..1`)
///   whenever the user approaches within [warningRadiusMeters].
class VrRoomBoundaryGuardian {
  VrRoomBoundaryGuardian({
    this.enabled = true,
    this.warningRadiusMeters = 0.70,
    this.criticalRadiusMeters = 0.30,
  });

  bool enabled;
  final double warningRadiusMeters;
  final double criticalRadiusMeters;

  final Map<String, VrRoomPlane> _planes = <String, VrRoomPlane>{};
  double? _floorY;
  VrRoomLightEstimate _lightEstimate = VrRoomLightEstimate.neutral;

  double? get floorY => _floorY;
  VrRoomLightEstimate get lightEstimate => _lightEstimate;
  List<VrRoomPlane> get planes => List<VrRoomPlane>.unmodifiable(_planes.values);

  void clear() {
    _planes.clear();
    _floorY = null;
    _lightEstimate = VrRoomLightEstimate.neutral;
  }

  /// Replaces or updates the current set of detected real-world planes.
  void updatePlanes(Iterable<VrRoomPlane> detectedPlanes) {
    _planes.clear();
    double? lowestFloorY;
    for (final plane in detectedPlanes) {
      if (!plane.center.x.isFinite ||
          !plane.center.y.isFinite ||
          !plane.center.z.isFinite) {
        continue;
      }
      _planes[plane.id] = plane;
      if (!plane.isVertical && plane.extentX * plane.extentZ >= 0.16) {
        if (lowestFloorY == null || plane.center.y < lowestFloorY) {
          lowestFloorY = plane.center.y;
        }
      }
    }
    if (lowestFloorY != null) {
      _floorY = lowestFloorY;
    }
  }

  /// Updates the real-room Environmental HDR lighting estimate.
  void updateLightEstimate(VrRoomLightEstimate estimate) {
    if (!estimate.valid) return;
    _lightEstimate = estimate;
  }

  /// Evaluates proximity from the user's current 6DoF [headPositionMeters]
  /// against all detected vertical walls/obstacles (ignoring floor surfaces).
  VrRoomBoundaryState evaluate(vm.Vector3 headPositionMeters) {
    var verticalCount = 0;
    var nearest = double.infinity;

    if (enabled &&
        headPositionMeters.x.isFinite &&
        headPositionMeters.y.isFinite &&
        headPositionMeters.z.isFinite) {
      for (final plane in _planes.values) {
        if (!plane.isVertical) continue;
        verticalCount++;
        final dx = headPositionMeters.x - plane.center.x;
        final dz = headPositionMeters.z - plane.center.z;
        final horizDist = math.sqrt(dx * dx + dz * dz);
        // Subtract approximate half-width along the plane footprint so large
        // walls trigger smoothly as the user approaches any point on them.
        final halfSpan = math.max(plane.extentX, plane.extentZ) * 0.45;
        final surfaceDist = math.max(0.0, horizDist - halfSpan);
        if (surfaceDist < nearest) {
          nearest = surfaceDist;
        }
      }
    } else {
      for (final plane in _planes.values) {
        if (plane.isVertical) verticalCount++;
      }
    }

    var warningOpacity = 0.0;
    var critical = false;
    if (enabled && nearest.isFinite && nearest < warningRadiusMeters) {
      final span = math.max(0.05, warningRadiusMeters - criticalRadiusMeters);
      warningOpacity = ((warningRadiusMeters - nearest) / span).clamp(0.0, 1.0);
      critical = nearest <= criticalRadiusMeters;
    }

    return VrRoomBoundaryState(
      floorY: _floorY,
      nearestWallMeters: nearest,
      warningOpacity: warningOpacity,
      isCritical: critical,
      planeCount: _planes.length,
      verticalPlaneCount: verticalCount,
      lightEstimate: _lightEstimate,
    );
  }
}
