import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:vector_math/vector_math.dart' as vm;
import 'package:vrlizate_commons/vrlizate_commons.dart' show VrScopedProvider;
import 'package:vrlizate/vrlizate.dart'
    show
        CameraRig,
        RotationTarget,
        VrCompactMudraSample,
        VrHandPosture,
        VrHandGestureSnapshot,
        VrPinchFinger,
        VrPinchTapAndTypeDetector;

import 'stereo_head_rig.dart';

enum VrSpatialTrackingState { tracking, paused, stopped }

/// A camera pose in the source's gravity-aligned, meter-scale world.
///
/// [orientation] uses the conventional active RH/OpenGL XYZW convention
/// (ARCore DisplayOrientedPose), NOT vector_math's inverse `rotated` convention.
/// The camera's local forward is -Z, right +X and up +Y. Unavailable poses carry
/// no fabricated position/orientation. Vectors are defensively copied.
class VrSpatialPose {
  VrSpatialPose({
    vm.Vector3? position,
    vm.Quaternion? orientation,
    required this.timestampNanos,
    required this.state,
    this.reason,
  }) : _position = position?.clone(),
       _orientation = orientation?.clone() {
    if (timestampNanos < 0) {
      throw ArgumentError.value(timestampNanos, 'timestampNanos');
    }
    if (state == VrSpatialTrackingState.tracking) {
      if (_position == null ||
          !_position.x.isFinite ||
          !_position.y.isFinite ||
          !_position.z.isFinite ||
          _orientation == null ||
          !_orientation.length2.isFinite ||
          _orientation.length2 < 1e-12 ||
          timestampNanos == 0) {
        throw ArgumentError('Tracking requires a finite pose and timestamp.');
      }
      _orientation.normalize();
    }
  }

  VrSpatialPose.tracking({
    required vm.Vector3 position,
    required vm.Quaternion orientation,
    required int timestampNanos,
  }) : this(
         position: position,
         orientation: orientation,
         timestampNanos: timestampNanos,
         state: VrSpatialTrackingState.tracking,
       );

  VrSpatialPose.unavailable({
    required VrSpatialTrackingState state,
    required int timestampNanos,
    String? reason,
  }) : this(timestampNanos: timestampNanos, state: state, reason: reason);

  final vm.Vector3? _position;
  final vm.Quaternion? _orientation;
  vm.Vector3? get position => _position?.clone();
  vm.Quaternion? get orientation => _orientation?.clone();
  final int timestampNanos;
  final VrSpatialTrackingState state;
  final String? reason;
}

/// App-owned, shared source. start/stop acquire/release reference-counted leases.
/// Implementations must serialize native lifecycle changes and balance leases
/// even when startup fails. No scene owns or disposes the native source object.
abstract interface class VrSpatialPoseSource {
  Stream<VrSpatialPose> get poses;
  Future<void> start();
  Future<void> stop();
}

/// Bi-directional frame bridge between [StereoSceneView]'s [StereoHeadRig] and
/// the multi-modal spatial perception engine (Tri-Camera + Ultrasonic Sonar +
/// BLE/Wi-Fi Synthetic LiDAR).
///
/// Allows 3DoF head rotation (`HeadTracker`) and thumbstick locomotion on the
/// rig to orient the 360° spatial scanner and passthrough wireframe in real
/// time, while feeding bipedal foot locomotion (Cám 2) and optical depth
/// odometry (Cám 1) back into the 3D scene rig.
abstract interface class VrSceneRigSpatialBridge {
  vm.Vector3 syncRigPoseAndSampleLocomotion({
    required vm.Vector3 rigEyeCenter,
    required double rigYaw,
    required double rigPitch,
    required double dtSeconds,
    required bool nativeVioTracking,
    double rigBodyYaw = 0.0,
  });
}

