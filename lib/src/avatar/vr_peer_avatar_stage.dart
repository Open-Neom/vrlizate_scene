import 'dart:math' as math;

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter_scene/scene.dart' as fs;
import 'package:vector_math/vector_math.dart' as vm;
import 'package:vrlizate_avatar/vrlizate_avatar.dart';

import '../vr_pbr_definitions.dart';
import 'vr_avatar_geometry.dart';
import 'vr_avatar_motion_frame.dart';
import 'vr_avatar_node.dart';
import 'vr_avatar_plan.dart';

/// Lightweight pose/motion packet for a remote multiplayer user or local NPC.
///
/// Designed for `10–20 Hz` network or AI updates while [VrPeerAvatarStage]
/// interpolates and dead-reckons visuals smoothly at `60–120 Hz` without GC
/// allocations or per-avatar draw-call proliferation.
class VrPeerAvatarSnapshot {
  const VrPeerAvatarSnapshot({
    required this.peerId,
    required this.appearance,
    required this.x,
    this.y = 0.0,
    required this.z,
    required this.yaw,
    this.vx = 0.0,
    this.vz = 0.0,
    this.pose,
    this.lookAtTarget,
    this.sequence,
    this.timestampSeconds = 0.0,
  });

  final String peerId;
  final VrAvatarAppearance appearance;
  final double x;
  final double y;
  final double z;
  final double yaw;
  final double vx;
  final double vz;
  final VrAvatarPose? pose;

  /// Optional explicit world-space gaze target (e.g. a conversing partner's
  /// head). When omitted, nearby articulated peers naturally glance toward the
  /// player's `eyePosition` within an anatomical forward vision cone.
  final vm.Vector3? lookAtTarget;

  /// Optional uint16/int packet sequence. Older out-of-order packets are ignored.
  final int? sequence;
  final double timestampSeconds;
}

/// Local wardrobe and silhouette for an NPC. The original network snapshot
/// remains authoritative for identity, height and motion.
typedef VrPeerAvatarLook = ({VrAvatarAppearance appearance, bool blockBody});

/// Shared, zero-GC instanced crowd & multiplayer peer avatar stage.
///
/// Instead of creating `8–15` separate `InstancedMesh`es and `6` materials *per
/// avatar* (which generates `300+` stereo draw calls for 12 avatars), this stage
/// batches **all remote users and NPCs** into **at most 3 shared `InstancedMesh`
/// draw calls total** (`round`, `softBox`, `petal`) using per-instance linear
/// RGBA colors, view-frustum + distance culling, dead-reckoning interpolation,
/// and tiered limb articulation.
class VrPeerAvatarStage {
  VrPeerAvatarStage({
    this.maxPeers = 32,
    this.maxVisibleDistance = 27.0,
    this.articulateDistance = 14.5,
    this.maxArticulatedPeers = 8,
    this.maxExtrapolationSeconds = 0.22,
    this.smoothingRate = 11.5,
    this.poseSmoothingRate = 10.5,
    this.enableHeadLookAt = true,
    this.lookAtDistance = 7.2,
    this.lookAtSmoothingRate = 6.5,
    this.minPeerSeparationMeters = 0.96,
    this.minViewerSeparationMeters = 0.85,
    this.meshDetail = VrAvatarDetail.near,
  }) : assert(maxPeers >= 1 && maxPeers <= 128);

  /// `flutter_scene` combines per-instance `instance_color` with vertex color
  /// via `mix(vec4(1), v_color, vertex_color_weight)`. Keeping this at `1.0`
  /// ensures every batched NPC/peer part renders its true PBR linear color
  /// instead of solid white.
  static const double sharedMaterialVertexColorWeight = 1.0;

  /// Anatomical head-turn comfort bounds for social Look-At IK.
  static const double maxLookAtYawRadians = 0.62; // ~35.5°
  static const double maxLookAtUpPitchRadians = 0.34; // ~19.5° upward
  static const double maxLookAtDownPitchRadians = 0.30; // ~17.2° downward
  static const double lookAtVisionHalfConeRadians = 1.26; // ~72° each side

  final int maxPeers;
  final double maxVisibleDistance;
  final double articulateDistance;
  final int maxArticulatedPeers;
  final double maxExtrapolationSeconds;
  final double smoothingRate;
  final double poseSmoothingRate;
  final bool enableHeadLookAt;
  final double lookAtDistance;
  final double lookAtSmoothingRate;

  /// Minimum horizontal center-to-center distance (meters) preserved between
  /// any two peers (NPCs and/or remote user avatars) so bodies never overlap
  /// or visually merge together.
  final double minPeerSeparationMeters;

  /// Minimum horizontal clearance (meters) kept between any peer avatar and
  /// the local viewer's eye position so avatars do not clip into the user.
  final double minViewerSeparationMeters;
  final VrAvatarDetail meshDetail;

  final fs.Node root = fs.Node(name: 'vr_peer_avatar_stage')
    ..raycastable = false
    ..shadowCastingMode = fs.ShadowCastingMode.off;

  final Map<String, _PeerRecord> _peers = {};
  final List<_PeerRecord> _peerList = [];
  final List<_PeerRecord> _articulationCandidates = [];
  final Map<VrAvatarShape, _ShapeBatch> _shapeBatches = {};

  // Reusable zero-GC scratch buffers for the per-frame render loop.
  final VrAvatarMotionFrame _motionScratch = VrAvatarMotionFrame();
  final vm.Matrix4 _deltaScratch = vm.Matrix4.identity();
  final vm.Matrix4 _rootScratch = vm.Matrix4.identity();
  static final vm.Matrix4 _hiddenMatrix = vm.Matrix4.zero();

