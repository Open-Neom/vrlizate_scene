import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_scene/scene.dart' as fs;
import 'package:vector_math/vector_math.dart' as vm;
import 'package:vrlizate_avatar/vrlizate_avatar.dart';

import '../vr_mesh_tangents.dart';

/// Canonical 9-pin facial landmark rig (meters, +Y up, +Z forward) compatible
/// with Anyone3D's `fit.py` (MIT License) Gaussian RBF registration and
/// smartphone selfie / MediaPipe Face Landmarker projections.
class VrParametricHeadLandmarkRig {
  const VrParametricHeadLandmarkRig({
    required this.leftEye,
    required this.rightEye,
    required this.noseTip,
    required this.mouthPins,
    required this.chin,
  });

  /// Canonical adult-stylized landmark positions in meters around head center.
  factory VrParametricHeadLandmarkRig.fromAppearance(
    VrAvatarAppearance appearance,
  ) {
    final jaw = appearance.jawWidth.clamp(0.75, 1.25);
    final nose = appearance.noseScale.clamp(0.75, 1.30);
    final (faceW, chinDrop) = switch (appearance.faceShape) {
      VrAvatarFaceShape.balanced => (1.00, 1.00),
      VrAvatarFaceShape.oval => (0.93, 1.08),
      VrAvatarFaceShape.angular => (1.04, 1.02),
      VrAvatarFaceShape.round => (1.10, 0.92),
      VrAvatarFaceShape.heart => (1.02, 1.06),
    };
    const eyeY = 0.016;
    const eyeX = 0.036;
    final mouthY = -0.044 * chinDrop;
    final mouthHalfW = 0.027 * (0.65 + 0.35 * jaw);

    return VrParametricHeadLandmarkRig(
      leftEye: vm.Vector2(-eyeX * faceW, eyeY),
      rightEye: vm.Vector2(eyeX * faceW, eyeY),
      noseTip: vm.Vector2(0.0, -0.014 * nose),
      mouthPins: <vm.Vector2>[
        vm.Vector2(-mouthHalfW, mouthY),
        vm.Vector2(-mouthHalfW * 0.48, mouthY + 0.002),
        vm.Vector2(0.0, mouthY + 0.001),
        vm.Vector2(mouthHalfW * 0.48, mouthY + 0.002),
        vm.Vector2(mouthHalfW, mouthY),
      ],
      chin: vm.Vector2(0.0, -0.092 * chinDrop),
    );
  }

  final vm.Vector2 leftEye;
  final vm.Vector2 rightEye;
  final vm.Vector2 noseTip;

  /// Five ordered horizontal lip seam pins from left corner to right corner.
  final List<vm.Vector2> mouthPins;
  final vm.Vector2 chin;

  /// Ordered 9-pin list: `[leftEye, rightEye, noseTip, mouth[0..4], chin]`.
  List<vm.Vector2> get allPins => <vm.Vector2>[
    leftEye,
    rightEye,
    noseTip,
    ...mouthPins,
    chin,
  ];
}

/// Pure-Dart port of **Anyone3D**'s compact Gaussian RBF landmark displacement
/// solver (`scripts/fit.py:field`, MIT License).
///
/// Solves `(K^T K + lambda * I) w = K^T delta` on a small facial landmark pin
/// set (9–16 pins) with anisotropic depth falloff (`depthScale = 1.32`) so
/// front facial adjustments never distort the back of the skull.
abstract final class VrGaussianRbfDeformer {
  static const double defaultRidgeLambda = 0.003;
  static const double defaultDepthFalloffScale = 1.32;