/// Measured or externally triangulated 3D pose of a single hand relative to the
/// viewer's local head frame (`+X` right, `+Y` up, `-Z` forward, in meters).
class VrTrackedHandSample {
  VrTrackedHandSample({
    required vm.Vector3 headRelativeMeters,
    vm.Vector3? pinchTipHeadRelativeMeters,
    vm.Vector3? primaryPinchTipHeadRelativeMeters,
    bool hasMeasuredTip = true,
    double? palmDepthMeters,
    vm.Vector3? velocityMetersPerSec,
    vm.Quaternion? wristOrientation,
    required this.confidence,
    this.captureTimestampMicros,
    this.holdCaptureTimestampMicros,
    this.indexExtended,
    this.requireIndexEvidence = false,
    this.raised = false,
    this.pinchStrength = 0.0,
    this.activePinchFinger,
    this.posture = VrHandPosture.unknown,
    this.openness = 0.5,
    Map<VrPinchFinger, double> fingerPinchStrengths =
        const <VrPinchFinger, double>{},
    List<vm.Vector3>? landmarks21Normalized,
    List<vm.Vector3>? worldLandmarks21,
    List<VrCompactMudraSample> multiViewMudraObservations =
        const <VrCompactMudraSample>[],
  }) : hasMeasuredTip =
           hasMeasuredTip &&
           pinchTipHeadRelativeMeters != null &&
           pinchTipHeadRelativeMeters.length2.isFinite &&
           pinchTipHeadRelativeMeters.z < 0 &&
           confidence.isFinite &&
           confidence >= 0.30,
       _primaryTip = primaryPinchTipHeadRelativeMeters != null &&
               primaryPinchTipHeadRelativeMeters.length2.isFinite &&
               primaryPinchTipHeadRelativeMeters.z < 0
           ? primaryPinchTipHeadRelativeMeters.clone()
           : null,
       _headRelativeMeters = headRelativeMeters.clone(),
       _pinchTipHeadRelativeMeters =
           pinchTipHeadRelativeMeters?.clone() ?? headRelativeMeters.clone(),
       palmDepthMeters =
           (palmDepthMeters != null &&
               palmDepthMeters.isFinite &&
               palmDepthMeters > 0)
           ? palmDepthMeters
           : (-headRelativeMeters.z).abs(),
       _velocityMetersPerSec =
           velocityMetersPerSec?.clone() ?? vm.Vector3.zero(),
       _wristOrientation =
           wristOrientation != null &&
               wristOrientation.length2.isFinite &&
               wristOrientation.length2 > 1e-12
           ? (wristOrientation.clone()..normalize())
           : null,
       fingerPinchStrengths = Map<VrPinchFinger, double>.unmodifiable(
         fingerPinchStrengths,
       ),
       landmarks21Normalized =
           landmarks21Normalized != null && landmarks21Normalized.length == 21
           ? List<vm.Vector3>.unmodifiable(
               landmarks21Normalized.map((p) => p.clone()),
             )
           : null,
       worldLandmarks21 =
           worldLandmarks21 != null && worldLandmarks21.length == 21
           ? List<vm.Vector3>.unmodifiable(
               worldLandmarks21.map((p) => p.clone()),
             )
           : null,
       multiViewMudraObservations = List<VrCompactMudraSample>.unmodifiable(
         multiViewMudraObservations,
       );

  /// Apply damped motion from a remote wrist without copying landmarks or
  /// manufacturing a new observation. A measured local fingertip stays put.
  VrTrackedHandSample projectMotion(double seconds, {required bool moveTip}) {
    if (!seconds.isFinite || seconds <= 0 || _velocityMetersPerSec.length2 == 0) {
      return this;
    }
    return VrTrackedHandSample._project(this, _velocityMetersPerSec * seconds, moveTip);
  }

  VrTrackedHandSample._project(VrTrackedHandSample sample, vm.Vector3 delta, bool moveTip)
      : hasMeasuredTip = sample.hasMeasuredTip && !moveTip,
        _headRelativeMeters = sample._headRelativeMeters + delta,
        _pinchTipHeadRelativeMeters = moveTip
            ? sample._pinchTipHeadRelativeMeters + delta
            : sample._pinchTipHeadRelativeMeters,
        _primaryTip = moveTip && sample._primaryTip != null
            ? sample._primaryTip + delta
            : sample._primaryTip,
        _velocityMetersPerSec = sample._velocityMetersPerSec,
        _wristOrientation = sample._wristOrientation,
        palmDepthMeters = (sample._headRelativeMeters.z + delta.z).abs(),
        captureTimestampMicros = sample.captureTimestampMicros,
        holdCaptureTimestampMicros = sample.holdCaptureTimestampMicros,
        indexExtended = sample.indexExtended,
        requireIndexEvidence = sample.requireIndexEvidence,
        confidence = sample.confidence,
        raised = sample.raised,
        pinchStrength = sample.pinchStrength,
        activePinchFinger = sample.activePinchFinger,
        posture = sample.posture,
        openness = sample.openness,
        fingerPinchStrengths = sample.fingerPinchStrengths,
        landmarks21Normalized = sample.landmarks21Normalized,
        worldLandmarks21 = sample.worldLandmarks21,
        multiViewMudraObservations = sample.multiViewMudraObservations;

