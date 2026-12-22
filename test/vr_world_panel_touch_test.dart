import 'package:flutter/material.dart';
import 'package:flutter_scene/scene.dart' as fs;
import 'package:flutter_test/flutter_test.dart';
import 'package:vector_math/vector_math.dart' as vm;
import 'package:vrlizate_scene/vrlizate_scene.dart';

import 'support/initialize_test_scene.dart';

void main() {
  testWidgets(
    'touching the same panel control from either eye dispatches once, respecting lens masks',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1000, 600));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await initializeTestScene(tester);
      final scene = fs.Scene()..environment = fs.EnvironmentMap.empty();
      final rig = StereoHeadRig();
      final profile = VrViewerProfile(
        lensDistortionK1: .3,
        lensDistortionK2: .09,
        apertureRadius: .72,
      );
      var activated = 0, wrong = 0, background = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Padding(
              padding: const EdgeInsets.fromLTRB(40, 16, 24, 30),
              child: VrViewerProfileScope(
                onChanged: (_) {},
                profile: profile,
                child: StereoSceneView(
                  scene: scene,
                  rig: rig,
                  enableHaptics: false,
                  gazeEnabled: false,
                  showHomeControl: false,
                  onGazeSelect: (_) => background++,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      final viewport = find.byKey(const ValueKey('vr_world_panel_touch'));
      expect(viewport, findsNothing);
      final host = VrWorldPanelHost.maybeOf(
        tester.element(find.byType(fs.SceneView)),
      )!;
      host.open(
        id: 'actions',
        child: Material(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: TextButton(
                  onPressed: () => wrong++,
                  child: const Text('Otra acción'),
                ),
              ),
              Expanded(
                child: TextButton(
                  onPressed: () => activated++,
                  child: const Text('Volver a controles 1D'),
                ),
              ),
            ],
          ),
        ),
      );
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 60));
      }
      expect(viewport, findsOneWidget);
      final bounds = tester.getRect(viewport);
      final eyeSize = Size(bounds.width * .5, bounds.height);
      final location = host.node!.globalTransform.transformed3(
        vm.Vector3(.11, 0, 0),
      );
      final filter = tester.widget<VrStereoCompositePostProcess>(
        find.byType(VrStereoCompositePostProcess),
      );
      for (final warp in [false, true]) {
        // Exercise both outcomes of the shader binding, including hosts without the filter.
        filter.onFilterActiveChanged!(warp);
        for (final eye in StereoEye.values) {
          final left = eye == StereoEye.left;
          final source = rig
              .eyeCamera(eye)
              .worldToScreen(location, eyeSize.toSize2D())!
              .toOffset();
          final shown = warp
              ? VrLensWarpMath.displayEyePoint(
                  source,
                  eyeSize,
                  left: left,
                  profile: profile,
                  inset: rig.stereoImageInset,
                )!
              : source;
          final before = activated;
          await tester.tapAt(
            bounds.topLeft + Offset(left ? 0 : eyeSize.width, 0) + shown,
          );
          await tester.pump();
          expect(activated, before + 1, reason: '${eye.name}, warp $warp');
          expect(wrong, 0);
          expect(background, 0);
        }
      }
      // Select a black pixel whose unmasked ray really would intersect the widget.
      Offset? blocked;
      final cam = rig.eyeCamera(StereoEye.left);
      for (var x = 3; x < eyeSize.width && blocked == null; x += 4) {
        for (var y = 3; y < eyeSize.height; y += 4) {
          final point = Offset(x.toDouble(), y.toDouble());
          final s = VrLensWarpMath.evaluate(
            screenUv: Offset(x / bounds.width, y / bounds.height),
            viewportSize: bounds.size,
            profile: profile,
            stereoImageInsetOverride: rig.stereoImageInset,
          );
          if (s.apertureMask > 0 || s.greenBorderMask <= 0) continue;
          final ray = cam.screenPointToRay(
            vm.Vector2(
              s.greenEyeUv.dx * eyeSize.width,
              s.greenEyeUv.dy * eyeSize.height,
            ),
            eyeSize.toSize2D(),
          );
          ray.direction.normalize();
          final hit = host.hitTest(ray);
          if (hit != null && !hit.handle) {
            blocked = point;
            break;
          }
        }
      }
      expect(blocked, isNotNull);
      await tester.tapAt(bounds.topLeft + blocked!);
      await tester.pump();
      expect(activated, 4);
      expect(wrong, 0);
      expect(background, 0);
      host.close();
      await tester.pump();
      expect(viewport, findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 15));
    },
    skip: !const bool.fromEnvironment('VRLIZATE_SCENE_GPU_TEST'),
  );
}
