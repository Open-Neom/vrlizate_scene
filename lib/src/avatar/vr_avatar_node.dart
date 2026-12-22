import 'dart:math' as math;

import 'package:flutter_scene/scene.dart' as fs;
import 'package:vector_math/vector_math.dart' as vm;
import 'package:vrlizate_avatar/vrlizate_avatar.dart';

import '../vr_mesh_tangents.dart';
import '../vr_pbr_definitions.dart';
import 'vr_avatar_face_texture.dart';
import 'vr_avatar_geometry.dart';
import 'vr_avatar_motion_frame.dart';
import 'vr_avatar_plan.dart';
import 'vr_parametric_head_mesh.dart';

export 'package:vrlizate_avatar/vrlizate_avatar.dart'
    show VrAvatarPose, VrShoulderKinematics;
export 'vr_avatar_geometry.dart' show VrAvatarDetail;
export 'vr_avatar_plan.dart' show VrAvatarMotion, VrAvatarPlan, VrAvatarSurface;

/// A retained, procedural Scene avatar built from a public appearance profile.
///
/// Attach [root] to the host's scene. Its origin is at the feet, +Y is up and
/// **+Z is forward** (these are direct Scene primitives, not imported glTF).
/// [VrAvatarAppearance.heightMeters] fits the conservative full silhouette,
/// including ears/leaves; [plan] also exposes bounds for host placement.
///
/// Six PBR materials belong to this avatar. Up to six immutable GPU geometries
/// (three shapes × two detail levels) are shared for the process lifetime.
/// Recoloring only updates material factors. Resizing updates instance matrices;
/// neither operation recreates geometry, materials, nodes or instance groups.
///
/// The caller advances [tick] only while active, chooses LOD with hysteresis,
/// and calls [dispose] when leaving. No timers, listeners, textures, asset loads
/// or per-frame state notifications are installed by this renderer.
class VrAvatarNode {
  VrAvatarNode({
    required VrAvatarAppearance appearance,
    this.animateIdle = true,
    VrAvatarDetail detail = VrAvatarDetail.near,
  }) : _appearance = appearance,
       _detail = detail {
    root.add(_sway);
    for (final surface in VrAvatarSurface.values) {
      final definition = switch (surface) {
        VrAvatarSurface.body || VrAvatarSurface.skin => VrPbrDefinitions.sheen,
        VrAvatarSurface.hair ||
        VrAvatarSurface.iris => VrPbrDefinitions.clearcoat,
        _ => VrPbrDefinitions.standard,
      };
      _materials[surface] = fs.PhysicallyBasedMaterial(definition: definition)
        ..vertexColorWeight = 0
        ..metallicFactor = 0;
    }
    _updateMaterials();
    _plan = VrAvatarPlan.build(appearance);
    _buildBatches();
  }

  final fs.Node root = fs.Node(name: 'vr_avatar')..raycastable = false;
  final fs.Node _sway = fs.Node(name: 'vr_avatar_idle')..raycastable = false;
  final bool animateIdle;
  final _materials = <VrAvatarSurface, fs.PhysicallyBasedMaterial>{};
  final _batches = <(VrAvatarShape, VrAvatarSurface), _AvatarBatch>{};
  final vm.Matrix4 _delta = vm.Matrix4.identity();
  final vm.Matrix4 _headTransformScratch = vm.Matrix4.identity();
  final VrAvatarMotionFrame _motionFrame = VrAvatarMotionFrame();
  fs.Node? _parametricHeadNode;
  VrAvatarPart? _parametricHeadAnchor;
  double _parametricHeadScale = 1.0;
  VrAvatarAppearance _appearance;
  VrAvatarDetail _detail;
  VrAvatarPose? _pose;
  double _voiceLevel = 0.0;
  bool _isSpeaking = false;
  late VrAvatarPlan _plan;
  double _time = 0;
  bool _disposed = false;

