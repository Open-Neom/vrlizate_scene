import 'dart:math';

import 'package:flutter/painting.dart';
import 'package:flutter_scene/scene.dart';
import 'package:vector_math/vector_math.dart' as vm;

import '../domain/services/vr_depth_color_palette.dart';
import 'simulated_finger_pose.dart';
import 'vr_pbr_definitions.dart';
import 'vr_sculpted_geometry.dart';
import 'vr_spatial_tracking.dart';

/// Holographic 3D hands anchored relative to the viewer.
///
/// Supports both decorative idle animation (for demos with `enableHandTracking`
/// on) and real-time measured 3D poses supplied through [VrSceneHandPoseBridge]
/// (e.g. from VRlizate Desktop Estación Faro, Visor Ultra-Wide camera, or
/// Joystick camera). When [colorByDepth] is enabled (SDK default), each hand's
/// joints and palm dynamically shift color according to real metric distance
/// (`meters`) from the viewer across all `.vrlz` and `.vrlw` experiences.
class SimulatedHandVisuals {
  SimulatedHandVisuals(
    this.parent,
    this.glowColor, {
    this.hideWhenUntracked = false,
    this.colorByDepth = true,
    this.positionSmoothingAlpha = 0.36,
    Mesh Function(vm.Vector3 size, PhysicallyBasedMaterial material)?
    meshBuilder,
  }) {
    final customMesh = meshBuilder;
    final geometry = customMesh == null
        ? VrSculptedGeometry.capsule(
            radius: .0055,
            height: SimulatedFingerPose.segmentLength,
            capRings: 2,
            segments: 8,
          )
        : null;
    for (var side = 0; side < 2; side++) {
      final sideName = side == 0 ? 'r' : 'l';
      final handMat = PhysicallyBasedMaterial(
          definition: VrPbrDefinitions.clearcoatSheen,
        )
        ..alphaMode = AlphaMode.blend
        ..baseColorFactor = vm.Vector4(
          glowColor.r,
          glowColor.g,
          glowColor.b,
          0.72,
        )
        ..emissiveFactor = vm.Vector4(
          glowColor.r * 0.62,
          glowColor.g * 0.62,
          glowColor.b * 0.62,
          1,
        )
        ..roughnessFactor = 0.24
        ..clearcoat = 0.55
        ..clearcoatRoughness = 0.16
        ..sheenColor = vm.Vector4(glowColor.r, glowColor.g, glowColor.b, 1.0)
        ..sheenRoughness = 0.50;
      final tipMat = PhysicallyBasedMaterial(
          definition: VrPbrDefinitions.clearcoat,
        )
        ..alphaMode = AlphaMode.blend
        ..baseColorFactor = vm.Vector4(1, 1, 1, 0.85)
        ..emissiveFactor = vm.Vector4(glowColor.r, glowColor.g, glowColor.b, 1)
        ..roughnessFactor = 0.08
        ..clearcoat = 0.80;
      _handMaterials.add(handMat);
      _tipMaterials.add(tipMat);

      final palmMesh = customMesh != null
          ? customMesh(vm.Vector3(0.056, 0.015, 0.056), handMat)
          : Mesh(
              VrSculptedGeometry.beveledBox(
                vm.Vector3(0.056, 0.015, 0.056),
                cornerRadius: 0.011,
                bevelZ: 0.005,
                cornerSegments: 4,
              ),
              handMat,
            );
      final tipMesh = customMesh != null
          ? customMesh(vm.Vector3(0.019, 0.019, 0.019), tipMat)
          : Mesh(SphereGeometry(radius: 0.0095), tipMat);

      final palm = _add('holo_palm_$sideName', palmMesh);
      if (geometry != null) {
        // Both hands reuse the same mesh. Each hand submits one batch with
        // its own depth tint, shared by the two eye views.
        final batch = InstancedMesh(geometry: geometry, material: handMat);
        for (final transform in _pose.segments) {
          batch.addInstance(transform);
        }
        palm.addComponent(InstancedMeshComponent(batch));
        _batches.add(batch);
      } else {
        // A custom builder may supply arbitrary mesh primitives. Preserve
        // its five named anchors and parent the distal parts to the palm.
        final fingerMesh = customMesh!(
          vm.Vector3(.011, SimulatedFingerPose.segmentLength, .011),
          handMat,
        );
        for (var i = 0; i < 5; i++) {
          _add('holo_finger_${sideName}_$i', fingerMesh);
          final distal =
              Node(name: 'holo_tip_joint_${sideName}_$i', mesh: fingerMesh)
                ..raycastable = false
                ..shadowCastingMode = ShadowCastingMode.off;
          palm.add(distal);
          _distals.add(distal);
        }
      }
      _add('holo_tip_$sideName', tipMesh);
    }
    if (hideWhenUntracked) {
      _setAllVisible(false);
    }
  }

