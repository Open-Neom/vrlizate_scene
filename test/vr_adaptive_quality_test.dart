import 'package:flutter_scene/scene.dart' show AntiAliasingMode;
import 'package:flutter_test/flutter_test.dart';
import 'package:vrlizate_scene/src/quality_preset.dart';
import 'package:vrlizate_scene/src/vr_frame_quality.dart';
import 'package:vrlizate_scene/src/vr_graphics_comfort_settings.dart';

void main() {
  test('HUD, turn and comfort notifications preserve pressure reduction', () {
    final settings = VrGraphicsComfortSettings();
    addTearDown(settings.dispose);
    final quality = VrAdaptiveQuality(VrQualityPreset.high)..reduce();
    settings.addListener(() {
      quality.updatePreference(
        settings.resolvePreset(VrQualityPreset.high, isHandheldMono: false),
        dynamicScaling: true,
      );
    });
    settings.showPerformanceHud = true;
    expect(quality.current, same(VrQualityPreset.medium));
    settings.turnMode = VrTurnMode.snap30;
    settings.comfortVignetteEnabled = false;
    expect(quality.current, same(VrQualityPreset.medium));
    settings.qualityOverride = VrQualityTier.low;
    expect(quality.current, same(VrQualityPreset.low));
    settings.qualityOverride = VrQualityTier.ultra;
    expect(quality.current, same(VrQualityPreset.medium));
    quality.recover();
    expect(quality.current, same(VrQualityPreset.high));
    quality.recover();
    expect(quality.current, same(VrQualityPreset.ultra));
  });

  test('a 1D boost cannot defeat pressure at the stereo floor', () {
    final settings = VrGraphicsComfortSettings();
    addTearDown(settings.dispose);
    final quality = VrAdaptiveQuality(VrQualityPreset.low)..reduce();
    void display(bool mono) {
      quality.updatePreference(
        settings.resolvePreset(VrQualityPreset.low, isHandheldMono: mono),
        dynamicScaling: true,
      );
    }

    display(true);
    expect(quality.current, same(VrQualityPreset.low));
    quality.recover();
    expect(quality.current, same(VrQualityPreset.medium));
    display(false);
    quality.recover();
    expect(quality.current, same(VrQualityPreset.low));
  });

  test('changing scene budget respects pressure and custom preset caps', () {
    const custom = VrQualityPreset(
      tier: VrQualityTier.ultra,
      pixelRatioScale: .75,
      antiAliasing: AntiAliasingMode.none,
      shadowMapResolution: 384,
      bloomEnabled: false,
    );
    final quality = VrAdaptiveQuality(VrQualityPreset.high)..reduce();
    quality.updatePreference(custom, dynamicScaling: true);
    final limited = quality.current;
    expect(limited.tier, VrQualityTier.medium);
    expect(limited.shadowMapResolution, 384);
    quality.updatePreference(custom, dynamicScaling: true);
    expect(quality.current, same(limited));
    quality.recover();
    expect(quality.current.tier, VrQualityTier.high);
    expect(quality.current.antiAliasing, AntiAliasingMode.none);
    expect(quality.current.pixelRatioScale, .75);
    quality.recover();
    expect(quality.current, same(custom));
  });

  test('fixed-quality comparisons use the selected budget', () {
    final quality = VrAdaptiveQuality(VrQualityPreset.high)..reduce();
    quality.updatePreference(VrQualityPreset.high, dynamicScaling: false);
    expect(quality.current, same(VrQualityPreset.high));
    quality.updatePreference(VrQualityPreset.high, dynamicScaling: true);
    expect(quality.current, same(VrQualityPreset.high));
  });
}