  VrAvatarAppearance get appearance => _appearance;
  VrAvatarDetail get detail => _detail;
  VrAvatarPose? get pose => _pose;
  VrAvatarPlan get plan => _plan;
  bool get isDisposed => _disposed;
  int get instanceCount => _plan.partsFor(_detail).length;
  int get triangleCount => _plan.triangleCount(_detail);

  /// Render submission groups. Stereo/shadows may submit each group more than
  /// once; this is not a measured hardware draw-call count.
  int get batchCount => _batches.length;

  /// True when this human near-LOD avatar has mounted the sculpted Anyone3D
  /// [VrParametricHeadMesh] with 5 real-time GPU facial morph targets.
  bool get hasParametricHead => _parametricHeadNode != null;

  static const Set<String> _parametricReplacedPartIds = <String>{
    'head',
    'nose',
    'brow_-1.0',
    'brow_1.0',
    'eye_sclera_-1.0',
    'eye_sclera_1.0',
    'eye_iris_-1.0',
    'eye_iris_1.0',
    'eye_-1.0',
    'eye_1.0',
    'eye_glint_-1.0',
    'eye_glint_1.0',
    'smile_left',
    'smile_right',
    'mouth_lower',
  };

  /// Applies an explicit procedural [pose] (sit, walk, wave, head look, blink,
  /// smile, jawOpen lip-sync) layered with or replacing idle motion.
  void setPose(VrAvatarPose? pose) {
    if (_disposed) return;
    _pose = pose;
    if (root.visible && _detail != VrAvatarDetail.far) {
      _applyMotion(_time);
    }
  }

  /// Drives real-time voice lip-sync (`jawOpen` + subtle brow emphasis) for
  /// proximity voice or TTS without needing to build a full [VrAvatarPose].
  void setSpeaking({double voiceLevel = 0.0, bool isSpeaking = false}) {
    if (_disposed) return;
    _voiceLevel = voiceLevel.clamp(0.0, 1.0);
    _isSpeaking = isSpeaking || _voiceLevel > 0.02;
  }

  void updateAppearance(VrAvatarAppearance appearance) {
    if (_disposed || appearance == _appearance) return;
    final previous = _appearance;
    _appearance = appearance;
    _updateMaterials();
    final shapeChanged =
        appearance.species != previous.species ||
        appearance.pattern != previous.pattern ||
        appearance.cosmeticId != previous.cosmeticId ||
        appearance.hairStyle != previous.hairStyle ||
        appearance.facialHair != previous.facialHair ||
        appearance.eyewear != previous.eyewear ||
        appearance.skinToneArgb != previous.skinToneArgb ||
        appearance.hairColorArgb != previous.hairColorArgb ||
        appearance.eyeColorArgb != previous.eyeColorArgb;
    final proportionsChanged =
        appearance.heightMeters != previous.heightMeters ||
        appearance.headScale != previous.headScale ||
        appearance.featureScale != previous.featureScale ||
        appearance.faceShape != previous.faceShape ||
        appearance.jawWidth != previous.jawWidth ||
        appearance.noseScale != previous.noseScale ||
        appearance.browTilt != previous.browTilt;
    if (!shapeChanged && !proportionsChanged) return;
    _plan = VrAvatarPlan.build(appearance);
    if (shapeChanged) {
      _buildBatches();
    } else {
      // Topology and ordering are stable while editing proportions.
      final groups = _groupParts();
      for (final entry in _batches.entries) {
        final parts = groups[entry.key]!;
        entry.value.parts = parts;
        entry.value.mesh.updateInstanceTransforms((transforms) {
          for (var i = 0; i < transforms.length; i++) {
            transforms[i].setFrom(parts[i].transform);
          }
        }, recomputeWinding: false);
        entry.value.node.markTransformDirty();
      }
    }
  }