  bool _gpuMounted = false;
  bool _shadowsEnabled = false;
  bool _slotsDirty = false;
  bool _disposed = false;
  double _clock = 0.0;
  int _visiblePeerCount = 0;
  int _articulatedPeerCount = 0;

  int get peerCount => _peerList.length;
  int get visiblePeerCount => _visiblePeerCount;
  int get articulatedPeerCount => _articulatedPeerCount;
  bool get isGpuMounted => _gpuMounted;

  /// Total GPU render batches across all peers (`<= 3`, regardless of crowd size).
  int get batchCount => _shapeBatches.length;

  /// The local visual override, if any. Never included in network snapshots.
  VrPeerAvatarLook? localLookFor(String peerId) => _peers[peerId]?.localLook;

  /// Restyles one local avatar without resetting gaze, stride, interpolation
  /// or packet ordering. A group of edits causes one slot upload next tick.
  void setLocalLook(String peerId, VrPeerAvatarLook? look) {
    final peer = _peers[peerId];
    if (_disposed || peer == null || peer.localLook == look) return;
    peer.updateAppearance(peer.appearance, look);
    _slotsDirty = true;
  }

  /// Commit a group of visual edits before the next paint, even when a
  /// settings panel pauses the simulation. Keep animated limbs in pose.
  void commitLocalLooks() {
    if (!_gpuMounted || !_slotsDirty || _disposed) return;
    for (final peer in _peerList) {
      if (peer.poseDirty && peer.wasArticulated) {
        _evaluateLocalLimbs(peer, _clock + peer.phaseOffset);
      }
    }
    _rebuildInstanceSlots();
  }

  @visibleForTesting
  ({VrAvatarShape shape, vm.Vector4 color})? debugPart(String peerId, String id) {
    final peer = _peers[peerId];
    if (peer == null) return null;
    for (final slot in peer.slots) {
      if (slot.part.id == id) return (shape: slot.shape, color: slot.color.clone());
    }
    return null;
  }

  /// Returns the current smoothly interpolated world position of [peerId].
  vm.Vector3? interpolatedPosition(String peerId) {
    final rec = _peers[peerId];
    if (rec == null) return null;
    return vm.Vector3(rec.renderX, rec.renderY, rec.renderZ);
  }

  /// Returns the current smoothly interpolated yaw (radians) of [peerId].
  double? interpolatedYaw(String peerId) => _peers[peerId]?.renderYaw;

  /// Whether [peerId] received full limb articulation on the most recent tick.
  bool isPeerArticulated(String peerId) =>
      _peers[peerId]?.wasArticulated ?? false;

  /// Current smoothly damped social Look-At head yaw (radians) for [peerId].
  double? peerLookAtYaw(String peerId) => _peers[peerId]?.lookAtYaw;

  /// Current smoothly damped social Look-At head pitch (radians) for [peerId].
  /// Negative values tilt the head upward (`+Y`), positive values downward.
  double? peerLookAtPitch(String peerId) => _peers[peerId]?.lookAtPitch;

  /// Current smoothed horizontal speed (m/s) used for automatic remote gait.
  double? peerSmoothedSpeed(String peerId) => _peers[peerId]?.smoothedSpeed;

  /// Current bipedal walk-cycle phase (radians) for [peerId].
  double? peerWalkPhase(String peerId) => _peers[peerId]?.walkPhase;

  /// Enables or disables real directional shadow casting for all batched
  /// peers/NPCs (enabled on `high`/`ultra` tiers so avatars cast grounded
  /// shadows on the architectural floor).
  void setShadowsEnabled(bool enabled) {
    if (_shadowsEnabled == enabled) return;
    _shadowsEnabled = enabled;
    final mode = enabled
        ? fs.ShadowCastingMode.on
        : fs.ShadowCastingMode.off;
    root.shadowCastingMode = mode;
    for (final batch in _shapeBatches.values) {
      batch.node.shadowCastingMode = mode;
    }
  }

  /// Mounts the 3 shared `InstancedMesh` batches onto [parent] when Flutter GPU
  /// (`Scene.isReadyToRender`) is available.
  void mountGpu(fs.Node parent) {
    if (_disposed || _gpuMounted || !fs.Scene.isReadyToRender) return;
    _gpuMounted = true;
    final shadowMode = _shadowsEnabled
        ? fs.ShadowCastingMode.on
        : fs.ShadowCastingMode.off;
    root.shadowCastingMode = shadowMode;
    for (final shape in VrAvatarShape.values) {
      // Tune PBR response per geometric primitive family while keeping <= 3
      // instanced batches total:
      // - round: soft velvety matte-satin for skin, organic forms & textiles
      // - softBox: crisp architectural satin-metal for robot plating & trim
      // - petal: luminous refined finish for crests, foliage & emblems
      final (roughness, metallic) = switch (shape) {
        VrAvatarShape.round => (0.58, 0.02),
        VrAvatarShape.softBox => (0.34, 0.28),
        VrAvatarShape.petal => (0.28, 0.36),
      };
      final material = fs.PhysicallyBasedMaterial(
          definition: shape == VrAvatarShape.round
              ? VrPbrDefinitions.sheen
              : VrPbrDefinitions.standard,
        )
        ..baseColorFactor = vm.Vector4(1, 1, 1, 1)
        ..vertexColorWeight = sharedMaterialVertexColorWeight
        ..roughnessFactor = roughness
        ..metallicFactor = metallic
        ..sheenColor = shape == VrAvatarShape.round
            ? vm.Vector4(0.28, 0.24, 0.22, 1.0)
            : vm.Vector4.zero()
        ..sheenRoughness = 0.68;
      final mesh = fs.InstancedMesh(
        geometry: VrAvatarGeometryCache.geometry(shape, meshDetail),
        material: material,
        cullInstances: false,
      );
      final node = fs.Node(name: 'vr_peer_batch_${shape.name}')
        ..raycastable = false
        ..shadowCastingMode = shadowMode
        ..addComponent(fs.InstancedMeshComponent(mesh));
      root.add(node);
      _shapeBatches[shape] = _ShapeBatch(node: node, mesh: mesh);
    }
    parent.add(root);
    _rebuildInstanceSlots();
  }

