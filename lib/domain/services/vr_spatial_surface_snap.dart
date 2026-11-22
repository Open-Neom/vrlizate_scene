import 'dart:math' as math;
import 'dart:typed_data';

import 'package:vector_math/vector_math.dart' as vm;

import 'vr_room_boundary_guardian.dart';

/// Compact per-frame real-room depth map sampled from ARCore / ARKit Depth API
/// (e.g. `8×6` or `16×12` grid in meters) for real-time Mixed Reality occlusion
/// checks and metric surface measurements without copying full-res depth images
/// across the platform channel.
final class VrRoomDepthGrid {
  VrRoomDepthGrid({
    required this.width,
    required this.height,
    required Float32List depthsMeters,
    required this.timestampMicros,
  }) : assert(width > 0 && height > 0),
       assert(depthsMeters.length == width * height),
       depthsMeters = Float32List.fromList(depthsMeters);

  factory VrRoomDepthGrid.fromMillimeters({
    required int width,
    required int height,
    required List<int> depthsMm,
    required int timestampMicros,
  }) {
    final total = width * height;
    final out = Float32List(total);
    for (var i = 0; i < total; i++) {
      final mm = i < depthsMm.length ? depthsMm[i] : 0;
      out[i] = (mm >= 150 && mm <= 6500) ? mm / 1000.0 : 0.0;
    }
    return VrRoomDepthGrid(
      width: width,
      height: height,
      depthsMeters: out,
      timestampMicros: timestampMicros,
    );
  }

  final int width;
  final int height;
  final Float32List depthsMeters;
  final int timestampMicros;

  /// Bilinearly samples the real-world depth (meters) at normalized screen
  /// coordinates `u, v ∈ [0, 1]`. Returns `null` if no valid measurement exists
  /// around `(u, v)`.
  double? sampleNormalized(double u, double v) {
    if (width <= 0 || height <= 0) return null;
    final fx = u.clamp(0.0, 1.0) * (width - 1);
    final fy = v.clamp(0.0, 1.0) * (height - 1);
    final x0 = fx.floor();
    final y0 = fy.floor();
    final x1 = math.min(width - 1, x0 + 1);
    final y1 = math.min(height - 1, y0 + 1);
    final tx = fx - x0;
    final ty = fy - y0;

    final samples = <(double depth, double weight)>[
      (depthsMeters[y0 * width + x0], (1 - tx) * (1 - ty)),
      (depthsMeters[y0 * width + x1], tx * (1 - ty)),
      (depthsMeters[y1 * width + x0], (1 - tx) * ty),
      (depthsMeters[y1 * width + x1], tx * ty),
    ];
    var sum = 0.0;
    var wSum = 0.0;
    for (final (d, w) in samples) {
      if (d > 0.14 && d.isFinite && w > 0.0) {
        sum += d * w;
        wSum += w;
      }
    }
    if (wSum <= 1e-6) return null;
    return sum / wSum;
  }

  /// Returns `true` when a real physical obstacle (hand, desk, wall, chair)
  /// lies closer than [virtualDistanceMeters] at normalized viewport `(u, v)`,
  /// allowing virtual holograms/paint to occlude naturally behind reality.
  bool isVirtualPointOccluded({
    required double u,
    required double v,
    required double virtualDistanceMeters,
    double marginMeters = 0.08,
  }) {
    final realDepth = sampleNormalized(u, v);
    if (realDepth == null) return false;
    return realDepth + marginMeters < virtualDistanceMeters;
  }

  /// Center-view metric depth, or `null` if the center patch has no measurement.
  double? get centerDepthMeters => sampleNormalized(0.5, 0.5);
}

/// Physical room surface class matched by [VrSpatialSurfaceSnapEngine].
enum VrSpatialSnapKind { none, wall, tabletop, floor }

/// Outcome of attempting to magnetically snap a floating 3D window, portal, or
/// tabletop board onto a real ARCore / ARKit physical surface.
final class VrSpatialSnapResult {
  const VrSpatialSnapResult({
    required this.snapped,
    required this.kind,
    required this.position,
    required this.facingDirection,
    this.planeId,
    this.distanceToSurfaceMeters = double.infinity,
  });

