import 'package:flutter_test/flutter_test.dart';
import 'package:vector_math/vector_math.dart' as vm;
import 'package:vrlizate_scene/vrlizate_scene.dart';

List<vm.Vector2> _buildProjectedHand({
  double cx = 200.0,
  double cy = 240.0,
  double palmSpanPx = 80.0,
}) {
  final pts = List<vm.Vector2>.filled(21, vm.Vector2.zero());
  pts[0] = vm.Vector2(cx, cy + palmSpanPx * 0.5); // wrist
  // Thumb
  pts[1] = vm.Vector2(cx + palmSpanPx * 0.28, cy + palmSpanPx * 0.28);
  pts[2] = vm.Vector2(cx + palmSpanPx * 0.48, cy + palmSpanPx * 0.05);
  pts[3] = vm.Vector2(cx + palmSpanPx * 0.62, cy - palmSpanPx * 0.16);
  pts[4] = vm.Vector2(cx + palmSpanPx * 0.72, cy - palmSpanPx * 0.32);
  // Index
  pts[5] = vm.Vector2(cx + palmSpanPx * 0.25, cy - palmSpanPx * 0.45);
  pts[6] = vm.Vector2(cx + palmSpanPx * 0.25, cy - palmSpanPx * 0.90);
  pts[7] = vm.Vector2(cx + palmSpanPx * 0.25, cy - palmSpanPx * 1.18);
  pts[8] = vm.Vector2(cx + palmSpanPx * 0.25, cy - palmSpanPx * 1.42);
  // Middle
  pts[9] = vm.Vector2(cx, cy - palmSpanPx * 0.50);
  pts[10] = vm.Vector2(cx, cy - palmSpanPx * 0.98);
  pts[11] = vm.Vector2(cx, cy - palmSpanPx * 1.28);
  pts[12] = vm.Vector2(cx, cy - palmSpanPx * 1.54);
  // Ring
  pts[13] = vm.Vector2(cx - palmSpanPx * 0.24, cy - palmSpanPx * 0.44);
  pts[14] = vm.Vector2(cx - palmSpanPx * 0.24, cy - palmSpanPx * 0.88);
  pts[15] = vm.Vector2(cx - palmSpanPx * 0.24, cy - palmSpanPx * 1.16);
  pts[16] = vm.Vector2(cx - palmSpanPx * 0.24, cy - palmSpanPx * 1.38);
  // Pinky
  pts[17] = vm.Vector2(cx - palmSpanPx * 0.46, cy - palmSpanPx * 0.30);
  pts[18] = vm.Vector2(cx - palmSpanPx * 0.46, cy - palmSpanPx * 0.65);
  pts[19] = vm.Vector2(cx - palmSpanPx * 0.46, cy - palmSpanPx * 0.86);
  pts[20] = vm.Vector2(cx - palmSpanPx * 0.46, cy - palmSpanPx * 1.04);
  return pts;
}

void main() {
  group('VrArHandOcclusionMask (Phase 2 AR Hand Occlusion)', () {
    test('occludes virtual 3D points behind the real palm and index finger', () {
      final hand = VrProjectedHandOccluder(
        joints21: _buildProjectedHand(cx: 200, cy: 240, palmSpanPx: 80),
        palmDepthMeters: 0.40,
      );

      // Virtual stroke at 0.85 m right behind palm center -> occluded!
      expect(
        VrArHandOcclusionMask.isPointOccludedByHands(
          px: 200,
          py: 225,
          virtualDistanceMeters: 0.85,
          hands: [hand],
        ),
        isTrue,
      );

      // Virtual stroke at 0.85 m right behind extended index phalanx -> occluded!
      expect(
        VrArHandOcclusionMask.isPointOccludedByHands(
          px: 220,
          py: 145,
          virtualDistanceMeters: 0.85,
          hands: [hand],
        ),
        isTrue,
      );

      // Virtual stroke far to the side of the hand -> NOT occluded!
      expect(
        VrArHandOcclusionMask.isPointOccludedByHands(
          px: 40,
          py: 40,
          virtualDistanceMeters: 0.85,
          hands: [hand],
        ),
        isFalse,
      );
    });

    test('does NOT occlude virtual objects positioned in front of the hand', () {
      final hand = VrProjectedHandOccluder(
        joints21: _buildProjectedHand(cx: 200, cy: 240, palmSpanPx: 80),
        palmDepthMeters: 0.55,
      );

      // Virtual object at 0.35 m is CLOSER than the 0.55 m hand -> visible!
      expect(
        VrArHandOcclusionMask.isPointOccludedByHands(
          px: 200,
          py: 225,
          virtualDistanceMeters: 0.35,
          hands: [hand],
        ),
        isFalse,
      );
    });
  });
}