  /// Inserts or updates a remote multiplayer user or local NPC state snapshot.
  ///
  /// Returns `true` if accepted, or `false` if rejected (capacity full or stale
  /// sequence number).
  bool upsertPeer(
    VrPeerAvatarSnapshot snapshot, {
    VrPeerAvatarLook? localLook,
  }) {
    if (_disposed) return false;
    final existing = _peers[snapshot.peerId];
    if (existing != null) {
      if (snapshot.sequence != null &&
          existing.lastSequence != null &&
          !_isNewerSequence(snapshot.sequence!, existing.lastSequence!)) {
        return false;
      }
      existing.lastSequence = snapshot.sequence ?? existing.lastSequence;
      final appearanceChanged = existing.appearance != snapshot.appearance ||
          existing.localLook != localLook;
      if (appearanceChanged) {
        existing.updateAppearance(snapshot.appearance, localLook);
        _slotsDirty = true;
      }
      final teleported =
          _distSq(existing.renderX, existing.renderZ, snapshot.x, snapshot.z) >
          36.0;
      existing.targetX = snapshot.x;
      existing.targetY = snapshot.y;
      existing.targetZ = snapshot.z;
      existing.targetYaw = snapshot.yaw;
      existing.vx = snapshot.vx;
      existing.vz = snapshot.vz;
      existing.pose = snapshot.pose;
      existing.setExplicitLookAt(snapshot.lookAtTarget);
      existing.ageSinceSnapshot = 0.0;
      existing.poseDirty = true;
      if (teleported) {
        existing.renderX = snapshot.x;
        existing.renderY = snapshot.y;
        existing.renderZ = snapshot.z;
        existing.renderYaw = snapshot.yaw;
      }
      return true;
    }

    if (_peerList.length >= maxPeers) return false;
    final record = _PeerRecord(
      peerId: snapshot.peerId,
      appearance: snapshot.appearance,
      localLook: localLook,
      detail: meshDetail,
      x: snapshot.x,
      y: snapshot.y,
      z: snapshot.z,
      yaw: snapshot.yaw,
      vx: snapshot.vx,
      vz: snapshot.vz,
      pose: snapshot.pose,
      lookAtTarget: snapshot.lookAtTarget,
      lastSequence: snapshot.sequence,
      phaseOffset: (_peerList.length * 0.83) % (math.pi * 2),
    );
    _peers[snapshot.peerId] = record;
    _peerList.add(record);
    _slotsDirty = true;
    return true;
  }

  /// Fast zero-allocation mutable update path for local NPCs already registered
  /// in the stage (avoids even allocating a [VrPeerAvatarSnapshot] struct).
  void updatePeerMotion(
    String peerId, {
    required double x,
    double y = 0.0,
    required double z,
    required double yaw,
    double vx = 0.0,
    double vz = 0.0,
    VrAvatarPose? pose,
    vm.Vector3? lookAtTarget,
  }) {
    final rec = _peers[peerId];
    if (rec == null || _disposed) return;
    rec.targetX = x;
    rec.targetY = y;
    rec.targetZ = z;
    rec.targetYaw = yaw;
    rec.vx = vx;
    rec.vz = vz;
    rec.pose = pose;
    rec.setExplicitLookAt(lookAtTarget);
    rec.ageSinceSnapshot = 0.0;
    rec.poseDirty = true;
  }

  bool removePeer(String peerId) {
    final removed = _peers.remove(peerId);
    if (removed == null) return false;
    _peerList.remove(removed);
    _slotsDirty = true;
    return true;
  }

  void clear() {
    if (_peerList.isEmpty) return;
    _peers.clear();
    _peerList.clear();
    _articulationCandidates.clear();
    _slotsDirty = true;
  }

