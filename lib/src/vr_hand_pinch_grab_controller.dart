import 'dart:math' as math;

import 'package:flutter_scene/scene.dart';
import 'package:vector_math/vector_math.dart' as vm;
import 'package:vrlizate/vrlizate.dart' show ControllerHand, VrPinchFinger;

import 'stereo_head_rig.dart';
import 'vr_controller_feedback_visuals.dart';
import 'vr_spatial_tracking.dart';

/// Lifecycle phase of a 3D pinch-grab manipulation session.
enum VrPinchGrabPhase { start, move, end }

/// Telemetry emitted whenever a tracked hand grabs, moves in 3D (X/Y + live
/// metric depth Z), or releases a touched 3D scene node.
class VrPinchGrabUpdate {
  VrPinchGrabUpdate({
    required this.phase,
    required this.hand,
    required this.node,
    required vm.Vector3 worldPosition,
    required vm.Vector3 worldDelta,
    required vm.Vector3 handWorldPosition,
    required this.handDepthMeters,
    required this.depthDeltaMeters,
  }) : nodeName = node.name,
       _worldPosition = worldPosition.clone(),
       _worldDelta = worldDelta.clone(),
       _handWorldPosition = handWorldPosition.clone();

  final VrPinchGrabPhase phase;
  final ControllerHand hand;
  final Node node;
  final String nodeName;
  final vm.Vector3 _worldPosition;
  final vm.Vector3 _worldDelta;
  final vm.Vector3 _handWorldPosition;
  final double handDepthMeters;
  final double depthDeltaMeters;

  vm.Vector3 get worldPosition => _worldPosition.clone();
  vm.Vector3 get worldDelta => _worldDelta.clone();
  vm.Vector3 get handWorldPosition => _handWorldPosition.clone();

  Map<String, dynamic> toEventPayload() => <String, dynamic>{
    'grabAction': phase.name,
    'hand': hand.name,
    'grabbedNodeName': nodeName,
    'grabWorldX': _worldPosition.x,
    'grabWorldY': _worldPosition.y,
    'grabWorldZ': _worldPosition.z,
    'grabDeltaX': _worldDelta.x,
    'grabDeltaY': _worldDelta.y,
    'grabDeltaZ': _worldDelta.z,
    'handDepthMeters': handDepthMeters,
    'depthDeltaMeters': depthDeltaMeters,
  };
}

/// Converts a head-relative 3D hand coordinate (`+X` right, `+Y` up, `-Z`
/// forward, in meters) into world space using [rig]'s screen-aligned basis.
vm.Vector3 vrHeadRelativePointToWorld(StereoHeadRig rig, vm.Vector3 headRel) {
  return rig.eyeCenter +
      rig.screenRight * headRel.x +
      rig.up * headRel.y +
      rig.forward * (-headRel.z);
}

/// Tracks 3D direct-manipulation pinch grabs (`Index–Thumb` pinch held) so
/// touching/pointing at an interactive 3D object and moving the pinching hand
/// laterally, vertically, or closer/farther in depth smoothly moves that object
/// in world space.
class VrHandPinchGrabController {
  VrHandPinchGrabController({
    this.engageThreshold = 0.68,
    this.releaseThreshold = 0.44,
    this.minGrabGain = 1.0,
    this.maxGrabGain = 4.5,
    this.depthPushGain = 2.6,
  });

  final double engageThreshold;
  final double releaseThreshold;
  final double minGrabGain;
  final double maxGrabGain;
  final double depthPushGain;

  ControllerHand? _grabHand;
  Node? _grabbedNode;
  vm.Matrix4? _initialLocalTransform;
  vm.Vector3 _initialNodePosition = vm.Vector3.zero();
  vm.Vector3 _lastNodePosition = vm.Vector3.zero();
  vm.Vector3 _initialHandWorld = vm.Vector3.zero();
  vm.Vector3 _lastHandWorld = vm.Vector3.zero();
  double _initialHandDepth = 0.50;
  double _lastHandDepth = 0.50;
  double _grabGain = 1.0;

  bool get isGrabbing => _grabbedNode != null;
  Node? get grabbedNode => _grabbedNode;
  ControllerHand? get grabHand => _grabHand;

  /// Conservative default predicate preventing accidental dragging of giant
  /// structural roots (ground planes, skies, or internal controller meshes).
  static bool defaultCanGrabNode(Node node) {
    final name = node.name.trim();
    if (name.isEmpty) return false;
    if (name.startsWith(VrControllerFeedbackVisuals.nodePrefix)) return false;
    final lower = name.toLowerCase();
    const blockedFragments = <String>[
      'sky',
      'ground',
      'floor',
      'terrain',
      'water_surface',
      '__vr_home',
      'backdrop',
    ];
    for (final frag in blockedFragments) {
      if (lower.contains(frag)) return false;
    }
    return true;
  }