  final vm.Vector3 _headRelativeMeters;
  final vm.Vector3 _pinchTipHeadRelativeMeters;
  final vm.Vector3? _primaryTip;
  final vm.Vector3 _velocityMetersPerSec;
  final vm.Quaternion? _wristOrientation;

  /// Optional live 6-axis wrist rotation quaternion in head-relative VR space
  /// (e.g. from LinYuvo KS31-04 Dual-IMU), used by [SimulatedHandVisuals] to
  /// pitch, yaw, and barrel-roll the sculpted 3D hand in real time.
  vm.Quaternion? get wristOrientation => _wristOrientation?.clone();

  /// Estimated or measured metric distance from the visor camera to this hand's
  /// palm in meters (`~0.24..1.45 m`), derived from ARCore depth and/or live
  /// 21-pt palm-span projection (`wrist(0) <-> middleMCP(9)`).
  final double palmDepthMeters;
  /// Local monotonic time of the latest observed hand capture. Predictions
  /// retain their original capture time, or use -1 when none is available.
  final int? captureTimestampMicros;

  /// Capture reached by every camera contributing to this hand's gesture.
  /// A repeated view cannot sustain a discrete hold on its own.
  final int? holdCaptureTimestampMicros;

  /// A remote observation of the index. Null means unobserved, not curled.
  final bool? indexExtended;

  /// A remote pinch may still click without a visible index. Require a
  /// confirmed relaxed index before it can open a menu on a sustained pinch.
  final bool requireIndexEvidence;

  final double confidence;
  final bool raised;
  final double pinchStrength;

  /// Dominant pinching finger when detected by a 21-point hand landmarker
  /// (defaults to `indexFinger` when scalar `pinchStrength` is active).
  final VrPinchFinger? activePinchFinger;

  /// Classified semantic hand posture / ademán (`openPalm`, `fist`, `pinch`,
  /// `pointing`, `thumbsUp`, `peace`, `rockOn`).
  final VrHandPosture posture;

  /// Normalized hand openness (`0.0` fist .. `1.0` spread open palm).
  final double openness;

  /// Optional per-finger normalized pinch strengths (`0..1`) for Pinch Tap and
  /// multi-finger PinchType.
  final Map<VrPinchFinger, double> fingerPinchStrengths;

  /// Optional 21 normalized MediaPipe hand landmarks (`x, y` in `0..1`, `z` rel).
  final List<vm.Vector3>? landmarks21Normalized;

  /// Optional 21 isotropic 3D metric MediaPipe world landmarks (meters,
  /// wrist-centered, free of 16:9 image aspect distortion for crisp 1D curls).
  final List<vm.Vector3>? worldLandmarks21;

  /// Optional compact edge-computed vMudra observations contributed by remote
  /// camera nodes (`C3` Joystick upward palmar camera and/or `C_PC` Desktop Faro)
  /// for 2D / 3D multi-view per-digit fusion inside `vrlizate_mudras`.
  final List<VrCompactMudraSample> multiViewMudraObservations;

  vm.Vector3 get headRelativeMeters => _headRelativeMeters.clone();

  /// Whether the provider localized the fingertip for direct surface contact.
  /// An explicit tip is trusted by default for existing optical providers.
  /// Set this to false for predicted or palm-only positions used to aim rays.
  /// Consumers must still check capture age and cancel contact on loss.
  final bool hasMeasuredTip;

