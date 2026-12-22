import 'dart:math' as math;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/widgets.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_scene/scene.dart' show SizeToSize2D, Vector2ToOffset;
import 'package:vector_math/vector_math.dart' as vm;
import 'package:vrlizate/vrlizate.dart'
    show VrHandPosture, VrPinchFinger, VrPinchTapAndTypeDetector;

import 'stereo_head_rig.dart';
import 'vr_hand_camera_projection.dart';
import 'vr_lens_warp_post_process.dart';
import 'vr_viewer_profile.dart';
import 'vr_spatial_tracking.dart';
import 'package:vrlizate_commons/vrlizate_commons.dart'
    show VrScopedProvider, VrSintReactiveMixin;

enum VrHandLaserStatus {
  noHand,
  waitingForPoint,
  staleHand,
  noRegistration,
  gestureBusy,
  controllerActive,
  outsideView,
  pointing,
}

/// Optical ray in head coordinates (+X right, +Y up, -Z forward).
class VrHandLaserAim {
  const VrHandLaserAim(this.origin, this.x, this.y);
  final vm.Vector3 origin;
  final double x;
  final double y;

  static const closeStrength = VrPinchTapAndTypeDetector.indexClickClose;
  static const openStrength = VrPinchTapAndTypeDetector.indexClickOpen;

  /// The legacy primary button is one continuous channel per hand, even if
  /// another fingertip takes over before the thumb releases.
  static Map<VrPinchFinger, double> clickStrengths(
    VrTrackedHandSample hand,
  ) => {
    VrPinchFinger.indexFinger: hand.primaryPinchStrength,
  };

  static bool canPoint(VrTrackedHandSample? hand, {required bool continuing}) {
    if (hand == null || !hand.isTracked) return false;
    return hand.posture == VrHandPosture.pointing ||
        (hand.posture == VrHandPosture.unknown && hand.raised) ||
        (continuing &&
            hand.primaryPinchStrength >= openStrength);
  }

  static VrHandLaserAim? fromHand(
    VrTrackedHandSample hand, {
    required bool right,
  }) {
    final tip = hand.pinchTipHeadRelativeMeters;
    final world = hand.worldLandmarks21;
    vm.Vector3? digit;
    if (world != null) {
      final toIndex = (world[8] - world[4]) * 0.5;
      final d = world[8] - world[5];
      if (toIndex.length2.isFinite &&
          toIndex.length < 0.12 &&
          d.length2.isFinite &&
          d.length > 0.015) {
        tip.add(vm.Vector3(toIndex.x, -toIndex.y, -toIndex.z));
        digit = vm.Vector3(d.x, -d.y, -d.z)..normalize();
      }
    }
    if (!tip.length2.isFinite || tip.z >= -0.04) return null;
    // A shoulder anchor keeps the cursor usable when vision only supplies a
    // hand position or when the finger is parallel to the camera image.
    final direction = tip - vm.Vector3(right ? .15 : -.15, -.22, .04);
    direction.normalize();
    if (digit != null && hand.posture == VrHandPosture.pointing) {
      final weight = ((-digit.z - .20) / .55).clamp(0.0, 1.0);
      direction.scale(1 - weight);
      direction.addScaled(digit, weight);
    }
    final yaw = math.atan2(direction.x, -direction.z);
    final pitch = math.atan2(
      direction.y,
      math.sqrt(direction.x * direction.x + direction.z * direction.z),
    );
    return VrHandLaserAim(
      tip,
      (yaw / (math.pi * .5)).clamp(-1.0, 1.0),
      (pitch / 1.25).clamp(-1.0, 1.0),
    );
  }
}

/// Expire a repeated capture even when an older bridge republishes the same
/// snapshot. Scene elapsed time and sensor microseconds have separate epochs.
class VrHandLaserFreshness {
  int? _stamp;
  double _received = 0;

  bool accepts(VrTrackedHandSample? hand, int? snapshotUs, double now) {
    final stamp = hand?.captureTimestampMicros ?? snapshotUs;
    if (hand == null ||
        !hand.isTracked ||
        stamp == null ||
        stamp < 0 ||
        (snapshotUs != null && snapshotUs - stamp >= 250000)) {
      return false;
    }
    if (stamp != _stamp) {
      _stamp = stamp;
      _received = now;
    }
    return now - _received < .25;
  }
}

/// Selects the measured hand and explains absence using the same checks that
/// drive scene input. Independent capture clocks prevent one hand from
/// extending the other's lifetime.
class VrHandLaserTracker {
  final _left = VrHandLaserFreshness();
  final _right = VrHandLaserFreshness();
  VrHandLaserStatus status = VrHandLaserStatus.noHand;

