import 'package:vector_math/vector_math.dart' as vm;
import 'package:vrlizate_scene/vrlizate_scene.dart';

/// Minimal example demonstrating AR room plane and lighting estimates
/// provided by `vrlizate_scene`.
VrRoomPlane buildSampleWallPlane() {
  return VrRoomPlane(
    id: 'wall_north',
    isVertical: true,
    center: vm.Vector3(0, 1.5, -2.5),
    extentX: 3.2,
    extentZ: 2.4,
    normal: vm.Vector3(0, 0, 1),
  );
}

void main() {
  final wall = buildSampleWallPlane();
  final light = VrRoomLightEstimate.neutral;
  assert(wall.isVertical && light.mainLightIntensity > 0);
}