  final bool snapped;
  final VrSpatialSnapKind kind;
  final vm.Vector3 position;
  final vm.Vector3 facingDirection;
  final String? planeId;
  final double distanceToSurfaceMeters;
}

/// Magnetic real-world surface snapping for VisionOS / Quest 3 style spatial
/// computing: snaps giant 3D windows flush onto physical walls, snaps tabletop
/// games onto real desks, and anchors MR portals onto the detected room floor.
abstract final class VrSpatialSurfaceSnapEngine {
  /// Attempts to snap a floating 3D window at [targetPosition] flush onto the
  /// closest vertical ARCore wall within [snapThresholdMeters].
  ///
  /// The returned [VrSpatialSnapResult.facingDirection] points from the viewer
  /// into the wall (matching `VrWorldPose.fromViewer`'s `forward` convention)
  /// so the window sits cleanly parallel to the real wall at [wallOffsetMeters].
  static VrSpatialSnapResult trySnapWall({
    required vm.Vector3 targetPosition,
    required vm.Vector3 viewerEye,
    required Iterable<VrRoomPlane> planes,
    double snapThresholdMeters = 0.45,
    double wallOffsetMeters = 0.045,
  }) {
    VrRoomPlane? bestPlane;
    var bestAbsDist = snapThresholdMeters;
    vm.Vector3? bestNormalTowardViewer;
    vm.Vector3? bestSnappedPos;

    for (final plane in planes) {
      if (!plane.isVertical) continue;
      if (plane.extentX < 0.35 && plane.extentZ < 0.35) continue;

      final n = vm.Vector3(plane.normal.x, 0, plane.normal.z);
      if (n.length2 < 1e-6) continue;
      n.normalize();

      // Ensure normal faces toward the viewer so the window sits on the visible side.
      final planeToViewer = viewerEye - plane.center;
      if (planeToViewer.dot(n) < 0) {
        n.negate();
      }

      // Signed perpendicular distance from targetPosition to the infinite wall plane.
      final signedDist = (targetPosition - plane.center).dot(n);
      final absDist = signedDist.abs();
      if (absDist > bestAbsDist) continue;

      // Check lateral/vertical projection lies reasonably near the wall footprint.
      final projected = targetPosition - n * signedDist;
      final delta = projected - plane.center;
      final lateralRadius = math.max(plane.extentX, plane.extentZ) * 0.65 + 0.55;
      final horizSpan = math.sqrt(delta.x * delta.x + delta.z * delta.z);
      if (horizSpan > lateralRadius) continue;
      if (delta.y.abs() > 1.60) continue;

      bestAbsDist = absDist;
      bestPlane = plane;
      bestNormalTowardViewer = n;
      bestSnappedPos = projected + n * wallOffsetMeters;
    }

    if (bestPlane == null ||
        bestNormalTowardViewer == null ||
        bestSnappedPos == null) {
      final fallbackDir = vm.Vector3(
        targetPosition.x - viewerEye.x,
        0,
        targetPosition.z - viewerEye.z,
      );
      if (fallbackDir.length2 > 1e-6) {
        fallbackDir.normalize();
      } else {
        fallbackDir.setValues(0, 0, -1);
      }
      return VrSpatialSnapResult(
        snapped: false,
        kind: VrSpatialSnapKind.none,
        position: targetPosition.clone(),
        facingDirection: fallbackDir,
      );
    }

    return VrSpatialSnapResult(
      snapped: true,
      kind: VrSpatialSnapKind.wall,
      position: bestSnappedPos,
      // `fromViewer` faces opposite to `forward`, so `-normalTowardViewer`
      // aligns the window's front face directly along `normalTowardViewer`.
      facingDirection: -bestNormalTowardViewer,
      planeId: bestPlane.id,
      distanceToSurfaceMeters: bestAbsDist,
    );
  }

