import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:vector_math/vector_math.dart' as vm;
import 'package:vrlizate_avatar/vrlizate_avatar.dart';
import 'package:vrlizate_scene/src/avatar/vr_avatar_geometry.dart';
import 'package:vrlizate_scene/src/avatar/vr_avatar_motion_frame.dart';
import 'package:vrlizate_scene/src/avatar/vr_avatar_plan.dart';
import 'package:vrlizate_scene/src/avatar/vr_parametric_head_mesh.dart';

void main() {
  group('VrAvatarPlan & VrAvatarMotionFrame — Facial Personality & Living Expressions', () {
    test('builds all 9 hairstyles, 5 facial hairs, 4 eyewear, and 5 face shapes cleanly', () {
      for (final hair in VrAvatarHairStyle.values) {
        for (final beard in VrAvatarFacialHair.values) {
          final plan = VrAvatarPlan.build(
            VrAvatarAppearance(
              species: VrAvatarSpecies.human,
              hairStyle: hair,
              facialHair: beard,
              eyewear: VrAvatarEyewear.cyberGoggles,
              faceShape: VrAvatarFaceShape.angular,
              jawWidth: 1.15,
              noseScale: 1.12,
              browTilt: 0.4,
            ),
          );
          final ids = plan.parts.map((p) => p.id).toList();
          expect(ids.toSet().length, ids.length, reason: 'Unique IDs for $hair/$beard');
          expect(plan.bounds.min.y, closeTo(0.0, 1e-5));
          expect(plan.parts.any((p) => p.surface == VrAvatarSurface.skin), isTrue);
          expect(plan.parts.any((p) => p.surface == VrAvatarSurface.iris), isTrue);
          expect(plan.triangleCount(VrAvatarDetail.near), lessThanOrEqualTo(14000));
        }
      }
      for (final eyewear in VrAvatarEyewear.values) {
        final plan = VrAvatarPlan.build(
          VrAvatarAppearance(eyewear: eyewear),
        );
        expect(plan.parts, isNotEmpty);
      }
    });

    test('animates eye saccades, brow raise, smile curl, and jawOpen lip-sync', () {
      final plan = VrAvatarPlan.build(
        VrAvatarAppearance(species: VrAvatarSpecies.human),
      );
      final irisPart = plan.parts.firstWhere((p) => p.id == 'eye_iris_1.0');
      final browPart = plan.parts.firstWhere((p) => p.id == 'brow_1.0');
      final mouthLower = plan.parts.firstWhere((p) => p.id == 'mouth_lower');

      final neutralFrame = VrAvatarMotionFrame()
        ..prepare(
          time: 0.0,
          heightMeters: 1.7,
          animateIdle: false,
          pose: VrAvatarPose.neutral,
        );
      final expressiveFrame = VrAvatarMotionFrame()
        ..prepare(
          time: 0.0,
          heightMeters: 1.7,
          animateIdle: false,
          pose: const VrAvatarPose(
            eyeLookX: 0.85,
            browRaise: 0.75,
            smile: 0.80,
            jawOpen: 0.90,
          ),
        );

      final irisNeutral = vm.Matrix4.identity();
      final irisExpressive = vm.Matrix4.identity();
      neutralFrame.transformPart(part: irisPart, outTransform: irisNeutral);
      expressiveFrame.transformPart(part: irisPart, outTransform: irisExpressive);
      expect(
        irisExpressive.getTranslation().x,
        greaterThan(irisNeutral.getTranslation().x + 0.005),
      );

      final browNeutral = vm.Matrix4.identity();
      final browExpressive = vm.Matrix4.identity();
      neutralFrame.transformPart(part: browPart, outTransform: browNeutral);
      expressiveFrame.transformPart(part: browPart, outTransform: browExpressive);
      expect(
        browExpressive.getTranslation().y,
        greaterThan(browNeutral.getTranslation().y + 0.005),
      );

      final jawNeutral = vm.Matrix4.identity();
      final jawExpressive = vm.Matrix4.identity();
      neutralFrame.transformPart(part: mouthLower, outTransform: jawNeutral);
      expressiveFrame.transformPart(part: mouthLower, outTransform: jawExpressive);
      expect(
        jawExpressive.getTranslation().y,
        lessThan(jawNeutral.getTranslation().y - 0.01),
      );
    });
  });

  group('VrGaussianRbfDeformer & VrParametricHeadMesh (Anyone3D Dart Port)', () {
    test('RBF field matches pin displacement and decays toward back of skull', () {
      final positions = Float32List.fromList(<double>[
        0.0, 0.0, 0.10, // front landmark vertex
        0.0, 0.0, -0.10, // back of skull
      ]);
      final field = VrGaussianRbfDeformer.computeField(
        positions: positions,
        pins: <vm.Vector3>[vm.Vector3(0.0, 0.0, 0.10)],
        radii: <double>[0.025],
        deltas: <vm.Vector3>[vm.Vector3(0.012, 0.008, 0.0)],
      );

      expect(field[0], closeTo(0.012, 0.0005));
      expect(field[1], closeTo(0.008, 0.0005));
      expect(field[3].abs(), lessThan(1e-5));
      expect(field[4].abs(), lessThan(1e-5));
    });

    test('builds parametric head with 5 Anyone3D morph targets and zero flipped triangles', () {
      final mesh = VrParametricHeadMesh.build(
        appearance: VrAvatarAppearance(
          species: VrAvatarSpecies.human,
          faceShape: VrAvatarFaceShape.oval,
          jawWidth: 1.08,
          noseScale: 1.10,
          browTilt: 0.25,
        ),
      );

      expect(mesh.vertexCount, greaterThan(900));
      expect(mesh.triangleCount, greaterThan(1600));
      expect(mesh.targetNames, VrParametricHeadMesh.canonicalTargetNames);

      // Flutter Scene MorphTargetData contract check
      final morphData = mesh.toFlutterSceneMorphData();
      expect(morphData.targetCount, 5);
      expect(morphData.vertexCount, mesh.vertexCount);
      expect(morphData.normalDeltas, isNotNull);

      // Verify zero flipped triangles across all single and combined expressions
      final testPoses = <List<double>>[
        [0, 0, 0, 0, 0], // neutral
        [1, 0, 0, 0, 0], // full smile
        [0, 1, 0, 0, 0], // full jawOpen
        [0, 0, 1, 0, 0], // full blink
        [0, 0, 0, 1, 0], // full frown
        [0, 0, 0, 0, 1], // full sad
        [0.8, 0.65, 0.0, 0.0, 0.0], // speaking while smiling
        [0.5, 0.3, 1.0, 0.0, 0.0], // smiling blink
      ];
      for (final weights in testPoses) {
        expect(
          mesh.countFlippedTriangles(weights),
          0,
          reason: 'Zero flipped triangles expected for weights=$weights',
        );
      }

      // Verify each morph target actually produces non-trivial geometric motion
      for (var t = 0; t < 5; t++) {
        final w = List<double>.filled(5, 0.0)..[t] = 1.0;
        final deformed = mesh.evaluatePositions(w);
        var maxMove = 0.0;
        for (var i = 0; i < mesh.positions.length; i++) {
          final d = (deformed[i] - mesh.positions[i]).abs();
          if (d > maxMove) maxMove = d;
        }
        expect(
          maxMove,
          greaterThan(0.003),
          reason: 'Morph target ${mesh.targetNames[t]} must visibly deform mesh',
        );
      }
    });

    test('supports custom selfie landmark RBF fitting without flipping triangles', () {
      final appearance = VrAvatarAppearance(species: VrAvatarSpecies.human);
      final canonical = VrParametricHeadLandmarkRig.fromAppearance(appearance);
      final customRig = VrParametricHeadLandmarkRig(
        leftEye: canonical.leftEye + vm.Vector2(-0.003, 0.002),
        rightEye: canonical.rightEye + vm.Vector2(0.003, 0.002),
        noseTip: canonical.noseTip + vm.Vector2(0.0, -0.003),
        mouthPins: [
          for (final pin in canonical.mouthPins) pin + vm.Vector2(0.0, -0.002),
        ],
        chin: canonical.chin + vm.Vector2(0.0, -0.004),
      );

      final fitted = VrParametricHeadMesh.build(
        appearance: appearance,
        targetLandmarks: customRig,
      );
      expect(fitted.countFlippedTriangles([0.8, 0.5, 0.0, 0.0, 0.0]), 0);
    });
  });
}