  /// 3D head-relative position of the thumb–index pinch midpoint
  /// `(lm[4] + lm[8]) * 0.5` projected at [palmDepthMeters]. Falls back to
  /// [headRelativeMeters] when the provider has no separate tip position.
  /// Check [hasMeasuredTip] before interpreting this as physical contact.
  vm.Vector3 get pinchTipHeadRelativeMeters =>
      _pinchTipHeadRelativeMeters.clone();
  /// Position used for a pinching cursor or a grab. It is an estimate, never
  /// evidence of direct physical contact. Keep the index for pointing and paint.
  vm.Vector3 get primaryPinchTipHeadRelativeMeters =>
      _primaryTip != null &&
          primaryPinchFinger != VrPinchFinger.indexFinger &&
          (activePinchFinger == null || primaryPinchFinger == activePinchFinger)
      ? _primaryTip.clone()
      : pinchTipHeadRelativeMeters;

  vm.Vector3 get velocityMetersPerSec => _velocityMetersPerSec.clone();
  bool get isTracked => confidence >= 0.30;
  bool get has21Landmarks => landmarks21Normalized != null;

  /// Continuous pinch strength (`0..1`) for a specific opposable finger.
  double pinchStrengthFor(VrPinchFinger finger) {
    final value = fingerPinchStrengths[finger] ??
        (finger == (activePinchFinger ??
                (fingerPinchStrengths.isEmpty ? VrPinchFinger.indexFinger : null))
            ? pinchStrength
            : 0.0);
    return value.isFinite ? value.clamp(0.0, 1.0) : 0.0;
  }

  /// A laser point takes priority over long presses, even when an incidental
  /// contact made the fused posture read "pinch" for a few frames.
  bool get isIndexAiming => _observedIndexExtended == true;

  bool get canHoldPinch {
    final extended = _observedIndexExtended;
    return extended == false || (extended == null && !requireIndexEvidence);
  }

  bool? get _observedIndexExtended {
    if (posture == VrHandPosture.pointing || indexExtended == true) return true;
    final points = worldLandmarks21 ?? landmarks21Normalized;
    if (points == null) return indexExtended;
    final scale = points[0].distanceTo(points[9]);
    if (!scale.isFinite || scale < .025) return indexExtended;
    if (VrHandGestureSnapshot.fingerExtendedAt(points, 5, scale)) return true;
    if (!requireIndexEvidence || indexExtended == false) return false;
    // Missing or degenerate joints cannot corroborate the Faro observation.
    final proximal = points[5].distanceToSquared(points[6]);
    final distal = points[6].distanceToSquared(points[8]);
    if (!proximal.isFinite || proximal <= 0 || !distal.isFinite || distal <= 0 ||
        points[8].distanceToSquared(points[0]) == 0) {
      return null;
    }
    return false;
  }

  /// A single logical button per hand. Switching tips mid-contact cannot
  /// release it. Keep the raw channels available for finger-specific input.
  late final _primary = _resolvePrimary();
  VrPinchFinger get primaryPinchFinger => _primary.finger;
  double get primaryPinchStrength => _primary.strength;
  bool get isPrimaryPinching => isTracked &&
      primaryPinchStrength >= VrPinchTapAndTypeDetector.indexClickClose;

  ({VrPinchFinger finger, double strength}) _resolvePrimary() {
    var best = VrPinchFinger.indexFinger;
    var strength = 0.0;
    if (posture != VrHandPosture.fist) {
      for (final finger in VrPinchFinger.values) {
        final value = pinchStrengthFor(finger);
        if (value <= strength || _tuckedWhilePointing(finger)) continue;
        best = finger;
        strength = value;
      }
    }
    return (finger: best, strength: strength);
  }

  // A resting fingertip can brush the thumb while aiming. Reject only a
  // digit folded back behind its own knuckle along the wrist-to-MCP axis.
  // Both tests are dimensionless and invariant under rotations and mirroring.
  bool _tuckedWhilePointing(VrPinchFinger finger) {
    if (finger == VrPinchFinger.indexFinger ||
        posture != VrHandPosture.pointing) return false;
    final pts = worldLandmarks21 ?? landmarks21Normalized;
    if (pts == null) return false;
    final base = pts[finger.mcpLandmarkIndex];
    final axis = base - pts[0];
    final scale = axis.length2;
    final tip = pts[finger.tipLandmarkIndex];
    return scale > 1e-8 &&
        (tip - base).dot(axis) < -.08 * scale &&
        (tip - pts[finger.mcpLandmarkIndex + 1]).dot(axis) < -.18 * scale;
  }

