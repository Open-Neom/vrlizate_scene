import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

import 'vr_lens_warp_post_process.dart';
import 'vr_sgsr_upscale_post_process.dart';
import 'vr_viewer_profile.dart';

/// Deterministic CPU reference result for [VrStereoCompositeMath], matching
/// `shaders/vr_stereo_composite.frag`.
@immutable
class VrStereoCompositeSample {
  const VrStereoCompositeSample({
    required this.r,
    required this.g,
    required this.b,
    required this.apertureMask,
    required this.greenBorderMask,
    required this.sgsrApplied,
    required this.edgeTriggered,
    required this.deltaY,
    required this.greenScreenUv,
  });

  final double r;
  final double g;
  final double b;
  final double apertureMask;
  final double greenBorderMask;
  final bool sgsrApplied;
  final bool edgeTriggered;
  final double deltaY;
  final Offset greenScreenUv;

  double get luma => 0.299 * r + 0.587 * g + 0.114 * b;
}

/// Deterministic CPU reference of the fused single-pass compositor
/// (`shaders/vr_stereo_composite.frag`): Brown-Conrady barrel warp + RGB
/// lateral chromatic aberration + OLED Pancake aperture + SGSR 1 edge-directed
/// luma reconstruction evaluated directly at the warped green-channel UV so
/// pixels are never resampled twice.
abstract final class VrStereoCompositeMath {
  static VrStereoCompositeSample evaluate({
    required Offset screenUv,
    required Size viewportSize,
    required VrViewerProfile? profile,
    double? stereoImageInsetOverride,
    double effectiveRenderScale = 1.0,
    double edgeSharpness = 2.0,
    double edgeThreshold = 8.0 / 255.0,
    bool stereoSplit = true,
    required (double, double, double) Function(Offset fullScreenUv)
    sampleFullScreen,
  }) {
    final hasWarp = stereoSplit && profile != null && profile.hasLensWarp;
    final scale = effectiveRenderScale.clamp(0.25, 1.0);

    double r;
    double g;
    double b;
    double apertureMask = 1.0;
    double greenBorderMask = 1.0;
    Offset greenScreenUv = Offset(
      screenUv.dx.clamp(0.0005, 0.9995),
      screenUv.dy.clamp(0.0005, 0.9995),
    );

    if (hasWarp) {
      final warp = VrLensWarpMath.evaluate(
        screenUv: screenUv,
        viewportSize: viewportSize,
        profile: profile,
        stereoImageInsetOverride: stereoImageInsetOverride,
      );
      apertureMask = warp.apertureMask;
      greenBorderMask = warp.greenBorderMask;
      greenScreenUv = warp.greenScreenUv;

      if (apertureMask <= 0.0001) {
        return VrStereoCompositeSample(
          r: 0.0,
          g: 0.0,
          b: 0.0,
          apertureMask: 0.0,
          greenBorderMask: greenBorderMask,
          sgsrApplied: false,
          edgeTriggered: false,
          deltaY: 0.0,
          greenScreenUv: greenScreenUv,
        );
      }

      final rSample = sampleFullScreen(warp.redScreenUv);
      final gSample = sampleFullScreen(warp.greenScreenUv);
      final bSample = sampleFullScreen(warp.blueScreenUv);

      double borderOf(Offset eyeUv) {
        final dx = math.min(eyeUv.dx, 1.0 - eyeUv.dx);
        final dy = math.min(eyeUv.dy, 1.0 - eyeUv.dy);
        final edge = math.min(dx, dy);
        final t = ((edge + 0.002) / 0.010).clamp(0.0, 1.0);
        return t * t * (3.0 - 2.0 * t);
      }

      r = rSample.$1 * borderOf(warp.redEyeUv);
      g = gSample.$2 * greenBorderMask;
      b = bSample.$3 * borderOf(warp.blueEyeUv);
    } else {
      final base = sampleFullScreen(greenScreenUv);
      r = base.$1;
      g = base.$2;
      b = base.$3;
    }

    var sgsrApplied = false;
    var edgeTriggered = false;
    var deltaY = 0.0;

    if (scale < 0.999 && greenBorderMask > 0.01) {
      sgsrApplied = true;
      final sgsr = VrSgsrUpscaleMath.evaluate(
        screenUv: greenScreenUv,
        outputViewportSize: viewportSize,
        effectiveRenderScale: scale,
        edgeSharpness: edgeSharpness,
        edgeThreshold: edgeThreshold,
        stereoSplit: stereoSplit,
        sampleFullScreen: sampleFullScreen,
      );
      edgeTriggered = sgsr.edgeTriggered;
      deltaY = sgsr.deltaY;
      r = math.max(r + deltaY, 0.0);
      g = math.max(g + deltaY, 0.0);
      b = math.max(b + deltaY, 0.0);
    }

    return VrStereoCompositeSample(
      r: r * apertureMask,
      g: g * apertureMask,
      b: b * apertureMask,
      apertureMask: apertureMask,
      greenBorderMask: greenBorderMask,
      sgsrApplied: sgsrApplied,
      edgeTriggered: edgeTriggered,
      deltaY: deltaY,
      greenScreenUv: greenScreenUv,
    );
  }
}

