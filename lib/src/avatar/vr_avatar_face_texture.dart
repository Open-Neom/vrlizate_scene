import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_scene/scene.dart' as fs;
import 'package:vrlizate_avatar/vrlizate_avatar.dart';

import 'vr_parametric_head_mesh.dart';

/// Pure-Dart procedural portrait texture generator aligned to
/// [VrParametricHeadMesh]'s non-uniform spherical UV layout (`u = 0.5` dead
/// front `+Z`, `v = 0` crown to `v = 1` chin).
///
/// Replaces flat single-color plastic spheres with warm skin shading, cheekbone
/// blush, soft nose/brow ambient shadows, sculpted eyebrows, realistic iris
/// with limbal ring + specular catchlight, and soft sculpted lips that open
/// cleanly under the GPU `jawOpen` morph target.
abstract final class VrAvatarFaceTextureGenerator {
  static double _smoothstep(double e0, double e1, double x) {
    final t = ((x - e0) / (e1 - e0)).clamp(0.0, 1.0);
    return t * t * (3.0 - 2.0 * t);
  }

  static double _bell(
    double x,
    double y,
    double cx,
    double cy,
    double rx,
    double ry,
  ) {
    final dx = (x - cx) / rx;
    final dy = (y - cy) / ry;
    return math.exp(-0.5 * (dx * dx + dy * dy));
  }

