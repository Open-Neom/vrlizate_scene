import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vrlizate_scene/vrlizate_scene.dart';

void main() {
  group('VrGraphicsComfortSettings', () {
    test('resolves 1D handheld sharpness boost and explicit tier overrides', () {
      final settings = VrGraphicsComfortSettings();

      // In 1D single-camera mode, low tier promotes safely to medium (50% fewer draw calls).
      expect(
        settings.resolvePreset(VrQualityPreset.low, isHandheldMono: true),
        VrQualityPreset.medium,
      );
      // In stereo VR, low tier stays conservative to protect 60-90 Hz frame times.
      expect(
        settings.resolvePreset(VrQualityPreset.low, isHandheldMono: false),
        VrQualityPreset.low,
      );

      // Explicit user override (e.g. Ultra 1.15x SSAA) wins in both modes.
      settings.qualityOverride = VrQualityTier.ultra;
      expect(
        settings.resolvePreset(VrQualityPreset.low, isHandheldMono: false),
        VrQualityPreset.ultra,
      );
      expect(
        settings.resolvePreset(VrQualityPreset.medium, isHandheldMono: true),
        VrQualityPreset.ultra,
      );
    });

    test('resolves Qualcomm SGSR 1 auto and manual spatial upscaling modes', () {
      final settings = VrGraphicsComfortSettings();

      // Auto SGSR: activates mobileQuality (0.82x) in stereo VR on low/medium,
      // keeps 1D mono and high/ultra at native 1.0x clarity.
      expect(
        settings.resolveSgsrConfig(VrQualityPreset.medium, isStereo: true),
        VrSgsrUpscaleConfig.mobileQuality,
      );
      expect(
        settings.resolveSgsrConfig(VrQualityPreset.medium, isStereo: false),
        VrSgsrUpscaleConfig.disabled,
      );
      expect(
        settings.resolveSgsrConfig(VrQualityPreset.ultra, isStereo: true),
        VrSgsrUpscaleConfig.disabled,
      );

      settings.sgsrMode = VrSgsrMode.balanced;
      expect(
        settings.resolveSgsrConfig(VrQualityPreset.high, isStereo: false),
        VrSgsrUpscaleConfig.mobileBalanced,
      );
      settings.sgsrMode = VrSgsrMode.performance;
      expect(
        settings.resolveSgsrConfig(VrQualityPreset.high, isStereo: true),
        VrSgsrUpscaleConfig.mobilePerformance,
      );
      settings.sgsrMode = VrSgsrMode.off;
      expect(
        settings.resolveSgsrConfig(VrQualityPreset.low, isStereo: true),
        VrSgsrUpscaleConfig.disabled,
      );
    });

    test('computes anti-nausea stereo comfort vignette only during rapid VR motion', () {
      final settings = VrGraphicsComfortSettings();

      // Idle or gentle motion -> 0.0 (100% open FOV).
      expect(
        settings.computeComfortVignetteTarget(
          yawRateRadPerSec: 0.2,
          linearSpeedMetersPerSec: 1.4,
          isStereo: true,
        ),
        0.0,
      );

      // Fast yaw turn in stereo VR -> progressive peripheral vignette up to 0.38.
      final fastTurn = settings.computeComfortVignetteTarget(
        yawRateRadPerSec: 2.4,
        linearSpeedMetersPerSec: 0.0,
        isStereo: true,
      );
      expect(fastTurn, closeTo(0.38, 1e-6));

      // 1D handheld flat screen -> never vignettes.
      expect(
        settings.computeComfortVignetteTarget(
          yawRateRadPerSec: 2.4,
          linearSpeedMetersPerSec: 5.5,
          isStereo: false,
        ),
        0.0,
      );

      // Disabled by user -> always 0.0.
      settings.comfortVignetteEnabled = false;
      expect(
        settings.computeComfortVignetteTarget(
          yawRateRadPerSec: 3.0,
          linearSpeedMetersPerSec: 6.0,
          isStereo: true,
        ),
        0.0,
      );
    });

    test('formats compact live frame telemetry cleanly', () {
      const m = VrLiveFrameMetrics(
        fps: 89.6,
        frameMs: 11.16,
        tier: VrQualityTier.high,
        sgsrScale: 0.75,
        isStereo: true,
      );
      expect(m.compactLabel, '90 FPS · 11.2 ms · ALTA · SGSR 0.75× · VR');
    });

    test('exposes VR optical viewport margin presets & GPU pixel savings', () {
      final settings = VrGraphicsComfortSettings();
      expect(settings.vrViewportMarginPreset, VrViewportMarginPreset.standard);
      expect(VrViewportMarginPreset.none.estimatedGpuPixelSavingsPercent, 0);
      expect(
        VrViewportMarginPreset.standard.estimatedGpuPixelSavingsPercent,
        21,
      );
      expect(
        VrViewportMarginPreset.comfortable.estimatedGpuPixelSavingsPercent,
        33,
      );
      expect(
        VrViewportMarginPreset.compact.estimatedGpuPixelSavingsPercent,
        44,
      );

      settings.vrViewportMarginPreset = VrViewportMarginPreset.compact;
      expect(settings.vrViewportMarginPreset, VrViewportMarginPreset.compact);
      settings.resetToDefaults();
      expect(settings.vrViewportMarginPreset, VrViewportMarginPreset.standard);
    });
  });

  group('VrStereoSafeViewportFrame', () {
    testWidgets(
      'applies pure-black optical padding in VR stereo, prevents double-padding, '
      'absorbs notch insets, and stays full-bleed in 1D handheld mode',
      (tester) async {
        tester.view.physicalSize = const Size(1000, 500);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);
        final settings = VrGraphicsComfortSettings();
        Size? observedSize;
        EdgeInsets? observedPadding;

        Widget buildProbe({
          required bool isStereo,
          Color background = const Color(0xff000000),
        }) {
          return MediaQuery(
            data: const MediaQueryData(
              size: Size(1000, 500),
              padding: EdgeInsets.only(left: 32, top: 10),
            ),
            child: Directionality(
              textDirection: TextDirection.ltr,
              child: Center(
                child: SizedBox(
                  width: 1000,
                  height: 500,
                  child: VrStereoSafeViewportFrame(
                    isStereoOverride: isStereo,
                    backgroundColor: background,
                    settings: settings,
                    // Nested frame must NOT double-pad.
                    child: VrStereoSafeViewportFrame(
                      isStereoOverride: isStereo,
                      settings: settings,
                      child: LayoutBuilder(
                        builder: (context, constraints) {
                          observedSize = constraints.biggest;
                          observedPadding = MediaQuery.paddingOf(context);
                          return const SizedBox.expand();
                        },
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
        }

        // 1) 1D handheld -> 0 px margin, full-bleed 1000x500.
        await tester.pumpWidget(buildProbe(isStereo: false));
        expect(find.byKey(const ValueKey('vr_stereo_safe_viewport_frame')), findsNothing);
        expect(observedSize, const Size(1000, 500));
        expect(observedPadding, const EdgeInsets.only(left: 32, top: 10));

        // 2) VR stereo (standard 6% X, 5% Y) -> 60 px X & 25 px Y pure OLED black border.
        await tester.pumpWidget(buildProbe(isStereo: true));
        expect(find.byKey(const ValueKey('vr_stereo_safe_viewport_frame')), findsOneWidget);
        expect(observedSize, const Size(880, 450));
        // 32 px notch & 10 px top inset fully absorbed by 60x25 black border.
        expect(observedPadding, EdgeInsets.zero);

        // A HUD above an existing scene still needs the same optical margins.
        await tester.pumpWidget(
          buildProbe(isStereo: true, background: const Color(0x00000000)),
        );
        expect(find.byType(ColoredBox), findsNothing);
        expect(observedSize, const Size(880, 450));
        expect(observedPadding, EdgeInsets.zero);
        await tester.pumpWidget(buildProbe(isStereo: true));

        // 3) Live change to comfortable (10% X, 8% Y) -> 800x420.
        settings.vrViewportMarginPreset = VrViewportMarginPreset.comfortable;
        await tester.pump();
        expect(observedSize, const Size(800, 420));

        // 4) Live change to none (0%) -> full-bleed 1000x500.
        settings.vrViewportMarginPreset = VrViewportMarginPreset.none;
        await tester.pump();
        expect(find.byKey(const ValueKey('vr_stereo_safe_viewport_frame')), findsNothing);
        expect(observedSize, const Size(1000, 500));
      },
    );
  });
}
