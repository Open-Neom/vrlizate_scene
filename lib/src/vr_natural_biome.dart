import 'dart:math' as m;
import 'dart:typed_data';

import 'package:flutter_scene/scene.dart' as fs;
import 'package:vector_math/vector_math.dart' as vm;

import 'vr_pbr_definitions.dart';

/// Explicit host style. The loader never guesses a species from a file name.
final class VrNaturalBiome {
  const VrNaturalBiome({
    this.relight = true,
    this.ambient = .26,
    this.hazeScale = .45,
    this.canopyMaterial,
    this.crowns = const [],
    this.groundCover = false,
    this.treePrototype = 'tree',
  });

  /// Use the host's dynamic shadow policy and atmosphere defaults.
  /// Disable for a vegetation-only comparison.
  final bool relight;
  final double ambient, hazeScale;
  final String? canopyMaterial;
  final String treePrototype;
  final List<VrCrownVolume> crowns;
  final bool groundCover;
}

/// Bounds in the local coordinates of the foliage primitive.
final class VrCrownVolume {
  const VrCrownVolume(
    this.x,
    this.y,
    this.z,
    this.width,
    this.height,
    this.depth, {
    this.near = 38,
    this.far = 18,
  }) : assert(near >= far && far > 0),
       assert(width > 0 && height > 0 && depth > 0);
  final double x, y, z, width, height, depth;
  final int near, far;
}

/// Shared fixed leaf cards. No eye-facing billboards, per-frame allocations or
/// alpha sorting. One material per scene, shared across all distance levels.
abstract final class VrLeafClusters {
  static const maskSize = 256;
  static Uint8List createMask() {
    const n = maskSize;
    final pixels = Uint8List(n * n * 4);
    final random = m.Random(240);
    double rand() => random.nextDouble();
    // Un solo mapa con hojas elípticas agrupadas por ramita.
    for (int i = 0; i < n * n; i++) {
      pixels[i * 4] = 152;
      pixels[i * 4 + 1] = 161;
      pixels[i * 4 + 2] = 99;
    }
    for (int k = 0; k < 54; k++) {
      final theta = rand() * 6.2832,
          radius = m.sqrt(rand()) * (.73 + .12 * m.sin(5 * theta));
      final x = 128 + radius * 125 * m.cos(theta),
          y = 128 + radius * 120 * m.sin(theta);
      final light = .65 + .35 * rand();
      for (int j = 0; j < 18; j++) {
        final a = theta + rand() * 6.28, size = 4 + rand() * 8;
        final x0 = x + m.cos(a) * (4 + rand() * 22),
            y0 = y + m.sin(a) * (4 + rand() * 19);
        final c = m.cos(a), s = m.sin(a), shade = light * (.58 + .42 * rand());
        for (
          int iy = m.max(0, (y0 - size).floor());
          iy < m.min(n, y0 + size);
          iy++
        ) {
          for (
            int ix = m.max(0, (x0 - size).floor());
            ix < m.min(n, x0 + size);
            ix++
          ) {
            final u = (ix - x0) * c + (iy - y0) * s,
                v = (iy - y0) * c - (ix - x0) * s;
            if (u * u + v * v * 3.6 > size * size) continue;
            final b = shade * (v > 0 ? 0.86 : 1);
            final p = (iy * n + ix) * 4;
            pixels[p] = (246 * b).round();
            pixels[p + 1] = (245 * b).round();
            pixels[p + 2] = (182 * b).round();
            pixels[p + 3] = 255;
          }
        }
      }
    }

    return pixels;
  }