  /// Advances smooth dead-reckoned interpolation at `60–120 Hz`, applies stereo
  /// frustum + distance culling, and submits at most 1 buffer update per shape.
  void tick(
    double dt, {
    vm.Vector3? eyePosition,
    vm.Vector3? viewerForward,
  }) {
    if (_disposed || !dt.isFinite || dt <= 0) return;
    final clampedDt = dt.clamp(0.0, 0.1);
    _clock = (_clock + clampedDt) % (math.pi * 40);

    if (_gpuMounted && _slotsDirty) {
      _rebuildInstanceSlots();
    }

    final alpha = 1.0 - math.exp(-smoothingRate * clampedDt);
    final maxDistSq = maxVisibleDistance * maxVisibleDistance;
    final artDistSq = articulateDistance * articulateDistance;

    double fwdX = 0.0;
    double fwdZ = 0.0;
    var hasForward = false;
    if (viewerForward != null) {
      final len = math.sqrt(
        viewerForward.x * viewerForward.x + viewerForward.z * viewerForward.z,
      );
      if (len > 1e-4) {
        fwdX = viewerForward.x / len;
        fwdZ = viewerForward.z / len;
        hasForward = true;
      }
    }

    var visibleCount = 0;
    var articulatedCount = 0;
    _articulationCandidates.clear();

    // 1. Advance smooth kinematics & classify visibility/distance for all peers.
    for (var i = 0; i < _peerList.length; i++) {
      final p = _peerList[i];
      p.ageSinceSnapshot += clampedDt;
      final extrap = math.min(p.ageSinceSnapshot, maxExtrapolationSeconds);
      final predX = p.targetX + p.vx * extrap;
      final predZ = p.targetZ + p.vz * extrap;

      final prevX = p.renderX;
      final prevY = p.renderY;
      final prevZ = p.renderZ;
      final prevYaw = p.renderYaw;

      p.renderX += (predX - p.renderX) * alpha;
      p.renderY += (p.targetY - p.renderY) * alpha;
      p.renderZ += (predZ - p.renderZ) * alpha;
      p.renderYaw = _lerpAngle(p.renderYaw, p.targetYaw, alpha);

      final dxMoved = p.renderX - prevX;
      final dzMoved = p.renderZ - prevZ;
      final rootSpeed = clampedDt > 1e-5
          ? math.sqrt(dxMoved * dxMoved + dzMoved * dzMoved) / clampedDt
          : 0.0;
      final snapSpeed = math.sqrt(p.vx * p.vx + p.vz * p.vz);
      final targetSpeed = math.min(6.0, math.max(rootSpeed, snapSpeed));
      final speedAlpha = 1.0 - math.exp(-9.0 * clampedDt);
      p.smoothedSpeed += (targetSpeed - p.smoothedSpeed) * speedAlpha;
      if (p.smoothedSpeed < 0.02) p.smoothedSpeed = 0.0;
      if (p.smoothedSpeed > 0.08) {
        p.walkPhase =
            (p.walkPhase + p.smoothedSpeed * 3.3 * clampedDt) % (math.pi * 200);
      }

      p.movedRootThisFrame =
          dxMoved.abs() > 4e-4 ||
          (p.renderY - prevY).abs() > 4e-4 ||
          dzMoved.abs() > 4e-4 ||
          _angleDiff(p.renderYaw, prevYaw).abs() > 8e-4;
    }

    // 1a. Enforce hard personal-space anti-overlap separation across ALL peers
    // (NPC <-> NPC, NPC <-> remote users, remote user <-> remote user, and
    // peer <-> local viewer) BEFORE visibility classification & GPU upload so
    // two avatars can never visually overlap or blend together.
    _resolvePeerSeparation(eyePosition);

    // 1b. Classify visibility and distance using separated render positions.
    for (var i = 0; i < _peerList.length; i++) {
      final p = _peerList[i];
      var visible = true;
      var distSq = 0.0;
      if (eyePosition != null) {
        final dx = p.renderX - eyePosition.x;
        final dz = p.renderZ - eyePosition.z;
        distSq = dx * dx + dz * dz;
        if (distSq > maxDistSq) {
          visible = false;
        } else if (hasForward && distSq > 3.2 * 3.2) {
          final invDist = 1.0 / math.sqrt(distSq);
          final dot = (dx * invDist) * fwdX + (dz * invDist) * fwdZ;
          // Wide ~205° stereo safety cone (-0.22) so head turns never pop edges.
          if (dot < -0.22) {
            visible = false;
          }
        }
      }

      p.currentlyVisible = visible;
      p.currentDistSq = distSq;
      p.shouldArticulateThisFrame = false;
      if (!visible) {
        if (!p.wasCulled) {
          p.needsGpuWrite = true;
          p.wasCulled = true;
        } else {
          p.needsGpuWrite = false;
        }
        continue;
      }

      visibleCount++;
      if (distSq <= artDistSq) {
        _articulationCandidates.add(p);
      }
    }

    // 1b. Prioritize the closest visible peers for limb articulation (zero-GC
    // in-place insertion sort) so distant NPCs never steal slots from nearby
    // visitors standing right in front of the player.
    for (var i = 1; i < _articulationCandidates.length; i++) {
      final key = _articulationCandidates[i];
      var j = i - 1;
      while (j >= 0 &&
          _articulationCandidates[j].currentDistSq > key.currentDistSq) {
        _articulationCandidates[j + 1] = _articulationCandidates[j];
        j--;
      }
      _articulationCandidates[j + 1] = key;
    }
    final budget = math.min(maxArticulatedPeers, _articulationCandidates.length);
    for (var i = 0; i < budget; i++) {
      _articulationCandidates[i].shouldArticulateThisFrame = true;
    }
    articulatedCount = budget;

    // 1c. Apply smooth damped limb articulation (30 Hz), social Look-At Head
    // IK, automatic velocity-driven remote stride, or rigid rest LOD.
    for (var i = 0; i < _peerList.length; i++) {
      final p = _peerList[i];
      if (!p.currentlyVisible) continue;
      final shouldArticulate = p.shouldArticulateThisFrame;
      if (shouldArticulate) {
        p.limbAccum += clampedDt;
        if (p.limbAccum >= (1.0 / 30.0) || p.poseDirty || p.wasCulled) {
          final limbDt = math.max(p.limbAccum, clampedDt);
          p.limbAccum = 0.0;
          p.poseDirty = false;
          _updateHeadLookAt(p, limbDt, eyePosition);
          final poseAlpha = 1.0 - math.exp(-poseSmoothingRate * limbDt);
          p.smoothedPose = VrAvatarPose.lerp(
            p.smoothedPose,
            _resolveDesiredPose(p),
            poseAlpha,
          );
          _evaluateLocalLimbs(p, _clock + p.phaseOffset);
          p.needsGpuWrite = true;
        } else {
          p.needsGpuWrite = p.movedRootThisFrame;
        }
      } else {
        if (p.wasArticulated) {
          p.lookAtYaw = 0.0;
          p.lookAtPitch = 0.0;
          p.resetLocalToRest();
          p.wasArticulated = false;
          p.needsGpuWrite = true;
        } else {
          p.needsGpuWrite = p.movedRootThisFrame || p.wasCulled;
        }
      }
      p.wasCulled = false;
      p.wasArticulated = shouldArticulate;
    }

    _visiblePeerCount = visibleCount;
    _articulatedPeerCount = articulatedCount;

    if (!_gpuMounted) return;

    // 2. Mark which shape batches have at least one dirty peer, then upload in
    // a single `updateInstanceTransforms` call per shape (<= 3 total!).
    for (final shapeBatch in _shapeBatches.values) {
      shapeBatch.dirtyThisFrame = false;
    }
    for (var i = 0; i < _peerList.length; i++) {
      final p = _peerList[i];
      if (!p.needsGpuWrite) continue;
      for (var s = 0; s < p.slots.length; s++) {
        _shapeBatches[p.slots[s].shape]?.dirtyThisFrame = true;
      }
    }

    for (final entry in _shapeBatches.entries) {
      final shape = entry.key;
      final batch = entry.value;
      if (!batch.dirtyThisFrame) continue;
      batch.mesh.updateInstanceTransforms((transforms) {
        for (var i = 0; i < _peerList.length; i++) {
          final p = _peerList[i];
          if (!p.needsGpuWrite) continue;
          if (!p.currentlyVisible) {
            for (var s = 0; s < p.slots.length; s++) {
              final slot = p.slots[s];
              if (slot.shape == shape) {
                transforms[slot.instanceIndex].setFrom(_hiddenMatrix);
              }
            }
            continue;
          }
          _setRootMatrix(_rootScratch, p.renderX, p.renderY, p.renderZ, p.renderYaw);
          for (var s = 0; s < p.slots.length; s++) {
            final slot = p.slots[s];
            if (slot.shape != shape) continue;
            final out = transforms[slot.instanceIndex];
            out.setFrom(_rootScratch);
            out.multiply(slot.localMatrix);
          }
        }
      }, recomputeWinding: false);
      batch.node.markTransformDirty();
    }
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    root.visible = false;
    for (final batch in _shapeBatches.values) {
      batch.mesh.clearInstances();
      batch.node.detach();
    }
    _shapeBatches.clear();
    _peers.clear();
    _peerList.clear();
    _articulationCandidates.clear();
    root.detach();
  }