  /// Finds the best physical tabletop / desk surface (a horizontal plane raised
  /// `0.42–1.25 m` above [floorY] with sufficient area for a tabletop game or
  /// floating work tool) within comfortable reach of [viewerEye].
  static VrSpatialSnapResult findBestTabletop({
    required vm.Vector3 viewerEye,
    required vm.Vector3 viewerForward,
    required Iterable<VrRoomPlane> planes,
    double? floorY,
    double fallbackDistanceMeters = 0.85,
  }) {
    final effectiveFloorY = floorY ?? (viewerEye.y - 1.48);
    final fwdHoriz = vm.Vector3(viewerForward.x, 0, viewerForward.z);
    if (fwdHoriz.length2 > 1e-6) {
      fwdHoriz.normalize();
    } else {
      fwdHoriz.setValues(0, 0, -1);
    }

    VrRoomPlane? best;
    var bestScore = double.infinity;
    for (final plane in planes) {
      if (plane.isVertical) continue;
      final area = plane.extentX * plane.extentZ;
      if (area < 0.14) continue;
      final heightAboveFloor = plane.center.y - effectiveFloorY;
      if (heightAboveFloor < 0.42 || heightAboveFloor > 1.28) continue;

      final toPlane = plane.center - viewerEye;
      final horizDist = math.sqrt(toPlane.x * toPlane.x + toPlane.z * toPlane.z);
      if (horizDist < 0.25 || horizDist > 2.80) continue;

      final dir = vm.Vector3(toPlane.x / horizDist, 0, toPlane.z / horizDist);
      final forwardAlignment = dir.dot(fwdHoriz);
      if (forwardAlignment < 0.15) continue;

      final score = horizDist - forwardAlignment * 0.65 - math.min(area, 1.5) * 0.25;
      if (score < bestScore) {
        bestScore = score;
        best = plane;
      }
    }

    if (best != null) {
      return VrSpatialSnapResult(
        snapped: true,
        kind: VrSpatialSnapKind.tabletop,
        position: vm.Vector3(best.center.x, best.center.y + 0.01, best.center.z),
        facingDirection: fwdHoriz,
        planeId: best.id,
        distanceToSurfaceMeters: (best.center - viewerEye).length,
      );
    }

    // Ergonomic virtual tabletop fallback directly in front of the user.
    final fallbackPos = vm.Vector3(
      viewerEye.x + fwdHoriz.x * fallbackDistanceMeters,
      (effectiveFloorY + 0.78).clamp(viewerEye.y - 0.85, viewerEye.y - 0.35),
      viewerEye.z + fwdHoriz.z * fallbackDistanceMeters,
    );
    return VrSpatialSnapResult(
      snapped: false,
      kind: VrSpatialSnapKind.none,
      position: fallbackPos,
      facingDirection: fwdHoriz,
    );
  }

  /// Resolves the physical floor anchor point [distanceMeters] ahead of
  /// [viewerEye] for placing walkable Mixed-Reality Portals or room-scale props.
  static VrSpatialSnapResult findBestFloor({
    required vm.Vector3 viewerEye,
    required vm.Vector3 viewerForward,
    required Iterable<VrRoomPlane> planes,
    double? floorY,
    double distanceMeters = 1.95,
  }) {
    final fwdHoriz = vm.Vector3(viewerForward.x, 0, viewerForward.z);
    if (fwdHoriz.length2 > 1e-6) {
      fwdHoriz.normalize();
    } else {
      fwdHoriz.setValues(0, 0, -1);
    }

    VrRoomPlane? lowestPlane;
    for (final plane in planes) {
      if (plane.isVertical) continue;
      if (plane.extentX * plane.extentZ < 0.20) continue;
      if (lowestPlane == null || plane.center.y < lowestPlane.center.y) {
        lowestPlane = plane;
      }
    }

    final resolvedY = lowestPlane?.center.y ?? floorY ?? (viewerEye.y - 1.55);
    final pos = vm.Vector3(
      viewerEye.x + fwdHoriz.x * distanceMeters,
      resolvedY,
      viewerEye.z + fwdHoriz.z * distanceMeters,
    );
    return VrSpatialSnapResult(
      snapped: lowestPlane != null || floorY != null,
      kind: (lowestPlane != null || floorY != null)
          ? VrSpatialSnapKind.floor
          : VrSpatialSnapKind.none,
      position: pos,
      facingDirection: fwdHoriz,
      planeId: lowestPlane?.id,
      distanceToSurfaceMeters: distanceMeters,
    );
  }
}
