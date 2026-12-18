import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:vector_math/vector_math.dart' as vm;

import 'vr_room_boundary_guardian.dart';
import 'vr_spatial_surface_snap.dart';
import 'package:vrlizate_commons/vrlizate_commons.dart' show VrSintReactiveMixin;

/// Semantic category for floating 3D spatial windows managed in a VisionOS /
/// Galaxy XR style multi-window workspace.
enum VrSpatialWindowKind {
  library,
  macDisplay,
  spatialPhoto,
  notes,
  clock,
  tv,
  custom,
}

/// Persistent pose & metadata of one floating 3D window inside the user's room.
final class VrSpatialWindow {
  VrSpatialWindow({
    required this.id,
    required this.kind,
    required this.title,
    required vm.Vector3 position,
    this.yawRadians = 0.0,
    this.scale = 1.0,
    this.widthMeters = 1.45,
    this.heightMeters = 0.92,
    this.snappedSurfaceId,
    this.visible = true,
  }) : _position = position.clone();

  final String id;
  final VrSpatialWindowKind kind;
  final String title;
  final vm.Vector3 _position;
  final double yawRadians;
  final double scale;
  final double widthMeters;
  final double heightMeters;
  final String? snappedSurfaceId;
  final bool visible;

  vm.Vector3 get position => _position.clone();
  bool get isSnappedToSurface => snappedSurfaceId != null;

  VrSpatialWindow copyWith({
    String? title,
    vm.Vector3? position,
    double? yawRadians,
    double? scale,
    double? widthMeters,
    double? heightMeters,
    String? snappedSurfaceId,
    bool clearSnap = false,
    bool? visible,
  }) {
    return VrSpatialWindow(
      id: id,
      kind: kind,
      title: title ?? this.title,
      position: position ?? _position,
      yawRadians: yawRadians ?? this.yawRadians,
      scale: scale ?? this.scale,
      widthMeters: widthMeters ?? this.widthMeters,
      heightMeters: heightMeters ?? this.heightMeters,
      snappedSurfaceId: clearSnap
          ? null
          : (snappedSurfaceId ?? this.snappedSurfaceId),
      visible: visible ?? this.visible,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'id': id,
    'kind': kind.name,
    'title': title,
    'x': _position.x,
    'y': _position.y,
    'z': _position.z,
    'yaw': yawRadians,
    'scale': scale,
    'w': widthMeters,
    'h': heightMeters,
    if (snappedSurfaceId != null) 'snapId': snappedSurfaceId,
    'visible': visible,
  };

  static VrSpatialWindow? tryFromJson(Map<String, dynamic> json) {
    final id = json['id']?.toString();
    final title = json['title']?.toString();
    final kindRaw = json['kind']?.toString();
    final x = (json['x'] as num?)?.toDouble();
    final y = (json['y'] as num?)?.toDouble();
    final z = (json['z'] as num?)?.toDouble();
    if (id == null ||
        title == null ||
        x == null ||
        y == null ||
        z == null ||
        !x.isFinite ||
        !y.isFinite ||
        !z.isFinite) {
      return null;
    }
    final kind = VrSpatialWindowKind.values.firstWhere(
      (k) => k.name == kindRaw,
      orElse: () => VrSpatialWindowKind.custom,
    );
    return VrSpatialWindow(
      id: id,
      kind: kind,
      title: title,
      position: vm.Vector3(x, y, z),
      yawRadians: (json['yaw'] as num?)?.toDouble() ?? 0.0,
      scale: ((json['scale'] as num?)?.toDouble() ?? 1.0).clamp(0.45, 2.2),
      widthMeters: ((json['w'] as num?)?.toDouble() ?? 1.45).clamp(0.4, 5.0),
      heightMeters: ((json['h'] as num?)?.toDouble() ?? 0.92).clamp(0.3, 3.2),
      snappedSurfaceId: json['snapId']?.toString(),
      visible: json['visible'] != false,
    );
  }
}

/// Manages simultaneous VisionOS / Android XR floating 3D windows in an
/// ergonomic non-overlapping spatial arc around the user, with Pinch-Grab
/// repositioning and magnetic ARCore wall-snapping.
class VrSpatialWindowManager extends ChangeNotifier with VrSintReactiveMixin {
  VrSpatialWindowManager({this.maxConcurrentWindows = 4});

  final int maxConcurrentWindows;
  final Map<String, VrSpatialWindow> _windows = <String, VrSpatialWindow>{};

  List<VrSpatialWindow> get windows =>
      List<VrSpatialWindow>.unmodifiable(_windows.values);

  List<VrSpatialWindow> get visibleWindows => List<VrSpatialWindow>.unmodifiable(
    _windows.values.where((w) => w.visible),
  );

  VrSpatialWindow? byId(String id) => _windows[id];