  /// Enforces horizontal personal-space separation across all peers (both NPCs
  /// and remote multiplayer user avatars) and keeps peers clear of the local
  /// viewer so bodies never overlap or visually merge.
  void _resolvePeerSeparation(vm.Vector3? eyePosition) {
    final count = _peerList.length;
    if (count == 0) return;

    final minPeer = minPeerSeparationMeters;
    final minPeerSq = minPeer * minPeer;
    if (minPeer > 0.0 && count >= 2) {
      const maxPasses = 8;
      for (var pass = 0; pass < maxPasses; pass++) {
        var anyOverlap = false;
        for (var i = 0; i < count - 1; i++) {
          final a = _peerList[i];
          for (var j = i + 1; j < count; j++) {
            final b = _peerList[j];
            // Skip avatars on different vertical floors/balconies.
            if ((a.renderY - b.renderY).abs() >= 1.65) continue;
            final dx = b.renderX - a.renderX;
            final dz = b.renderZ - a.renderZ;
            final distSq = dx * dx + dz * dz;
            if (distSq >= minPeerSq) continue;

            anyOverlap = true;
            double nx;
            double nz;
            double dist;
            if (distSq < 1e-8) {
              // Deterministic golden-angle tie-breaker when two avatars share
              // exact coordinates so they part smoothly without jitter.
              final angle =
                  (i * 2.399963229728653 + j * 1.1731) % (math.pi * 2);
              nx = math.cos(angle);
              nz = math.sin(angle);
              dist = 0.0;
            } else {
              dist = math.sqrt(distSq);
              nx = dx / dist;
              nz = dz / dist;
            }
            final push = (minPeer - dist) * 0.5 + 0.002;
            a.renderX -= nx * push;
            a.renderZ -= nz * push;
            b.renderX += nx * push;
            b.renderZ += nz * push;
            a.movedRootThisFrame = true;
            b.movedRootThisFrame = true;
          }
        }
        if (!anyOverlap) break;
      }
    }

    final minViewer = minViewerSeparationMeters;
    if (eyePosition != null && minViewer > 0.0) {
      final minViewerSq = minViewer * minViewer;
      final viewerFloorY = eyePosition.y - 1.55;
      for (var i = 0; i < count; i++) {
        final p = _peerList[i];
        if ((p.renderY - viewerFloorY).abs() >= 1.8) continue;
        final dx = p.renderX - eyePosition.x;
        final dz = p.renderZ - eyePosition.z;
        final distSq = dx * dx + dz * dz;
        if (distSq >= minViewerSq) continue;

        double nx;
        double nz;
        if (distSq < 1e-8) {
          final angle = (i * 2.399963229728653) % (math.pi * 2);
          nx = math.cos(angle);
          nz = math.sin(angle);
        } else {
          final dist = math.sqrt(distSq);
          nx = dx / dist;
          nz = dz / dist;
        }
        final targetDist = minViewer + 0.002;
        p.renderX = eyePosition.x + nx * targetDist;
        p.renderZ = eyePosition.z + nz * targetDist;
        p.movedRootThisFrame = true;
      }
    }
  }

  VrAvatarPose _resolveDesiredPose(_PeerRecord peer) {
    final supplied = peer.pose;
    if (supplied != null) {
      final hasAuthoredLegs =
          supplied.leftLegSwing.abs() > 1e-4 ||
          supplied.rightLegSwing.abs() > 1e-4;
      if (hasAuthoredLegs || supplied.sit > 0.2 || peer.smoothedSpeed <= 0.14) {
        return supplied;
      }
    }
    if (peer.smoothedSpeed > 0.14) {
      final amplitude = (peer.smoothedSpeed / 1.45).clamp(0.18, 0.82);
      return VrAvatarPose.walk(peer.walkPhase, amplitude: amplitude);
    }
    return VrAvatarPose.neutral;
  }