  /// All 4 finger pinch strengths ready for `VrPinchTapAndTypeDetector`.
  Map<VrPinchFinger, double> get resolvedFingerStrengths =>
      <VrPinchFinger, double>{
        for (final f in VrPinchFinger.values) f: pinchStrengthFor(f),
      };

  /// Strongest pinch strength across all 4 opposable fingers.
  double get maxPinchStrength {
    var peak = pinchStrength.isFinite ? pinchStrength.clamp(0.0, 1.0) : 0.0;
    for (final v in fingerPinchStrengths.values) {
      if (v.isFinite && v > peak) peak = v.clamp(0.0, 1.0);
    }
    return peak;
  }

  bool get isPinching => isTracked && maxPinchStrength >= 0.72;

  /// True specifically when the Thumb–Index pinch is engaged (used for Air
  /// Paint strokes and finger-specific tools).
  bool get isIndexPinching =>
      isTracked && pinchStrengthFor(VrPinchFinger.indexFinger) >= 0.68;
}

/// Pair of 3D hands supplied by an external sensor node (such as VRlizate
/// Desktop Estación Faro) or local hand-tracking camera pipeline.
class VrTrackedHandsSnapshot {
  const VrTrackedHandsSnapshot({
    this.left,
    this.right,
    required this.timestampMicros,
    this.sourceLabel = 'Estación Faro Desktop',
    this.airPaintActive = false,
  });

  final VrTrackedHandSample? left;
  final VrTrackedHandSample? right;
  final int timestampMicros;
  final String sourceLabel;

  /// True while Mixed-Reality Air Paint mode is active so 3D scenes let Index
  /// Pinch paint neon strokes instead of grabbing scene props.
  final bool airPaintActive;

  bool get hasTrackedHand =>
      (left?.isTracked ?? false) || (right?.isTracked ?? false);

  /// Dominant pointing hand when the user explicitly raises a hand to interact.
  VrTrackedHandSample? get activePointingHand {
    final r = right;
    final l = left;
    if (r != null && r.isTracked && r.raised) return r;
    if (l != null && l.isTracked && l.raised) return l;
    return null;
  }
}

/// Optional frame bridge exposing live 3D hand poses to [StereoSceneView]
/// (including `.vrlz` worlds where decorative idle hands are hidden).
abstract interface class VrSceneHandPoseBridge {
  VrTrackedHandsSnapshot? sampleTrackedHands();
}

/// Explicit opt-in. The source is leased only by an active, resumed scene.
///
/// Calibration maps eye-center coordinates into the source camera coordinates.
/// Zero translation / identity rotation means **uncalibrated**, not a measured
/// camera-to-eye transform. A physical viewer needs a measured mount profile.
class VrSpatialTrackingScope extends StatelessWidget {
  VrSpatialTrackingScope({
    super.key,
    required this.source,
    required this.child,
    this.enabled = true,
    vm.Vector3? cameraToEyeTranslation,
    vm.Quaternion? cameraToEyeRotation,
  }) : cameraToEyeTranslation =
           cameraToEyeTranslation?.clone() ?? vm.Vector3.zero(),
       cameraToEyeRotation =
           cameraToEyeRotation?.clone() ?? vm.Quaternion.identity();

  final VrSpatialPoseSource source;
  final bool enabled;
  final vm.Vector3 cameraToEyeTranslation;
  final vm.Quaternion cameraToEyeRotation;
  final Widget child;

  static VrSpatialTrackingScope? maybeOf(BuildContext context) =>
      VrScopedProvider.maybeOf<VrSpatialTrackingScope>(context);

  @override
  Widget build(BuildContext context) =>
      VrScopedProvider<VrSpatialTrackingScope>(
        value: this,
        equals: (a, b) =>
            a.source == b.source &&
            a.enabled == b.enabled &&
            a.cameraToEyeTranslation == b.cameraToEyeTranslation &&
            a.cameraToEyeRotation == b.cameraToEyeRotation,
        child: child,
      );
}