  static fs.PhysicallyBasedMaterial material({
    vm.Vector4? tint,
    double subsurfaceTranslucency = 0.34,
  }) =>
      fs.PhysicallyBasedMaterial(definition: VrPbrDefinitions.foliage)
        ..baseColorTexture = fs.Texture2D.fromPixels(
          createMask(),
          maskSize,
          maskSize,
        )
        ..baseColorFactor = tint ?? vm.Vector4(.24, .42, .12, 1)
        ..alphaMode = fs.AlphaMode.mask
        ..alphaCutoff = .38
        ..vertexColorWeight = 1
        ..roughnessFactor = .76
        ..specular = .35
        ..metallicFactor = 0
        ..diffuseTransmission = subsurfaceTranslucency.clamp(0.0, 1.0)
        ..diffuseTransmissionColor = vm.Vector4(.56, .80, .20, 1)
        ..doubleSided = true;

  static int triangles(List<VrCrownVolume> volumes, {required bool distant}) =>
      volumes.fold(0, (total, v) => total + 2 * (distant ? v.far : v.near));

  static fs.MeshGeometry geometry(
    List<VrCrownVolume> volumes, {
    required bool distant,
  }) {
    final data = buildData(volumes, distant: distant);
    return fs.MeshGeometry.fromArrays(
      positions: data.positions,
      normals: data.normals,
      colors: data.colors,
      texCoords: data.texCoords,
      indices: data.indices,
    );
  }

  /// The same CPU representation is available to offline asset checks.
  static ({
    Float32List positions,
    Float32List normals,
    Float32List colors,
    Float32List texCoords,
    List<int> indices,
  })
  buildData(List<VrCrownVolume> volumes, {required bool distant}) {
    final positions = <double>[],
        normals = <double>[],
        uv = <double>[],
        indices = <int>[],
        colors = <double>[];
    for (final (index, v) in volumes.indexed) {
      final start = positions.length ~/ 3;
      final random = m.Random(241 + index);
      double rand() => random.nextDouble();
      final cards = distant ? v.far : v.near;
      for (int i = 0; i < cards; i++) {
        // Two interleaved shells. The far level is an exact subset, including
        // the offsets, tint and orientation of each retained branch.
        final base = i < v.far;
        final count = base ? v.far : v.near - v.far;
        final yaw = i * 2.39996 + index * .61;
        final h = 1 - 2 * ((base ? i : i - v.far) + .5) / count;
        final l = m.sqrt(1 - h * h);
        final radius = i % 5 == 0 ? 0.12 : .36 + .12 * rand();
        final normal = vm.Vector3(m.cos(yaw) * l, h, m.sin(yaw) * l);
        final center = normal * radius;
        final axisX = vm.Vector3(-m.sin(yaw), 0, m.cos(yaw));
        final axisY = axisX.cross(normal)..normalize();
        final w = .20 + .21 * rand(), d = .18 + .19 * rand();
        final tint = .64 + .42 * rand() + h * .23;
        final tilt = rand() * 1.4 - .7;
        for (final (a, b) in [(-1, -1), (1, -1), (1, 1), (-1, 1)]) {
          final point =
              center +
              axisX * (w * (a * m.cos(tilt) - b * m.sin(tilt))) +
              axisY * (d * (b * m.cos(tilt) + a * m.sin(tilt)));
          final vn = vm.Vector3(point.x, point.y + .5, point.z)..normalize();
          positions.addAll([
            v.x + v.width * point.x.clamp(-.68, .68) / 1.36,
            v.y + v.height * point.y.clamp(-.68, .68) / 1.36,
            v.z + v.depth * point.z.clamp(-.68, .68) / 1.36,
          ]);
          normals.addAll([vn.x, vn.y, vn.z]);
          uv.addAll([(a + 1) / 2, (b + 1) / 2]);
          colors.addAll([tint, tint, tint, 1]);
        }
        indices.addAll([0, 2, 1, 2, 0, 3].map((j) => start + 4 * i + j));
      }
    }
    return (
      positions: Float32List.fromList(positions),
      normals: Float32List.fromList(normals),
      colors: Float32List.fromList(colors),
      texCoords: Float32List.fromList(uv),
      indices: indices,
    );
  }
}
