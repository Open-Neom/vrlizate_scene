import 'dart:math' as math;
import 'dart:ui' show Offset, Rect, Size;

import 'package:flutter_scene/scene.dart' show RenderView, Size2D;
import 'package:flutter_test/flutter_test.dart';
import 'package:vector_math/vector_math.dart' as vm;
import 'package:vrlizate_scene/vrlizate_scene.dart';

void main() {
  for (final hz in [60, 90, 120]) {
    for (final profile in [(1.0, 1.0, 1.0), (.76, .84, .8)]) {
      final (width, height, base) = profile;
      test('stable turn targets and eye rays at $hz Hz with $profile', () {
        final predictor = VrPredictiveMotionCuller();
        final rig = StereoHeadRig(
          stereoImageInset: .16,
          convergenceDistance: 3,
        );
        const dpr = 2.625;
        const display = Size(2340 / dpr, 1080 / dpr);
        final sizes = <(int, int)>{};
        final continuous = <(int, int)>{};
        (int, int)? previous;
        var changes = 0;
        for (var i = 0; i < 2 * hz; i++) {
          rig.setOrientation(-3 * (i / hz - .5).clamp(0.0, .5), .05);
          final state = predictor.update(
            forward: rig.forward,
            screenRight: rig.screenRight,
            up: rig.up,
            eyeCenter: rig.eyeCenter,
            dtSeconds: 1 / hz,
          );
          final crop = state.saccadicScissorScale;
          final scale = predictor.stableTurnRenderScale(
            inheritedRenderScale: base,
            lensWidth: width,
            lensHeight: height,
          );
          final eyes = rig.buildStereoViews();
          final centers = predictor.shiftOpticalCenters(const [
            Offset(.58, .50),
            Offset(.42, .50),
          ]);
          List<RenderView> views(double factor) =>
              VrFixedFoveation.cropStereoViewsToActiveLens(
                eyes,
                viewportSize: display,
                widthFraction: width * crop,
                heightFraction: height * crop,
                inheritedRenderScale: factor,
                centers: centers,
              );
          final a = views(base), b = views(scale);
          (int, int) size(RenderView eye) {
            final v = eye.viewport!;
            final area = Rect.fromLTWH(
              v.left * display.width,
              v.top * display.height,
              v.width * display.width,
              v.height * display.height,
            );
            final pixelRatio = dpr * (eye.renderScale ?? base);
            return (
              (area.width * pixelRatio).ceil(),
              (area.height * pixelRatio).ceil(),
            );
          }

          final target = size(b.first);
          sizes.add(target);
          continuous.add(size(a.first));
          if (previous != null && target != previous) changes++;
          previous = target;
          expect(size(b.last), target);
          expect(scale / base, inInclusiveRange(.91, 1.09));
          for (var k = 0; k < 2; k++) {
            expect(b[k].viewport, a[k].viewport);
            final (aw, ah) = size(a[k]);
            final (bw, bh) = size(b[k]);
            final ra = a[k].camera.screenPointToRay(
              vm.Vector2(.71 * aw, .42 * ah),
              Size2D(aw.toDouble(), ah.toDouble()),
            );
            final rb = b[k].camera.screenPointToRay(
              vm.Vector2(.71 * bw, .42 * bh),
              Size2D(bw.toDouble(), bh.toDouble()),
            );
            expect(ra.origin.distanceTo(rb.origin), lessThan(1e-6));
            expect(
              ra.direction.normalized().distanceTo(rb.direction.normalized()),
              lessThan(1e-6),
            );
          }
        }
        expect(continuous.length, greaterThan(20));
        expect(sizes, hasLength(2));
        expect(changes, 2);
        expect(previous, sizes.first);
      });
    }
  }

  test(
    'hysteresis ignores small fluctuations, reset restores the full band',
    () {
      final c = VrPredictiveMotionCuller();
      var yaw = 0.0;
      double frame(double velocity) {
        yaw += velocity / 60;
        final state = c.update(
          forward: vm.Vector3(math.sin(yaw), 0, -math.cos(yaw)),
          screenRight: vm.Vector3(math.cos(yaw), 0, math.sin(yaw)),
          up: vm.Vector3(0, 1, 0),
          eyeCenter: vm.Vector3.zero(),
          dtSeconds: 1 / 60,
        );
        return c.stableTurnRenderScale(
              inheritedRenderScale: 1,
              lensWidth: .8,
              lensHeight: .9,
            ) *
            state.saccadicScissorScale;
      }

      for (var i = 0; i < 80; i++) {
        expect(frame(i.isEven ? 2.04 : 2.08), closeTo(1, 1e-7));
      }
      for (var i = 0; i < 35; i++) {
        frame(3);
      }
      for (var i = 0; i < 80; i++) {
        expect(frame(i.isEven ? 2.04 : 2.08), closeTo(.86, 1e-7));
      }
      expect(
        c.stableTurnRenderScale(
          inheritedRenderScale: .72,
          lensWidth: .45,
          lensHeight: .8,
        ),
        .72,
      );
      expect(
        c.stableTurnRenderScale(
          inheritedRenderScale: .72,
          lensWidth: .9,
          lensHeight: .5,
        ),
        .72,
      );
      c.reset();
      expect(frame(0), closeTo(1, 1e-7));
    },
  );
  test('one held eye restores continuous sizing until a fresh fixation', () {
    final c = VrPredictiveMotionCuller();
    final rig = StereoHeadRig();
    double step(double yaw, int paced) {
      rig.rotate(yaw, 0);
      c.update(
        forward: rig.forward,
        screenRight: rig.screenRight,
        up: rig.up,
        eyeCenter: rig.eyeCenter,
        dtSeconds: 1 / 60,
      );
      c.observeTurnPacing(paced);
      return c.stableTurnRenderScale(
        inheritedRenderScale: .8,
        lensWidth: 1,
        lensHeight: 1,
      );
    }

    step(0, 0);
    for (var i = 0; i < 4; i++) {
      step(.035, 0);
    }
    expect(step(.035, 0), isNot(closeTo(.8, .0001)));
    expect(step(.035, 1), .8);
    for (var i = 0; i < 40; i++) {
      expect(step(.035, 1), .8);
    }
    for (var i = 0; i < 70; i++) {
      step(0, 1);
    }
    for (var i = 0; i < 4; i++) {
      step(.035, 1);
    }
    expect(step(.035, 1), isNot(closeTo(.8, .0001)));
  });
}
