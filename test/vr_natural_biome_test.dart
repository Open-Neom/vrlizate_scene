import 'package:flutter_scene/scene.dart' as fs;
import 'package:flutter_test/flutter_test.dart';
import 'package:vrlizate_scene/vrlizate_scene.dart';

void main() {
  test('a world keeps its height fog and explicit off across tier changes', () {
    const look = VrLook(inheritFog: true);
    expect(look, isNot(equals(const VrLook())));
    for (final density in [0.0, .00261]) {
      final state = fs.EnvironmentSettings()
        ..fogEnabled = density > 0
        ..fogDensity = density
        ..fogSunInScatter = .35
        ..fogSkyColorInfluence = .5;
      for (final tier in [
        VrQualityPreset.high,
        VrQualityPreset.low,
        VrQualityPreset.high,
      ]) {
        look.applyTo(state, tier);
        expect(state.fogEnabled, density > 0);
        expect(state.fogDensity, closeTo(density, 1e-7));
        expect(state.fogSunInScatter, closeTo(.35, 1e-7));
        expect(state.fogSkyColorInfluence, .5);
      }
      const VrLook().applyTo(state, VrQualityPreset.high);
      expect(state.fogEnabled, isFalse);
    }
  });

  test('mask has cutouts and opaque leaves, and is reproducible', () {
    final pixels = VrLeafClusters.createMask();
    expect(pixels, orderedEquals(VrLeafClusters.createMask()));
    var covered = 0;
    for (int i = 3; i < pixels.length; i += 4) {
      if (pixels[i] == 255) covered++;
    }
    expect(covered / (pixels.length / 4), inInclusiveRange(.2, .8));
  });

  test('each far crown retains the same branch coordinates and colors', () {
    const volumes = [
      VrCrownVolume(0, 2, 0, 1, 2, 1),
      VrCrownVolume(2, 3, 0, 1, 1, 1, near: 22, far: 11),
    ];
    final a = VrLeafClusters.buildData(volumes, distant: false);
    final b = VrLeafClusters.buildData(volumes, distant: true);
    expect(a.indices.length ~/ 3, 120);
    expect(b.indices.length ~/ 3, 58);
    var offsetA = 0, offsetB = 0;
    for (final volume in volumes) {
      final count = volume.far * 4;
      for (final (near, far, stride) in [
        (a.positions, b.positions, 3),
        (a.colors, b.colors, 4),
        (a.normals, b.normals, 3),
      ]) {
        expect(
          far.sublist(offsetB * stride, (offsetB + count) * stride),
          orderedEquals(
            near.sublist(offsetA * stride, (offsetA + count) * stride),
          ),
        );
      }
      offsetA += volume.near * 4;
      offsetB += count;
    }
  });
}