  /// Evaluates smooth 3D displacement for every vertex in [positions] (`N * 3`
  /// floats) given anchor [pins], per-pin [radii], and per-pin 3D [deltas].
  static Float32List computeField({
    required Float32List positions,
    required List<vm.Vector3> pins,
    required List<double> radii,
    required List<vm.Vector3> deltas,
    double ridgeLambda = defaultRidgeLambda,
    double depthFalloffScale = defaultDepthFalloffScale,
  }) {
    final m = pins.length;
    if (m == 0 || radii.length != m || deltas.length != m) {
      throw ArgumentError('pins, radii, and deltas must have equal non-zero length.');
    }

    // Build K (m x m)
    final kMat = List<Float64List>.generate(m, (_) => Float64List(m));
    for (var i = 0; i < m; i++) {
      final qi = pins[i];
      for (var j = 0; j < m; j++) {
        kMat[i][j] = _kernel(qi, pins[j], radii[j], depthFalloffScale);
      }
    }

    // Normal equations: A = K^T K + lambda * I, B = K^T delta (m x 3)
    final a = List<Float64List>.generate(m, (_) => Float64List(m));
    final bx = Float64List(m);
    final by = Float64List(m);
    final bz = Float64List(m);

    for (var i = 0; i < m; i++) {
      for (var j = 0; j < m; j++) {
        var sum = i == j ? ridgeLambda : 0.0;
        for (var r = 0; r < m; r++) {
          sum += kMat[r][i] * kMat[r][j];
        }
        a[i][j] = sum;
      }
      var sx = 0.0, sy = 0.0, sz = 0.0;
      for (var r = 0; r < m; r++) {
        final kr = kMat[r][i];
        sx += kr * deltas[r].x;
        sy += kr * deltas[r].y;
        sz += kr * deltas[r].z;
      }
      bx[i] = sx;
      by[i] = sy;
      bz[i] = sz;
    }

    final wx = _solveLinear(a, bx);
    final wy = _solveLinear(a, by);
    final wz = _solveLinear(a, bz);

    final vertexCount = positions.length ~/ 3;
    final out = Float32List(positions.length);
    final q = vm.Vector3.zero();

    for (var v = 0; v < vertexCount; v++) {
      final base = v * 3;
      q.setValues(positions[base], positions[base + 1], positions[base + 2]);
      var dx = 0.0, dy = 0.0, dz = 0.0;
      for (var j = 0; j < m; j++) {
        final w = _kernel(q, pins[j], radii[j], depthFalloffScale);
        dx += w * wx[j];
        dy += w * wy[j];
        dz += w * wz[j];
      }
      out[base] = dx;
      out[base + 1] = dy;
      out[base + 2] = dz;
    }
    return out;
  }

  static double _kernel(
    vm.Vector3 q,
    vm.Vector3 pin,
    double radius,
    double depthScale,
  ) {
    final r = radius > 1e-5 ? radius : 1e-5;
    final ux = (q.x - pin.x) / r;
    final uy = (q.y - pin.y) / r;
    final uz = (q.z - pin.z) / (r * depthScale);
    return math.exp(-0.5 * (ux * ux + uy * uy + uz * uz));
  }

  /// Solves `A x = b` via Gaussian elimination with partial pivoting without
  /// mutating [aOrig] or [bOrig].
  static Float64List _solveLinear(List<Float64List> aOrig, Float64List bOrig) {
    final n = bOrig.length;
    final a = List<Float64List>.generate(n, (i) => Float64List.fromList(aOrig[i]));
    final b = Float64List.fromList(bOrig);

    for (var col = 0; col < n; col++) {
      var pivotRow = col;
      var maxAbs = a[col][col].abs();
      for (var row = col + 1; row < n; row++) {
        final v = a[row][col].abs();
        if (v > maxAbs) {
          maxAbs = v;
          pivotRow = row;
        }
      }
      if (pivotRow != col) {
        final tmpA = a[col];
        a[col] = a[pivotRow];
        a[pivotRow] = tmpA;
        final tmpB = b[col];
        b[col] = b[pivotRow];
        b[pivotRow] = tmpB;
      }
      final pivot = a[col][col];
      if (pivot.abs() < 1e-12) continue;

      for (var row = col + 1; row < n; row++) {
        final factor = a[row][col] / pivot;
        if (factor == 0.0) continue;
        a[row][col] = 0.0;
        for (var k = col + 1; k < n; k++) {
          a[row][k] -= factor * a[col][k];
        }
        b[row] -= factor * b[col];
      }
    }

    final x = Float64List(n);
    for (var row = n - 1; row >= 0; row--) {
      var sum = b[row];
      for (var k = row + 1; k < n; k++) {
        sum -= a[row][k] * x[k];
      }
      final diag = a[row][row];
      x[row] = diag.abs() < 1e-12 ? 0.0 : sum / diag;
    }
    return x;
  }
}