  void _updateHeadLookAt(
    _PeerRecord peer,
    double dt,
    vm.Vector3? viewerEye,
  ) {
    var desiredYaw = 0.0;
    var desiredPitch = 0.0;
    if (enableHeadLookAt) {
      final hasExplicit = peer.hasExplicitLookAt;
      final tx = hasExplicit ? peer.explicitLookAtX : viewerEye?.x;
      final ty = hasExplicit ? peer.explicitLookAtY : viewerEye?.y;
      final tz = hasExplicit ? peer.explicitLookAtZ : viewerEye?.z;
      if (tx != null && ty != null && tz != null) {
        final dx = tx - peer.renderX;
        final dz = tz - peer.renderZ;
        final horizDistSq = dx * dx + dz * dz;
        final maxDist = hasExplicit ? lookAtDistance * 1.5 : lookAtDistance;
        if (horizDistSq > 0.09 && horizDistSq <= maxDist * maxDist) {
          final targetWorldYaw = math.atan2(dx, dz);
          final relYaw = _angleDiff(peer.renderYaw, targetWorldYaw);
          if (relYaw.abs() <= lookAtVisionHalfConeRadians) {
            final horizDist = math.sqrt(horizDistSq);
            // Smooth falloff near the periphery of the natural vision cone so
            // gaze disengages gently instead of snapping back to center.
            final edgeT =
                ((lookAtVisionHalfConeRadians - relYaw.abs()) / 0.35).clamp(
                  0.0,
                  1.0,
                );
            final weight = edgeT * edgeT * (3.0 - 2.0 * edgeT);
            desiredYaw =
                relYaw.clamp(-maxLookAtYawRadians, maxLookAtYawRadians) *
                weight;
            final avatarEyeY = peer.renderY + peer.appearance.heightMeters * 0.86;
            final dy = ty - avatarEyeY;
            // Local +Z faces forward, so Matrix4.rotateX(phi) yields
            // y' = -sin(phi): negative pitch looks UP (+Y), positive DOWN (-Y).
            final rawPitch = -math.atan2(dy, horizDist);
            desiredPitch =
                rawPitch.clamp(
                  -maxLookAtUpPitchRadians,
                  maxLookAtDownPitchRadians,
                ) *
                weight;
          }
        }
      }
    }
    final alpha = 1.0 - math.exp(-lookAtSmoothingRate * dt);
    peer.lookAtYaw += (desiredYaw - peer.lookAtYaw) * alpha;
    peer.lookAtPitch += (desiredPitch - peer.lookAtPitch) * alpha;
    if (peer.lookAtYaw.abs() < 1e-4 && desiredYaw == 0.0) peer.lookAtYaw = 0.0;
    if (peer.lookAtPitch.abs() < 1e-4 && desiredPitch == 0.0) {
      peer.lookAtPitch = 0.0;
    }
  }

  static double _organicBlinkScaleY(double t, double phaseOffset) {
    final period = 3.1 + ((phaseOffset * 1.37) % 1.9);
    final localT = (t + phaseOffset * 2.3) % period;
    const blinkDuration = 0.13;
    if (localT >= blinkDuration) return 1.0;
    final phase = localT / blinkDuration;
    final closed = math.sin(phase * math.pi);
    return (1.0 - closed * 0.88).clamp(0.12, 1.0);
  }

  void _evaluateLocalLimbs(_PeerRecord peer, double t) {
    _motionScratch.prepare(
      time: t,
      heightMeters: peer.appearance.heightMeters,
      animateIdle: true,
      pose: peer.smoothedPose,
      extraHeadYaw: peer.lookAtYaw,
      extraHeadPitch: peer.lookAtPitch,
      extraBodyYaw: peer.lookAtYaw * 0.24,
      overrideEyeScaleY: _organicBlinkScaleY(t, peer.phaseOffset),
    );
    for (var i = 0; i < peer.slots.length; i++) {
      final slot = peer.slots[i];
      _motionScratch.transformPart(
        part: slot.part,
        outTransform: slot.localMatrix,
        scratchDelta: _deltaScratch,
      );
    }
  }

  void _rebuildInstanceSlots() {
    _slotsDirty = false;
    if (!_gpuMounted) return;
    for (final batch in _shapeBatches.values) {
      batch.mesh.clearInstances();
    }
    for (var i = 0; i < _peerList.length; i++) {
      final p = _peerList[i];
      _setRootMatrix(_rootScratch, p.renderX, p.renderY, p.renderZ, p.renderYaw);
      for (var s = 0; s < p.slots.length; s++) {
        final slot = p.slots[s];
        final batch = _shapeBatches[slot.shape]!;
        _deltaScratch.setFrom(_rootScratch);
        _deltaScratch.multiply(slot.localMatrix);
        slot.instanceIndex = batch.mesh.addInstance(
          p.currentlyVisible ? _deltaScratch : _hiddenMatrix,
          color: slot.color,
        );
      }
      p.needsGpuWrite = true;
      p.wasCulled = !p.currentlyVisible;
    }
    for (final batch in _shapeBatches.values) {
      batch.node.markTransformDirty();
    }
  }