  ({VrTrackedHandSample hand, VrHandLaserAim aim, bool right})? resolve(
    VrTrackedHandsSnapshot? sample, {
    required double timeSeconds,
    required bool? previousRight,
    required bool tapReleased,
    required bool competingGesture,
    required bool otherPointer,
    VrHandLaserController? host,
  }) {
    if (sample == null || !sample.hasTrackedHand) {
      status = VrHandLaserStatus.noHand;
      return null;
    }
    if (otherPointer || competingGesture) {
      status = otherPointer
          ? VrHandLaserStatus.controllerActive
          : VrHandLaserStatus.gestureBusy;
      return null;
    }
    bool registered = false, fresh = false;
    bool eligible(VrTrackedHandSample? hand, bool right) {
      if (hand == null || !hand.isTracked || host?.registered(right) == false)
        return false;
      registered = true;
      if (!(right ? _right : _left).accepts(
        hand,
        sample.timestampMicros,
        timeSeconds,
      ))
        return false;
      fresh = true;
      final continuing = previousRight == right;
      return VrHandLaserAim.canPoint(hand, continuing: continuing) ||
          (continuing && tapReleased);
    }

    final r = eligible(sample.right, true), l = eligible(sample.left, false);
    if (!r && !l) {
      status = !registered
          ? VrHandLaserStatus.noRegistration
          : !fresh
          ? VrHandLaserStatus.staleHand
          : VrHandLaserStatus.waitingForPoint;
      return null;
    }
    final right = r && (!l || previousRight != false);
    final hand = (right ? sample.right : sample.left)!;
    final aim = VrHandLaserAim.fromHand(hand, right: right);
    if (aim == null) {
      status = VrHandLaserStatus.outsideView;
      return null;
    }
    status = VrHandLaserStatus.pointing;
    return (hand: hand, aim: aim, right: right);
  }
}

/// Connects the active scene's raycast to the camera layer above it. Only
/// this host's current scene can clear its impact when a route is removed.
class VrHandLaserController extends ChangeNotifier with VrSintReactiveMixin {
  final _status = ValueNotifier(VrHandLaserStatus.noHand);
  ValueListenable<VrHandLaserStatus> get status => _status;

  VrHandLaserStatus? _pending;
  bool _scheduled = false;
  bool _disposed = false;
  void report(VrHandLaserStatus status) {
    if (_disposed) return;
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      _pending = status;
      if (!_scheduled) {
        _scheduled = true;
        SchedulerBinding.instance.addPostFrameCallback((_) {
          _scheduled = false;
          if (!_disposed && _pending != null) report(_pending!);
        });
      }
      return;
    }
    _pending = null;
    if (_status.value != status) _status.value = status;
  }

  @override
  void dispose() {
    _disposed = true;
    _status.dispose();
    super.dispose();
  }

  Object? _owner;
  StereoHeadRig? _rig;
  final _target = vm.Vector3.zero();
  bool? _right;
  VrViewerProfile? _optics;
  double _inset = 0;
  VrHandCameraProjection? cameraProjection;
  bool worldPanelActive = false;

  /// True while the host projects camera hands itself. The scene must not
  /// also draw idle placeholders behind those contours.
  bool handOverlayActive = false;
  final _widgetPinch = <bool>[false, false];
  final _down = <bool>[false, false];
  bool Function(bool right, VrTrackedHandSample hand)? hitWidget;
  bool widgetPinchDown(bool right) => _down[right ? 1 : 0];

  void observePinch(
    bool right,
    VrTrackedHandSample? hand, {
    bool? downOverride,
  }) {
    final i = right ? 1 : 0;
    final down =
        downOverride ??
        (hand != null &&
            hand.isTracked &&
            (registered(right)
                ? hand.primaryPinchStrength >=
                      (_down[i]
                          ? VrHandLaserAim.openStrength
                          : VrHandLaserAim.closeStrength)
                : hand.primaryPinchStrength >= .68));
    if (down && !_down[i]) {
      _widgetPinch[i] =
          (hand != null && (hitWidget?.call(right, hand) ?? false));
    }
    _down[i] = down;
    if (hand?.isTracked != true) _widgetPinch[i] = false;
  }

  bool registered(bool right) {
    final camera = cameraProjection;
    if (camera == null) return true;
    final points = right ? camera.right : camera.left;
    return points.length == 21 && points.every((p) => p.isFinite);
  }

  void setWidgetPinch(bool right, bool captured) {
    _widgetPinch[right ? 1 : 0] = captured;
  }

  bool ownsWidgetPinch(bool right) => _widgetPinch[right ? 1 : 0];

  void publish(
    Object owner,
    StereoHeadRig rig,
    bool right,
    vm.Vector3 target, {
    VrViewerProfile? activeOptics,
    double? inset,
  }) {
    _optics = activeOptics;
    _inset = inset ?? activeOptics?.stereoImageInset ?? 0;
    _owner = owner;
    _rig = rig;
    _right = right;
    _target.setFrom(target);
    if (cameraProjection != null) notifyListeners();
  }

  void clear(Object owner) {
    if (!identical(owner, _owner)) return;
    _owner = null;
    _rig = null;
    _right = null;
    if (cameraProjection != null) notifyListeners();
  }

  Offset? projectTarget(bool right, StereoEye? eye, Size size) {
    final rig = _rig;
    if (rig == null || right != _right || !registered(right)) return null;
    final camera = eye == null ? rig.centerCamera() : rig.eyeCamera(eye);
    final target = camera.worldToScreen(_target, size.toSize2D())?.toOffset();
    final profile = _optics;
    if (eye == null || target == null || profile == null) return target;
    return VrLensWarpMath.displayEyePoint(
      target,
      size,
      left: eye == StereoEye.left,
      profile: profile,
      inset: _inset,
    );
  }
}