/// Single-pass Impeller GPU stereo compositor fusing [VrLensWarpPostProcess]
/// and [VrSgsrUpscalePostProcess] (`shaders/vr_stereo_composite.frag`).
///
/// When both lens warp and SGSR1 are active, this replaces two chained
/// `ImageFiltered` offscreen render passes with a single DRAM pass and avoids
/// resampling upscaled pixels a second time through the optical distortion map.
///
/// Always renders an `ImageFiltered(enabled: ...)` wrapper so toggling warp or
/// SGSR never remounts the child `SceneView`.
class VrStereoCompositePostProcess extends StatefulWidget {
  const VrStereoCompositePostProcess({
    super.key,
    required this.lensWarpEnabled,
    required this.profile,
    this.stereoImageInsetOverride,
    this.sgsrConfig,
    this.effectiveRenderScale = 1.0,
    this.stereoSplit = true,
    this.onFilterActiveChanged,
    this.onSgsrReadyChanged,
    required this.child,
  });

  final bool lensWarpEnabled;
  final VrViewerProfile? profile;
  final double? stereoImageInsetOverride;
  final VrSgsrUpscaleConfig? sgsrConfig;
  final double effectiveRenderScale;
  final bool stereoSplit;
  final ValueChanged<bool>? onFilterActiveChanged;
  final ValueChanged<bool>? onSgsrReadyChanged;
  final Widget child;

  /// True when both lens distortion and SGSR1 can be fused in one outer pass.
  static bool canFuse({
    required bool lensWarpEnabled,
    required VrViewerProfile? profile,
    required VrSgsrUpscaleConfig? sgsrConfig,
    required bool stereoSplit,
  }) =>
      stereoSplit &&
      lensWarpEnabled &&
      profile != null &&
      profile.hasLensWarp &&
      (sgsrConfig?.isActive ?? false);

  @override
  State<VrStereoCompositePostProcess> createState() =>
      _VrStereoCompositePostProcessState();
}

