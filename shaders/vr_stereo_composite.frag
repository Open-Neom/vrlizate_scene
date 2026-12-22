#version 460 core

// ============================================================================
// VRlizate Single-Pass Stereo Compositor:
// Fused Brown-Conrady Barrel Warp + RGB Lateral Chromatic Aberration +
// Circular OLED Pancake Aperture + Qualcomm SGSR 1 Edge-Directed Upscaling
//
// Eliminates the redundant intermediate offscreen render target and double
// resampling blur when both SGSR 1 and optical lens distortion are active on
// mobile TBDR GPUs (Adreno / Mali / Apple Silicon).
//
// SGSR 1 edge-directed reconstruction adapted from Qualcomm Innovation Center
// (SPDX-License-Identifier: BSD-3-Clause).
// ============================================================================

#include <flutter/runtime_effect.glsl>

// Auto-populated by Impeller's ui.ImageFilter.shader to filtered layer size.
uniform vec2 u_size;
// Stereo optical center horizontal inset [0.0 .. 0.35].
uniform float u_inset;
// Radial Brown-Conrady barrel distortion coefficients [0.0 .. 0.50].
uniform float u_k1;
uniform float u_k2;
// Per-channel lateral chromatic dispersion compensation [-0.08 .. 0.08].
uniform float u_ca_red;
uniform float u_ca_blue;
// Circular OLED black mask radius for folded Pancake optics (0.0 = disabled).
uniform float u_aperture;
// Effective internal 3D render scale relative to u_size [0.25 .. 1.0].
// >= 0.999 bypasses the 12-tap SGSR stencil (pure 3-tap CA lens warp).
uniform float u_render_scale;
// SGSR1 edge reconstruction sharpness (default: 2.0).
uniform float u_sharpness;
// SGSR1 early-exit edge vote threshold (default: 8.0 / 255.0).
uniform float u_threshold;
// 1.0 for split-screen stereo; 0.0 for mono.
uniform float u_stereo_split;

uniform sampler2D u_texture_input;

out vec4 fragColor;

vec2 toBackendUv(vec2 fullUv) {
  return clamp(fullUv, vec2(0.0005), vec2(0.9995));
}

float eyeBorderMask(vec2 eyeUv) {
  vec2 d = min(eyeUv, vec2(1.0) - eyeUv);
  float edge = min(d.x, d.y);
  return smoothstep(-0.002, 0.008, edge);
}

vec2 eyeToScreenUv(vec2 eyeUv, bool isLeft, bool isStereo) {
  vec2 clamped = clamp(eyeUv, vec2(0.0005), vec2(0.9995));
  if (!isStereo) {
    return toBackendUv(clamped);
  }
  float fullX = isLeft ? (clamped.x * 0.5) : (0.5 + clamped.x * 0.5);
  return toBackendUv(vec2(fullX, clamped.y));
}

float luma(vec3 rgb) {
  return dot(rgb, vec3(0.299, 0.587, 0.114));
}

float sampleEyeTap(
  vec2 baseTexel,
  vec2 offset,
  vec2 eyeInputSize,
  bool isLeft,
  bool isStereo
) {
  vec2 texelCenter = clamp(
    baseTexel + offset + vec2(0.5),
    vec2(0.5),
    eyeInputSize - vec2(0.5)
  );
  vec2 eyeUv = texelCenter / eyeInputSize;
  return luma(
    texture(u_texture_input, eyeToScreenUv(eyeUv, isLeft, isStereo)).rgb
  );
}

float fastLanczos2(float x) {
  float wA = x - 4.0;
  float wB = x * wA - wA;
  wA *= wA;
  return wB * wA;
}

vec2 weightY(float dx, float dy, float c, vec3 data) {
  float std = data.x;
  vec2 dir = data.yz;
  float edgeDis = (dx * dir.y) + (dy * dir.x);
  float x = ((dx * dx) + (dy * dy)) +
      (edgeDis * edgeDis * ((clamp(c * c * std, 0.0, 1.0) * 0.7) - 1.0));
  float w = fastLanczos2(x);
  return vec2(w, w * c);
}

vec2 edgeDirection(vec4 left, vec4 right) {
  float rxLz = right.x - left.z;
  float rwLy = right.w - left.y;
  vec2 delta = vec2(rxLz + rwLy, rxLz - rwLy);
  float lengthInv = inversesqrt(
    (delta.x * delta.x + 3.075740e-05) + (delta.y * delta.y)
  );
  return delta * lengthInv;
}