  /// Opens or updates a spatial window. When spawning a brand-new window,
  /// places it on the next free angular slot around [viewerEye] (`0°, -34°,
  /// +34°, -64°`) so multi-window workspaces never stack on top of each other.
  VrSpatialWindow openWindow({
    required String id,
    required VrSpatialWindowKind kind,
    required String title,
    required vm.Vector3 viewerEye,
    required vm.Vector3 viewerForward,
    double distanceMeters = 2.35,
    double widthMeters = 1.45,
    double heightMeters = 0.92,
  }) {
    final existing = _windows[id];
    if (existing != null) {
      final updated = existing.copyWith(title: title, visible: true);
      _windows[id] = updated;
      notifyListeners();
      return updated;
    }

    // Evict oldest non-library window when exceeding the spatial budget.
    if (_windows.length >= maxConcurrentWindows) {
      final evictId = _windows.values
          .where((w) => w.kind != VrSpatialWindowKind.library)
          .map((w) => w.id)
          .firstOrNull;
      if (evictId != null) {
        _windows.remove(evictId);
      }
    }

    const slotAnglesDeg = <double>[0.0, -34.0, 34.0, -64.0, 64.0];
    final slotIndex = _windows.length.clamp(0, slotAnglesDeg.length - 1);
    final angleRad = slotAnglesDeg[slotIndex] * math.pi / 180.0;

    final fwd = vm.Vector3(viewerForward.x, 0, viewerForward.z);
    if (fwd.length2 > 1e-6) {
      fwd.normalize();
    } else {
      fwd.setValues(0, 0, -1);
    }
    final cosA = math.cos(angleRad);
    final sinA = math.sin(angleRad);
    final dirX = fwd.x * cosA - fwd.z * sinA;
    final dirZ = fwd.x * sinA + fwd.z * cosA;

    final pos = vm.Vector3(
      viewerEye.x + dirX * distanceMeters,
      viewerEye.y + 0.04,
      viewerEye.z + dirZ * distanceMeters,
    );
    final yaw = math.atan2(-dirX, -dirZ);
    final created = VrSpatialWindow(
      id: id,
      kind: kind,
      title: title,
      position: pos,
      yawRadians: yaw,
      widthMeters: widthMeters,
      heightMeters: heightMeters,
      visible: true,
    );
    _windows[id] = created;
    notifyListeners();
    return created;
  }

  /// Repositions a floating 3D window (e.g. during Index Pinch-Grab), optionally
  /// snapping it magnetically flush onto any nearby real ARCore wall in [planes].
  VrSpatialSnapResult? moveWindow({
    required String id,
    required vm.Vector3 targetPosition,
    required vm.Vector3 viewerEye,
    Iterable<VrRoomPlane> planes = const [],
    bool allowWallSnap = true,
    bool constrainToRoomHeight = true,
  }) {
    final current = _windows[id];
    if (current == null) return null;

    final snap = allowWallSnap
        ? VrSpatialSurfaceSnapEngine.trySnapWall(
            targetPosition: targetPosition,
            viewerEye: viewerEye,
            planes: planes,
          )
        : VrSpatialSnapResult(
            snapped: false,
            kind: VrSpatialSnapKind.none,
            position: targetPosition,
            facingDirection: vm.Vector3(
              targetPosition.x - viewerEye.x,
              0,
              targetPosition.z - viewerEye.z,
            ),
          );

    final pos = snap.position;
    final clampedY = constrainToRoomHeight ? pos.y.clamp(0.75, 3.30) : pos.y;
    final finalPos = vm.Vector3(pos.x, clampedY, pos.z);
    final dir = snap.facingDirection;
    final yaw = math.atan2(-dir.x, -dir.z);

    _windows[id] = current.copyWith(
      position: finalPos,
      yawRadians: yaw,
      snappedSurfaceId: snap.snapped ? snap.planeId : null,
      clearSnap: !snap.snapped,
    );
    notifyListeners();
    return snap;
  }

  void closeWindow(String id) {
    if (_windows.remove(id) != null) {
      notifyListeners();
    }
  }

  void setWindowVisible(String id, bool visible) {
    final current = _windows[id];
    if (current == null || current.visible == visible) return;
    _windows[id] = current.copyWith(visible: visible);
    notifyListeners();
  }

  List<Map<String, dynamic>> exportLayoutJson() =>
      _windows.values.map((w) => w.toJson()).toList(growable: false);

  void restoreLayoutJson(Iterable<Map<String, dynamic>> items) {
    _windows.clear();
    for (final raw in items) {
      final parsed = VrSpatialWindow.tryFromJson(raw);
      if (parsed != null && _windows.length < maxConcurrentWindows) {
        _windows[parsed.id] = parsed;
      }
    }
    notifyListeners();
  }
}
