import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:vector_math/vector_math.dart' as vm;
import 'package:vrlizate_scene/vrlizate_scene.dart';

void main() {
  group('Pillar 2 · VrRoomDepthGrid & VrSpatialSurfaceSnapEngine', () {
    test('samples bilinear real-room depth and evaluates MR occlusion accurately', () {
      final grid = VrRoomDepthGrid.fromMillimeters(
        width: 4,
        height: 3,
        depthsMm: <int>[
          2400, 2400, 2400, 2400,
          2400, 900, 900, 2400,
          1200, 1200, 1200, 1200,
        ],
        timestampMicros: 1000,
      );

      // Center has a real desk/hand at 0.90 m -> virtual object at 1.80 m IS occluded.
      final centerDepth = grid.centerDepthMeters;
      expect(centerDepth, isNotNull);
      expect(centerDepth!, closeTo(0.90, 0.05));
      expect(
        grid.isVirtualPointOccluded(
          u: 0.5,
          v: 0.5,
          virtualDistanceMeters: 1.80,
        ),
        isTrue,
      );
      // Virtual hand/UI at 0.55 m is IN FRONT of the 0.90 m desk -> NOT occluded.
      expect(
        grid.isVirtualPointOccluded(
          u: 0.5,
          v: 0.5,
          virtualDistanceMeters: 0.55,
        ),
        isFalse,
      );
    });

    test('magnetically snaps floating 3D window flush to nearby vertical ARCore wall', () {
      final wall = VrRoomPlane(
        id: 'wall_north',
        isVertical: true,
        center: vm.Vector3(0, 1.5, -2.5),
        extentX: 3.2,
        extentZ: 2.6,
        normal: vm.Vector3(0, 0, 1),
      );
      final snap = VrSpatialSurfaceSnapEngine.trySnapWall(
        targetPosition: vm.Vector3(0.25, 1.65, -2.28),
        viewerEye: vm.Vector3(0, 1.60, 0),
        planes: [wall],
      );
      expect(snap.snapped, isTrue);
      expect(snap.kind, VrSpatialSnapKind.wall);
      expect(snap.planeId, 'wall_north');
      // Window sits flush 4.5 cm off the real wall surface (`-2.5 + 0.045 = -2.455`).
      expect(snap.position.z, closeTo(-2.455, 1e-3));
      expect(snap.facingDirection.z, closeTo(-1.0, 1e-3));
    });

    test('detects raised physical desk/tabletop separately from floor plane', () {
      final floor = VrRoomPlane(
        id: 'floor',
        isVertical: false,
        center: vm.Vector3(0, 0.0, -1.0),
        extentX: 4.0,
        extentZ: 4.0,
        normal: vm.Vector3(0, 1, 0),
      );
      final desk = VrRoomPlane(
        id: 'desk_1',
        isVertical: false,
        center: vm.Vector3(0.05, 0.76, -0.95),
        extentX: 1.2,
        extentZ: 0.7,
        normal: vm.Vector3(0, 1, 0),
      );
      final tableSnap = VrSpatialSurfaceSnapEngine.findBestTabletop(
        viewerEye: vm.Vector3(0, 1.52, 0),
        viewerForward: vm.Vector3(0, 0, -1),
        planes: [floor, desk],
        floorY: 0.0,
      );
      expect(tableSnap.snapped, isTrue);
      expect(tableSnap.kind, VrSpatialSnapKind.tabletop);
      expect(tableSnap.planeId, 'desk_1');
      expect(tableSnap.position.y, closeTo(0.77, 1e-3));
    });
  });

  group('Pillar 2 · VrSpatialWindowManager multi-window workspace', () {
    test('arranges multiple floating windows in non-overlapping arc & persists JSON', () {
      final mgr = VrSpatialWindowManager(maxConcurrentWindows: 4);
      final w1 = mgr.openWindow(
        id: 'library',
        kind: VrSpatialWindowKind.library,
        title: 'Biblioteca Gigante',
        viewerEye: vm.Vector3(0, 1.6, 0),
        viewerForward: vm.Vector3(0, 0, -1),
      );
      final w2 = mgr.openWindow(
        id: 'mac',
        kind: VrSpatialWindowKind.macDisplay,
        title: 'Mac mini Ultra-Wide',
        viewerEye: vm.Vector3(0, 1.6, 0),
        viewerForward: vm.Vector3(0, 0, -1),
      );
      final w3 = mgr.openWindow(
        id: 'photo',
        kind: VrSpatialWindowKind.spatialPhoto,
        title: 'Foto Espacial 3D',
        viewerEye: vm.Vector3(0, 1.6, 0),
        viewerForward: vm.Vector3(0, 0, -1),
      );

      expect(mgr.visibleWindows.length, 3);
      // Distinct angular placements (left/center/right).
      expect((w1.position - w2.position).length, greaterThan(0.9));
      expect((w2.position - w3.position).length, greaterThan(1.5));

      final exported = mgr.exportLayoutJson();
      final restored = VrSpatialWindowManager();
      restored.restoreLayoutJson(exported);
      expect(restored.windows.length, 3);
      expect(restored.byId('mac')?.title, 'Mac mini Ultra-Wide');
    });
  });

  group('Pillar 3 · VrSpatialPhotoMeshBuilder 2D-to-3D Spatial Photos', () {
    test('estimates depth from 2D RGBA image and builds smooth 3D relief mesh', () {
      const w = 32;
      const h = 24;
      final rgba = Uint8List(w * h * 4);
      for (var y = 0; y < h; y++) {
        for (var x = 0; x < w; x++) {
          final i = (y * w + x) * 4;
          // Bright warm foreground subject in lower-center, cool dark sky at top.
          final isSubject = y > h ~/ 2 && (x - w ~/ 2).abs() < 6;
          rgba[i] = isSubject ? 245 : 30;
          rgba[i + 1] = isSubject ? 160 : 50;
          rgba[i + 2] = isSubject ? 60 : 120;
          rgba[i + 3] = 255;
        }
      }

      final depth = VrSpatialPhotoMeshBuilder.estimateDepthFromRgba(
        rgba: rgba,
        imageWidth: w,
        imageHeight: h,
        gridWidth: 24,
        gridHeight: 16,
      );
      // Lower-center subject pops closer than upper sky!
      expect(depth.sample(0.5, 0.78), greaterThan(depth.sample(0.5, 0.10)));

      final mesh = VrSpatialPhotoMeshBuilder.buildReliefMesh(
        depthMap: depth,
        columns: 24,
        rows: 16,
        reliefDepthMeters: 0.30,
      );
      expect(mesh.vertexCount, 25 * 17);
      expect(mesh.triangleCount, 24 * 16 * 2);
      expect(mesh.maxZ - mesh.minZ, greaterThan(0.12));
      expect(mesh.tangents.length, mesh.vertexCount * 4);
    });
  });
}
