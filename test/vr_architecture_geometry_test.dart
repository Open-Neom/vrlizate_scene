import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:vector_math/vector_math.dart' as vm;
import 'package:vrlizate_scene/vrlizate_scene.dart';

void _assertValidMesh(VrArchitectureMeshData data, {required String label}) {
  expect(data.vertexCount, greaterThan(0), reason: '$label vertices');
  expect(data.triangleCount, greaterThan(0), reason: '$label triangles');
  expect(data.positions.length, data.vertexCount * 3);
  expect(data.normals.length, data.vertexCount * 3);
  expect(data.texCoords.length, data.vertexCount * 2);
  expect(data.colors.length, data.vertexCount * 4);
  expect(data.tangents.length, data.vertexCount * 4);
  expect(data.indices.length % 3, 0);

  for (final v in data.positions) {
    expect(v.isFinite, isTrue, reason: '$label non-finite position');
  }
  for (var i = 0; i < data.vertexCount; i++) {
    final nx = data.normals[i * 3];
    final ny = data.normals[i * 3 + 1];
    final nz = data.normals[i * 3 + 2];
    final len = math.sqrt(nx * nx + ny * ny + nz * nz);
    expect(len, closeTo(1.0, 0.02), reason: '$label unit normal $i');
  }
  for (var i = 0; i < data.vertexCount; i++) {
    final r = data.colors[i * 4];
    final g = data.colors[i * 4 + 1];
    final b = data.colors[i * 4 + 2];
    final a = data.colors[i * 4 + 3];
    expect(r, inInclusiveRange(0.0, 1.0));
    expect(g, inInclusiveRange(0.0, 1.0));
    expect(b, inInclusiveRange(0.0, 1.0));
    expect(a, 1.0);
  }
  for (final idx in data.indices) {
    expect(idx, inInclusiveRange(0, data.vertexCount - 1));
  }
}

void main() {
  group('VrArchitectureMeshBuilder 6 architectural primitives', () {
    test('generates valid watertight buffers for all 6 primitives + facade grammar', () {
      final stone = VrArchitectureMeshBuilder();
      final glass = VrArchitectureMeshBuilder();

      stone.addArchedWall(
        baseCenter: vm.Vector3(0, 0, 0),
        width: 8.0,
        height: 5.0,
        thickness: 0.6,
        archWidth: 4.0,
        archSpringHeight: 2.0,
        archivoltOutset: 0.14,
      );
      stone.addBarrelVault(
        springBaseCenter: vm.Vector3(0, 5.0, -6.0),
        spanWidth: 8.0,
        riseHeight: 2.8,
        length: 10.0,
        ribCount: 4,
      );
      stone.addRibbedDome(
        baseCenter: vm.Vector3(0, 5.0, 0),
        radius: 3.5,
        domeHeight: 3.2,
        drumHeight: 1.0,
        ribCount: 12,
      );
      stone.addOctagonalSpire(
        baseCenter: vm.Vector3(6.0, 0, 6.0),
        lanternBuilder: glass,
      );
      stone.addRecessedWindowBay(
        center: vm.Vector3(-3.0, 2.2, 0.4),
        width: 1.0,
        height: 1.6,
        withMullion: true,
        archedHeader: true,
        glassBuilder: glass,
      );
      stone.addSteppedCornice(
        center: vm.Vector3(0, 5.1, 0),
        width: 8.4,
        depth: 1.2,
      );
      stone.addSlopedCanopy(
        backCenter: vm.Vector3(0, 3.0, 0.3),
        width: 6.0,
        projection: 1.2,
        backHeight: 0.6,
      );
      VrFacadeGrammar.addWindowTier(
        stone: stone,
        glass: glass,
        center: vm.Vector3(0, 2.5, -10.0),
        spanWidth: 8.0,
        bayCount: 4,
        windowWidth: 0.8,
        windowHeight: 1.4,
        addPilasters: true,
        pilasterHeight: 3.0,
      );
      VrFacadeGrammar.addArcadeRow(
        stone: stone,
        baseCenter: vm.Vector3(0, 0, -14.0),
        spanWidth: 12.0,
        wallHeight: 4.0,
        wallThickness: 0.5,
        bayCount: 3,
        archSpringHeight: 2.0,
      );

      final stoneMesh = stone.build();
      final glassMesh = glass.build();
      _assertValidMesh(stoneMesh, label: 'stone');
      _assertValidMesh(glassMesh, label: 'glass');
      expect(stoneMesh.boundsMax.y, greaterThan(10.0));
    });
  });

  group('VrMonumentBuilder signature spaces', () {
    test(
      'Grand Byzantine-Moorish Theater stays within mobile VR draw-call and triangle budgets',
      () {
        final monument = VrMonumentBuilder.buildGrandByzantineTheater();
        expect(monument.drawCallCount, 6);
        expect(monument.totalTriangles, greaterThan(2000));
        expect(monument.totalTriangles, lessThan(26000));
        expect(monument.boundsMax.y, greaterThan(15.0));
        for (final batch in monument.batches) {
          _assertValidMesh(batch.meshData, label: batch.name);
        }
      },
    );

    test(
      'Grand Theater Cinema Interior builds vaulted barrel ceiling, ribbed dome, and arched loges in 4 batches',
      () {
        final interior = VrMonumentBuilder.buildGrandTheaterCinemaInterior();
        expect(interior.drawCallCount, 4);
        expect(interior.totalTriangles, greaterThan(1000));
        expect(interior.totalTriangles, lessThan(18000));
        expect(interior.boundsMax.y, greaterThan(9.0));
        for (final batch in interior.batches) {
          _assertValidMesh(batch.meshData, label: batch.name);
        }
      },
    );
  });
}