class _VrStereoCompositePostProcessState
    extends State<VrStereoCompositePostProcess> {
  static Future<ui.FragmentProgram?>? _programFuture;
  static ui.FragmentProgram? _cachedProgram;
  static final ui.ImageFilter _inertFilter = ui.ImageFilter.blur();

  ui.FragmentProgram? _program;
  ui.FragmentShader? _shader;
  bool? _lastLensActive;
  bool _reportedSgsrReady = false;

  bool get _wantsLensWarp {
    final p = widget.profile;
    return widget.stereoSplit &&
        widget.lensWarpEnabled &&
        p != null &&
        p.hasLensWarp;
  }

  bool get _wantsSgsr =>
      (widget.sgsrConfig?.isActive ?? false) &&
      widget.effectiveRenderScale < 0.999;

  bool get _wantsShader => _wantsLensWarp || _wantsSgsr;

  @override
  void initState() {
    super.initState();
    if (_wantsShader) _ensureProgramLoaded(fromLifecycle: true);
  }

  @override
  void didUpdateWidget(covariant VrStereoCompositePostProcess oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_wantsShader && _program == null) {
      _ensureProgramLoaded(fromLifecycle: true);
    } else {
      _notifySgsrReadyIfNeeded(deferToPostFrame: true);
    }
  }

  void _notifySgsrReadyIfNeeded({bool deferToPostFrame = false}) {
    final ready = _shader != null && ui.ImageFilter.isShaderFilterSupported;
    if (ready == _reportedSgsrReady) return;
    _reportedSgsrReady = ready;
    final cb = widget.onSgsrReadyChanged;
    if (cb == null) return;
    if (deferToPostFrame) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) cb(_reportedSgsrReady);
      });
    } else {
      cb(ready);
    }
  }

  void _ensureProgramLoaded({bool fromLifecycle = false}) {
    if (!ui.ImageFilter.isShaderFilterSupported) return;
    final cached = _cachedProgram;
    if (cached != null) {
      _program = cached;
      _shader ??= cached.fragmentShader();
      _notifySgsrReadyIfNeeded(deferToPostFrame: fromLifecycle);
      return;
    }
    _programFuture ??= _loadFragmentProgram();
    unawaited(
      _programFuture!.then((program) {
        if (program != null) _cachedProgram = program;
        if (!mounted || program == null) return;
        setState(() {
          _program = program;
          _shader ??= program.fragmentShader();
        });
        _notifySgsrReadyIfNeeded();
      }),
    );
  }

  static Future<ui.FragmentProgram?> _loadFragmentProgram() async {
    try {
      return await ui.FragmentProgram.fromAsset(
        'packages/vrlizate_scene/shaders/vr_stereo_composite.frag',
      );
    } catch (_) {
      try {
        return await ui.FragmentProgram.fromAsset(
          'shaders/vr_stereo_composite.frag',
        );
      } catch (_) {
        return null;
      }
    }
  }

  @override
  void dispose() {
    _shader?.dispose();
    _shader = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final profile = widget.profile;
    final sgsr = widget.sgsrConfig;
    final canFilter =
        _wantsShader &&
        ui.ImageFilter.isShaderFilterSupported &&
        _shader != null;
    final lensActive = canFilter && _wantsLensWarp && profile != null;

    if (_lastLensActive != lensActive) {
      _lastLensActive = lensActive;
      widget.onFilterActiveChanged?.call(lensActive);
    }

    ui.ImageFilter filter = _inertFilter;
    if (canFilter) {
      final shader = _shader!;
      final inset = lensActive
          ? (widget.stereoImageInsetOverride ?? profile.stereoImageInset)
          : 0.0;
      // Floats 0 and 1 are reserved for `uniform vec2 u_size` by Impeller.
      shader.setFloat(2, inset);
      shader.setFloat(3, lensActive ? profile.lensDistortionK1 : 0.0);
      shader.setFloat(4, lensActive ? profile.lensDistortionK2 : 0.0);
      shader.setFloat(5, lensActive ? profile.chromaticAberrationRed : 0.0);
      shader.setFloat(6, lensActive ? profile.chromaticAberrationBlue : 0.0);
      shader.setFloat(7, lensActive ? profile.apertureRadius : 0.0);
      shader.setFloat(
        8,
        _wantsSgsr ? widget.effectiveRenderScale.clamp(0.25, 1.0) : 1.0,
      );
      shader.setFloat(9, sgsr?.edgeSharpness ?? 2.0);
      shader.setFloat(10, sgsr?.edgeThreshold ?? (8.0 / 255.0));
      shader.setFloat(11, widget.stereoSplit ? 1.0 : 0.0);
      filter = ui.ImageFilter.shader(shader);
    }

    return ImageFiltered(
      enabled: canFilter,
      imageFilter: filter,
      child: widget.child,
    );
  }
}