  final Node parent;
  final Color glowColor;
  bool hideWhenUntracked;
  bool colorByDepth;
  final double positionSmoothingAlpha;
  final List<PhysicallyBasedMaterial> _handMaterials =
      <PhysicallyBasedMaterial>[];
  final List<PhysicallyBasedMaterial> _tipMaterials =
      <PhysicallyBasedMaterial>[];
  final List<Node> _nodes = [];
  final List<vm.Vector3?> _smoothedRelBySide = <vm.Vector3?>[null, null];
  final vm.Vector3 _handCenter = vm.Vector3.zero();
  final _pose = SimulatedFingerPose();
  final _batches = <InstancedMesh>[];
  final _distals = <Node>[];
  int get _stride => _batches.isEmpty ? 7 : 2;
  final vm.Vector3 _unitScale = vm.Vector3.all(1.0);
  final vm.Quaternion _handWorldRot = vm.Quaternion.identity();

  Node _add(String name, Mesh mesh) {
    final node = Node(name: name, mesh: mesh)
      ..raycastable = false
      ..shadowCastingMode = ShadowCastingMode.off;
    _nodes.add(node);
    parent.add(node);
    return node;
  }

  void _setSideVisible(int side, bool visible) {
    final base = side * _stride;
    if (_nodes[base].visible == visible) return;
    for (var i = 0; i < _stride; i++) {
      _nodes[base + i].visible = visible;
    }
  }

  void _setAllVisible(bool visible) {
    _setSideVisible(0, visible);
    _setSideVisible(1, visible);
  }