/// Parametric 3D stylized avatar head mesh inspired by **Anyone3D** (MIT License:
/// `baseline.py` analytic facial relief + `fit.py` Gaussian RBF landmark fitting
/// + 5 continuous shape-key morph targets `smile`, `jawOpen`, `blink`, `frown`,
/// `sad`), packaged directly for **Flutter Scene 0.24+ GPU Morph Targets**
/// (`MorphedUnskinnedGeometry` / `MorphTargetData`).
class VrParametricHeadMesh {
  const VrParametricHeadMesh({
    required this.positions,
    required this.normals,
    required this.texCoords,
    required this.indices,
    required this.morphPositionDeltas,
    required this.morphNormalDeltas,
    required this.targetNames,
    required this.landmarks,
  });

  static const List<String> canonicalTargetNames = <String>[
    'smile',
    'jawOpen',
    'blink',
    'frown',
    'sad',
  ];

  final Float32List positions;
  final Float32List normals;
  final Float32List texCoords;
  final Uint16List indices;

  /// Target-major additive position deltas: `5 * vertexCount * 3` floats.
  final Float32List morphPositionDeltas;

  /// Target-major additive normal deltas: `5 * vertexCount * 3` floats.
  final Float32List morphNormalDeltas;
  final List<String> targetNames;
  final VrParametricHeadLandmarkRig landmarks;

  int get vertexCount => positions.length ~/ 3;
  int get triangleCount => indices.length ~/ 3;