/// Bridges measured camera poses and an independently running IMU fallback.
///
/// Send HeadTracker input to this RotationTarget, never directly to the rig
/// while attached. Tracking uses one orientation authority. Loss freezes
/// physical translation; IMU continues from the last rendered orientation.
/// Recovery rebases translation and heading, so a reset source origin cannot
/// teleport the viewer. Gravity alignment is restored over [recoveryBlend].
class VrSpatialTrackingController implements RotationTarget {
  VrSpatialTrackingController({
    required this.rig,
    required this.source,
    vm.Vector3? cameraToEyeTranslation,
    vm.Quaternion? cameraToEyeRotation,
    this.staleAfter = const Duration(milliseconds: 500),
    this.recoveryBlend = const Duration(milliseconds: 250),
    Duration Function()? now,
  }) : cameraToEyeTranslation =
           cameraToEyeTranslation?.clone() ?? vm.Vector3.zero(),
       cameraToEyeRotation =
           cameraToEyeRotation?.clone() ?? vm.Quaternion.identity(),
       _now = now ?? (Stopwatch()..start()).elapsedGetter {
    if (staleAfter <= Duration.zero || recoveryBlend < Duration.zero) {
      throw ArgumentError('Invalid spatial tracking timing.');
    }
    if (!this.cameraToEyeTranslation.x.isFinite ||
        !this.cameraToEyeTranslation.y.isFinite ||
        !this.cameraToEyeTranslation.z.isFinite ||
        !this.cameraToEyeRotation.length2.isFinite ||
        this.cameraToEyeRotation.length2 < 1e-12) {
      throw ArgumentError('Invalid camera-to-eye calibration.');
    }
    this.cameraToEyeRotation.normalize();
    _fallback.rotation = rig.cameraRig.rotation.clone();
  }

  final StereoHeadRig rig;
  final VrSpatialPoseSource source;
  final vm.Vector3 cameraToEyeTranslation;
  final vm.Quaternion cameraToEyeRotation;
  final Duration staleAfter;
  final Duration recoveryBlend;
  final Duration Function() _now;
  final CameraRig _fallback = CameraRig();
  final vm.Vector3 _anchorPosition = vm.Vector3.zero();
  final vm.Vector3 _anchorOffset = vm.Vector3.zero();
  vm.Quaternion _trackingToWorld = vm.Quaternion.identity();
  vm.Quaternion _translationToWorld = vm.Quaternion.identity();
  double _translationBodyYaw = 0;
  vm.Quaternion _fallbackToWorld = vm.Quaternion.identity();
  vm.Quaternion _recoveryCorrection = vm.Quaternion.identity();
  StreamSubscription<VrSpatialPose>? _subscription;
  Timer? _staleTimer;
  Future<void>? _startFuture;
  VrSpatialPose? _lastPose;
  VrSpatialPose? _lastPublishedPose;
  Duration? _lastArrival;
  Duration _correctionStart = Duration.zero;
  Duration _lastLog = Duration.zero;
  int _lastTimestampNanos = -1;
  bool _attached = false;
  bool _tracking = false;
  String? _lastLossReason;

  bool get isAttached => _attached;
  bool get isTracking => _tracking;

  Future<void> attach() async {
    if (_attached) return;
    _attached = true;
    _lastTimestampNanos = -1;
    _fallback.rotation = rig.cameraRig.rotation.clone();
    _fallbackToWorld = vm.Quaternion.identity();
    rig.attachSpatialOwner(this, recenter);
    _log('starting');
    try {
      _subscription = source.poses.listen(
        acceptPose,
        onError: (Object error, StackTrace stack) =>
            _loseTracking('source_error'),
        onDone: () => _loseTracking('source_closed'),
      );
      _staleTimer = Timer.periodic(
        const Duration(milliseconds: 100),
        (_) => tick(),
      );
      // Also catch synchronous implementations; widget callers deliberately
      // do not await startup while their route transition is rendering.
      _startFuture = Future<void>.sync(source.start);
      await _startFuture;
    } catch (error) {
      _loseTracking('start_failed');
      if (kDebugMode) debugPrint('Spatial tracking start failed: $error');
    }
  }