class VrHandLaserScope extends StatelessWidget {
  const VrHandLaserScope({
    super.key,
    required this.controller,
    required this.child,
  });
  final VrHandLaserController controller;
  final Widget child;
  static VrHandLaserController? maybeOf(BuildContext context) =>
      VrScopedProvider.maybeOf<VrHandLaserController>(context);

  @override
  Widget build(BuildContext context) =>
      VrScopedProvider<VrHandLaserController>(
        value: controller,
        child: child,
      );
}

/// Independent of the heavier hands, body and air-paint HUD. Scene-rate
/// impact updates repaint just a line and a spot per camera eye.
class VrOpticalHandLaserPainter extends CustomPainter {
  VrOpticalHandLaserPainter(this.host, this.camera, this.eye)
    : super(repaint: host);
  final VrHandLaserController host;
  final VrHandCameraProjection camera;
  final StereoEye? eye;

  @override
  void paint(Canvas canvas, Size size) {
    final right = host._right;
    if (right == null) return;
    final start = camera.projectIndex(isRight: right, viewport: size);
    final end = host.projectTarget(right, eye, size);
    if (start != null && end != null)
      paintVrHandLaser(canvas, size, start, end);
  }

  @override
  bool shouldRepaint(VrOpticalHandLaserPainter old) =>
      old.host != host || old.camera != camera || old.eye != eye;
}

/// Segment/viewport clipping, including beams whose endpoints are both outside.
bool vrHandBeamInView(Size size, Offset start, Offset end) {
  if (size.isEmpty || !start.isFinite || !end.isFinite) return false;
  double enter = 0, exit = 1;
  bool clip(double a, double b, double limit) {
    final d = b - a;
    if (d == 0) return a >= 0 && a <= limit;
    final t0 = -a / d, t1 = (limit - a) / d;
    enter = math.max(enter, math.min(t0, t1));
    exit = math.min(exit, math.max(t0, t1));
    return enter <= exit;
  }

  return clip(start.dx, end.dx, size.width) &&
      clip(start.dy, end.dy, size.height);
}

void paintVrWorldHandLaser(
  Canvas canvas,
  Size size,
  StereoHeadRig rig,
  vm.Vector3 start,
  vm.Vector3 target, {
  required bool mono,
}) {
  final eyeSize = mono ? size : Size(size.width * .5, size.height);
  void paintEye(StereoEye? eye, double dx) {
    final camera = eye == null ? rig.centerCamera() : rig.eyeCamera(eye);
    final eyeSize2D = eyeSize.toSize2D();
    final a = camera.worldToScreen(start, eyeSize2D)?.toOffset();
    final b = camera.worldToScreen(target, eyeSize2D)?.toOffset();
    if (a == null || b == null) return;
    canvas.save();
    canvas.translate(dx, 0);
    paintVrHandLaser(canvas, eyeSize, a, b);
    canvas.restore();
  }

  if (mono) {
    paintEye(null, 0);
  } else {
    paintEye(StereoEye.left, 0);
    paintEye(StereoEye.right, eyeSize.width);
  }
}

/// A foreshortened beam still has a visible tip when pointing down the view axis.
void paintVrHandLaser(Canvas canvas, Size size, Offset start, Offset end) {
  if (!start.isFinite || !end.isFinite) return;
  canvas.save();
  canvas.clipRect(Offset.zero & size);
  // A bounded halo avoids a blur pass per eye and keeps the glow at the tip.
  final glowPaint = Paint()
    ..color = const Color(0x4400E5FF)
    ..strokeWidth = 6.0
    ..strokeCap = StrokeCap.round;
  final beamPaint = Paint()
    ..color = const Color(0xE674F9FF)
    ..strokeWidth = 2.2
    ..strokeCap = StrokeCap.round;
  final corePaint = Paint()
    ..color = const Color(0xF5FFFFFF)
    ..strokeWidth = 1.0
    ..strokeCap = StrokeCap.round;
  canvas.drawLine(start, end, glowPaint);
  canvas.drawLine(start, end, beamPaint);
  canvas.drawLine(start, end, corePaint);
  canvas.drawCircle(end, 5.5, glowPaint);
  canvas.drawCircle(end, 3.2, Paint()..color = const Color(0xF5E0FFFF));
  if ((end - start).distanceSquared < 144) {
    canvas.drawCircle(
      end,
      6.5,
      Paint()
        ..color = const Color(0xD98DECF3)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6,
    );
  }
  canvas.restore();
}
