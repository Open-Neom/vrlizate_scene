import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vrlizate_scene/vrlizate_scene.dart';

class _StatefulCompositeChild extends StatefulWidget {
  const _StatefulCompositeChild({super.key});

  @override
  State<_StatefulCompositeChild> createState() =>
      _StatefulCompositeChildState();
}

class _StatefulCompositeChildState extends State<_StatefulCompositeChild> {
  static int initCount = 0;

  @override
  void initState() {
    super.initState();
    initCount++;
  }

  @override
  Widget build(BuildContext context) => const SizedBox(width: 240, height: 120);
}

void main() {
  final warpedProfile = VrViewerProfile(
    headsetPresetId: 'test_pancake_warp',
    lensDistortionK1: 0.22,
    lensDistortionK2: 0.04,
    chromaticAberrationRed: -0.012,
    chromaticAberrationBlue: 0.014,
    apertureRadius: 0.95,
  );

  final flatProfile = VrViewerProfile(headsetPresetId: 'test_flat');

  test('VrStereoCompositePostProcess.canFuse enables only when both stereo warp and SGSR are active', () {
    expect(
      VrStereoCompositePostProcess.canFuse(
        lensWarpEnabled: true,
        profile: warpedProfile,
        sgsrConfig: VrSgsrUpscaleConfig.mobileBalanced,
        stereoSplit: true,
      ),
      isTrue,
    );
    expect(
      VrStereoCompositePostProcess.canFuse(
        lensWarpEnabled: false,
        profile: warpedProfile,
        sgsrConfig: VrSgsrUpscaleConfig.mobileBalanced,
        stereoSplit: true,
      ),
      isFalse,
    );
    expect(
      VrStereoCompositePostProcess.canFuse(
        lensWarpEnabled: true,
        profile: flatProfile,
        sgsrConfig: VrSgsrUpscaleConfig.mobileBalanced,
        stereoSplit: true,
      ),
      isFalse,
    );
    expect(
      VrStereoCompositePostProcess.canFuse(
        lensWarpEnabled: true,
        profile: warpedProfile,
        sgsrConfig: VrSgsrUpscaleConfig.disabled,
        stereoSplit: true,
      ),
      isFalse,
    );
    expect(
      VrStereoCompositePostProcess.canFuse(
        lensWarpEnabled: true,
        profile: warpedProfile,
        sgsrConfig: VrSgsrUpscaleConfig.mobileBalanced,
        stereoSplit: false,
      ),
      isFalse,
    );
  });

  test('VrStereoCompositeMath fuses Brown-Conrady warp, RGB CA, OLED aperture, and SGSR1 in one pass', () {
    const viewport = Size(2400, 1080);

    // 1. Outside circular Pancake aperture -> short-circuits cleanly to pure black without SGSR taps.
    var cornerSamples = 0;
    final outside = VrStereoCompositeMath.evaluate(
      screenUv: const Offset(0.01, 0.01),
      viewportSize: viewport,
      profile: warpedProfile,
      effectiveRenderScale: 0.75,
      sampleFullScreen: (_) {
        cornerSamples++;
        return (0.9, 0.9, 0.9);
      },
    );
    expect(outside.apertureMask, 0.0);
    expect(outside.sgsrApplied, isFalse);
    expect(cornerSamples, 0);
    expect(outside.r, 0.0);
    expect(outside.g, 0.0);
    expect(outside.b, 0.0);

    // 2. Pure lens warp (scale = 1.0) bypasses SGSR and preserves warped RGB channels.
    final pureWarp = VrStereoCompositeMath.evaluate(
      screenUv: const Offset(0.25, 0.50),
      viewportSize: viewport,
      profile: warpedProfile,
      effectiveRenderScale: 1.0,
      sampleFullScreen: (_) => (0.25, 0.50, 0.75),
    );
    expect(pureWarp.sgsrApplied, isFalse);
    expect(pureWarp.deltaY, 0.0);
    expect(pureWarp.r, closeTo(0.25, 1e-5));
    expect(pureWarp.g, closeTo(0.50, 1e-5));
    expect(pureWarp.b, closeTo(0.75, 1e-5));

    // 3. Fused warp + SGSR1 triggers edge reconstruction at the *warped* green UV
    // (NOT the unwarped screen UV) and stays HDR-safe.
    final expectedWarp = VrLensWarpMath.evaluate(
      screenUv: const Offset(0.2508, 0.50),
      viewportSize: viewport,
      profile: warpedProfile,
    );
    final edgeEyeX = expectedWarp.greenEyeUv.dx;
    final sampledUvs = <Offset>[];
    final fused = VrStereoCompositeMath.evaluate(
      screenUv: const Offset(0.2508, 0.50),
      viewportSize: viewport,
      profile: warpedProfile,
      effectiveRenderScale: 0.75,
      sampleFullScreen: (uv) {
        sampledUvs.add(uv);
        final eyeX = uv.dx < 0.5 ? uv.dx * 2.0 : (uv.dx - 0.5) * 2.0;
        final t = ((eyeX - (edgeEyeX - 0.002)) / 0.004).clamp(0.0, 1.0);
        final v = 0.15 + 1.80 * t; // HDR plateau > 1.0
        return (v, v, v);
      },
    );
    expect(fused.sgsrApplied, isTrue);
    expect(fused.edgeTriggered, isTrue);
    expect(fused.r, greaterThan(1.0));
    // Strict stereo eye isolation: left eye never samples x >= 0.5.
    for (final uv in sampledUvs) {
      expect(uv.dx, lessThan(0.5));
    }
  });

  test('vr_stereo_composite.frag exists and declares expected Impeller uniforms', () {
    final shaderFile = File('shaders/vr_stereo_composite.frag');
    expect(shaderFile.existsSync(), isTrue);
    final src = shaderFile.readAsStringSync();
    for (final sym in [
      'u_size',
      'u_inset',
      'u_k1',
      'u_k2',
      'u_ca_red',
      'u_ca_blue',
      'u_aperture',
      'u_render_scale',
      'u_sharpness',
      'u_threshold',
      'u_stereo_split',
    ]) {
      expect(src, contains(sym));
    }
  });

  testWidgets('VrStereoCompositePostProcess preserves child state when toggling warp and SGSR', (tester) async {
    _StatefulCompositeChildState.initCount = 0;
    final profileNotifier = ValueNotifier<VrViewerProfile?>(flatProfile);
    final sgsrNotifier = ValueNotifier<VrSgsrUpscaleConfig?>(
      VrSgsrUpscaleConfig.disabled,
    );
    addTearDown(() {
      profileNotifier.dispose();
      sgsrNotifier.dispose();
    });

    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: ValueListenableBuilder<VrViewerProfile?>(
          valueListenable: profileNotifier,
          builder: (_, profile, _) =>
              ValueListenableBuilder<VrSgsrUpscaleConfig?>(
                valueListenable: sgsrNotifier,
                builder: (_, sgsr, _) => VrStereoCompositePostProcess(
                  lensWarpEnabled: true,
                  profile: profile,
                  sgsrConfig: sgsr,
                  effectiveRenderScale: sgsr?.internalRenderScale ?? 1.0,
                  child: const _StatefulCompositeChild(key: Key('scene')),
                ),
              ),
        ),
      ),
    );
    expect(_StatefulCompositeChildState.initCount, 1);

    profileNotifier.value = warpedProfile;
    sgsrNotifier.value = VrSgsrUpscaleConfig.mobileBalanced;
    await tester.pump();
    expect(_StatefulCompositeChildState.initCount, 1);

    sgsrNotifier.value = VrSgsrUpscaleConfig.disabled;
    profileNotifier.value = flatProfile;
    await tester.pump();
    expect(_StatefulCompositeChildState.initCount, 1);
  });
}