  /// Synthesizes straight-alpha RGBA8888 [size]×[size] portrait pixels in pure
  /// Dart (CPU-testable with zero GPU/Flutter UI thread dependency).
  static Uint8List synthesizeRgba(
    VrAvatarAppearance appearance, {
    int size = 256,
  }) {
    final pixels = Uint8List(size * size * 4);
    final skinR = ((appearance.skinToneArgb >> 16) & 0xFF) / 255.0;
    final skinG = ((appearance.skinToneArgb >> 8) & 0xFF) / 255.0;
    final skinB = (appearance.skinToneArgb & 0xFF) / 255.0;

    final hairR = ((appearance.hairColorArgb >> 16) & 0xFF) / 255.0;
    final hairG = ((appearance.hairColorArgb >> 8) & 0xFF) / 255.0;
    final hairB = (appearance.hairColorArgb & 0xFF) / 255.0;

    final irisR = ((appearance.eyeColorArgb >> 16) & 0xFF) / 255.0;
    final irisG = ((appearance.eyeColorArgb >> 8) & 0xFF) / 255.0;
    final irisB = (appearance.eyeColorArgb & 0xFF) / 255.0;

    // Warm lip pigment derived harmoniously from skin tone
    final lipR = (skinR * 0.72 + 0.24).clamp(0.0, 1.0);
    final lipG = (skinG * 0.50 + 0.07).clamp(0.0, 1.0);
    final lipB = (skinB * 0.52 + 0.08).clamp(0.0, 1.0);

    // Cheek blush
    final blushR = (skinR * 0.90 + 0.14).clamp(0.0, 1.0);
    final blushG = (skinG * 0.78 + 0.02).clamp(0.0, 1.0);
    final blushB = (skinB * 0.80 + 0.03).clamp(0.0, 1.0);

    final rig = VrParametricHeadLandmarkRig.fromAppearance(appearance);
    final browTilt = appearance.browTilt.clamp(-0.6, 0.6);

    // Map canonical rig positions (meters, radius ~0.125) to UV space centered
    // at u=0.5 (front +Z), v=0.5 (equator). Front dense UV spans ~±0.19 in u.
    double xToU(double xMeters) => 0.5 + (xMeters / 0.215);
    double yToV(double yMeters) => 0.5 - (yMeters / 0.255);

    final eyeLu = xToU(rig.leftEye.x);
    final eyeRu = xToU(rig.rightEye.x);
    final eyeV = yToV(rig.leftEye.y);
    final noseV = yToV(rig.noseTip.y);
    final mouthV = yToV(rig.mouthPins[2].y);
    final mouthHalfU = (xToU(rig.mouthPins.last.x) - xToU(rig.mouthPins.first.x)) * 0.5;

    for (var py = 0; py < size; py++) {
      final v = (py + 0.5) / size;
      // Subtle vertical skin warmth gradient (slightly brighter forehead/cheeks,
      // soft ambient shadow below chin and at crown hairline)
      final chinShade = 1.0 - 0.14 * _smoothstep(0.78, 0.96, v);
      final crownShade = 1.0 - 0.08 * _smoothstep(0.22, 0.06, v);

      for (var px = 0; px < size; px++) {
        final u = (px + 0.5) / size;
        var r = skinR * chinShade * crownShade;
        var g = skinG * chinShade * crownShade;
        var b = skinB * chinShade * crownShade;

        // Only evaluate facial detail on the anterior hemisphere (u in [0.18..0.82])
        if (u > 0.18 && u < 0.82 && v > 0.18 && v < 0.92) {
          // 1) Soft facial contour shading: nose bridge highlight, under-nose
          //    cavity shadow, eye-socket crease, warm cheek blush
          final bridgeHi = _bell(u, v, 0.5, (eyeV + noseV) * 0.5, 0.016, 0.048);
          final underNose = _bell(u, v, 0.5, noseV + 0.022, 0.032, 0.015);
          final cheekL = _bell(u, v, eyeLu - 0.022, noseV + 0.014, 0.052, 0.036);
          final cheekR = _bell(u, v, eyeRu + 0.022, noseV + 0.014, 0.052, 0.036);
          final cheekW = ((cheekL + cheekR) * 0.30).clamp(0.0, 0.35);

          r = (r + 0.045 * bridgeHi - 0.075 * underNose) * (1.0 - cheekW) +
              blushR * cheekW;
          g = (g + 0.038 * bridgeHi - 0.070 * underNose) * (1.0 - cheekW) +
              blushG * cheekW;
          b = (b + 0.030 * bridgeHi - 0.065 * underNose) * (1.0 - cheekW) +
              blushB * cheekW;

          // Subtle nostrils
          final nostril =
              _bell(u, v, 0.5 - 0.019, noseV + 0.012, 0.0085, 0.0055) +
              _bell(u, v, 0.5 + 0.019, noseV + 0.012, 0.0085, 0.0055);
          if (nostril > 0.02) {
            final nw = (nostril * 0.42).clamp(0.0, 0.45);
            r *= (1.0 - nw);
            g *= (1.0 - nw * 1.05);
            b *= (1.0 - nw * 1.08);
          }

          // 2) Eyes (sclera, shaded iris with dark limbal ring, pupil, specular glint, upper lash)
          for (final isLeft in const [true, false]) {
            final eu = isLeft ? eyeLu : eyeRu;
            final du = u - eu;
            final dv = v - eyeV;

            // Soft upper eye-socket crease
            final crease = _bell(u, v, eu, eyeV - 0.030, 0.048, 0.013);
            if (crease > 0.02) {
              final cw = (crease * 0.16).clamp(0.0, 0.18);
              r *= (1.0 - cw);
              g *= (1.0 - cw * 1.08);
              b *= (1.0 - cw * 1.12);
            }

            // Almond eye opening mask
            final almondDist = math.sqrt(
              (du / 0.044) * (du / 0.044) + (dv / 0.021) * (dv / 0.021),
            );
            if (almondDist < 1.28) {
              // Upper lash border
              final lashBand =
                  _smoothstep(1.22, 0.94, almondDist) *
                  _smoothstep(0.002, -0.012, dv);
              if (lashBand > 0.01) {
                final lw = (lashBand * 0.85).clamp(0.0, 0.90);
                r = r * (1.0 - lw) + hairR * 0.25 * lw;
                g = g * (1.0 - lw) + hairG * 0.25 * lw;
                b = b * (1.0 - lw) + hairB * 0.25 * lw;
              }

              // Sclera interior
              final scleraMask = _smoothstep(1.02, 0.84, almondDist);
              if (scleraMask > 0.01) {
                // Soft upper eyelid shadow cast onto sclera
                final lidShadow = 1.0 - 0.22 * _smoothstep(0.002, -0.018, dv);
                var er = 0.94 * lidShadow;
                var eg = 0.93 * lidShadow;
                var eb = 0.92 * lidShadow;

                // Iris disc + darker limbal ring + pupil + twin catchlights
                final irisDist = math.sqrt(
                  (du / 0.0225) * (du / 0.0225) + (dv / 0.0195) * (dv / 0.0195),
                );
                final irisMask = _smoothstep(1.06, 0.86, irisDist);
                if (irisMask > 0.01) {
                  final limbal = 1.0 - 0.45 * _smoothstep(0.68, 0.98, irisDist);
                  final lowerGlow = 1.0 + 0.24 * _smoothstep(-0.002, 0.014, dv);
                  final ir = (irisR * limbal * lowerGlow).clamp(0.0, 1.0);
                  final ig = (irisG * limbal * lowerGlow).clamp(0.0, 1.0);
                  final ib = (irisB * limbal * lowerGlow).clamp(0.0, 1.0);
                  er = er * (1.0 - irisMask) + ir * irisMask;
                  eg = eg * (1.0 - irisMask) + ig * irisMask;
                  eb = eb * (1.0 - irisMask) + ib * irisMask;

                  final pupilMask = _smoothstep(0.50, 0.34, irisDist);
                  er = er * (1.0 - pupilMask) + 0.04 * pupilMask;
                  eg = eg * (1.0 - pupilMask) + 0.04 * pupilMask;
                  eb = eb * (1.0 - pupilMask) + 0.06 * pupilMask;

                  // Crisp specular catchlights
                  final glint1 = _bell(
                    du,
                    dv,
                    -0.007,
                    -0.006,
                    0.0042,
                    0.0042,
                  );
                  final glint2 =
                      0.55 * _bell(du, dv, 0.006, 0.005, 0.0026, 0.0026);
                  final gw = (glint1 + glint2).clamp(0.0, 0.95);
                  er = er * (1.0 - gw) + 1.0 * gw;
                  eg = eg * (1.0 - gw) + 1.0 * gw;
                  eb = eb * (1.0 - gw) + 1.0 * gw;
                }

                r = r * (1.0 - scleraMask) + er * scleraMask;
                g = g * (1.0 - scleraMask) + eg * scleraMask;
                b = b * (1.0 - scleraMask) + eb * scleraMask;
              }
            }

            // 3) Sculpted Eyebrow with natural arch + browTilt
            final side = isLeft ? -1.0 : 1.0;
            final browU = (u - eu) / 0.056;
            if (browU.abs() < 1.25) {
              final archY =
                  (eyeV - 0.054) -
                  0.008 * (1.0 - browU * browU) +
                  side * browU * browTilt * 0.012;
              final browMask =
                  _smoothstep(1.15, 0.72, browU.abs()) *
                  _bell(v, 0.0, archY, 0.0, 0.0115, 1.0);
              if (browMask > 0.02) {
                final bw = (browMask * 0.82).clamp(0.0, 0.85);
                r = r * (1.0 - bw) + hairR * 0.75 * bw;
                g = g * (1.0 - bw) + hairG * 0.75 * bw;
                b = b * (1.0 - bw) + hairB * 0.75 * bw;
              }
            }
          }

          // 4) Sculpted Vermilion Lips (Cupid's bow upper lip + fuller lower lip + parting seam)
          final mu = (u - 0.5) / math.max(mouthHalfU, 0.055);
          if (mu.abs() < 1.25) {
            final taper = (1.0 - mu * mu).clamp(0.0, 1.0);
            final cupidsDip = 0.0045 * math.exp(-20.0 * mu * mu);
            final upperV = mouthV - 0.011 * taper + cupidsDip;
            final lowerV = mouthV + 0.014 * taper;
            final inUpper =
                _smoothstep(upperV - 0.007, upperV + 0.002, v) *
                _smoothstep(mouthV + 0.003, mouthV - 0.002, v);
            final inLower =
                _smoothstep(mouthV - 0.002, mouthV + 0.003, v) *
                _smoothstep(lowerV + 0.008, lowerV - 0.002, v);
            final lipMask =
                ((inUpper * 0.92 + inLower * 0.84) *
                        _smoothstep(1.08, 0.72, mu.abs()))
                    .clamp(0.0, 0.92);
            if (lipMask > 0.01) {
              // Subtle lower-lip gloss highlight and darker central seam
              final seam = _bell(v, 0.0, mouthV, 0.0, 0.0032, 1.0) * taper;
              final lowerHi =
                  _bell(mu, v, 0.0, mouthV + 0.008, 0.45, 0.0055) * 0.14;
              final lr = (lipR * (1.0 - 0.38 * seam) + lowerHi).clamp(0.0, 1.0);
              final lg = (lipG * (1.0 - 0.42 * seam) + lowerHi * 0.85).clamp(
                0.0,
                1.0,
              );
              final lb = (lipB * (1.0 - 0.40 * seam) + lowerHi * 0.85).clamp(
                0.0,
                1.0,
              );
              r = r * (1.0 - lipMask) + lr * lipMask;
              g = g * (1.0 - lipMask) + lg * lipMask;
              b = b * (1.0 - lipMask) + lb * lipMask;
            }
          }
        }

        final idx = (py * size + px) * 4;
        pixels[idx] = (r.clamp(0.0, 1.0) * 255.0).round();
        pixels[idx + 1] = (g.clamp(0.0, 1.0) * 255.0).round();
        pixels[idx + 2] = (b.clamp(0.0, 1.0) * 255.0).round();
        pixels[idx + 3] = 255;
      }
    }
    return pixels;
  }

  /// Uploads a procedural portrait albedo [fs.Texture2D] directly to GPU.
  static fs.Texture2D buildTexture(
    VrAvatarAppearance appearance, {
    int size = 256,
  }) => fs.Texture2D.fromPixels(
    synthesizeRgba(appearance, size: size),
    size,
    size,
    content: fs.TextureContent.color,
  );
}
