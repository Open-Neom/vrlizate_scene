import 'dart:math';

import 'package:flutter/painting.dart';
import 'package:flutter_scene/scene.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vector_math/vector_math.dart' as vm;
import 'package:vrlizate_scene/src/simulated_hand_visuals.dart';
import 'package:vrlizate_scene/src/vr_spatial_tracking.dart';

void main() {
  Mesh emptyMesh(vm.Vector3 size, PhysicallyBasedMaterial material) =>
      Mesh.primitives(primitives: const []);

  test('decorative hands cannot intercept a gaze ray', () {
    final root = Node();
    final hands = SimulatedHandVisuals(
      root,
      const Color(0xFF00E5FF),
      meshBuilder: emptyMesh,
    );
    hands.update(vm.Vector3.zero(), vm.Quaternion.identity(), 0);

    final ray = vm.Ray.originDirection(
      vm.Vector3.zero(),
      vm.Vector3(0.17, -0.22, -0.56).normalized(),
    );
    expect(root.children, hasLength(14));
    final pickCandidates = <Node>[];
    bool recordCandidate(Node node) {
      if (node != root) pickCandidates.add(node);
      return true;
    }

    expect(raycastNode(root, ray, where: recordCandidate), isNull);
    expect(pickCandidates, isEmpty);

    // Enabling a hand must make it a candidate in the same real raycast path.
    final palm = root.children.first;
    palm.raycastable = true;
    raycastNode(root, ray, where: recordCandidate);
    expect(pickCandidates, [palm]);
    hands.dispose();
    expect(root.children, isEmpty);
  });

  test('animation follows the viewer and reuses all node transforms', () {
    final root = Node();
    final hands = SimulatedHandVisuals(
      root,
      const Color(0xFF00E5FF),
      meshBuilder: emptyMesh,
    );
    final nodes = root.children.toList(growable: false);
    final transforms = nodes.map((node) => node.localTransform).toList();
    final eye = vm.Vector3(1, 1.6, 2);
    final orientation = vm.Quaternion.axisAngle(vm.Vector3(0, 1, 0), pi / 2);

    hands.update(eye, orientation, 0);
    // Force the scene graph to cache both hands, as it does after rendering.
    final positions = [
      for (final node in nodes) node.globalTransform.getTranslation(),
    ];
    final movedEye = eye + vm.Vector3(0.25, 0, 0);
    hands.update(movedEye, orientation, 0);
    for (var i = 0; i < nodes.length; i++) {
      final offset = nodes[i].globalTransform.getTranslation() - positions[i];
      expect(offset.distanceTo(vm.Vector3(.25, 0, 0)), lessThan(1e-6));
    }
    hands.update(eye, orientation, 0);
    final expectedPalm = orientation.rotated(vm.Vector3(0.17, -0.22, -0.56))
      ..add(eye);
    expect(nodes.first.position.distanceTo(expectedPalm), lessThan(1e-6));

    for (var frame = 1; frame <= 120; frame++) {
      hands.update(eye, orientation, frame / 60);
    }
    for (var index = 0; index < nodes.length; index++) {
      expect(nodes[index].localTransform, same(transforms[index]));
      expect(nodes[index].position.x.isFinite, isTrue);
    }
    expect(eye, vm.Vector3(1, 1.6, 2));
    hands.dispose();
  });

  test('camera contours replace the blocks and preserve position-only Faro poses', () {
    final root = Node();
    final rig = SimulatedHandVisuals(
      root,
      const Color(0xFF00E5FF),
      meshBuilder: emptyMesh,
    );
    final center = vm.Vector3(0, 1.6, 0);
    final rotation = vm.Quaternion.identity();
    final camera = VrTrackedHandSample(
      headRelativeMeters: vm.Vector3(.2, 0, -.55),
      confidence: .95,
      landmarks21Normalized: List.generate(21, (i) => vm.Vector3(.2, .3 + .01 * i, 0)),
    );
    final faro = VrTrackedHandSample(
      headRelativeMeters: vm.Vector3(-.2, 0, -.55),
      confidence: .95,
    );
    rig.update(center, rotation, 0, handOverlayActive: true);
    expect(root.children.where((node) => node.visible), isEmpty);
    rig.update(center, rotation, .1, handOverlayActive: true,
      trackedHands: VrTrackedHandsSnapshot(timestampMicros: 100000, right: camera));
    expect(root.children.where((node) => node.visible), isEmpty);
    rig.update(center, rotation, .2, handOverlayActive: true,
      trackedHands: VrTrackedHandsSnapshot(timestampMicros: 200000, right: camera, left: faro));
    expect(root.children.take(7).any((node) => node.visible), isFalse);
    expect(root.children.skip(7).every((node) => node.visible), isTrue);
    rig.update(center, rotation, .3, handOverlayActive: true);
    expect(root.children.where((node) => node.visible), isEmpty);
    rig.update(center, rotation, .4);
    expect(root.children.every((node) => node.visible), isTrue);
    rig.dispose();
  });

  test('hideWhenUntracked stays invisible in .vrlz until live Faro hand poses arrive', () {
    final root = Node();
    final hands = SimulatedHandVisuals(
      root,
      const Color(0xFF00E5FF),
      hideWhenUntracked: true,
      meshBuilder: emptyMesh,
    );

    hands.update(vm.Vector3(0, 1.6, 0), vm.Quaternion.identity(), 0.5);
    expect(root.children.every((n) => !n.visible), isTrue);

    final snapshot = VrTrackedHandsSnapshot(
      timestampMicros: 1000,
      right: VrTrackedHandSample(
        headRelativeMeters: vm.Vector3(0.20, 0.04, -0.45),
        confidence: 0.95,
        raised: true,
        pinchStrength: 0.85,
      ),
    );
    hands.update(
      vm.Vector3(0, 1.6, 0),
      vm.Quaternion.identity(),
      0.6,
      trackedHands: snapshot,
    );
    expect(root.children.take(7).every((n) => n.visible), isTrue);
    expect(root.children.skip(7).every((n) => !n.visible), isTrue);
    expect(root.children.first.position.x, closeTo(-0.20, 1e-5));

    hands.dispose();
  });

  test('wristOrientation rotates palm and fingers in 3D with zero Matrix4 allocations', () {
    final root = Node();
    final hands = SimulatedHandVisuals(
      root,
      const Color(0xFF00E5FF),
      meshBuilder: emptyMesh,
    );
    final nodes = root.children.toList(growable: false);
    final initialTransforms = nodes.map((n) => n.localTransform).toList();
    final eye = vm.Vector3(0, 1.6, 0);
    final headRot = vm.Quaternion.identity();

    hands.update(
      eye,
      headRot,
      0.0,
      trackedHands: VrTrackedHandsSnapshot(
        timestampMicros: 1000,
        right: VrTrackedHandSample(
          headRelativeMeters: vm.Vector3(0.20, -0.20, -0.55),
          wristOrientation: vm.Quaternion.identity(),
          confidence: 0.92,
        ),
      ),
    );
    final fingerBefore = nodes[1].position.clone();

    hands.update(
      eye,
      headRot,
      0.016,
      trackedHands: VrTrackedHandsSnapshot(
        timestampMicros: 17000,
        right: VrTrackedHandSample(
          headRelativeMeters: vm.Vector3(0.20, -0.20, -0.55),
          wristOrientation: vm.Quaternion.axisAngle(
            vm.Vector3(0, 0, 1),
            pi / 2,
          ),
          confidence: 0.92,
        ),
      ),
    );
    final fingerAfter = nodes[1].position.clone();

    expect(fingerAfter.distanceTo(fingerBefore), greaterThan(0.015));
    for (var i = 0; i < nodes.length; i++) {
      expect(nodes[i].localTransform, same(initialTransforms[i]));
    }
    hands.dispose();
  });
}