  /// Generates a parametric mobile-VR head mesh (~1,600–2,048 triangles by
  /// default) with analytic nose/brow/eye-socket/cheekbone/lip/chin relief and
  /// 5 continuous expression morph targets (`smile`, `jawOpen`, `blink`,
  /// `frown`, `sad`).
  ///
  /// When [targetLandmarks] is provided (e.g. from a selfie or MediaPipe Face
  /// Landmarker), [VrGaussianRbfDeformer] warps the base head smoothly to fit
  /// the individual's facial proportions before synthesizing morph deltas.
  factory VrParametricHeadMesh.build({
    required VrAvatarAppearance appearance,
    VrParametricHeadLandmarkRig? targetLandmarks,
    int rings = 28,
    int cols = 36,
    double radiusMeters = 0.115,
  }) {
    final canonicalRig = VrParametricHeadLandmarkRig.fromAppearance(appearance);
    final rig = targetLandmarks ?? canonicalRig;

    // Non-uniform angular sampling allocating higher resolution to the frontal
    // face mask and ears, matching Anyone3D baseline.py:_geometry.
    final colAngles = Float64List(cols + 1);
    const sampleCount = 256;
    final halfT = Float64List(sampleCount + 1);
    final halfArc = Float64List(sampleCount + 1);
    for (var i = 0; i <= sampleCount; i++) {
      final t = math.pi * i / sampleCount;
      halfT[i] = t;
      final d =
          0.56 +
          2.2 * math.exp(-math.pow(t / 0.65, 2)) +
          1.1 * math.exp(-math.pow((t - math.pi / 2) / 0.28, 2));
      if (i > 0) {
        final prevT = halfT[i - 1];
        final prevD =
            0.56 +
            2.2 * math.exp(-math.pow(prevT / 0.65, 2)) +
            1.1 * math.exp(-math.pow((prevT - math.pi / 2) / 0.28, 2));
        halfArc[i] = halfArc[i - 1] + 0.5 * (prevD + d);
      }
    }
    final maxArc = halfArc[sampleCount];
    for (var c = 0; c <= cols; c++) {
      final u = -1.0 + 2.0 * (c / cols); // -1 .. +1 -> -pi .. +pi
      final sign = u < 0 ? -1.0 : 1.0;
      final target = u.abs() * maxArc;
      var lo = 0;
      var hi = sampleCount;
      while (lo + 1 < hi) {
        final mid = (lo + hi) >> 1;
        if (halfArc[mid] < target) {
          lo = mid;
        } else {
          hi = mid;
        }
      }
      final span = halfArc[hi] - halfArc[lo];
      final frac = span > 1e-9 ? (target - halfArc[lo]) / span : 0.0;
      colAngles[c] = sign * (halfT[lo] + frac * (halfT[hi] - halfT[lo]));
    }

    final jaw = appearance.jawWidth.clamp(0.75, 1.25);
    final noseScale = appearance.noseScale.clamp(0.75, 1.30);
    final (shapeW, shapeH, chinTaper) = switch (appearance.faceShape) {
      VrAvatarFaceShape.balanced => (0.94, 1.08, 0.74),
      VrAvatarFaceShape.oval => (0.88, 1.15, 0.68),
      VrAvatarFaceShape.angular => (0.98, 1.08, 0.86),
      VrAvatarFaceShape.round => (1.06, 1.00, 0.84),
      VrAvatarFaceShape.heart => (0.98, 1.10, 0.62),
    };

    final vCount = (rings + 1) * (cols + 1);
    final basePositions = Float32List(vCount * 3);
    final texCoords = Float32List(vCount * 2);

    for (var r = 0; r <= rings; r++) {
      final vFrac = r / rings; // 0 = crown (+Y), 1 = chin (-Y)
      final theta = math.pi * vFrac;
      final sinTheta = math.sin(theta);
      final cosTheta = math.cos(theta); // +1 crown .. -1 chin

      // Cranial-to-jaw profile taper (Anyone3D inspired silhouette)
      final lowerFactor = _smoothstep(0.15, -0.85, cosTheta);
      final lateralProfile =
          shapeW * (1.0 - lowerFactor * (1.0 - chinTaper * jaw));
      final y = cosTheta * radiusMeters * shapeH;

      for (var c = 0; c <= cols; c++) {
        final angle = colAngles[c]; // 0 = front (+Z), +-pi = back (-Z)
        final sinA = math.sin(angle);
        final cosA = math.cos(angle);
        final frontMask = _smoothstep(-0.15, 0.55, cosA) *
            _smoothstep(-0.98, -0.82, cosTheta) *
            _smoothstep(0.98, 0.80, cosTheta);

        final x = sinTheta * sinA * radiusMeters * lateralProfile;
        // Slightly fuller occipital vault in back, flatter sculpted mask in front
        final depthScale = cosA >= 0 ? 0.94 : 1.04;
        var z = sinTheta * cosA * radiusMeters * depthScale;

        // Add Anyone3D analytic soft-tissue facial relief on anterior hemisphere
        if (frontMask > 1e-4) {
          final relief = _analyticFacialRelief(
            x: x,
            y: y,
            rig: canonicalRig,
            noseScale: noseScale,
            browTilt: appearance.browTilt,
          );
          z += relief * frontMask;
        }

        final idx = r * (cols + 1) + c;
        basePositions[idx * 3] = x;
        basePositions[idx * 3 + 1] = y;
        basePositions[idx * 3 + 2] = z;
        texCoords[idx * 2] = c / cols;
        texCoords[idx * 2 + 1] = vFrac;
      }
    }

    // Build outward-wound triangle index buffer
    final idxList = <int>[];
    for (var r = 0; r < rings; r++) {
      for (var c = 0; c < cols; c++) {
        final a = r * (cols + 1) + c;
        final b = a + (cols + 1);
        if (r > 0) idxList.addAll(<int>[a, b, a + 1]);
        if (r < rings - 1) idxList.addAll(<int>[a + 1, b, b + 1]);
      }
    }
    final indices = Uint16List.fromList(idxList);

    // Optional RBF landmark registration when targetLandmarks differs from canonical
    if (targetLandmarks != null) {
      final srcPins2d = canonicalRig.allPins;
      final dstPins2d = rig.allPins;
      final pins3d = <vm.Vector3>[];
      final deltas3d = <vm.Vector3>[];
      const radii = <double>[
        0.024,
        0.024,
        0.025,
        0.017,
        0.017,
        0.017,
        0.017,
        0.017,
        0.036,
      ];
      for (var i = 0; i < srcPins2d.length; i++) {
        final s = srcPins2d[i];
        final d = dstPins2d[i];
        pins3d.add(_anchorFrontSurface(basePositions, s.x, s.y));
        deltas3d.add(vm.Vector3(d.x - s.x, d.y - s.y, 0.0));
      }
      final shift = VrGaussianRbfDeformer.computeField(
        positions: basePositions,
        pins: pins3d,
        radii: radii,
        deltas: deltas3d,
      );
      for (var i = 0; i < basePositions.length; i++) {
        basePositions[i] += shift[i];
      }
    }

    final baseNormals = _computeSmoothNormals(basePositions, indices);

    // Synthesize 5 continuous Anyone3D expression morph targets
    final targetCount = canonicalTargetNames.length;
    final morphPos = Float32List(targetCount * basePositions.length);
    final morphNorm = Float32List(targetCount * basePositions.length);

    for (var t = 0; t < targetCount; t++) {
      final targetPos = _buildMorphTargetPositions(
        basePositions: basePositions,
        rig: rig,
        targetIndex: t,
      );
      final targetNorm = _computeSmoothNormals(targetPos, indices);
      final offset = t * basePositions.length;
      for (var i = 0; i < basePositions.length; i++) {
        morphPos[offset + i] = targetPos[i] - basePositions[i];
        morphNorm[offset + i] = targetNorm[i] - baseNormals[i];
      }
    }

    return VrParametricHeadMesh(
      positions: basePositions,
      normals: baseNormals,
      texCoords: texCoords,
      indices: indices,
      morphPositionDeltas: morphPos,
      morphNormalDeltas: morphNorm,
      targetNames: canonicalTargetNames,
      landmarks: rig,
    );
  }