  /// Swaps retained instance groups to the cached detail meshes; never called
  /// implicitly every frame. Far LOD drops glints/pattern/frill details only.
  void setDetail(VrAvatarDetail detail) {
    if (_disposed || detail == _detail) return;
    _detail = detail;
    _buildBatches();
  }

  /// Evaluates localized idle motion (breathing, head look, ear/gill/leaf/tail
  /// oscillation, orb hover) and optional [pose] on retained instances while
  /// keeping feet and ground contact shadows planted on the floor.
  void tick(double dt) {
    if (_disposed ||
        (!animateIdle && _pose == null) ||
        !root.visible ||
        _detail == VrAvatarDetail.far ||
        !dt.isFinite ||
        dt <= 0) {
      return;
    }
    _time = (_time + dt) % (math.pi * 20);
    _applyMotion(_time);
  }

  /// Computes the animated instance transform for [part] at [time] (in seconds)
  /// combining optional idle breathing/sway and explicit procedural [pose].
  ///
  /// Pure CPU matrix evaluation; can be tested without an active GPU context.
  static void evaluatePartTransform({
    required VrAvatarPart part,
    required vm.Matrix4 outTransform,
    required double time,
    required double heightMeters,
    bool animateIdle = true,
    VrAvatarPose? pose,
    vm.Matrix4? scratchDelta,
  }) {
    if (part.motion == VrAvatarMotion.ground) {
      outTransform.setFrom(part.transform);
      return;
    }
    final frame = VrAvatarMotionFrame()
      ..prepare(
        time: time,
        heightMeters: heightMeters,
        animateIdle: animateIdle,
        pose: pose,
      );
    frame.transformPart(
      part: part,
      outTransform: outTransform,
      scratchDelta: scratchDelta,
    );
  }

  void _applyMotion(double t) {
    final effectivePose = (animateIdle || _isSpeaking || _voiceLevel > 0.01)
        ? VrAvatarVoiceLipSync.evaluate(
            timeSeconds: t,
            expression: _appearance.expression,
            voiceLevel: _voiceLevel,
            isSpeaking: _isSpeaking,
            seed: _appearance.hashCode,
            basePose: _pose ?? VrAvatarPose.neutral,
          )
        : _pose;
    _motionFrame.prepare(
      time: t,
      heightMeters: _appearance.heightMeters,
      animateIdle: animateIdle,
      pose: effectivePose,
    );
    for (final batch in _batches.values) {
      final parts = batch.parts;
      if (parts.every((p) => p.motion == VrAvatarMotion.ground)) continue;
      batch.mesh.updateInstanceTransforms((transforms) {
        for (var i = 0; i < transforms.length; i++) {
          _motionFrame.transformPart(
            part: parts[i],
            outTransform: transforms[i],
            scratchDelta: _delta,
          );
        }
      }, recomputeWinding: false);
      batch.node.markTransformDirty();
    }
    final pHead = _parametricHeadNode;
    final anchor = _parametricHeadAnchor;
    if (pHead != null && anchor != null) {
      _motionFrame.transformPart(
        part: anchor,
        outTransform: _headTransformScratch,
        scratchDelta: _delta,
      );
      // Extract animated world translation + rotation while preserving uniform
      // sculpted head radius scale (instead of stretching the unit sphere).
      final pos = _headTransformScratch.getTranslation();
      final rot = vm.Quaternion.identity();
      final scale = vm.Vector3.zero();
      _headTransformScratch.decompose(pos, rot, scale);
      pHead.localTransform = vm.Matrix4.compose(
        pos,
        rot,
        vm.Vector3.all(_parametricHeadScale),
      );
      pHead.markTransformDirty();
      if (effectivePose != null) {
        pHead.setMorphWeights(effectivePose.morphWeights);
      }
    }
  }

