import 'dart:ui';
import 'package:flutter_scene/scene.dart' show SizeToSize2D, Vector2ToOffset;
import 'package:flutter_test/flutter_test.dart';
import 'package:vector_math/vector_math.dart' as vm;
import 'package:vrlizate_scene/src/stereo_head_rig.dart';
import 'package:vrlizate_scene/src/vr_viewer_profile.dart';
import 'package:vrlizate_scene/src/vr_world_panel_passthrough.dart';

void main() {
  const viewport = Size(1000, 520);
  const eye = Size(500, 520);
  test('full passthrough leaves only the visible world panel in each eye', () {
    final rig = StereoHeadRig(
      eyeCenter: vm.Vector3.zero(),
      stereoImageInset: 0,
    );
    final center = vm.Vector3(0, 0, -1.5);
    final model = vm.Matrix4.translation(center);
    for (final profile in [null, VrViewerProfile(lensDistortionK1: .18)]) {
      final mask = vrWorldCameraMask(viewport, rig, model, profile);
      for (final side in StereoEye.values) {
        final pos = rig
            .eyeCamera(side)
            .worldToScreen(center, eye.toSize2D())!
            .toOffset();
        final offset = Offset(side == StereoEye.left ? 0 : 500, 0);
        expect(mask.contains(pos + offset), isFalse);
        expect(mask.contains(const Offset(15, 35) + offset), isTrue);
      }
    }
    rig.setOrientation(3.14, 0);
    final behind = vrWorldCameraMask(viewport, rig, model, null);
    expect(behind.contains(const Offset(250, 260)), isTrue);
    expect(behind.contains(const Offset(750, 260)), isTrue);
  });
}