  /// Evaluates blended vertex positions at explicit 5-channel morph [weights]
  /// (`[smile, jawOpen, blink, frown, sad]`) — pure CPU, useful for collision,
  /// zero-flip validation, or headless tests.
  Float32List evaluatePositions(List<double> weights) {
    final data = toFlutterSceneMorphData();
    final w = Float32List(targetNames.length);
    for (var i = 0; i < w.length && i < weights.length; i++) {
      w[i] = weights[i].clamp(0.0, 1.0);
    }
    return data.blendPositions(positions, w);
  }

  /// Counts triangles whose normal flipped past 90° relative to the base mesh
  /// under the given expression [weights] (port of Anyone3D `head.py:evaluate`
  /// integrity verification).
  int countFlippedTriangles(List<double> weights) {
    final posed = evaluatePositions(weights);
    var flipped = 0;
    for (var i = 0; i < indices.length; i += 3) {
      final i0 = indices[i] * 3;
      final i1 = indices[i + 1] * 3;
      final i2 = indices[i + 2] * 3;

      final b0x = positions[i1] - positions[i0];
      final b0y = positions[i1 + 1] - positions[i0 + 1];
      final b0z = positions[i1 + 2] - positions[i0 + 2];
      final b1x = positions[i2] - positions[i0];
      final b1y = positions[i2 + 1] - positions[i0 + 1];
      final b1z = positions[i2 + 2] - positions[i0 + 2];
      final bnx = b0y * b1z - b0z * b1y;
      final bny = b0z * b1x - b0x * b1z;
      final bnz = b0x * b1y - b0y * b1x;

      final p0x = posed[i1] - posed[i0];
      final p0y = posed[i1 + 1] - posed[i0 + 1];
      final p0z = posed[i1 + 2] - posed[i0 + 2];
      final p1x = posed[i2] - posed[i0];
      final p1y = posed[i2 + 1] - posed[i0 + 1];
      final p1z = posed[i2 + 2] - posed[i0 + 2];
      final pnx = p0y * p1z - p0z * p1y;
      final pny = p0z * p1x - p0x * p1z;
      final pnz = p0x * p1y - p0y * p1x;

      if (bnx * pnx + bny * pny + bnz * pnz <= 0.0) {
        flipped++;
      }
    }
    return flipped;
  }