  /// Detaches the owned subtree. Shared immutable primitives stay available to
  /// other avatars; Scene releases per-instance resources after unmount/GC.
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    root.visible = false;
    root.detach();
    _clearBatches();
    _sway.detach();
    _materials.clear();
  }

  Map<(VrAvatarShape, VrAvatarSurface), List<VrAvatarPart>> _groupParts({
    bool skipParametricFaceParts = false,
  }) {
    final groups = <(VrAvatarShape, VrAvatarSurface), List<VrAvatarPart>>{};
    for (final part in _plan.partsFor(_detail)) {
      if (skipParametricFaceParts &&
          _parametricReplacedPartIds.contains(part.id)) {
        continue;
      }
      groups.putIfAbsent((part.shape, part.surface), () => []).add(part);
    }
    return groups;
  }

  void _buildBatches() {
    _clearBatches();
    _sway.localTransform = vm.Matrix4.identity();
    final useParametricHead =
        _appearance.species == VrAvatarSpecies.human &&
        _detail == VrAvatarDetail.near &&
        fs.Scene.isReadyToRender;
    VrAvatarPart? headAnchor;
    if (useParametricHead) {
      for (final p in _plan.partsFor(_detail)) {
        if (p.id == 'head') {
          headAnchor = p;
          break;
        }
      }
    }
    final mountParametric = useParametricHead && headAnchor != null;
    for (final entry in _groupParts(
      skipParametricFaceParts: mountParametric,
    ).entries) {
      final mesh = fs.InstancedMesh(
        geometry: VrAvatarGeometryCache.geometry(entry.key.$1, _detail),
        material: _materials[entry.key.$2]!,
        // An avatar is a compact group: aggregate culling avoids per-piece
        // frustum tests; each batch still has correct transformed bounds.
        cullInstances: false,
      );
      for (final part in entry.value) {
        mesh.addInstance(part.transform);
      }
      final surface = entry.key.$2;
      final node =
          fs.Node(name: 'vr_avatar_${entry.key.$1.name}_${surface.name}')
            ..raycastable = false
            // Existing scene lights/shadow quality policy own the passes. Small
            // eye/glint/contact-shadow meshes do not cast self-shadow artifacts.
            ..shadowCastingMode =
                surface == VrAvatarSurface.ink ||
                    surface == VrAvatarSurface.pearl ||
                    surface == VrAvatarSurface.iris ||
                    surface == VrAvatarSurface.shadow
                ? fs.ShadowCastingMode.off
                : fs.ShadowCastingMode.on
            ..addComponent(fs.InstancedMeshComponent(mesh));
      _sway.add(node);
      _batches[entry.key] = _AvatarBatch(node, mesh, entry.value);
    }
    if (mountParametric) {
      final headPos = vm.Vector3.zero();
      final headRot = vm.Quaternion.identity();
      final headScale = vm.Vector3.zero();
      headAnchor.transform.decompose(headPos, headRot, headScale);
      // VrParametricHeadMesh radius is 0.125 m (0.25 m diameter); match plan's head height.
      _parametricHeadScale = (headScale.y / 0.25).clamp(0.45, 2.8);
      final headMesh = VrParametricHeadMesh.build(
        appearance: _appearance,
        radiusMeters: 0.125,
      );
      final faceTex = VrAvatarFaceTextureGenerator.buildTexture(_appearance);
      final skinLinear = vrAvatarLinearArgb(_appearance.skinToneArgb);
      final headMat = fs.PhysicallyBasedMaterial(
          definition: VrPbrDefinitions.sheen,
        )
        ..baseColorTexture = faceTex
        ..baseColorFactor = vm.Vector4(1.0, 1.0, 1.0, 1.0)
        ..metallicFactor = 0.0
        ..roughnessFactor = 0.54
        ..sheenColor = vm.Vector4(
          (skinLinear.x * 0.45 + 0.18).clamp(0.0, 1.0),
          (skinLinear.y * 0.36 + 0.12).clamp(0.0, 1.0),
          (skinLinear.z * 0.32 + 0.10).clamp(0.0, 1.0),
          1.0,
        )
        ..sheenRoughness = 0.72
        ..vertexColorWeight = 0.0;
      final pNode = fs.Node(
        name: 'vr_avatar_parametric_head',
        mesh: fs.Mesh(headMesh.toMorphedGeometry(), headMat),
      )
        ..raycastable = false
        ..shadowCastingMode = fs.ShadowCastingMode.on
        ..localTransform = vm.Matrix4.compose(
          headPos,
          headRot,
          vm.Vector3.all(_parametricHeadScale),
        );
      _sway.add(pNode);
      _parametricHeadNode = pNode;
      _parametricHeadAnchor = headAnchor;
    }
    _sway.markTransformDirty();
  }

  void _clearBatches() {
    for (final batch in _batches.values) {
      batch.node.detach();
      batch.mesh.clearInstances();
    }
    _batches.clear();
    _parametricHeadNode?.detach();
    _parametricHeadNode = null;
    _parametricHeadAnchor = null;
  }

  void _updateMaterials() {
    final species = _appearance.species;
    final body = vrAvatarLinearArgb(_appearance.bodyColorArgb);
    final accent = vrAvatarLinearArgb(_appearance.accentColorArgb);
    final deepTint = vm.Vector4(.014, .026, .042, 1);
    final shadeColor = vm.Vector4(
      body.x * .66 + deepTint.x * .34,
      body.y * .66 + deepTint.y * .34,
      body.z * .66 + deepTint.z * .34,
      1,
    );

    final (
      bodyRoughness,
      bodyMetallic,
      shadeRoughness,
      shadeMetallic,
      accentRoughness,
      accentEmissive,
      inkRoughness,
    ) = switch (species) {
      VrAvatarSpecies.robot => (.26, .48, .36, .58, .22, .08, .12),
      VrAvatarSpecies.orb => (.20, .18, .30, .46, .22, .10, .10),
      VrAvatarSpecies.axolotl => (.32, .04, .38, .04, .30, .03, .14),
      VrAvatarSpecies.sprout => (.48, .02, .68, .0, .42, .02, .18),
      VrAvatarSpecies.fox => (.80, .0, .86, .0, .74, .0, .20),
      VrAvatarSpecies.human => (.58, .02, .72, .02, .52, .0, .28),
    };

    _materials[VrAvatarSurface.body]!
      ..baseColorFactor = body
      ..metallicFactor = bodyMetallic
      ..roughnessFactor = species == VrAvatarSpecies.human ? .78 : bodyRoughness
      ..sheenColor = species == VrAvatarSpecies.human
          ? vm.Vector4(
              (body.x * 0.55 + 0.16).clamp(0.0, 1.0),
              (body.y * 0.55 + 0.16).clamp(0.0, 1.0),
              (body.z * 0.55 + 0.18).clamp(0.0, 1.0),
              1.0,
            )
          : vm.Vector4.zero()
      ..sheenRoughness = 0.68
      ..emissiveFactor = species == VrAvatarSpecies.orb
          ? vm.Vector4(body.x * .04, body.y * .04, body.z * .04, 1)
          : vm.Vector4(0, 0, 0, 1);

    _materials[VrAvatarSurface.shade]!
      ..baseColorFactor = shadeColor
      ..metallicFactor = shadeMetallic
      ..roughnessFactor = shadeRoughness
      ..emissiveFactor = vm.Vector4(0, 0, 0, 1);

    _materials[VrAvatarSurface.accent]!
      ..baseColorFactor = accent
      ..metallicFactor = species == VrAvatarSpecies.robot ? .14 : 0
      ..roughnessFactor = accentRoughness
      ..emissiveFactor = vm.Vector4(
        accent.x * accentEmissive,
        accent.y * accentEmissive,
        accent.z * accentEmissive,
        1,
      );

    _materials[VrAvatarSurface.ink]!
      ..baseColorFactor = vm.Vector4(.009, .016, .028, 1)
      ..metallicFactor =
          species == VrAvatarSpecies.robot || species == VrAvatarSpecies.orb
          ? .18
          : .04
      ..roughnessFactor = inkRoughness
      ..emissiveFactor = vm.Vector4(0, 0, 0, 1);

    _materials[VrAvatarSurface.pearl]!
      ..baseColorFactor = vm.Vector4(.93, .95, .93, 1)
      ..metallicFactor = 0
      ..roughnessFactor = .44
      ..emissiveFactor = vm.Vector4(.02, .02, .02, 1);

    // Ground contact shadow pool on the pedestal surface.
    _materials[VrAvatarSurface.shadow]!
      ..baseColorFactor = vm.Vector4(.018, .028, .034, 1)
      ..metallicFactor = 0
      ..roughnessFactor = 1.0
      ..emissiveFactor = vm.Vector4(0, 0, 0, 1)
      ..depthLayer = 3;

    // Distinct facial skin, hair, and glossy iris surfaces for human personality.
    final skinColor = vrAvatarLinearArgb(_appearance.skinToneArgb);
    _materials[VrAvatarSurface.skin]!
      ..baseColorFactor = skinColor
      ..metallicFactor = 0
      ..roughnessFactor = .56
      ..sheenColor = vm.Vector4(
        (skinColor.x * 0.42 + 0.15).clamp(0.0, 1.0),
        (skinColor.y * 0.34 + 0.10).clamp(0.0, 1.0),
        (skinColor.z * 0.30 + 0.08).clamp(0.0, 1.0),
        1.0,
      )
      ..sheenRoughness = .74
      ..emissiveFactor = vm.Vector4(0, 0, 0, 1);

    final hairColor = vrAvatarLinearArgb(_appearance.hairColorArgb);
    _materials[VrAvatarSurface.hair]!
      ..baseColorFactor = hairColor
      ..metallicFactor = .06
      ..roughnessFactor = .38
      ..clearcoat = .28
      ..clearcoatRoughness = .42
      ..emissiveFactor = vm.Vector4(0, 0, 0, 1);

    final irisColor = vrAvatarLinearArgb(_appearance.eyeColorArgb);
    _materials[VrAvatarSurface.iris]!
      ..baseColorFactor = irisColor
      ..metallicFactor = .05
      ..roughnessFactor = .10
      ..clearcoat = .85
      ..clearcoatRoughness = .08
      ..emissiveFactor = vm.Vector4(
        irisColor.x * .06,
        irisColor.y * .06,
        irisColor.z * .06,
        1,
      );
  }
}