  /// Advances the 3D grab state for this frame.
  ///
  /// - When no node is grabbed and a tracked hand engages an Index Pinch while
  ///   [pickTarget] returns a grabbable [Node], starts a grab session.
  /// - While the same hand keeps pinching above [releaseThreshold], translates
  ///   the grabbed node in full 3D (`ΔX, ΔY` lateral/vertical + `ΔZ` depth
  ///   push/pull from live palm-span / ARCore depth).
  /// - When the pinch releases (or tracking is lost), releases the node at its
  ///   new 3D world position and emits [VrPinchGrabPhase.end].
  VrPinchGrabUpdate? update({
    required StereoHeadRig rig,
    required VrTrackedHandsSnapshot? trackedHands,
    required Node? Function() pickTarget,
    bool Function(Node node)? canGrabNode,
    Node? Function(Node hitNode)? resolveGrabTarget,
    bool suppressNewGrab = false,
  }) {
    final filter = canGrabNode ?? defaultCanGrabNode;

    // 1. Continue or release an active grab session.
    if (_grabbedNode != null && _grabHand != null) {
      final node = _grabbedNode!;
      final handId = _grabHand!;
      final sample = handId == ControllerHand.left
          ? trackedHands?.left
          : trackedHands?.right;
      final strength = sample != null && sample.isTracked
          ? sample.pinchStrengthFor(VrPinchFinger.indexFinger)
          : 0.0;

      if (sample == null || !sample.isTracked || strength < releaseThreshold) {
        final endUpdate = VrPinchGrabUpdate(
          phase: VrPinchGrabPhase.end,
          hand: handId,
          node: node,
          worldPosition: _lastNodePosition,
          worldDelta: vm.Vector3.zero(),
          handWorldPosition: _lastHandWorld,
          handDepthMeters: _lastHandDepth,
          depthDeltaMeters: _lastHandDepth - _initialHandDepth,
        );
        reset();
        return endUpdate;
      }

      final tipRel = sample.pinchTipHeadRelativeMeters;
      final handWorld = vrHeadRelativePointToWorld(rig, tipRel);
      final handDepth = sample.palmDepthMeters.clamp(0.20, 1.50);

      // Decompose hand motion into lateral/vertical world displacement scaled
      // by lever-arm gain plus explicit forward/back depth push/pull.
      final rawHandDelta = handWorld - _initialHandWorld;
      final depthDelta = handDepth - _initialHandDepth;
      final forward = rig.forward;
      final forwardComponent = rawHandDelta.dot(forward);
      final lateralDelta = rawHandDelta - forward * forwardComponent;

      final targetWorldOffset =
          lateralDelta * _grabGain + forward * (depthDelta * depthPushGain);
      final nextPosition = _initialNodePosition + targetWorldOffset;
      final frameDelta = nextPosition - _lastNodePosition;

      final updatedTransform = _initialLocalTransform!.clone();
      updatedTransform.setTranslation(nextPosition);
      node.localTransform = updatedTransform;

      _lastNodePosition = nextPosition.clone();
      _lastHandWorld = handWorld.clone();
      _lastHandDepth = handDepth;

      return VrPinchGrabUpdate(
        phase: VrPinchGrabPhase.move,
        hand: handId,
        node: node,
        worldPosition: nextPosition,
        worldDelta: frameDelta,
        handWorldPosition: handWorld,
        handDepthMeters: handDepth,
        depthDeltaMeters: depthDelta,
      );
    }

    if (suppressNewGrab || trackedHands == null || !trackedHands.hasTrackedHand) {
      return null;
    }

    // 2. Check if either tracked hand newly engages an Index Pinch.
    ControllerHand? candidateHand;
    VrTrackedHandSample? candidateSample;
    final right = trackedHands.right;
    final left = trackedHands.left;
    if (right != null &&
        right.isTracked &&
        right.pinchStrengthFor(VrPinchFinger.indexFinger) >= engageThreshold) {
      candidateHand = ControllerHand.right;
      candidateSample = right;
    } else if (left != null &&
        left.isTracked &&
        left.pinchStrengthFor(VrPinchFinger.indexFinger) >= engageThreshold) {
      candidateHand = ControllerHand.left;
      candidateSample = left;
    }
    if (candidateHand == null || candidateSample == null) return null;

    final picked = pickTarget();
    if (picked == null || !filter(picked)) return null;
    final target = resolveGrabTarget?.call(picked) ?? picked;

    final tipRel = candidateSample.pinchTipHeadRelativeMeters;
    final handWorld = vrHeadRelativePointToWorld(rig, tipRel);
    final handDepth = candidateSample.palmDepthMeters.clamp(0.20, 1.50);
    final nodeTransform = target.localTransform.clone();
    final nodePos = nodeTransform.getTranslation();
    final nodeDistance = math.max(
      0.35,
      (nodePos - rig.eyeCenter).length,
    );

    _grabHand = candidateHand;
    _grabbedNode = target;
    _initialLocalTransform = nodeTransform;
    _initialNodePosition = nodePos.clone();
    _lastNodePosition = nodePos.clone();
    _initialHandWorld = handWorld.clone();
    _lastHandWorld = handWorld.clone();
    _initialHandDepth = handDepth;
    _lastHandDepth = handDepth;
    _grabGain = (nodeDistance / math.max(0.25, handDepth)).clamp(
      minGrabGain,
      maxGrabGain,
    );

    return VrPinchGrabUpdate(
      phase: VrPinchGrabPhase.start,
      hand: candidateHand,
      node: target,
      worldPosition: nodePos,
      worldDelta: vm.Vector3.zero(),
      handWorldPosition: handWorld,
      handDepthMeters: handDepth,
      depthDeltaMeters: 0.0,
    );
  }

  /// Releases any active grab without altering the node's current transform.
  void reset() {
    _grabHand = null;
    _grabbedNode = null;
    _initialLocalTransform = null;
    _initialNodePosition = vm.Vector3.zero();
    _lastNodePosition = vm.Vector3.zero();
    _initialHandWorld = vm.Vector3.zero();
    _lastHandWorld = vm.Vector3.zero();
    _initialHandDepth = 0.50;
    _lastHandDepth = 0.50;
    _grabGain = 1.0;
  }
}
