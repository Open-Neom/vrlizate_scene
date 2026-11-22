import 'package:flutter_scene/scene.dart' as fs;
import 'package:flutter_test/flutter_test.dart';
import 'package:vector_math/vector_math.dart' as vm;
import 'package:vrlizate_scene/vrlizate_scene.dart';

void main() {
  group('VrWaterSurfaceClassifier', () {
    test('detects water surfaces accurately without false positives on rims or props', () {
      expect(
        VrWaterSurfaceClassifier.isWaterSurface(prototypeId: 'sacred_lake'),
        isTrue,
      );
      expect(
        VrWaterSurfaceClassifier.isWaterSurface(nodeName: 'CourtyardWater'),
        isTrue,
      );
      expect(
        VrWaterSurfaceClassifier.isWaterSurface(materialName: 'OasisPoolMat'),
        isTrue,
      );
      expect(
        VrWaterSurfaceClassifier.isWaterSurface(prototypeId: 'lago_central'),
        isTrue,
      );

      // Exclusions: structural props near water or substrings.
      expect(
        VrWaterSurfaceClassifier.isWaterSurface(prototypeId: 'pool_rim'),
        isFalse,
      );
      expect(
        VrWaterSurfaceClassifier.isWaterSurface(prototypeId: 'water_wheel'),
        isFalse,
      );
      expect(
        VrWaterSurfaceClassifier.isWaterSurface(prototypeId: 'wooden_seating'),
        isFalse,
      );
      expect(
        VrWaterSurfaceClassifier.isWaterSurface(prototypeId: 'river_bridge'),
        isFalse,
      );
      expect(
        VrWaterSurfaceClassifier.isWaterSurface(prototypeId: 'temple_pillar'),
        isFalse,
      );
    });
  });

  group('VrAnimatedWaterController', () {
    test('calibrates Fresnel water optics and cycles ripple phase cleanly headless', () {
      final mat = fs.PhysicallyBasedMaterial()..roughnessFactor = 0.65;
      final ctrl = VrAnimatedWaterController(frameIntervalSeconds: 0.1);
      ctrl.register(mat);

      expect(ctrl.materialCount, 1);
      expect(mat.ior, closeTo(1.333, 1e-4));
      expect(mat.roughnessFactor, lessThanOrEqualTo(0.14));
      expect(mat.normalTextureTransform.scale.x, closeTo(8.0, 1e-4));

      final beforeFrame = ctrl.activeFrameIndex;
      ctrl.update(0.1);
      expect(ctrl.activeFrameIndex, isNot(beforeFrame));
      ctrl.clear();
      expect(ctrl.materialCount, 0);
    });
  });

  group('VrAtmosphericFogProfile', () {
    test('applies biome-calibrated height fog and updates dynamically with horizon', () {
      final fog = fs.Fog();
      final valley = VrAtmosphericFogProfile.forWorldId('bosque_lluvioso');
      valley.applyToFog(fog);

      expect(fog.enabled, isTrue);
      expect(fog.mode, fs.FogMode.exponential);
      expect(fog.density, greaterThan(0.003));
      expect(fog.heightFalloff, greaterThan(0));
      expect(fog.sunInScatter, greaterThan(0.15));

      final duskHorizon = vm.Vector3(0.85, 0.42, 0.22);
      VrAtmosphericFogProfile.syncDynamicHorizonFog(
        fog,
        horizonColor: duskHorizon,
        sunAltitude: 0.08,
      );
      expect(fog.color.x, closeTo(0.85, 1e-5));
      expect(fog.sunInScatter, greaterThan(0.2));
    });
  });
}