  void update(
    vm.Vector3 eye,
    vm.Quaternion orientation,
    double seconds, {
    VrTrackedHandsSnapshot? trackedHands,
    bool handOverlayActive = false,
  }) {
    final hasLive = trackedHands != null && trackedHands.hasTrackedHand;
    if (!hasLive && (hideWhenUntracked || handOverlayActive)) {
      _setAllVisible(false);
      _smoothedRelBySide[0] = null;
      _smoothedRelBySide[1] = null;
      return;
    }

    final hoverY = sin(seconds * 2.2) * 0.008;
    final alpha = positionSmoothingAlpha.clamp(0.05, 1.0);

    for (var side = 0; side < 2; side++) {
      // side == 0 is right ('r'), side == 1 is left ('l')
      final mirror = side == 0 ? 1.0 : -1.0;
      final base = side * _stride;
      final sample = side == 0 ? trackedHands?.right : trackedHands?.left;
      final isTracked = sample != null && sample.isTracked;

      // The contour pass owns camera hands. A coarse position-only Faro
      // sample still needs its spatial proxy, but never an invented partner.
      if ((!isTracked && (hideWhenUntracked || handOverlayActive)) ||
          (handOverlayActive && isTracked && sample.has21Landmarks)) {
        _setSideVisible(side, false);
        _smoothedRelBySide[side] = null;
        continue;
      }
      _setSideVisible(side, true);

      double handDistanceMeters;
      if (isTracked) {
        final rawRel = sample.headRelativeMeters;
        final targetLocal = _handCenter
          ..setValues(
            // flutter_scene 0.25+ is right-handed (+X = screen-right at rest),
            // matching rawRel.x user-right directly.
            rawRel.x.clamp(-0.68, 0.68),
            rawRel.y.clamp(-0.58, 0.48),
            // Ergonomic minimum stereo distance (-0.48m): never "muy pegado"!
            rawRel.z.clamp(-1.35, -0.48),
          );
        final prev = _smoothedRelBySide[side];
        if (prev == null) {
          _smoothedRelBySide[side] = targetLocal.clone();
        } else {
          prev.setValues(
            prev.x + (targetLocal.x - prev.x) * alpha,
            prev.y + (targetLocal.y - prev.y) * alpha,
            prev.z + (targetLocal.z - prev.z) * alpha,
          );
        }
        final smoothed = _smoothedRelBySide[side]!;
        _handCenter.setFrom(smoothed);
        handDistanceMeters = smoothed.length;
      } else {
        _smoothedRelBySide[side] = null;
        _handCenter.setValues(mirror * 0.17, -0.22 + hoverY, -0.56);
        handDistanceMeters = _handCenter.length;
      }

      // Per-hand metric depth coloring for .vrlz and .vrlw experiences
      final handColor = colorByDepth
          ? VrDepthColorPalette.colorForDistanceMeters(handDistanceMeters)
          : glowColor;
      final isPinch = isTracked && sample.isPrimaryPinching;
      final isRaised = isTracked && sample.raised;
      final confAlpha = isTracked
          ? (0.68 * sample.confidence.clamp(0.30, 1.0))
          : 0.58;
      final boost = isPinch ? 1.55 : (isRaised ? 1.20 : 0.85);
      final handMat = _handMaterials[side];
      final tipMat = _tipMaterials[side];
      handMat
        ..baseColorFactor = vm.Vector4(
          handColor.r,
          handColor.g,
          handColor.b,
          confAlpha,
        )
        ..emissiveFactor = vm.Vector4(
          (handColor.r * boost).clamp(0.0, 1.35),
          (handColor.g * boost).clamp(0.0, 1.35),
          (handColor.b * boost).clamp(0.0, 1.35),
          1.0,
        );
      tipMat
        ..baseColorFactor = vm.Vector4(1.0, 1.0, 1.0, confAlpha + 0.12)
        ..emissiveFactor = isPinch
            ? vm.Vector4(1.0, 0.84, 0.22, 1.0)
            : vm.Vector4(handColor.r, handColor.g, handColor.b, 1.0);

      orientation.rotate(_handCenter);
      _handCenter.add(eye);
      final wristRot = isTracked ? sample.wristOrientation : null;
      if (wristRot != null) {
        _handWorldRot
          ..setFrom(orientation * wristRot)
          ..normalize();
      } else {
        _handWorldRot.setFrom(orientation);
      }
      _nodes[base].localTransform.setFromTranslationRotationScale(
        _handCenter,
        _handWorldRot,
        _unitScale,
      );
      _nodes[base].markTransformDirty();

      final palmTransform = _nodes[base].localTransform;
      _pose.solve(
        isTracked ? sample : null,
        mirror,
        seconds * 1.8 + side * 1.5,
      );
      if (_batches.isNotEmpty) {
        // Mirroring is baked into joint positions, so scale stays positive.
        _batches[side].updateInstanceTransforms(
          _pose.copyToBatch,
          recomputeWinding: false,
        );
      } else {
        for (var i = 0; i < 5; i++) {
          final proximal = _nodes[base + 1 + i];
          proximal.localTransform
            ..setFrom(palmTransform)
            ..multiply(_pose.segments[i * 2]);
          proximal.markTransformDirty();
          final distal = _distals[side * 5 + i];
          distal.localTransform.setFrom(_pose.segments[i * 2 + 1]);
          distal.markTransformDirty();
        }
      }
      final indicator = _nodes[base + _stride - 1];
      final tip = _pose.tip;
      indicator.localTransform
        ..setFrom(palmTransform)
        ..translateByDouble(tip.x, tip.y, tip.z, 1);
      indicator.markTransformDirty();
    }
  }

  void dispose() {
    for (final node in _nodes) {
      parent.remove(node);
    }
    _nodes.clear();
    _batches.clear();
    _distals.clear();
  }
}