  static void _setRootMatrix(
    vm.Matrix4 out,
    double x,
    double y,
    double z,
    double yaw,
  ) {
    final c = math.cos(yaw);
    final s = math.sin(yaw);
    final m = out.storage;
    m[0] = c;
    m[1] = 0.0;
    m[2] = -s;
    m[3] = 0.0;
    m[4] = 0.0;
    m[5] = 1.0;
    m[6] = 0.0;
    m[7] = 0.0;
    m[8] = s;
    m[9] = 0.0;
    m[10] = c;
    m[11] = 0.0;
    m[12] = x;
    m[13] = y;
    m[14] = z;
    m[15] = 1.0;
  }

  static double _distSq(double x1, double z1, double x2, double z2) {
    final dx = x2 - x1;
    final dz = z2 - z1;
    return dx * dx + dz * dz;
  }

  static double _angleDiff(double a, double b) {
    var d = (b - a) % (math.pi * 2);
    if (d > math.pi) d -= math.pi * 2;
    if (d < -math.pi) d += math.pi * 2;
    return d;
  }

  static double _lerpAngle(double from, double to, double t) =>
      from + _angleDiff(from, to) * t;

  static bool _isNewerSequence(int incoming, int current) {
    if (incoming == current) return true;
    final diff = (incoming - current) & 0xFFFF;
    return diff > 0 && diff < 32768;
  }
}

final class _ShapeBatch {
  _ShapeBatch({required this.node, required this.mesh});

  final fs.Node node;
  final fs.InstancedMesh mesh;
  bool dirtyThisFrame = false;
}

final class _PartSlot {
  _PartSlot({
    required this.part,
    required this.color,
    required bool blockBody,
  }) : localMatrix = part.transform.clone(),
       shape = blockBody && _structural(part.id) ? VrAvatarShape.softBox : part.shape;

  // The existing rounded-box batch uses the same unit bounds and vertex
  // budget. Leave facial features, hair and accessories on their own meshes.
  static bool _structural(String id) =>
      const {'torso', 'waist', 'pelvis', 'core'}.contains(id) ||
      id.endsWith('_arm') || id.endsWith('_forearm') || id.endsWith('_leg') ||
      id.endsWith('_calf') || id.endsWith('_foot');

  final VrAvatarShape shape;
  final VrAvatarPart part;
  final vm.Vector4 color;
  final vm.Matrix4 localMatrix;
  int instanceIndex = -1;
}

final class _PeerRecord {
  _PeerRecord({
    required this.peerId,
    required this._appearance,
    required this.localLook,
    required this.detail,
    required double x,
    required double y,
    required double z,
    required double yaw,
    required this.vx,
    required this.vz,
    required this.pose,
    vm.Vector3? lookAtTarget,
    required this.lastSequence,
    required this.phaseOffset,
  }) : targetX = x,
       targetY = y,
       targetZ = z,
       targetYaw = yaw,
       renderX = x,
       renderY = y,
       renderZ = z,
       renderYaw = yaw,
       smoothedPose = pose ?? VrAvatarPose.neutral {
    setExplicitLookAt(lookAtTarget);
    _rebuildPlan();
  }

  final String peerId;
  final VrAvatarDetail detail;
  final double phaseOffset;
  VrAvatarAppearance _appearance;
  VrPeerAvatarLook? localLook;
  final List<_PartSlot> slots = [];

  double targetX;
  double targetY;
  double targetZ;
  double targetYaw;
  double vx;
  double vz;

  double renderX;
  double renderY;
  double renderZ;
  double renderYaw;

  double smoothedSpeed = 0.0;
  double walkPhase = 0.0;
  double lookAtYaw = 0.0;
  double lookAtPitch = 0.0;
  bool hasExplicitLookAt = false;
  double explicitLookAtX = 0.0;
  double explicitLookAtY = 0.0;
  double explicitLookAtZ = 0.0;

  void setExplicitLookAt(vm.Vector3? target) {
    if (target == null ||
        !target.x.isFinite ||
        !target.y.isFinite ||
        !target.z.isFinite) {
      hasExplicitLookAt = false;
      return;
    }
    hasExplicitLookAt = true;
    explicitLookAtX = target.x;
    explicitLookAtY = target.y;
    explicitLookAtZ = target.z;
  }

  VrAvatarPose? pose;
  VrAvatarPose smoothedPose;
  int? lastSequence;
  double ageSinceSnapshot = 0.0;
  double limbAccum = 1.0;
  double currentDistSq = 0.0;
  bool poseDirty = true;
  bool currentlyVisible = true;
  bool wasCulled = false;
  bool wasArticulated = false;
  bool needsGpuWrite = true;
  bool movedRootThisFrame = false;
  bool shouldArticulateThisFrame = false;

  VrAvatarAppearance get appearance => _appearance;

  void updateAppearance(VrAvatarAppearance next, VrPeerAvatarLook? look) {
    _appearance = next;
    localLook = look;
    poseDirty = true;
    _rebuildPlan();
  }

  void resetLocalToRest() {
    for (var i = 0; i < slots.length; i++) {
      slots[i].localMatrix.setFrom(slots[i].part.transform);
    }
  }

