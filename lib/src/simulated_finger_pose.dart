import 'dart:math';

import 'package:vector_math/vector_math.dart' as vm;
import 'package:vrlizate/vrlizate.dart' show VrHandPosture, VrPinchFinger;

import 'vr_spatial_tracking.dart';

/// Lightweight two-link visual proxy in palm space, in metres. This consumes
/// resolved tracking data only. Its approximations never enter hit testing,
/// gesture classification, or the camera's 21-landmark contour.
final class SimulatedFingerPose {
  static const _halfLengths = [.026, .023, .025, .023, .019];
  static const _roots = [-.022, -.019, -.006, .007, .020];
  static const segmentLength = .024;
  final segments = List.generate(
    10,
    (_) => vm.Matrix4.identity(),
    growable: false,
  );
  final tip = vm.Vector3.zero();
  final _root = vm.Vector3.zero(),
      _joint = vm.Vector3.zero(),
      _end = vm.Vector3.zero();

  void copyToBatch(List<vm.Matrix4> transforms) {
    for (var i = 0; i < segments.length; i++) {
      transforms[i].setFrom(segments[i]);
    }
  }

  void solve(VrTrackedHandSample? sample, double mirror, double phase) {
    final primary = (sample?.primaryPinchFinger.index ?? 0) + 1;
    final strength = sample?.primaryPinchStrength ?? 0.0;
    final contactX = .45 * _roots[primary] - .008;
    for (var i = 0; i < 5; i++) {
      final thumb = i == 0;
      final length = _halfLengths[i];
      final x = _roots[i];
      final curl = sample == null
          ? .08 + .04 * sin(phase + i)
          : _curl(sample, i);
      if (thumb) {
        _root.setValues(x, -.002, .003);
        if (sample?.posture == VrHandPosture.thumbsUp) {
          _end.setValues(x - .015, .043, -.009);
        } else {
          _end.setValues(
            -.058 + curl * .063,
            -.012 - curl * .007,
            -.029 + curl * .014,
          );
        }
      } else {
        _root.setValues(x, 0, -.023);
        _end.setValues(
          x * (1.32 - .32 * curl),
          -.004 - .015 * curl,
          -.023 - 1.95 * length + curl * (.016 + 1.95 * length),
        );
      }

      // Follow the detector's primary contact. Retain a small spread when
      // multiple fingertips meet the thumb and never animate rejected holds.
      if (strength > 0) {
        final amount = thumb
            ? strength
            : min(
                strength,
                sample!.pinchStrengthFor(VrPinchFinger.values[i - 1]),
              );
        if (amount > 0) {
          final t = amount * amount * (3 - 2 * amount);
          final goalX = contactX + (thumb ? 0 : (i - primary) * .006);
          _end.setValues(
            _end.x + (goalX - _end.x) * t,
            _end.y + (-.027 - _end.y) * t,
            _end.z + ((thumb ? -.028 : -.034) - _end.z) * t,
          );
        }
      }
      _bend(length, thumb);
      _segment(segments[2 * i], _root, _joint, mirror, thumb ? 1.2 : 1);
      _segment(segments[2 * i + 1], _joint, _end, mirror, thumb ? 1.05 : .90);
      if (i == (strength > 0 ? primary : 1)) {
        tip.setValues(mirror * _end.x, _end.y, _end.z);
      }
    }
  }

  static double _curl(VrTrackedHandSample sample, int i) {
    switch (sample.posture) {
      case VrHandPosture.openPalm:
        return 0;
      case VrHandPosture.fist:
      case VrHandPosture.thumbsUp:
        return 1;
      case VrHandPosture.pointing:
        return i == 1 ? 0 : .9;
      case VrHandPosture.peace:
        return i == 1 || i == 2 ? 0 : .9;
      case VrHandPosture.rockOn:
        return i == 1 || i == 4 ? 0 : .9;
      case VrHandPosture.pinch:
      case VrHandPosture.unknown:
        break;
    }
    if (i == 1 && sample.indexExtended == true) return 0;
    final points = sample.worldLandmarks21 ?? sample.landmarks21Normalized;
    if (points != null) {
      final j = 1 + i * 4;
      final chain =
          points[j].distanceTo(points[j + 1]) +
          points[j + 1].distanceTo(points[j + 2]) +
          points[j + 2].distanceTo(points[j + 3]);
      final reach =
          points[0].distanceTo(points[j + 3]) - points[0].distanceTo(points[j]);
      if (chain.isFinite && chain > 1e-6 && reach.isFinite) {
        return (1 - reach / chain).clamp(0.0, 1.0);
      }
    }
    final openness = sample.openness;
    return openness.isFinite ? .4 * (1 - openness.clamp(0.0, 1.0)) : .2;
  }

  // Closed-form equal-length IK. Clamp reach, then lift the knuckle
  // perpendicular to the chord. The thumb bends out from the palm's side.
  void _bend(double length, bool thumb) {
    var dx = _end.x - _root.x, dy = _end.y - _root.y, dz = _end.z - _root.z;
    final distance = sqrt(dx * dx + dy * dy + dz * dz);
    if (distance > 2 * length) {
      final k = 2 * length / distance;
      dx *= k;
      dy *= k;
      dz *= k;
      _end.setValues(_root.x + dx, _root.y + dy, _root.z + dz);
    }
    final lateral = thumb ? dx : dy;
    final height2 = length * length - .25 * distance * distance;
    final k = sqrt(max(0.0, height2) / max(1e-12, lateral * lateral + dz * dz));
    _joint.setValues(
      _root.x + dx * .5 + (thumb ? dz * k : 0),
      _root.y + dy * .5 - (thumb ? 0 : dz * k),
      _root.z + dz * .5 + (thumb ? -dx : dy) * k,
    );
  }

  static void _segment(
    vm.Matrix4 m,
    vm.Vector3 a,
    vm.Vector3 b,
    double mirror,
    double width,
  ) {
    final dx = mirror * (b.x - a.x), dy = b.y - a.y, dz = b.z - a.z;
    // +Y is the capsule axis. Construct an orthogonal frame directly
    // instead of computing Euler angles for every joint and every frame.
    final flat = sqrt(dx * dx + dz * dz);
    final span = sqrt(flat * flat + dy * dy);
    final x = flat > 1e-8 ? dz / flat : 1.0;
    final z = flat > 1e-8 ? -dx / flat : 0.0;
    final inv = 1 / span;
    final axial = (span + .004) * inv / segmentLength;
    m.setValues(
      x * width,
      0,
      z * width,
      0,
      dx * axial,
      dy * axial,
      dz * axial,
      0,
      -z * dy * inv * width,
      (z * dx - x * dz) * inv * width,
      x * dy * inv * width,
      0,
      mirror * (a.x + b.x) * .5,
      (a.y + b.y) * .5,
      (a.z + b.z) * .5,
      1,
    );
  }
}