  Future<void> detach() async {
    if (!_attached) return;
    _loseTracking('detached');
    _attached = false;
    _staleTimer?.cancel();
    _staleTimer = null;
    final subscription = _subscription;
    _subscription = null;
    rig.detachSpatialOwner(this);
    // Release intent before any await. The app-owned source serializes native
    // transitions; waiting here could leave camera intent alive on a QR route.
    final stopping = _startFuture == null
        ? Future<void>.value()
        : Future<void>.sync(source.stop).catchError((Object error) {
            if (kDebugMode) debugPrint('Spatial tracking stop failed: $error');
          });
    _startFuture = null;
    try {
      await subscription?.cancel();
    } catch (error) {
      if (kDebugMode) debugPrint('Spatial pose stream cancel failed: $error');
    }
    await stopping;
  }

  /// Public for deterministic native-bridge tests. Older/duplicate source
  /// timestamps cannot rewind pose or refresh the stale-data deadline.
  void acceptPose(VrSpatialPose pose) {
    if (!_attached || pose.timestampNanos < _lastTimestampNanos) return;
    if (pose.state != VrSpatialTrackingState.tracking) {
      // ARCore can change state without producing a newer image timestamp.
      // Such a pause must take effect immediately instead of waiting for stale.
      _lastTimestampNanos = pose.timestampNanos;
      _loseTracking(pose.reason ?? pose.state.name);
      return;
    }
    if (pose.timestampNanos == _lastTimestampNanos) return;
    _lastTimestampNanos = pose.timestampNanos;
    _lastArrival = _now();
    _lastPose = pose;
    if (!_tracking) {
      _anchor(pose);
      _tracking = true;
      _lastLossReason = null;
      _log('tracking');
    }
    _publishTracking(pose);
  }

  void tick() {
    if (!_attached) return;
    final now = _now();
    if (_tracking && _lastArrival != null && now - _lastArrival! > staleAfter) {
      _loseTracking('stale');
    }
    if (_tracking && _lastPose != null) _publishTracking(_lastPose!);
    if (now - _lastLog >= const Duration(seconds: 2)) {
      _lastLog = now;
      _log(_tracking ? 'tracking_pose' : 'imu_pose');
    }
  }

  vm.Quaternion _eyeOrientation(VrSpatialPose pose) {
    final q = (pose._orientation! * cameraToEyeRotation)..normalize();
    // flutter_scene's screen-right is up.cross(forward), i.e. -X at rest.
    // Reflect BOTH camera/world bases through M=diag(-1,1,1): R'=M R M.
    // Conjugation for vector_math alone would mirror physical head movement.
    return vm.Quaternion(q.x, -q.y, -q.z, q.w);
  }

  vm.Vector3 _eyePosition(VrSpatialPose pose) {
    final p =
        pose._position! +
        _activeRotate(pose._orientation!, cameraToEyeTranslation);
    return vm.Vector3(-p.x, p.y, p.z);
  }

  void _anchor(VrSpatialPose pose) {
    final eyeOrientation = _eyeOrientation(pose);
    final heading = rig.cameraRig.yaw;
    _trackingToWorld = _headingRotation(heading - _heading(eyeOrientation));
    _translationBodyYaw = rig.bodyYaw;
    _translationToWorld =
        _headingRotation(_translationBodyYaw) * _trackingToWorld;
    _anchorPosition.setFrom(_eyePosition(pose));
    _anchorOffset.setFrom(rig.physicalTranslation);
    final target = _trackingToWorld * eyeOrientation;
    // Preserve the rendered view at the boundary, then remove only this
    // transient correction. The world origin itself remains gravity-aligned.
    _recoveryCorrection = (_inverse(rig.cameraRig.rotation) * _inverse(target))
      ..normalize();
    _correctionStart = _now();
    _lastPublishedPose = pose;
  }

  void _publishTracking(VrSpatialPose pose) {
    if (rig.bodyYaw != _translationBodyYaw) {
      // Turning virtual locomotion changes future physical displacement axes,
      // not the already accumulated position. Anchor before rotating the frame
      // to avoid orbiting the HMD around an old tracking origin.
      _anchorPosition.setFrom(_eyePosition(_lastPublishedPose ?? pose));
      _anchorOffset.setFrom(rig.physicalTranslation);
      _translationBodyYaw = rig.bodyYaw;
      _translationToWorld =
          _headingRotation(_translationBodyYaw) * _trackingToWorld;
    }
    final delta = _eyePosition(pose) - _anchorPosition;
    final offset = _anchorOffset + _activeRotate(_translationToWorld, delta);
    var orientation = _trackingToWorld * _eyeOrientation(pose);
    final blend = recoveryBlend.inMicroseconds == 0
        ? 1.0
        : ((_now() - _correctionStart).inMicroseconds /
                  recoveryBlend.inMicroseconds)
              .clamp(0.0, 1.0);
    if (blend < 1) {
      final correction = _slerp(
        _recoveryCorrection,
        vm.Quaternion.identity(),
        blend,
      );
      orientation = correction * orientation;
    }
    rig.applySpatialPose(
      translationOffset: offset,
      rotation: _inverse(orientation),
    );
    _lastPublishedPose = pose;
  }