class _AvatarBatch {
  _AvatarBatch(this.node, this.mesh, this.parts);
  final fs.Node node;
  final fs.InstancedMesh mesh;
  List<VrAvatarPart> parts;
}

class VrAvatarGeometryCache {
  static final _geometries = <(VrAvatarShape, VrAvatarDetail), fs.Geometry>{};

  static fs.Geometry geometry(VrAvatarShape shape, VrAvatarDetail detail) =>
      _geometries.putIfAbsent((shape, detail), () {
        final data = buildVrAvatarMeshData(shape, detail);
        return fs.MeshGeometry.fromArrays(
          positions: data.positions,
          normals: data.normals,
          texCoords: data.texCoords,
          tangents: VrMeshTangents.compute(
            positions: data.positions,
            normals: data.normals,
            texCoords: data.texCoords,
            indices: data.indices,
          ),
          indices: data.indices,
          retainCpuData: false,
        );
      });
}

vm.Vector4 vrAvatarLinearArgb(int argb) {
  double channel(int shift) {
    final srgb = ((argb >> shift) & 255) / 255;
    return srgb <= .04045
        ? srgb / 12.92
        : math.pow((srgb + .055) / 1.055, 2.4).toDouble();
  }

  return vm.Vector4(channel(16), channel(8), channel(0), 1);
}
