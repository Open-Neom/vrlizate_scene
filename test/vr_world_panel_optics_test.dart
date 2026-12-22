import 'package:flutter/material.dart';
import 'package:flutter_scene/scene.dart' as fs;
import 'package:flutter_test/flutter_test.dart';
import 'package:vector_math/vector_math.dart' as vm;
import 'package:vrlizate_scene/vrlizate_scene.dart';
import 'package:vrlizate_scene/src/vr_world_panel_optics.dart';

import 'support/initialize_test_scene.dart';

void main() {
  const viewport = Size(2062, 970);
  const eyeSize = Size(1031, 970);
  for (final near in [false, true]) {
    test(
      'binocular plate and handle fit both stationary crops, near=$near',
      () {
        for (final profile in [
          VrViewerProfile(),
          VrViewerProfile.frontalLowLatency(),
          VrViewerProfile.frontalLowLatency(ipdMeters: .08, fovYDegrees: 36),
        ]) {
          final rig = StereoHeadRig();
          profile.applyTo(rig);
          final optics = VrWorldPanelOptics()..update(viewport, 1);
          final result = optics.placement(
            rig,
            width: .70,
            height: .4375,
            grip: .095,
            withinReach: near,
            profile: profile,
          );
          if (near) {
            expect(result.distance, .56);
            expect(result.scale, lessThan(1));
          } else if (profile.fovYRadians > .8) {
            expect(result.distance, profile.hasActiveLensScissor ? 1.10 : .82);
          }
          for (final eye in StereoEye.values) {
            final center = Offset(
              .5 + (eye == StereoEye.left ? 1 : -1) * rig.stereoImageInset / 2,
              .5,
            );
            final crop = Rect.fromCenter(
              center: center,
              width: profile.activeLensWidthFraction,
              height: profile.activeLensHeightFraction,
            );
            for (final x in [-.359, .359]) {
              for (final y in [-.33875, .19375]) {
                final point =
                    rig.eyeCenter +
                    rig.forward * result.distance +
                    rig.screenRight * (x * result.scale) +
                    rig.up * (y * result.scale);
                final p = rig
                    .eyeCamera(eye)
                    .worldToScreen(point, eyeSize.toSize2D())!;
                expect(
                  crop.contains(
                    Offset(p.x / eyeSize.width, p.y / eyeSize.height),
                  ),
                  true,
                );
              }
            }
          }
        }
      },
    );
  }

  test('use the actual moving scissor independently per eye', () {
    final optics = VrWorldPanelOptics()
      ..update(
        viewport,
        1,
        left: const Rect.fromLTWH(.1, .1, .35, .8),
        right: const Rect.fromLTWH(.54, .1, .32, .8),
      );
    expect(optics.contains(const Offset(.12, .5), left: true), false);
    expect(optics.contains(const Offset(.12, .5), left: false), true);
    expect(optics.contains(const Offset(.80, .5), left: false), false);
    optics.update(viewport, 1);
    expect(optics.contains(const Offset(.80, .5), left: false), true);
  });

  test('angled panels match the wider eye and reject off-screen controls', () {
    final rig = StereoHeadRig()..bodyYaw = .18;
    VrViewerProfile.frontalLowLatency().applyTo(rig);
    final optics = VrWorldPanelOptics()..update(viewport, 2.625);
    final pos = rig.eyeCenter + rig.forward * 1.1 + rig.screenRight * .15;
    expect(optics.visible(pos, rig, null), true);
    expect(optics.visible(pos + rig.up * 2, rig, null), false);
    expect(optics.visible(rig.eyeCenter - rig.forward, rig, null), false);
    for (final yaw in [-.72, 0.0, .83]) {
      final pose = vm.Matrix4.translation(pos)
        ..rotateY(yaw)
        ..scaleByDouble(.85, .85, .85, 1);
      final widths = <double>[];
      for (final eye in StereoEye.values) {
        final camera = rig.eyeCamera(eye);
        Offset edge(double x) => camera
            .worldToScreen(
              pose.transformed3(vm.Vector3(x, 0, 0)),
              eyeSize.toSize2D(),
            )!
            .toOffset();
        widths.add((edge(.35) - edge(-.35)).distance * 2.625);
        final uv = edge(0);
        final left = eye == StereoEye.left;
        final rect = Rect.fromCenter(
          center: Offset(
            (uv.dx / eyeSize.width + (left ? 0 : 1)) / 2,
            uv.dy / eyeSize.height,
          ),
          width: .0001,
          height: .0001,
        );
        optics.update(
          viewport,
          2.625,
          left: left ? rect : Rect.zero,
          right: left ? Rect.zero : rect,
        );
        expect(optics.visible(pos, rig, null), true);
        expect(optics.visible(pos + rig.screenRight * .02, rig, null), false);
      }
      widths.sort();
      expect(optics.widestEyePixels(rig, pose, .7), closeTo(widths.last, .01));
    }
  });

  test('texture density resists jitter and respects the quality budget', () {
    double next(double px, double now, {bool high = true}) =>
        VrWorldPanelHost.panelDensity(px, now, supersample: high);
    expect(next(720, 1.5), 1.5);
    expect(next(1150, 1.5), 2);
    expect(next(1050, 2), 2);
    expect(next(1050, 1.5), 1.5);
    expect(next(1500, 2, high: false), 1.5);
    expect(next(500, 1.5), 1.25);
    expect(next(310, 1.25), 1);
    expect(next(410, 1), 1);
    expect(next(double.nan, 1.5), 1.5);
  });

  test('compact 3D floating world dock and top grab rail remain visible in stereo', () {
    final rig = StereoHeadRig();
    final profile = VrViewerProfile();
    profile.applyTo(rig);
    final optics = VrWorldPanelOptics()..update(viewport, 1);
    const dockW = 0.50;
    const dockH = 0.16;
    const grip = VrWorldPanelHost.handleHeight;
    final placement = optics.placement(
      rig,
      width: dockW,
      height: dockH,
      grip: grip,
      withinReach: false,
      profile: profile,
    );
    final center =
        rig.eyeCenter +
        rig.forward * placement.distance +
        rig.screenRight * 0.15 +
        rig.up * -0.16;
    for (final x in [-dockW * .5, 0.0, dockW * .5]) {
      for (final y in [-dockH * .5, 0.0, dockH * .5 + grip * .5]) {
        final corner =
            center +
            rig.screenRight * (x * placement.scale) +
            rig.up * (y * placement.scale);
        expect(optics.visible(corner, rig, null), isTrue);
      }
    }
    // Mono 1D mode uses full viewport width & centerCamera() ray parity.
    final monoOptics = VrWorldPanelOptics()..update(viewport, 1, mono: true);
    expect(monoOptics.visible(center, rig, null), isTrue);
    final screenPt = rig
        .centerCamera()
        .worldToScreen(center, viewport.toSize2D())!;
    final ray = rig.centerCamera().screenPointToRay(
      screenPt,
      viewport.toSize2D(),
    );
    ray.direction.normalize();
    final expectedDir = (center - rig.eyeCenter)..normalize();
    expect(ray.direction.dot(expectedDir), closeTo(1.0, 1e-4));
  });

  testWidgets(
    'loss of the fingertip cancels physical contact and requires a fresh approach',
    (tester) async {
      await initializeTestScene(tester);
      final scene = fs.Scene()..environment = fs.EnvironmentMap.empty();
      final rig = StereoHeadRig();
      final profile = VrViewerProfile.frontalLowLatency();
      var taps = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: VrViewerProfileScope(
            profile: profile,
            onChanged: (_) {},
            child: StereoSceneView(
              scene: scene,
              rig: rig,
              gazeEnabled: false,
              showHomeControl: false,
              enableHaptics: false,
            ),
          ),
        ),
      );
      await tester.pump();
      final host = VrWorldPanelHost.maybeOf(
        tester.element(find.byType(fs.SceneView)),
      )!;
      host.open(
        id: 'near',
        withinReach: true,
        child: Material(
          child: SizedBox.expand(
            child: TextButton(
              onPressed: () => taps++,
              child: const Text('Aceptar'),
            ),
          ),
        ),
      );
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 40));
      }
      expect(host.physicalWidth, lessThan(.7));
      final origin = host.center!;
      final ray = vm.Ray.originDirection(
        rig.eyeCenter,
        (origin - rig.eyeCenter).normalized(),
      );
      expect(host.hitTest(ray)!.uv.dx, closeTo(.5, .001));
      expect(
        host.hitTest(ray)!.distance,
        closeTo((origin - rig.eyeCenter).length, .001),
      );
      var t = 100000;
      void feed(double gap, {bool valid = true, double pinch = 0}) {
        t += 40000;
        host.updateHand(
          right: true,
          captureUs: t,
          nowUs: t,
          tip: origin - rig.forward * gap,
          strength: pinch,
          indexExtended: true,
          hasMeasuredTip: valid,
          ray: ray,
        );
      }

      feed(.03);
      feed(.003);
      expect(host.ownsInteraction, true);
      feed(.03, valid: false);
      expect(host.ownsInteraction, false);
      feed(.003);
      feed(.03);
      await tester.pump();
      expect(taps, 0);
      // Each pump runs a scene tick with no bridge. Reacquire from in front.
      feed(.03);
      feed(.003);
      expect(host.ownsInteraction, true);
      feed(.03);
      await tester.pump();
      expect(taps, 1);
      feed(.003, valid: false);
      feed(.03, valid: false);
      await tester.pump();
      expect(taps, 1);
      feed(.03, valid: false);
      feed(.03, valid: false, pinch: .90);
      feed(.03, valid: false);
      await tester.pump();
      expect(taps, 2);

      // A head turn can clip a target without moving it. The ray still
      // intersects the panel mathematically, but neither eye draws the target.
      host.updateViewport(
        viewport,
        1,
        left: const Rect.fromLTWH(.02, .02, .06, .12),
        right: const Rect.fromLTWH(.52, .02, .06, .12),
      );
      expect(host.hitTest(ray), isNotNull);
      host.pointerHover(ray);
      expect(host.lastHit, isNull);
      host.activateRay(ray);
      feed(.03);
      feed(.003);
      feed(.03);
      feed(.03, valid: false, pinch: .9);
      feed(.03, valid: false);
      expect(host.ownsInteraction, isFalse);
      await tester.pump();
      expect(taps, 2);

      host.updateViewport(viewport, 1);
      host.activateRay(ray);
      await tester.pump();
      expect(taps, 3);
      host.close();
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 15));
    },
    skip: !const bool.fromEnvironment('VRLIZATE_SCENE_GPU_TEST'),
  );
}