float evaluateSgsrDeltaY(
  vec2 targetEyeUv,
  float cLuma,
  vec2 eyeOutSize,
  float scale,
  bool isLeft,
  bool isStereo
) {
  vec2 eyeInputSize = max(floor(eyeOutSize * scale), vec2(2.0));
  vec2 imgCoord = (targetEyeUv * eyeInputSize) - vec2(0.5);
  vec2 imgCoordPixel = floor(imgCoord);
  vec2 pl = imgCoord - imgCoordPixel;

  float leftZ = sampleEyeTap(imgCoordPixel, vec2(0.0, 0.0), eyeInputSize, isLeft, isStereo);
  float leftY = sampleEyeTap(imgCoordPixel, vec2(0.0, 1.0), eyeInputSize, isLeft, isStereo);
  float rightW = sampleEyeTap(imgCoordPixel, vec2(1.0, 0.0), eyeInputSize, isLeft, isStereo);

  float edgeVote =
      abs(leftZ - leftY) +
      abs(leftZ - rightW) +
      abs(cLuma - leftY) +
      abs(cLuma - leftZ);

  if (edgeVote <= u_threshold) {
    return 0.0;
  }

  vec4 left = vec4(
    sampleEyeTap(imgCoordPixel, vec2(-1.0, 1.0), eyeInputSize, isLeft, isStereo),
    leftY,
    leftZ,
    sampleEyeTap(imgCoordPixel, vec2(-1.0, 0.0), eyeInputSize, isLeft, isStereo)
  );
  vec4 right = vec4(
    sampleEyeTap(imgCoordPixel, vec2(1.0, 1.0), eyeInputSize, isLeft, isStereo),
    sampleEyeTap(imgCoordPixel, vec2(2.0, 1.0), eyeInputSize, isLeft, isStereo),
    sampleEyeTap(imgCoordPixel, vec2(2.0, 0.0), eyeInputSize, isLeft, isStereo),
    rightW
  );
  vec4 upDown = vec4(
    sampleEyeTap(imgCoordPixel, vec2(0.0, -1.0), eyeInputSize, isLeft, isStereo),
    sampleEyeTap(imgCoordPixel, vec2(1.0, -1.0), eyeInputSize, isLeft, isStereo),
    sampleEyeTap(imgCoordPixel, vec2(1.0, 2.0), eyeInputSize, isLeft, isStereo),
    sampleEyeTap(imgCoordPixel, vec2(0.0, 2.0), eyeInputSize, isLeft, isStereo)
  );

  float mean = (left.y + left.z + right.x + right.w) * 0.25;
  left -= vec4(mean);
  right -= vec4(mean);
  upDown -= vec4(mean);
  float centerDelta = cLuma - mean;

  float sum =
      abs(left.x) + abs(left.y) + abs(left.z) + abs(left.w) +
      abs(right.x) + abs(right.y) + abs(right.z) + abs(right.w) +
      abs(upDown.x) + abs(upDown.y) + abs(upDown.z) + abs(upDown.w);
  float sumMean = 1.014185e+01 / max(sum, 1.0e-5);
  float std = sumMean * sumMean;

  vec3 data = vec3(std, edgeDirection(left, right));

  vec2 aWY = weightY(pl.x, pl.y + 1.0, upDown.x, data);
  aWY += weightY(pl.x - 1.0, pl.y + 1.0, upDown.y, data);
  aWY += weightY(pl.x - 1.0, pl.y - 2.0, upDown.z, data);
  aWY += weightY(pl.x, pl.y - 2.0, upDown.w, data);
  aWY += weightY(pl.x + 1.0, pl.y - 1.0, left.x, data);
  aWY += weightY(pl.x, pl.y - 1.0, left.y, data);
  aWY += weightY(pl.x, pl.y, left.z, data);
  aWY += weightY(pl.x + 1.0, pl.y, left.w, data);
  aWY += weightY(pl.x - 1.0, pl.y - 1.0, right.x, data);
  aWY += weightY(pl.x - 2.0, pl.y - 1.0, right.y, data);
  aWY += weightY(pl.x - 2.0, pl.y, right.z, data);
  aWY += weightY(pl.x - 1.0, pl.y, right.w, data);

  float denom = abs(aWY.x) > 1.0e-5
      ? aWY.x
      : (aWY.x < 0.0 ? -1.0e-5 : 1.0e-5);
  float finalY = aWY.y / denom;
  float maxY = max(max(left.y, left.z), max(right.x, right.w));
  float minY = min(min(left.y, left.z), min(right.x, right.w));
  float deltaY = clamp(u_sharpness * finalY, minY, maxY) - centerDelta;

  float maxSwing = (23.0 / 255.0) * max(1.0, cLuma);
  return clamp(deltaY, -maxSwing, maxSwing);
}

