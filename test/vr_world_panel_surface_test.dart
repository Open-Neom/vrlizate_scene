import 'package:flutter/material.dart';
import 'package:flutter_scene/scene.dart' as fs;
import 'package:flutter_test/flutter_test.dart';
import 'package:vector_math/vector_math.dart' as vm;
import 'package:vrlizate_scene/src/stereo_head_rig.dart';
import 'package:vrlizate_scene/src/vr_world_panel_surface.dart';

import 'support/initialize_test_scene.dart';

void main() {
  testWidgets('two eyes share one live surface and one UV input target', (
    tester,
  ) async {
    await initializeTestScene(tester);
    expect(fs.Scene.isReadyToRender, isTrue);
    final hits = <int>[];
    final panel = VrWorldPanelSurface(
      id: 'test',
      widthMeters: 1.2,
      heightMeters: .75,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final i in [0, 1])
            Expanded(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => hits.add(i),
                child: ColoredBox(color: i == 0 ? Colors.blue : Colors.green),
              ),
            ),
        ],
      ),
    );
    final scene = fs.Scene()..environment = fs.EnvironmentMap.empty();
    final rig = StereoHeadRig();
    final center = rig.eyeCenter + rig.forward * 1.1;
    panel.node.localTransform = vm.Matrix4.translation(center);
    scene.root.add(panel.node);
    await tester.pumpWidget(
      MaterialApp(
        home: fs.SceneView(scene, viewsBuilder: (_) => rig.buildStereoViews()),
      ),
    );
    await tester.pump();
    expect(find.byType(fs.WidgetTexture), findsOneWidget);
    expect(panel.component.input, fs.WidgetInput.manual);
    // Tilting down can put the backplate's center ahead of the texture's
    // center. Sorting both as display-referred would draw the plate last.
    for (final name in ['world_panel_back', 'world_panel_handle']) {
      final housing = panel.node.children.firstWhere((n) => n.name == name);
      final ink = housing.mesh!.primitives.single.material as fs.UnlitMaterial;
      expect(ink.displayReferred, isFalse);
      expect(ink.alphaMode, fs.AlphaMode.opaque);
    }
    expect(panel.component.size.aspectRatio, closeTo(1.2 / .75, 1e-9));
    panel.tap(const Offset(.25, .5), pointer: 11);
    panel.tap(const Offset(.75, .5), pointer: 12);
    await tester.pump(const Duration(milliseconds: 50));
    expect(hits, [0, 1]);
    panel.down(const Offset(.25, .5), pointer: 13);
    panel.cancel(pointer: 13);
    await tester.pump();
    expect(hits, [0, 1]);
    // Detach the capture when the world closes, including a pending upload.
    scene.root.remove(panel.node);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 15));
  }, skip: !const bool.fromEnvironment('VRLIZATE_SCENE_GPU_TEST'));
}
