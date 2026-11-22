import 'dart:ui' as ui;

import 'package:flutter_scene/scene.dart' as fs;
import 'package:flutter_test/flutter_test.dart';
import 'package:vector_math/vector_math.dart' as vm;
import 'package:vrlizate/vrlizate.dart' as core;
import 'package:vrlizate_scene/vrlizate_scene.dart';

class _PhotoKtx2SpyResources extends VrRetainedResourceFactory {
  final List<PbrAssetSet> appliedSets = [];
  final List<vm.Vector2> appliedColorTiles = [];
  final List<double> appliedMetallics = [];

  @override
  fs.Scene? createScene() => null;

  @override
  fs.Geometry? createGeometry(
    core.Geometry geometry, {
    bool wireframe = false,
  }) => null;

  @override
  fs.Material? createMaterial({required bool unlit}) =>
      unlit ? fs.UnlitMaterial() : fs.PhysicallyBasedMaterial();

  @override
  void updateMaterial(fs.Material? target, core.VRMaterial source) {}

  @override
  Future<fs.Mesh?> createSurface(VrRetainedSurface surface) async => null;

  @override
  void setAmbient(fs.Scene? scene, vm.Vector3 radiance) {}

  @override
  bool get supportsPhotoKtx2 => true;

  @override
  Future<bool> applyPhotoPbrAssetSet(
    fs.Material? target, {
    required PbrAssetSet assetSet,
    required bool Function() isCurrent,
    required double normalScale,
    required double metallic,
    required vm.Vector2 colorTiles,
    required vm.Vector2 normalTiles,
    required vm.Vector2 mrTiles,
  }) async {
    appliedSets.add(assetSet);
    appliedColorTiles.add(colorTiles);
    appliedMetallics.add(metallic);
    return true;
  }
}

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

  group('RetainedSceneAdapter KTX2 photo-PBR auto-promotion', () {
    test('routes 3-map photo-scanned PBRMaterial asset paths through KTX2 cook pipeline once', () async {
      final scene = core.Scene();
      final mat = core.PBRMaterial(
        color: const ui.Color(0xFFBDC8D1),
        metallic: 0.0,
        roughness: 0.8,
        colorMap: core.VRTexture(
          assetPath: 'assets/textures/Bricks089/Bricks089_1K-JPG_Color.jpg',
          repeatU: 6,
          repeatV: 2.5,
        ),
        normalMap: core.VRTexture(
          assetPath: 'assets/textures/Bricks089/Bricks089_1K-JPG_NormalGL.jpg',
          repeatU: 6,
          repeatV: 2.5,
        ),
        metallicRoughnessMap: core.VRTexture(
          assetPath: 'assets/textures/Bricks089/Bricks089_1K-JPG_Roughness.jpg',
          repeatU: 6,
          repeatV: 2.5,
        ),
      );
      scene.add(
        core.LitMeshNode(
          name: 'temple_wall',
          geometry: core.SharedPrimitives.unitCube,
          material: mat,
        ),
      );

      final spy = _PhotoKtx2SpyResources();
      final adapter = VrRetainedSceneAdapter(source: scene, resources: spy);
      adapter.sync();
      await adapter.pendingTextures;
      // Second sync with unchanged asset paths must not re-cook.
      adapter.sync();
      await adapter.pendingTextures;

      expect(spy.appliedSets.length, 1);
      expect(
        spy.appliedSets.single.colorAsset,
        'assets/textures/Bricks089/Bricks089_1K-JPG_Color.jpg',
      );
      expect(spy.appliedColorTiles.single.x, closeTo(6.0, 1e-6));
      expect(spy.appliedColorTiles.single.y, closeTo(2.5, 1e-6));
      expect(spy.appliedMetallics.single, 0.0);

      adapter.dispose();
    });
  });
}
