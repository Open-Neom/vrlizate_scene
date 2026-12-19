import 'dart:math' as math;
import 'dart:ui';

import 'package:vector_math/vector_math.dart' as vm;

import 'stereo_head_rig.dart';
import 'vr_lens_warp_post_process.dart';
import 'vr_viewer_profile.dart';

/// Coordinates are in the original unwarped eye, even with a cropped GPU target.
/// Stable opening geometry and the transient scissor have different lifetimes.
class VrWorldPanelOptics {
  static const _leftHalf = Rect.fromLTWH(0, 0, .5, 1);
  static const _rightHalf = Rect.fromLTWH(.5, 0, .5, 1);
  Rect _left = _leftHalf, _right = _rightHalf;
  Size _eye = Size.zero;
  double _density = 1;

  void update(
    Size viewport,
    double pixelRatio, {
    Rect? left,
    Rect? right,
    bool mono = false,
  }) {
    if (!viewport.isFinite || viewport.isEmpty) return;
    final targetEye = mono ? viewport : Size(viewport.width / 2, viewport.height);
    if (_eye != targetEye) {
      _eye = targetEye;
    }
    _density = pixelRatio.isFinite && pixelRatio > 0 ? pixelRatio : 1;
    if (mono) {
      _left = const Rect.fromLTWH(0, 0, 1, 1);
      _right = const Rect.fromLTWH(0, 0, 1, 1);
    } else {
      _left = left ?? _leftHalf;
      _right = right ?? _rightHalf;
    }
  }

  bool contains(Offset eyeUv, {required bool left}) => (left ? _left : _right)
      .contains(Offset((eyeUv.dx + (left ? 0 : 1)) * .5, eyeUv.dy));

  // Parallel eye cameras share height and focal length. Split out the
  // constant off-axis shift so a hit doesn't allocate two cameras/matrices.
  ({double x, double y, double shift})? _project(
    vm.Vector3 relative,
    vm.Vector3 forward,
    vm.Vector3 up,
    vm.Vector3 right,
    StereoHeadRig rig,
    double focal,
  ) {
    final z = relative.dot(forward);
    if (!z.isFinite || z <= 0) return null;
    final scale = focal / z;
    final d = rig.convergenceDistance;
    final convergence = d != null && d > 0 ? focal / d : 0.0;
    return (
      x: _eye.width * .5 + relative.dot(right) * scale,
      y: _eye.height * .5 - relative.dot(up) * scale,
      shift:
          rig.stereoImageInset * _eye.width * .5 +
          rig.ipd * .5 * (scale - convergence),
    );
  }

  /// A clipped, off-screen or behind-the-head control must not respond.
  bool visible(vm.Vector3 world, StereoHeadRig rig, VrViewerProfile? lens) {
    if (_eye.isEmpty) return true;
    final forward = rig.forward, up = rig.up;
    final p = _project(
      world - rig.eyeCenter,
      forward,
      up,
      up.cross(forward)..normalize(),
      rig,
      _focal(rig),
    );
    if (p == null) return false;
    for (final eye in StereoEye.values) {
      final left = eye == StereoEye.left;
      final x = p.x + (left ? p.shift : -p.shift);
      if (!contains(Offset(x / _eye.width, p.y / _eye.height), left: left)) {
        continue;
      }
      if (lens == null) return true;
      final shown = VrLensWarpMath.displayEyePoint(
        Offset(x, p.y),
        _eye,
        left: left,
        profile: lens,
        inset: rig.stereoImageInset,
      );
      if (shown != null && (Offset.zero & _eye).contains(shown)) return true;
    }
    return false;
  }