  void _loseTracking(String reason) {
    if (!_tracking) {
      if (_lastLossReason != reason) _log('imu_fallback:$reason');
      _lastLossReason = reason;
      return;
    }
    _tracking = false;
    _lastLossReason = reason;
    _fallbackToWorld = (_inverse(rig.cameraRig.rotation) * _fallback.rotation)
      ..normalize();
    _log('imu_fallback:$reason');
  }

  void _publishFallback() {
    if (!_attached || _tracking) return;
    final active = _fallbackToWorld * _inverse(_fallback.rotation);
    rig.applySpatialPose(
      translationOffset: rig.physicalTranslation,
      rotation: _inverse(active),
    );
  }

  @override
  void rotate(double dTheta, double dPhi) {
    _fallback.rotate(dTheta, dPhi);
    _publishFallback();
  }

  @override
  void setPitch(double pitch) {
    _fallback.setPitch(pitch);
    _publishFallback();
  }

  @override
  void setOrientation(double yaw, double pitch) {
    _fallback.setOrientation(yaw, pitch);
    _publishFallback();
  }

  /// Zero physical heading without moving the viewer or resetting locomotion.
  @override
  void recenter() {
    final active = _inverse(rig.cameraRig.rotation);
    final recentered = _headingRotation(-rig.cameraRig.yaw) * active;
    rig.applySpatialPose(
      translationOffset: rig.physicalTranslation,
      rotation: _inverse(recentered),
    );
    _fallback.recenter();
    _fallbackToWorld = (recentered * _fallback.rotation)..normalize();
    if (_tracking && _lastPose != null) _anchor(_lastPose!);
  }

  @override
  void reset() => recenter();

  void _log(String mode) {
    if (!const bool.fromEnvironment('VRLIZATE_SPATIAL_LOG')) return;
    debugPrint(
      'VRLIZATE_SPATIAL $mode eye=${rig.eyeCenter} '
      'physical=${rig.physicalTranslation} origin=${rig.locomotionOrigin} '
      'yaw=${rig.yaw} pitch=${rig.pitch}',
    );
  }
}

vm.Quaternion _inverse(vm.Quaternion q) =>
    vm.Quaternion(-q.x, -q.y, -q.z, q.w)..normalize();

/// vector_math.rotate evaluates conjugate(q) * v * q: invert first for ARCore.
vm.Vector3 _activeRotate(vm.Quaternion q, vm.Vector3 v) =>
    _inverse(q).rotated(v);

double _heading(vm.Quaternion active) {
  final forward = _activeRotate(active, vm.Vector3(0, 0, -1));
  return math.atan2(forward.x, -forward.z);
}

vm.Quaternion _headingRotation(double heading) =>
    vm.Quaternion.axisAngle(vm.Vector3(0, 1, 0), -heading);

vm.Quaternion _slerp(vm.Quaternion from, vm.Quaternion to, double t) {
  var dot = from.x * to.x + from.y * to.y + from.z * to.z + from.w * to.w;
  final sign = dot < 0 ? -1.0 : 1.0;
  dot = dot.abs().clamp(0.0, 1.0);
  final angle = math.acos(dot);
  final sine = math.sin(angle);
  final a = sine.abs() < 1e-6 ? 1 - t : math.sin((1 - t) * angle) / sine;
  final b = (sine.abs() < 1e-6 ? t : math.sin(t * angle) / sine) * sign;
  return vm.Quaternion(
    from.x * a + to.x * b,
    from.y * a + to.y * b,
    from.z * a + to.z * b,
    from.w * a + to.w * b,
  )..normalize();
}

extension on Stopwatch {
  Duration Function() get elapsedGetter =>
      () => elapsed;
}