void main() {
  vec2 safeSize = max(u_size, vec2(2.0));
  vec2 screenUv = FlutterFragCoord().xy / safeSize;
  bool isStereo = u_stereo_split > 0.5;
  bool isLeft = isStereo && (screenUv.x < 0.5);

  vec2 eyeUv = isStereo
      ? vec2(
          isLeft ? (screenUv.x * 2.0) : ((screenUv.x - 0.5) * 2.0),
          screenUv.y
        )
      : screenUv;

  vec2 eyeOutSize = vec2(
    isStereo ? (safeSize.x * 0.5) : safeSize.x,
    safeSize.y
  );

  bool hasWarp = isStereo && (
      abs(u_k1) > 1.0e-5 ||
      abs(u_k2) > 1.0e-5 ||
      abs(u_ca_red) > 1.0e-5 ||
      abs(u_ca_blue) > 1.0e-5 ||
      u_aperture > 0.0
  );

  vec2 uvG = eyeUv;
  vec3 rgb;
  float apertureMask = 1.0;
  float maskG = 1.0;

  if (hasWarp) {
    float centerShift = u_inset * 0.5;
    vec2 lensCenter = vec2(isLeft ? (0.5 + centerShift) : (0.5 - centerShift), 0.5);
    vec2 delta = (eyeUv - lensCenter) * 2.0;

    float eyeAspect = eyeOutSize.x / eyeOutSize.y;
    vec2 pMetric = (eyeAspect >= 1.0)
        ? vec2(delta.x * eyeAspect, delta.y)
        : vec2(delta.x, delta.y / max(eyeAspect, 0.001));

    float r2 = dot(pMetric, pMetric);
    float r4 = r2 * r2;

    if (u_aperture > 0.0) {
      float r = sqrt(r2);
      apertureMask = 1.0 - smoothstep(max(0.0, u_aperture - 0.03), u_aperture, r);
    }

    if (apertureMask > 0.0001) {
      float invZoom = 1.0 / max(1.0 + u_k1 * 0.55 + u_k2 * 0.30, 0.25);
      float baseWarp = (1.0 + u_k1 * r2 + u_k2 * r4) * invZoom;

      uvG = lensCenter + (delta * baseWarp) * 0.5;
      vec2 uvR = lensCenter + (delta * (baseWarp * (1.0 + u_ca_red * r2))) * 0.5;
      vec2 uvB = lensCenter + (delta * (baseWarp * (1.0 + u_ca_blue * r2))) * 0.5;

      maskG = eyeBorderMask(uvG);
      float maskR = eyeBorderMask(uvR);
      float maskB = eyeBorderMask(uvB);

      vec4 sampleG = texture(u_texture_input, eyeToScreenUv(uvG, isLeft, true));
      float rChan = texture(u_texture_input, eyeToScreenUv(uvR, isLeft, true)).r * maskR;
      float gChan = sampleG.g * maskG;
      float bChan = texture(u_texture_input, eyeToScreenUv(uvB, isLeft, true)).b * maskB;
      rgb = vec3(rChan, gChan, bChan);
    } else {
      rgb = vec3(0.0);
    }
  } else {
    rgb = texture(u_texture_input, eyeToScreenUv(eyeUv, isLeft, isStereo)).rgb;
  }

  float scale = clamp(u_render_scale, 0.25, 1.0);
  if (apertureMask > 0.0001 && scale < 0.999 && maskG > 0.01) {
    float cLuma = luma(rgb);
    float deltaY = evaluateSgsrDeltaY(
      uvG,
      cLuma,
      eyeOutSize,
      scale,
      isLeft,
      isStereo
    );
    // Preserve extended-range HDR highlights (> 1.0) without top-clipping.
    rgb = max(rgb + vec3(deltaY), vec3(0.0));
  }

  fragColor = vec4(rgb * apertureMask, 1.0);
}