  /// Converts the 5 expression blend shapes into a Flutter Scene
  /// [fs.MorphTargetData] ready for GPU RGBA32F texture morphing.
  fs.MorphTargetData toFlutterSceneMorphData() {
    return fs.MorphTargetData(
      vertexCount: vertexCount,
      targetCount: targetNames.length,
      positionDeltas: morphPositionDeltas,
      normalDeltas: morphNormalDeltas,
      targetNames: targetNames,
    );
  }

  /// Packs interleaved 72-byte unskinned vertices (`pos3, norm3, uv0_2, uv1_2,
  /// color4, tangent4`) and uploads a GPU-morphed [fs.MorphedUnskinnedGeometry]
  /// for Flutter Scene 0.24+.
  fs.MorphedUnskinnedGeometry toMorphedGeometry() {
    final tangents = VrMeshTangents.compute(
      positions: positions,
      normals: normals,
      texCoords: texCoords,
      indices: indices,
    );
    const floatsPerVertex = 18;
    final interleaved = Float32List(vertexCount * floatsPerVertex);
    for (var v = 0; v < vertexCount; v++) {
      final dst = v * floatsPerVertex;
      final p = v * 3;
      final uv = v * 2;
      final t = v * 4;
      interleaved[dst] = positions[p];
      interleaved[dst + 1] = positions[p + 1];
      interleaved[dst + 2] = positions[p + 2];
      interleaved[dst + 3] = normals[p];
      interleaved[dst + 4] = normals[p + 1];
      interleaved[dst + 5] = normals[p + 2];
      interleaved[dst + 6] = texCoords[uv];
      interleaved[dst + 7] = texCoords[uv + 1];
      interleaved[dst + 8] = texCoords[uv];
      interleaved[dst + 9] = texCoords[uv + 1];
      interleaved[dst + 10] = 1.0;
      interleaved[dst + 11] = 1.0;
      interleaved[dst + 12] = 1.0;
      interleaved[dst + 13] = 1.0;
      interleaved[dst + 14] = tangents[t];
      interleaved[dst + 15] = tangents[t + 1];
      interleaved[dst + 16] = tangents[t + 2];
      interleaved[dst + 17] = tangents[t + 3];
    }

    final geometry = fs.MorphedUnskinnedGeometry(toFlutterSceneMorphData());
    geometry.uploadVertexData(interleaved, vertexCount, indices);
    return geometry;
  }

  static double _smoothstep(double a, double b, double x) {
    final t = ((x - a) / (b - a)).clamp(0.0, 1.0);
    return t * t * (3.0 - 2.0 * t);
  }

  static double _bell(double x, double y, double cx, double cy, double rx, double ry) {
    final dx = (x - cx) / rx;
    final dy = (y - cy) / ry;
    return math.exp(-(dx * dx + dy * dy));
  }