  /// Project the panel's actual horizontal midline, including yaw and world
  /// scale. Both eyes use the sharper of the two projections for one texture.
  double widestEyePixels(StereoHeadRig rig, vm.Matrix4 pose, double width) {
    if (_eye.isEmpty) return 0;
    final m = pose.storage;
    final center = vm.Vector3(m[12], m[13], m[14])..sub(rig.eyeCenter);
    final half = vm.Vector3(m[0], m[1], m[2])..scale(width * .5);
    final forward = rig.forward, up = rig.up;
    final right = up.cross(forward)..normalize(), f = _focal(rig);
    final a = _project(center - half, forward, up, right, rig, f);
    final b = _project(center + half, forward, up, right, rig, f);
    if (a == null || b == null) return 0;
    // max(|dx + ds|, |dx - ds|) = |dx| + |ds|.
    final dx = (a.x - b.x).abs() + (a.shift - b.shift).abs();
    final dy = a.y - b.y;
    return _density * math.sqrt(dx * dx + dy * dy);
  }

  double _focal(StereoHeadRig rig) =>
      _eye.height / (2 * math.tan(rig.cameraRig.fovY * .5));

  /// Fit the entire plate and grip to both eyes. Space is reserved on the
  /// outer edge of each eye for the baseline, the image inset and a 3% margin.
  /// A near panel changes physical size, keeping the hand within reach.
  ({double distance, double scale}) placement(
    StereoHeadRig rig, {
    required double width,
    required double height,
    required double grip,
    required bool withinReach,
    VrViewerProfile? profile,
    VrViewerProfile? lens,
  }) {
    if (_eye.isEmpty) return (distance: .82, scale: 1.0);
    final f = _focal(rig);
    final fractionX = profile?.activeLensWidthFraction ?? 1.0;
    final fractionY = profile?.activeLensHeightFraction ?? 1.0;
    final cx = .5 + rig.stereoImageInset * .5;
    final roomX = math.min(fractionX * .5, 1 - cx) - .03 * fractionX;
    final roomY = fractionY * .47;
    final convergence = rig.convergenceDistance;
    final invConv = convergence != null && convergence > 0
        ? 1 / convergence
        : 0.0;
    final halfWidth = (width + .018) * .5;
    final extentY = height * .5 + math.max(.12, grip - .12);
    double fit(double d) {
      final parallax = rig.ipd * .5 * (1 - d * invConv).abs();
      final sx = (roomX * _eye.width * d / f - parallax) / halfWidth;
      final sy = roomY * _eye.height * d / f / extentY;
      final scale = math.min(sx, sy).clamp(0.0, 1.0);
      if (lens == null || !lens.hasLensWarp) return scale;
      // Radial warp and circular aperture. The lower outer corner is
      // farthest from the inset-adjusted optical center in each eye.
      bool fits(double s) {
        final point = Offset(
          cx * _eye.width + (parallax + halfWidth * s) * f / d,
          .5 * _eye.height + extentY * s * f / d,
        );
        final shown = VrLensWarpMath.displayEyePoint(
          point,
          _eye,
          left: true,
          profile: lens,
          inset: rig.stereoImageInset,
        );
        return shown != null && (Offset.zero & _eye).deflate(2).contains(shown);
      }

      if (fits(scale)) return scale;
      var lo = 0.0, hi = scale;
      for (var i = 0; i < 9; i++) {
        final mid = (lo + hi) * .5;
        if (fits(mid)) {
          lo = mid;
        } else {
          hi = mid;
        }
      }
      return lo;
    }

    if (withinReach) return (distance: .56, scale: math.max(.05, fit(.56)));
    if (fit(.82) >= 1) return (distance: .82, scale: 1.0);
    for (var cm = 85; cm <= 135; cm += 5) {
      if (fit(cm / 100) >= 1) return (distance: cm / 100, scale: 1.0);
    }
    return (distance: 1.35, scale: math.max(.05, fit(1.35)));
  }

  double projectedWidth(StereoHeadRig rig, double width, double depth) =>
      _eye.isEmpty || depth <= 0 ? 0 : _density * _focal(rig) * width / depth;
}
