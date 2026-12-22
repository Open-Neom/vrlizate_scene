import 'package:flutter_test/flutter_test.dart';
import 'package:vector_math/vector_math.dart' as vm;
import 'package:vrlizate/vrlizate.dart' show VrHandPosture, VrPinchFinger;
import 'package:vrlizate_scene/src/simulated_finger_pose.dart';
import 'package:vrlizate_scene/src/vr_spatial_tracking.dart';

VrTrackedHandSample _sample(VrHandPosture posture, [VrPinchFinger? contact]) =>
    VrTrackedHandSample(
      headRelativeMeters: vm.Vector3(.12, -.1, -.6),
      confidence: .95,
      posture: posture,
      fingerPinchStrengths: {if (contact != null) contact: 1.0},
    );

vm.Vector3 _end(vm.Matrix4 m, [double sign = 1]) {
  final axis = m.getColumn(1).xyz;
  return m.getTranslation() +
      axis *
          (sign * (SimulatedFingerPose.segmentLength / 2 - .002 / axis.length));
}

void main() {
  test(
    'both hands maintain connected joints and positive winding in every pose',
    () {
      final pose = SimulatedFingerPose();
      final original = pose.segments.toList();
      for (final posture in VrHandPosture.values) {
        for (final side in [-1.0, 1.0]) {
          pose.solve(_sample(posture), side, 0);
          for (var i = 0; i < 10; i++) {
            final m = pose.segments[i];
            expect(m, same(original[i]));
            expect(m.determinant(), greaterThan(0));
            if (i.isEven) {
              final distal = pose.segments[i + 1];
              expect(_end(m).distanceTo(_end(distal, -1)), lessThan(1e-6));
            }
          }
        }
      }
    },
  );

  test('pinch reaches the actual selected fingertip for either hand', () {
    final pose = SimulatedFingerPose();
    for (final finger in VrPinchFinger.values) {
      final sample = _sample(VrHandPosture.pinch, finger);
      for (final side in [-1.0, 1.0]) {
        pose.solve(sample, side, 0);
        expect(_end(pose.segments[1]).distanceTo(pose.tip), lessThan(.009));
        expect(
          _end(pose.segments[3 + 2 * finger.index]).distanceTo(pose.tip),
          lessThan(1e-6),
        );
        expect(sample.primaryPinchFinger, finger);
      }
    }
  });

  test('a closed fist cannot light a false pinch and the other batch stays independent', () {
    final pose = SimulatedFingerPose();
    final batch = List.generate(10, (_) => vm.Matrix4.identity());
    pose.solve(_sample(VrHandPosture.openPalm), 1, 0);
    pose.copyToBatch(batch);
    final closed = _sample(VrHandPosture.fist, VrPinchFinger.middleFinger);
    pose.solve(closed, -1, 0);
    expect(closed.isPrimaryPinching, isFalse);
    expect(_end(batch[3]).z, lessThan(-.06));
    expect(pose.tip.z, greaterThan(-.02));
  });
}