  /// Port of Anyone3D `baseline.py:_relief` in VRlizate meters (+Y up, +Z out).
  static double _analyticFacialRelief({
    required double x,
    required double y,
    required VrParametricHeadLandmarkRig rig,
    required double noseScale,
    required double browTilt,
  }) {
    final nx = rig.noseTip.x;
    final ny = rig.noseTip.y;
    final mx = rig.mouthPins[2].x;
    final my = rig.mouthPins[2].y;
    final mouthHalfW = (rig.mouthPins.last.x - rig.mouthPins.first.x) * 0.5;
    final cx = rig.chin.x;
    final cy = rig.chin.y;

    // Nose bridge, tip, columella, and subtle nostril wings
    var relief =
        (0.0085 * _bell(x, y, nx, ny + 0.014, 0.011 * noseScale, 0.022) +
            0.0135 * _bell(x, y, nx, ny, 0.010 * noseScale, 0.009 * noseScale) +
            0.0045 *
                _bell(x, y, nx, ny - 0.007, 0.005 * noseScale, 0.005)) *
        noseScale;

    for (final side in const [-1.0, 1.0]) {
      final eye = side < 0 ? rig.leftEye : rig.rightEye;
      final browY = eye.y + 0.016 + side * browTilt * 0.003;
      // Nostril wing, brow ridge, eye socket recess, eyelid dome, cheekbone
      relief +=
          0.0065 * noseScale * _bell(x, y, nx + side * 0.011 * noseScale, ny - 0.002, 0.006, 0.007) +
          0.0055 * _bell(x, y, eye.x, browY, 0.024, 0.008) -
          0.0065 * _bell(x, y, eye.x, eye.y, 0.020, 0.011) +
          0.0045 * _bell(x, y, eye.x, eye.y, 0.011, 0.006) +
          0.0055 * _bell(x, y, eye.x * 1.25, ny - 0.010, 0.024, 0.018);
    }

    // Upper & lower vermilion lip contour + chin prominence
    final u = (x - mx) / math.max(mouthHalfW, 0.01);
    final lipEnv = math.exp(-math.pow(u, 4));
    final h = y - my;
    final upperPeak = 0.0042 + 0.0018 * math.exp(-math.pow((u.abs() - 0.30) / 0.17, 2));
    relief +=
        0.0055 * _bell(x, y, mx, my, 0.032, 0.020) +
        0.0065 * _bell(x, y, cx, cy + 0.016, 0.022, 0.012) -
        0.0020 * _bell(x, y, mx, my - 0.016, 0.020, 0.006) +
        lipEnv *
            (0.0040 * math.exp(-math.pow((h - upperPeak) / 0.0036, 2)) +
                0.0046 * math.exp(-math.pow((h + 0.0050) / 0.0046, 2)) -
                0.0018 * math.exp(-math.pow(h / 0.0020, 2)));
    return relief;
  }

  static vm.Vector3 _anchorFrontSurface(Float32List pos, double tx, double ty) {
    var bestZ = 0.095;
    var bestDist2 = double.infinity;
    final n = pos.length ~/ 3;
    for (var v = 0; v < n; v++) {
      final z = pos[v * 3 + 2];
      if (z <= 0.0) continue;
      final dx = pos[v * 3] - tx;
      final dy = pos[v * 3 + 1] - ty;
      final d2 = dx * dx + dy * dy;
      if (d2 < bestDist2) {
        bestDist2 = d2;
        bestZ = z;
      }
    }
    return vm.Vector3(tx, ty, bestZ);
  }

