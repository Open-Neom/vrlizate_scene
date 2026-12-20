import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:vrlizate_commons/vrlizate_commons.dart' show VrScopedProvider;

import 'stereo_head_rig.dart' show vrHandheldConsoleMode;
import 'vr_graphics_comfort_settings.dart';

/// Applies the user's stereoscopic optical safe-area margin
/// ([VrGraphicsComfortSettings.vrViewportMarginPreset]) around VR content on a
/// pure `#000000` OLED black border.
///
/// - **In 1D monoscopic handheld mode** (`vrHandheldConsoleMode.value == true`
///   or `isStereoOverride == false`): renders [child] untouched with `0 px`
///   padding so flat-screen controls stay 100% edge-to-edge.
/// - **In stereo VR mode**: physically constrains [child] inside the padded
///   optical sweet spot so Impeller / Flutter GPU rasterizes smaller eye
///   surfaces (~`21%`–`44%` fewer shaded fragments) and keeps corners, HUDs,
///   passthrough hands, and stereo web browsers visible inside headset lenses.
/// - **Idempotent (zero double-padding)**: nested instances detect an enclosing
///   [VrStereoSafeViewportFrame] via an internal [InheritedWidget] and pass
///   [child] straight through without stacking margins.
class VrStereoSafeViewportFrame extends StatelessWidget {
  const VrStereoSafeViewportFrame({
    super.key,
    required this.child,
    this.settings,
    this.isStereoOverride,
    this.backgroundColor = const Color(0xff000000),
  });

  final Widget child;
  final VrGraphicsComfortSettings? settings;

  /// When provided, explicitly controls whether stereo VR padding applies
  /// instead of observing [vrHandheldConsoleMode].
  final bool? isStereoOverride;

  /// Outer bezel fill color (defaults to pure OLED black `#000000`).
  /// A fully transparent background leaves the scene below interactive.
  final Color backgroundColor;

  /// Returns `true` when an ancestor [VrStereoSafeViewportFrame] has already
  /// applied the stereo optical margin in this subtree.
  static bool isAlreadyApplied(BuildContext context) =>
      VrScopedProvider.read<_VrStereoSafeViewportMarker>(context) != null;

  @override
  Widget build(BuildContext context) {
    if (isAlreadyApplied(context)) {
      return child;
    }
    final activeSettings = settings ?? VrGraphicsComfortSettings.instance;
    if (isStereoOverride != null) {
      return ListenableBuilder(
        listenable: activeSettings,
        builder: (context, _) => _buildFramed(
          context,
          isStereo: isStereoOverride!,
          preset: activeSettings.vrViewportMarginPreset,
        ),
      );
    }
    return ValueListenableBuilder<bool>(
      valueListenable: vrHandheldConsoleMode,
      builder: (context, handheld, _) {
        return ListenableBuilder(
          listenable: activeSettings,
          builder: (context, _) => _buildFramed(
            context,
            isStereo: !handheld,
            preset: activeSettings.vrViewportMarginPreset,
          ),
        );
      },
    );
  }

  Widget _withBackground(Widget content) {
    // A transparent ColoredBox still blocks taps outside the HUD controls.
    if (backgroundColor.a == 0) return content;
    return ColoredBox(
      key: const ValueKey('vr_stereo_safe_viewport_frame'),
      color: backgroundColor,
      child: content,
    );
  }

  Widget _buildFramed(
    BuildContext context, {
    required bool isStereo,
    required VrViewportMarginPreset preset,
  }) {
    if (!isStereo || !preset.hasMargin) {
      return child;
    }
    return _withBackground(
      LayoutBuilder(
        builder: (context, constraints) {
          final maxW = constraints.maxWidth;
          final maxH = constraints.maxHeight;
          if (!maxW.isFinite || !maxH.isFinite || maxW <= 0 || maxH <= 0) {
            return VrScopedProvider<_VrStereoSafeViewportMarker>(
              value: const _VrStereoSafeViewportMarker(),
              child: child,
            );
          }
          final padH = (maxW * preset.horizontalFraction).roundToDouble();
          final padV = (maxH * preset.verticalFraction).roundToDouble();
          final mq = MediaQuery.maybeOf(context);
          Widget inner = VrScopedProvider<_VrStereoSafeViewportMarker>(
            value: const _VrStereoSafeViewportMarker(),
            child: child,
          );
          if (mq != null) {
            // Subtract the pure-black optical border from outer notch/system
            // insets so nested SafeAreas never stack redundant padding on top
            // of the optical margin.
            inner = MediaQuery(
              data: mq.copyWith(
                padding: EdgeInsets.fromLTRB(
                  math.max(0.0, mq.padding.left - padH),
                  math.max(0.0, mq.padding.top - padV),
                  math.max(0.0, mq.padding.right - padH),
                  math.max(0.0, mq.padding.bottom - padV),
                ),
                viewPadding: EdgeInsets.fromLTRB(
                  math.max(0.0, mq.viewPadding.left - padH),
                  math.max(0.0, mq.viewPadding.top - padV),
                  math.max(0.0, mq.viewPadding.right - padH),
                  math.max(0.0, mq.viewPadding.bottom - padV),
                ),
              ),
              child: inner,
            );
          }
          return Padding(
            key: const ValueKey('vr_stereo_safe_viewport_padding'),
            padding: EdgeInsets.symmetric(horizontal: padH, vertical: padV),
            child: inner,
          );
        },
      ),
    );
  }
}

class _VrStereoSafeViewportMarker {
  const _VrStereoSafeViewportMarker();
}