  void _rebuildPlan() {
    slots.clear();
    final look = localLook;
    final visual = look?.appearance ?? _appearance;
    final plan = VrAvatarPlan.build(visual);
    final palette = _surfaceColorsFor(visual);
    // Keep the authored seed: recolouring clothing must not change the
    // procedural skin, hair, shoe or trouser choices of this visitor.
    final isHuman = _appearance.species == VrAvatarSpecies.human;
    final seed = _stableSeed(peerId, _appearance.bodyColorArgb);
    final skin = isHuman
        ? (_appearance.skinToneArgb != VrAvatarAppearance.defaultSkinToneArgb
              ? vrAvatarLinearArgb(_appearance.skinToneArgb)
              : _humanSkinTone(seed))
        : null;
    final skinShade = skin == null
        ? null
        : vm.Vector4(skin.x * 0.80, skin.y * 0.74, skin.z * 0.72, 1.0);
    final hair = isHuman
        ? (_appearance.hairColorArgb != VrAvatarAppearance.defaultHairColorArgb
              ? vrAvatarLinearArgb(_appearance.hairColorArgb)
              : _humanHairTone(seed))
        : null;
    final trousers = isHuman ? _humanTrouserTone(seed) : null;
    final shoes = isHuman ? _humanShoeTone(seed) : null;

    for (final part in plan.partsFor(detail)) {
      // Skip flat pedestal contact-shadow discs in shared crowd batches to
      // avoid coplanar floor z-fighting and halve ground overdraw.
      if (part.surface == VrAvatarSurface.shadow) continue;
      final color = isHuman
          ? _resolveHumanPartColor(
              part: part,
              palette: palette,
              skin: skin!,
              skinShade: skinShade!,
              hair: hair!,
              trousers: trousers!,
              shoes: shoes!,
            )
          : palette[part.surface]!;
      slots.add(_PartSlot(
        part: part,
        color: color,
        blockBody: look?.blockBody ?? false,
      ));
    }
  }

  static int _stableSeed(String id, int argb) {
    var h = argb ^ 0x517CC1B7;
    for (var i = 0; i < id.length; i++) {
      h = ((h * 31) ^ id.codeUnitAt(i)) & 0x7FFFFFFF;
    }
    return h;
  }

  static const _skinPalettesArgb = <int>[
    0xFFF0C9AE, // warm ivory
    0xFFE5B594, // natural peach-olive
    0xFFD49D76, // golden mediterranean tan
    0xFFBD8058, // warm caramel
    0xFF965E3D, // rich bronze
    0xFF6B412A, // deep warm umber
  ];

  static const _hairPalettesArgb = <int>[
    0xFF231B18, // natural raven espresso
    0xFF3E291D, // rich dark chestnut
    0xFF5A3724, // warm walnut brown
    0xFF6B3A26, // deep auburn
    0xFF8C6E4B, // warm dark honey-blonde
    0xFF6F767F, // architectural silver-slate
  ];

  static const _trouserPalettesArgb = <int>[
    0xFF282E36, // tailored charcoal
    0xFF243144, // deep architectural navy
    0xFF423D36, // warm dark taupe
    0xFF333D35, // muted slate olive
  ];

  static const _shoePalettesArgb = <int>[
    0xFF261E1A, // espresso leather
    0xFF1F242B, // matte obsidian sneaker
    0xFF3A2B22, // chestnut suede
  ];

  static vm.Vector4 _humanSkinTone(int seed) =>
      vrAvatarLinearArgb(_skinPalettesArgb[seed % _skinPalettesArgb.length]);

  static vm.Vector4 _humanHairTone(int seed) => vrAvatarLinearArgb(
    _hairPalettesArgb[(seed >> 3) % _hairPalettesArgb.length],
  );

  static vm.Vector4 _humanTrouserTone(int seed) => vrAvatarLinearArgb(
    _trouserPalettesArgb[(seed >> 6) % _trouserPalettesArgb.length],
  );

  static vm.Vector4 _humanShoeTone(int seed) => vrAvatarLinearArgb(
    _shoePalettesArgb[(seed >> 9) % _shoePalettesArgb.length],
  );

  static vm.Vector4 _resolveHumanPartColor({
    required VrAvatarPart part,
    required Map<VrAvatarSurface, vm.Vector4> palette,
    required vm.Vector4 skin,
    required vm.Vector4 skinShade,
    required vm.Vector4 hair,
    required vm.Vector4 trousers,
    required vm.Vector4 shoes,
  }) {
    final id = part.id;
    if (id == 'head' ||
        id == 'neck' ||
        id == 'nose' ||
        id == 'left_hand' ||
        id == 'right_hand' ||
        id.startsWith('ear_-') ||
        id.startsWith('ear_1')) {
      return skin;
    }
    if (id.startsWith('ear_inner_')) {
      return skinShade;
    }
    if (id.startsWith('hair_') ||
        id.startsWith('brow_') ||
        id.startsWith('beard_') ||
        part.surface == VrAvatarSurface.hair) {
      return hair;
    }
    if (id == 'pelvis' ||
        id.endsWith('_hip') ||
        id.endsWith('_leg')) {
      return trousers;
    }
    if (id.endsWith('_foot')) {
      return shoes;
    }
    return palette[part.surface]!;
  }

  static Map<VrAvatarSurface, vm.Vector4> _surfaceColorsFor(
    VrAvatarAppearance appearance,
  ) {
    final body = vrAvatarLinearArgb(appearance.bodyColorArgb);
    final accent = vrAvatarLinearArgb(appearance.accentColorArgb);
    final shade = vm.Vector4(
      body.x * .66 + .014 * .34,
      body.y * .66 + .026 * .34,
      body.z * .66 + .042 * .34,
      1,
    );
    return {
      VrAvatarSurface.body: body,
      VrAvatarSurface.shade: shade,
      VrAvatarSurface.accent: accent,
      VrAvatarSurface.ink: vm.Vector4(.012, .020, .034, 1),
      VrAvatarSurface.pearl: vm.Vector4(.93, .95, .93, 1),
      VrAvatarSurface.shadow: vm.Vector4(.018, .028, .034, 1),
      VrAvatarSurface.skin: vrAvatarLinearArgb(appearance.skinToneArgb),
      VrAvatarSurface.hair: vrAvatarLinearArgb(appearance.hairColorArgb),
      VrAvatarSurface.iris: vrAvatarLinearArgb(appearance.eyeColorArgb),
    };
  }
}