  static Float32List _buildMorphTargetPositions({
    required Float32List basePositions,
    required VrParametricHeadLandmarkRig rig,
    required int targetIndex,
  }) {
    final out = Float32List.fromList(basePositions);
    final n = basePositions.length ~/ 3;
    final leftCorner = rig.mouthPins.first;
    final rightCorner = rig.mouthPins.last;
    final mouthCenter = rig.mouthPins[2];
    final mouthHalfW = (rightCorner.x - leftCorner.x) * 0.5;
    final leftEye = rig.leftEye;
    final rightEye = rig.rightEye;
    final chin = rig.chin;

    for (var v = 0; v < n; v++) {
      final idx = v * 3;
      final x = basePositions[idx];
      final y = basePositions[idx + 1];
      final z = basePositions[idx + 2];
      if (z <= 0.0) continue; // Keep occipital back hemisphere rock-solid
      final front = _smoothstep(0.01, 0.06, z);

      var dx = 0.0, dy = 0.0, dz = 0.0;
      switch (targetIndex) {
        case 0: // smile (mouth corners lift + widen + subtle cheek puff)
          final wL = _bell(x, y, leftCorner.x, leftCorner.y, 0.024, 0.022);
          final wR = _bell(x, y, rightCorner.x, rightCorner.y, 0.024, 0.022);
          final wCheekL = _bell(x, y, leftCorner.x - 0.012, leftCorner.y + 0.024, 0.028, 0.022);
          final wCheekR = _bell(x, y, rightCorner.x + 0.012, rightCorner.y + 0.024, 0.028, 0.022);
          dx = (-0.0075 * wL + 0.0075 * wR) * front;
          dy = (0.0095 * (wL + wR) + 0.0035 * (wCheekL + wCheekR)) * front;
          dz = (-0.0025 * (wL + wR) + 0.0040 * (wCheekL + wCheekR)) * front;

        case 1: // jawOpen (lower lip & chin hinge smoothly downward & slightly back)
          final belowLip = _smoothstep(mouthCenter.y + 0.003, mouthCenter.y - 0.010, y);
          final jawEnv = _bell(x, y, mouthCenter.x, chin.y + 0.020, 0.048, 0.048);
          final lipPull = _bell(x, y, mouthCenter.x, mouthCenter.y - 0.006, mouthHalfW * 1.15, 0.014);
          dy = (-0.0145 * belowLip * jawEnv - 0.0065 * lipPull) * front;
          dz = (-0.0045 * belowLip * jawEnv - 0.0020 * lipPull) * front;

        case 2: // blink (upper eyelid region lowers cleanly toward eye midline)
          for (final eye in <vm.Vector2>[leftEye, rightEye]) {
            final upper = _smoothstep(eye.y - 0.002, eye.y + 0.006, y);
            final env = _bell(x, y, eye.x, eye.y + 0.006, 0.018, 0.011);
            dy += (-0.0075 * upper * env) * front;
            dz += (0.0018 * upper * env) * front;
          }

        case 3: // frown (inner brows draw together & down, lips compress)
          for (final side in const [-1.0, 1.0]) {
            final eye = side < 0 ? leftEye : rightEye;
            final innerBrow = _bell(x, y, eye.x - side * 0.010, eye.y + 0.016, 0.018, 0.013);
            dx += (-side * 0.0040 * innerBrow) * front;
            dy += (-0.0060 * innerBrow) * front;
            dz += (0.0020 * innerBrow) * front;
          }
          final wCorner =
              _bell(x, y, leftCorner.x, leftCorner.y, 0.020, 0.018) +
              _bell(x, y, rightCorner.x, rightCorner.y, 0.020, 0.018);
          dy += (-0.0045 * wCorner) * front;

        case 4: // sad (mouth corners droop, inner brows tilt upward)
          for (final side in const [-1.0, 1.0]) {
            final eye = side < 0 ? leftEye : rightEye;
            final innerBrow = _bell(x, y, eye.x - side * 0.012, eye.y + 0.016, 0.016, 0.012);
            dy += (0.0055 * innerBrow) * front;
          }
          final wCorner =
              _bell(x, y, leftCorner.x, leftCorner.y, 0.022, 0.020) +
              _bell(x, y, rightCorner.x, rightCorner.y, 0.022, 0.020);
          dy += (-0.0080 * wCorner) * front;
      }

      out[idx] = x + dx;
      out[idx + 1] = y + dy;
      out[idx + 2] = z + dz;
    }
    return out;
  }

  static Float32List _computeSmoothNormals(
    Float32List pos,
    Uint16List indices,
  ) {
    final normals = Float32List(pos.length);
    for (var i = 0; i < indices.length; i += 3) {
      final a = indices[i] * 3;
      final b = indices[i + 1] * 3;
      final c = indices[i + 2] * 3;

      final abx = pos[b] - pos[a];
      final aby = pos[b + 1] - pos[a + 1];
      final abz = pos[b + 2] - pos[a + 2];
      final acx = pos[c] - pos[a];
      final acy = pos[c + 1] - pos[a + 1];
      final acz = pos[c + 2] - pos[a + 2];

      final nx = aby * acz - abz * acy;
      final ny = abz * acx - abx * acz;
      final nz = abx * acy - aby * acx;

      normals[a] += nx;
      normals[a + 1] += ny;
      normals[a + 2] += nz;
      normals[b] += nx;
      normals[b + 1] += ny;
      normals[b + 2] += nz;
      normals[c] += nx;
      normals[c + 1] += ny;
      normals[c + 2] += nz;
    }
    final count = pos.length ~/ 3;
    for (var v = 0; v < count; v++) {
      final base = v * 3;
      final x = normals[base];
      final y = normals[base + 1];
      final z = normals[base + 2];
      final len = math.sqrt(x * x + y * y + z * z);
      if (len > 1e-8) {
        normals[base] = x / len;
        normals[base + 1] = y / len;
        normals[base + 2] = z / len;
      } else {
        normals[base + 1] = 1.0;
      }
    }
    return normals;
  }
}
