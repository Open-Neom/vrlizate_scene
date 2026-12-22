import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_scene/scene.dart';
import 'package:vector_math/vector_math.dart' as vm;

import 'pbr_texture_library.dart';
import 'vr_pbr_definitions.dart';
import 'pbr_texture_synth.dart';
import 'vr_mesh_tangents.dart';

/// Pure-Dart CPU mesh buffers produced by [VrArchitectureMeshBuilder].
///
/// Carries world-space or monument-local positions, unit normals, metric UVs,
/// baked architectural ambient occlusion in `COLOR_0`, orthonormal glTF 2.0
/// tangents, and CCW triangle indices — fully testable without a GPU context.
final class VrArchitectureMeshData {
  const VrArchitectureMeshData({
    required this.positions,
    required this.normals,
    required this.texCoords,
    required this.colors,
    required this.tangents,
    required this.indices,
    required this.boundsMin,
    required this.boundsMax,
  });

  final Float32List positions;
  final Float32List normals;
  final Float32List texCoords;
  final Float32List colors;
  final Float32List tangents;
  final List<int> indices;
  final vm.Vector3 boundsMin;
  final vm.Vector3 boundsMax;

  int get vertexCount => positions.length ~/ 3;
  int get triangleCount => indices.length ~/ 3;
  bool get isEmpty => indices.isEmpty;

  /// Uploads this batched architectural mesh into a single `flutter_scene`
  /// [MeshGeometry] draw call.
  MeshGeometry toMeshGeometry() => MeshGeometry.fromArrays(
    positions: positions,
    normals: normals,
    texCoords: texCoords,
    colors: colors,
    tangents: tangents,
    indices: indices,
  );
}

/// High-craft procedural 3D architectural geometry builder for VRlizate.
///
/// Combines **6 parametric architectural primitives** into a single batched
/// GPU draw call per PBR material (with automatic floor-contact & recess
/// Vertex AO in `COLOR_0` and orthonormal glTF 2.0 tangents):
/// 1. [addArchedWall] — true 3D extruded wall with semicircular / stilted arch
///    cutout, shaded intrados tunnel, and optional stepped archivolt molding.
/// 2. [addBarrelVault] — semicircular barrel vault with raised transverse ribs
///    (`arcos fajones`), usable for both exterior roofs and interior ceilings.
/// 3. [addRibbedDome] — cylindrical/octagonal drum, ribbed hemispherical dome,
///    and optional crowning lantern cupola.
/// 4. [addOctagonalSpire] — stepped monumental minaret / spire tower with
///    octagonal shaft, corbeled gallery balcony, and slender conical cap.
/// 5. [addRecessedWindowBay] — framed window bay with sill, deep AO-shaded
///    reveal jambs, optional arch top & mullion (`parteluz`), and glass pane.
/// 6. [addSteppedCornice] & [addSlopedCanopy] — multi-tier projecting moldings
///    and pitched lean-to roof canopies (`tejadillos inclinados`).
class VrArchitectureMeshBuilder {
  VrArchitectureMeshBuilder({
    this.uvTileMeters = 2.0,
    this.groundAoHeight = 0.85,
    this.groundAoStrength = 0.24,
    this.soffitAoStrength = 0.20,
    this.baseTint,
  });

  final double uvTileMeters;
  final double groundAoHeight;
  final double groundAoStrength;
  final double soffitAoStrength;
  final vm.Vector3? baseTint;

  final List<double> _positions = <double>[];
  final List<double> _normals = <double>[];
  final List<double> _uvs = <double>[];
  final List<double> _colors = <double>[];
  final List<int> _indices = <int>[];

  double _minX = double.infinity;
  double _minY = double.infinity;
  double _minZ = double.infinity;
  double _maxX = double.negativeInfinity;
  double _maxY = double.negativeInfinity;
  double _maxZ = double.negativeInfinity;

  int get vertexCount => _positions.length ~/ 3;
  int get triangleCount => _indices.length ~/ 3;

  static vm.Vector3 _rotY(vm.Vector3 p, double cosY, double sinY) =>
      vm.Vector3(p.x * cosY + p.z * sinY, p.y, -p.x * sinY + p.z * cosY);

  int _pushVertex(
    vm.Vector3 pos,
    vm.Vector3 normal, {
    double aoMultiplier = 1.0,
    double? u,
    double? v,
  }) {
    final idx = _positions.length ~/ 3;
    final nx = normal.x;
    final ny = normal.y;
    final nz = normal.z;
    final nLen = math.sqrt(nx * nx + ny * ny + nz * nz);
    final ux = nLen > 1e-8 ? nx / nLen : 0.0;
    final uy = nLen > 1e-8 ? ny / nLen : 1.0;
    final uz = nLen > 1e-8 ? nz / nLen : 0.0;

    _positions
      ..add(pos.x)
      ..add(pos.y)
      ..add(pos.z);
    _normals
      ..add(ux)
      ..add(uy)
      ..add(uz);

    if (pos.x < _minX) _minX = pos.x;
    if (pos.y < _minY) _minY = pos.y;
    if (pos.z < _minZ) _minZ = pos.z;
    if (pos.x > _maxX) _maxX = pos.x;
    if (pos.y > _maxY) _maxY = pos.y;
    if (pos.z > _maxZ) _maxZ = pos.z;

    final tile = math.max(0.1, uvTileMeters);
    if (u != null && v != null) {
      _uvs
        ..add(u / tile)
        ..add(v / tile);
    } else {
      final ax = ux.abs();
      final ay = uy.abs();
      final az = uz.abs();
      if (ay >= ax && ay >= az) {
        _uvs
          ..add(pos.x / tile)
          ..add(pos.z / tile);
      } else if (ax >= az) {
        _uvs
          ..add(pos.z / tile)
          ..add(pos.y / tile);
      } else {
        _uvs
          ..add(pos.x / tile)
          ..add(pos.y / tile);
      }
    }

    var ao = aoMultiplier.clamp(0.35, 1.0);
    if (groundAoStrength > 0 &&
        groundAoHeight > 0 &&
        pos.y >= -0.05 &&
        pos.y < groundAoHeight &&
        uy < 0.75) {
      final t = (pos.y / groundAoHeight).clamp(0.0, 1.0);
      final smooth = t * t * (3.0 - 2.0 * t);
      ao *= 1.0 - groundAoStrength * (1.0 - smooth);
    }
    if (soffitAoStrength > 0 && uy < -0.25) {
      ao *= 1.0 - soffitAoStrength * (-uy).clamp(0.0, 1.0);
    }
    // Slight warm hemisphere gradient: upward faces stay bright, side faces crisp.
    final hemi = 0.88 + 0.12 * ((uy + 1.0) * 0.5);
    final shade = (ao * hemi).clamp(0.28, 1.0);
    final tr = baseTint?.x ?? 1.0;
    final tg = baseTint?.y ?? 1.0;
    final tb = baseTint?.z ?? 1.0;
    _colors
      ..add((shade * tr).clamp(0.0, 1.0))
      ..add((shade * tg).clamp(0.0, 1.0))
      ..add((shade * tb).clamp(0.0, 1.0))
      ..add(1.0);
    return idx;
  }

  /// Appends a triangle ensuring CCW winding matches the geometric normal
  /// orientation requested by [expectedNormal].
  void _addTriOriented(
    vm.Vector3 a,
    vm.Vector3 b,
    vm.Vector3 c,
    vm.Vector3 expectedNormal, {
    double ao = 1.0,
    double? ua,
    double? va,
    double? ub,
    double? vb,
    double? uc,
    double? vc,
  }) {
    final e1 = b - a;
    final e2 = c - a;
    final cross = e1.cross(e2);
    if (cross.length2 < 1e-12) return;
    final flip = cross.dot(expectedNormal) < 0;
    final ia = _pushVertex(a, expectedNormal, aoMultiplier: ao, u: ua, v: va);
    final ib = _pushVertex(b, expectedNormal, aoMultiplier: ao, u: ub, v: vb);
    final ic = _pushVertex(c, expectedNormal, aoMultiplier: ao, u: uc, v: vc);
    if (flip) {
      _indices
        ..add(ia)
        ..add(ic)
        ..add(ib);
    } else {
      _indices
        ..add(ia)
        ..add(ib)
        ..add(ic);
    }
  }

  void _addQuadOriented(
    vm.Vector3 p0,
    vm.Vector3 p1,
    vm.Vector3 p2,
    vm.Vector3 p3,
    vm.Vector3 expectedNormal, {
    double ao = 1.0,
  }) {
    _addTriOriented(p0, p1, p2, expectedNormal, ao: ao);
    _addTriOriented(p0, p2, p3, expectedNormal, ao: ao);
  }

  /// Adds an axis-aligned or Y-rotated architectural block centered at [center]
  /// with dimensions `(width, height, depth)`.
  void addBox({
    required vm.Vector3 center,
    required double width,
    required double height,
    required double depth,
    double yawRadians = 0.0,
    double aoMultiplier = 1.0,
    bool omitBottom = false,
    bool omitTop = false,
  }) {
    final hx = width * 0.5;
    final hy = height * 0.5;
    final hz = depth * 0.5;
    if (hx <= 1e-5 || hy <= 1e-5 || hz <= 1e-5) return;
    final cy = math.cos(yawRadians);
    final sy = math.sin(yawRadians);
    vm.Vector3 xform(double lx, double ly, double lz) =>
        center + _rotY(vm.Vector3(lx, ly, lz), cy, sy);
    vm.Vector3 nform(double nx, double ny, double nz) =>
        _rotY(vm.Vector3(nx, ny, nz), cy, sy);

    final fbl = xform(-hx, -hy, hz);
    final fbr = xform(hx, -hy, hz);
    final ftr = xform(hx, hy, hz);
    final ftl = xform(-hx, hy, hz);
    final bbl = xform(-hx, -hy, -hz);
    final bbr = xform(hx, -hy, -hz);
    final btr = xform(hx, hy, -hz);
    final btl = xform(-hx, hy, -hz);

    // +Z front
    _addQuadOriented(fbl, fbr, ftr, ftl, nform(0, 0, 1), ao: aoMultiplier);
    // -Z back
    _addQuadOriented(bbr, bbl, btl, btr, nform(0, 0, -1), ao: aoMultiplier);
    // +X right
    _addQuadOriented(fbr, bbr, btr, ftr, nform(1, 0, 0), ao: aoMultiplier);
    // -X left
    _addQuadOriented(bbl, fbl, ftl, btl, nform(-1, 0, 0), ao: aoMultiplier);
    if (!omitTop) {
      _addQuadOriented(ftl, ftr, btr, btl, nform(0, 1, 0), ao: aoMultiplier);
    }
    if (!omitBottom) {
      _addQuadOriented(bbl, bbr, fbr, fbl, nform(0, -1, 0), ao: aoMultiplier);
    }
  }

  /// Adds a vertical prism with [sides] faces (e.g. `8` for octagonal tower
  /// shafts, lanterns, and columns) tapering linearly from [bottomRadius] at
  /// `baseCenter.y` to [topRadius] at `baseCenter.y + height`.
  void addPrism({
    required vm.Vector3 baseCenter,
    required double bottomRadius,
    required double topRadius,
    required double height,
    int sides = 8,
    double yawOffsetRadians = math.pi / 8,
    double aoMultiplier = 1.0,
    bool capBottom = false,
    bool capTop = true,
  }) {
    if (height <= 1e-5 || sides < 3) return;
    final r0 = math.max(0.0, bottomRadius);
    final r1 = math.max(0.0, topRadius);
    if (r0 <= 1e-6 && r1 <= 1e-6) return;
    final y0 = baseCenter.y;
    final y1 = y0 + height;

    final bot = <vm.Vector3>[];
    final top = <vm.Vector3>[];
    for (var i = 0; i < sides; i++) {
      final a = yawOffsetRadians + (2.0 * math.pi * i / sides);
      final ca = math.cos(a);
      final sa = math.sin(a);
      bot.add(vm.Vector3(baseCenter.x + r0 * ca, y0, baseCenter.z + r0 * sa));
      top.add(vm.Vector3(baseCenter.x + r1 * ca, y1, baseCenter.z + r1 * sa));
    }

    final slopeY = (r0 - r1) / height;
    for (var i = 0; i < sides; i++) {
      final j = (i + 1) % sides;
      final midA = yawOffsetRadians + (2.0 * math.pi * (i + 0.5) / sides);
      final normal = vm.Vector3(math.cos(midA), slopeY, math.sin(midA))
        ..normalize();
      if (r0 > 1e-6 && r1 > 1e-6) {
        _addQuadOriented(
          bot[i],
          bot[j],
          top[j],
          top[i],
          normal,
          ao: aoMultiplier,
        );
      } else if (r0 > 1e-6) {
        _addTriOriented(bot[i], bot[j], top[i], normal, ao: aoMultiplier);
      } else {
        _addTriOriented(bot[i], top[j], top[i], normal, ao: aoMultiplier);
      }
    }

    if (capTop && r1 > 1e-6) {
      final centerTop = vm.Vector3(baseCenter.x, y1, baseCenter.z);
      final up = vm.Vector3(0, 1, 0);
      for (var i = 0; i < sides; i++) {
        final j = (i + 1) % sides;
        _addTriOriented(centerTop, top[j], top[i], up, ao: aoMultiplier);
      }
    }
    if (capBottom && r0 > 1e-6) {
      final centerBot = vm.Vector3(baseCenter.x, y0, baseCenter.z);
      final down = vm.Vector3(0, -1, 0);
      for (var i = 0; i < sides; i++) {
        final j = (i + 1) % sides;
        _addTriOriented(centerBot, bot[i], bot[j], down, ao: aoMultiplier);
      }
    }
  }

  /// **Primitive 1 — True 3D Arched Wall (`extrudeProfileWithHoles`)**:
  ///
  /// Extrudes a solid wall of extents `(width, height, thickness)` centered
  /// horizontally at `baseCenter.x, baseCenter.z` (sitting on `baseCenter.y`)
  /// with a real semicircular arch opening of width [archWidth] whose
  /// spring-line sits at [archSpringHeight] above `baseCenter.y`.
  ///
  /// Generates:
  /// - Left & right solid piers
  /// - Extruded curved spandrel front & back faces
  /// - Shaded curved arch intrados (underside tunnel) with recessed AO
  /// - Top wall cap & optional stepped protruding archivolt trim
  void addArchedWall({
    required vm.Vector3 baseCenter,
    required double width,
    required double height,
    required double thickness,
    required double archWidth,
    required double archSpringHeight,
    int archSegments = 12,
    double yawRadians = 0.0,
    double archivoltOutset = 0.0,
    double archivoltBandWidth = 0.28,
    double aoMultiplier = 1.0,
  }) {
    final hw = width * 0.5;
    final ht = thickness * 0.5;
    final r = math.min(archWidth * 0.5, hw - 0.12);
    final springY = archSpringHeight
        .clamp(0.0, math.max(0.0, height - r - 0.12))
        .toDouble();
    if (r <= 0.05 || height <= springY + r + 0.02) {
      addBox(
        center: baseCenter + vm.Vector3(0, height * 0.5, 0),
        width: width,
        height: height,
        depth: thickness,
        yawRadians: yawRadians,
        aoMultiplier: aoMultiplier,
      );
      return;
    }

    final cy = math.cos(yawRadians);
    final sy = math.sin(yawRadians);
    vm.Vector3 xform(double lx, double ly, double lz) =>
        baseCenter + _rotY(vm.Vector3(lx, ly, lz), cy, sy);
    vm.Vector3 nform(double nx, double ny, double nz) =>
        _rotY(vm.Vector3(nx, ny, nz), cy, sy);

    final pierW = hw - r;
    // Left and right solid piers from y=0 to springY.
    if (springY > 0.02 && pierW > 0.02) {
      addBox(
        center: xform(-hw + pierW * 0.5, springY * 0.5, 0),
        width: pierW,
        height: springY,
        depth: thickness,
        yawRadians: yawRadians,
        aoMultiplier: aoMultiplier,
        omitTop: true,
      );
      addBox(
        center: xform(hw - pierW * 0.5, springY * 0.5, 0),
        width: pierW,
        height: springY,
        depth: thickness,
        yawRadians: yawRadians,
        aoMultiplier: aoMultiplier,
        omitTop: true,
      );
    }

    // Spandrel zone from y=springY to y=height around the semicircular arch.
    final segs = math.max(6, archSegments);
    final frontN = nform(0, 0, 1);
    final backN = nform(0, 0, -1);
    final leftN = nform(-1, 0, 0);
    final rightN = nform(1, 0, 0);
    final topN = nform(0, 1, 0);

    // Outer perimeter point mapped along the arch angle theta in [pi .. 0]:
    // projects smoothly from left corner (-hw, springY) -> (-hw, height) ->
    // (hw, height) -> (hw, springY) so every segment forms a clean non-degenerate quad.
    vm.Vector2 outerFor(double t) {
      // t in [0..1] maps along left-edge (0..0.2), top-edge (0.2..0.8), right-edge (0.8..1.0)
      if (t <= 0.20) {
        final u = t / 0.20;
        return vm.Vector2(-hw, springY + (height - springY) * u);
      } else if (t <= 0.80) {
        final u = (t - 0.20) / 0.60;
        return vm.Vector2(-hw + width * u, height);
      } else {
        final u = (t - 0.80) / 0.20;
        return vm.Vector2(hw, height - (height - springY) * u);
      }
    }

    for (var i = 0; i < segs; i++) {
      final t0 = i / segs;
      final t1 = (i + 1) / segs;
      final a0 = math.pi * (1.0 - t0);
      final a1 = math.pi * (1.0 - t1);

      final ix0 = r * math.cos(a0);
      final iy0 = springY + r * math.sin(a0);
      final ix1 = r * math.cos(a1);
      final iy1 = springY + r * math.sin(a1);

      final o0 = outerFor(t0);
      final o1 = outerFor(t1);

      // Front spandrel face (+Z)
      _addQuadOriented(
        xform(ix0, iy0, ht),
        xform(o0.x, o0.y, ht),
        xform(o1.x, o1.y, ht),
        xform(ix1, iy1, ht),
        frontN,
        ao: aoMultiplier,
      );
      // Back spandrel face (-Z)
      _addQuadOriented(
        xform(ix1, iy1, -ht),
        xform(o1.x, o1.y, -ht),
        xform(o0.x, o0.y, -ht),
        xform(ix0, iy0, -ht),
        backN,
        ao: aoMultiplier,
      );
      // Shaded inner arch intrados soffit pointing inward toward arch center!
      final midA = (a0 + a1) * 0.5;
      final inN = nform(-math.cos(midA), -math.sin(midA), 0);
      _addQuadOriented(
        xform(ix0, iy0, -ht),
        xform(ix0, iy0, ht),
        xform(ix1, iy1, ht),
        xform(ix1, iy1, -ht),
        inN,
        ao: aoMultiplier * 0.78,
      );
      // Optional raised stepped archivolt band on the front facade!
      if (archivoltOutset > 0.005) {
        final rOut = r + archivoltBandWidth;
        final ox0 = rOut * math.cos(a0);
        final oy0 = math.min(height, springY + rOut * math.sin(a0));
        final ox1 = rOut * math.cos(a1);
        final oy1 = math.min(height, springY + rOut * math.sin(a1));
        final zFront = ht + archivoltOutset;
        _addQuadOriented(
          xform(ix0, iy0, zFront),
          xform(ox0, oy0, zFront),
          xform(ox1, oy1, zFront),
          xform(ix1, iy1, zFront),
          frontN,
          ao: aoMultiplier,
        );
        final outRimN = nform(math.cos(midA), math.sin(midA), 0);
        _addQuadOriented(
          xform(ox0, oy0, ht),
          xform(ox1, oy1, ht),
          xform(ox1, oy1, zFront),
          xform(ox0, oy0, zFront),
          outRimN,
          ao: aoMultiplier * 0.90,
        );
        _addQuadOriented(
          xform(ix0, iy0, zFront),
          xform(ix1, iy1, zFront),
          xform(ix1, iy1, ht),
          xform(ix0, iy0, ht),
          inN,
          ao: aoMultiplier * 0.80,
        );
      }
    }

    // Outer left, right, and top closure strips of the spandrel zone.
    _addQuadOriented(
      xform(-hw, springY, -ht),
      xform(-hw, springY, ht),
      xform(-hw, height, ht),
      xform(-hw, height, -ht),
      leftN,
      ao: aoMultiplier,
    );
    _addQuadOriented(
      xform(hw, springY, ht),
      xform(hw, springY, -ht),
      xform(hw, height, -ht),
      xform(hw, height, ht),
      rightN,
      ao: aoMultiplier,
    );
    _addQuadOriented(
      xform(-hw, height, ht),
      xform(hw, height, ht),
      xform(hw, height, -ht),
      xform(-hw, height, -ht),
      topN,
      ao: aoMultiplier,
    );
  }

  /// **Primitive 2 — Semicircular Barrel Vault (`bóveda de cañón`)**:
  ///
  /// Sweeps a circular or elliptical arch profile along Z (`length`), with
  /// [spanWidth] along X and [riseHeight] vertically above `springBaseCenter.y`.
  /// Set [interiorOnly] `true` for vaulted cinema/atrium ceilings (inward
  /// normals), or `false` to emit both exterior roof shell and end tympanums.
  /// Adds [ribCount] raised transverse ribs (`arcos fajones`) automatically.
  void addBarrelVault({
    required vm.Vector3 springBaseCenter,
    required double spanWidth,
    required double riseHeight,
    required double length,
    int arcSegments = 16,
    int ribCount = 5,
    double ribDepth = 0.18,
    double ribWidth = 0.28,
    double yawRadians = 0.0,
    bool interiorOnly = false,
    bool capEnds = true,
    double aoMultiplier = 1.0,
  }) {
    final rx = spanWidth * 0.5;
    final ry = riseHeight;
    final hl = length * 0.5;
    if (rx <= 0.05 || ry <= 0.05 || hl <= 0.05) return;
    final segs = math.max(6, arcSegments);
    final cy = math.cos(yawRadians);
    final sy = math.sin(yawRadians);
    vm.Vector3 xform(double lx, double ly, double lz) =>
        springBaseCenter + _rotY(vm.Vector3(lx, ly, lz), cy, sy);
    vm.Vector3 nform(double nx, double ny, double nz) =>
        _rotY(vm.Vector3(nx, ny, nz), cy, sy);

    for (var i = 0; i < segs; i++) {
      final a0 = math.pi * (1.0 - i / segs);
      final a1 = math.pi * (1.0 - (i + 1) / segs);
      final x0 = rx * math.cos(a0);
      final y0 = ry * math.sin(a0);
      final x1 = rx * math.cos(a1);
      final y1 = ry * math.sin(a1);
      final midA = (a0 + a1) * 0.5;
      final outN = nform(
        math.cos(midA) / rx,
        math.sin(midA) / ry,
        0,
      )..normalize();

      if (!interiorOnly) {
        _addQuadOriented(
          xform(x0, y0, hl),
          xform(x1, y1, hl),
          xform(x1, y1, -hl),
          xform(x0, y0, -hl),
          outN,
          ao: aoMultiplier,
        );
      } else {
        final inN = -outN;
        _addQuadOriented(
          xform(x0, y0, -hl),
          xform(x1, y1, -hl),
          xform(x1, y1, hl),
          xform(x0, y0, hl),
          inN,
          ao: aoMultiplier * 0.90,
        );
      }
    }

    if (capEnds && !interiorOnly) {
      final frontN = nform(0, 0, 1);
      final backN = nform(0, 0, -1);
      final frontCenter = xform(0, 0, hl);
      final backCenter = xform(0, 0, -hl);
      for (var i = 0; i < segs; i++) {
        final a0 = math.pi * (1.0 - i / segs);
        final a1 = math.pi * (1.0 - (i + 1) / segs);
        final x0 = rx * math.cos(a0);
        final y0 = ry * math.sin(a0);
        final x1 = rx * math.cos(a1);
        final y1 = ry * math.sin(a1);
        _addTriOriented(
          frontCenter,
          xform(x1, y1, hl),
          xform(x0, y0, hl),
          frontN,
          ao: aoMultiplier * 0.94,
        );
        _addTriOriented(
          backCenter,
          xform(x0, y0, -hl),
          xform(x1, y1, -hl),
          backN,
          ao: aoMultiplier * 0.94,
        );
      }
    }

    // Transverse structural ribs (`arcos fajones`) along the vault.
    if (ribCount > 0 && ribDepth > 0.01 && ribWidth > 0.01) {
      final hRib = ribWidth * 0.5;
      final dir = interiorOnly ? -1.0 : 1.0;
      for (var r = 0; r < ribCount; r++) {
        final z = ribCount == 1
            ? 0.0
            : -hl + ribWidth + (length - ribWidth * 2.0) * (r / (ribCount - 1));
        for (var i = 0; i < segs; i++) {
          final a0 = math.pi * (1.0 - i / segs);
          final a1 = math.pi * (1.0 - (i + 1) / segs);
          final ix0 = rx * math.cos(a0);
          final iy0 = ry * math.sin(a0);
          final ix1 = rx * math.cos(a1);
          final iy1 = ry * math.sin(a1);
          final ox0 = (rx + dir * ribDepth) * math.cos(a0);
          final oy0 = (ry + dir * ribDepth) * math.sin(a0);
          final ox1 = (rx + dir * ribDepth) * math.cos(a1);
          final oy1 = (ry + dir * ribDepth) * math.sin(a1);
          final midA = (a0 + a1) * 0.5;
          final radialN = nform(
            dir * math.cos(midA),
            dir * math.sin(midA),
            0,
          )..normalize();
          _addQuadOriented(
            xform(ox0, oy0, z - hRib),
            xform(ox1, oy1, z - hRib),
            xform(ox1, oy1, z + hRib),
            xform(ox0, oy0, z + hRib),
            radialN,
            ao: aoMultiplier * (interiorOnly ? 0.84 : 0.96),
          );
          _addQuadOriented(
            xform(ix0, iy0, z + hRib),
            xform(ox0, oy0, z + hRib),
            xform(ox1, oy1, z + hRib),
            xform(ix1, iy1, z + hRib),
            nform(0, 0, 1),
            ao: aoMultiplier * 0.88,
          );
          _addQuadOriented(
            xform(ix1, iy1, z - hRib),
            xform(ox1, oy1, z - hRib),
            xform(ox0, oy0, z - hRib),
            xform(ix0, iy0, z - hRib),
            nform(0, 0, -1),
            ao: aoMultiplier * 0.88,
          );
        }
      }
    }
  }

  /// **Primitive 3 — Ribbed Dome with Drum & Crowning Lantern (`cúpula nervada`)**:
  ///
  /// Constructs a cylindrical or polygonal drum (`drumHeight`), a sculpted
  /// hemispherical/pointed dome (`domeRadius`, `domeHeight`), [ribCount]
  /// meridian structural ribs, and an optional top cupola lantern.
  /// Set [interiorOnly] `true` for a recessed interior rotunda ceiling.
  void addRibbedDome({
    required vm.Vector3 baseCenter,
    required double radius,
    required double domeHeight,
    double drumHeight = 0.0,
    int radialSegments = 20,
    int latitudeRings = 8,
    int ribCount = 12,
    double ribProtrusion = 0.14,
    bool interiorOnly = false,
    bool includeCupola = true,
    double aoMultiplier = 1.0,
  }) {
    if (radius <= 0.05 || domeHeight <= 0.05) return;
    final segs = math.max(8, radialSegments);
    final rings = math.max(4, latitudeRings);

    // Optional drum base.
    if (drumHeight > 0.02 && !interiorOnly) {
      addPrism(
        baseCenter: baseCenter,
        bottomRadius: radius * 1.03,
        topRadius: radius * 1.01,
        height: drumHeight,
        sides: segs,
        yawOffsetRadians: 0,
        aoMultiplier: aoMultiplier * 0.95,
        capTop: false,
      );
      // Drum cornice collar.
      addPrism(
        baseCenter: baseCenter + vm.Vector3(0, drumHeight - 0.16, 0),
        bottomRadius: radius * 1.06,
        topRadius: radius * 1.06,
        height: 0.18,
        sides: segs,
        yawOffsetRadians: 0,
        aoMultiplier: aoMultiplier,
      );
    }

    final springY = baseCenter.y + drumHeight;
    final normalSign = interiorOnly ? -1.0 : 1.0;

    // Dome shell via smooth latitude rings.
    for (var lat = 0; lat < rings; lat++) {
      final phi0 = (math.pi * 0.5) * (lat / rings);
      final phi1 = (math.pi * 0.5) * ((lat + 1) / rings);
      final r0 = radius * math.cos(phi0);
      final y0 = springY + domeHeight * math.sin(phi0);
      final r1 = radius * math.cos(phi1);
      final y1 = springY + domeHeight * math.sin(phi1);
      final midPhi = (phi0 + phi1) * 0.5;

      for (var s = 0; s < segs; s++) {
        final a0 = (2.0 * math.pi * s) / segs;
        final a1 = (2.0 * math.pi * (s + 1)) / segs;
        final midA = (a0 + a1) * 0.5;
        final p00 = vm.Vector3(
          baseCenter.x + r0 * math.cos(a0),
          y0,
          baseCenter.z + r0 * math.sin(a0),
        );
        final p10 = vm.Vector3(
          baseCenter.x + r0 * math.cos(a1),
          y0,
          baseCenter.z + r0 * math.sin(a1),
        );
        final p11 = vm.Vector3(
          baseCenter.x + r1 * math.cos(a1),
          y1,
          baseCenter.z + r1 * math.sin(a1),
        );
        final p01 = vm.Vector3(
          baseCenter.x + r1 * math.cos(a0),
          y1,
          baseCenter.z + r1 * math.sin(a0),
        );
        final n = vm.Vector3(
          normalSign * math.cos(midPhi) * math.cos(midA) / radius,
          normalSign * math.sin(midPhi) / domeHeight,
          normalSign * math.cos(midPhi) * math.sin(midA) / radius,
        )..normalize();

        final ringAo = aoMultiplier * (0.86 + 0.14 * (lat / rings));
        if (r1 > 1e-4) {
          _addQuadOriented(p00, p10, p11, p01, n, ao: ringAo);
        } else {
          _addTriOriented(p00, p10, p01, n, ao: ringAo);
        }
      }
    }

    // Meridian ribs running from drum collar to crown.
    if (ribCount > 0 && ribProtrusion > 0.01) {
      final halfAngular = math.min(0.08, (math.pi / ribCount) * 0.24);
      final dir = interiorOnly ? -1.0 : 1.0;
      for (var r = 0; r < ribCount; r++) {
        final theta = (2.0 * math.pi * r) / ribCount;
        final ta = theta - halfAngular;
        final tb = theta + halfAngular;
        for (var lat = 0; lat < rings - 1; lat++) {
          final phi0 = (math.pi * 0.5) * (lat / rings);
          final phi1 = (math.pi * 0.5) * ((lat + 1) / rings);
          final rr0 = (radius + dir * ribProtrusion) * math.cos(phi0);
          final yy0 = springY + (domeHeight + dir * ribProtrusion * 0.85) * math.sin(phi0);
          final rr1 = (radius + dir * ribProtrusion) * math.cos(phi1);
          final yy1 = springY + (domeHeight + dir * ribProtrusion * 0.85) * math.sin(phi1);
          final midPhi = (phi0 + phi1) * 0.5;
          final n = vm.Vector3(
            dir * math.cos(midPhi) * math.cos(theta),
            dir * math.sin(midPhi),
            dir * math.cos(midPhi) * math.sin(theta),
          )..normalize();
          _addQuadOriented(
            vm.Vector3(baseCenter.x + rr0 * math.cos(ta), yy0, baseCenter.z + rr0 * math.sin(ta)),
            vm.Vector3(baseCenter.x + rr0 * math.cos(tb), yy0, baseCenter.z + rr0 * math.sin(tb)),
            vm.Vector3(baseCenter.x + rr1 * math.cos(tb), yy1, baseCenter.z + rr1 * math.sin(tb)),
            vm.Vector3(baseCenter.x + rr1 * math.cos(ta), yy1, baseCenter.z + rr1 * math.sin(ta)),
            n,
            ao: aoMultiplier * 0.96,
          );
        }
      }
    }

    if (includeCupola && !interiorOnly) {
      final crownY = springY + domeHeight;
      final cupolaR = radius * 0.16;
      addPrism(
        baseCenter: vm.Vector3(baseCenter.x, crownY - 0.10, baseCenter.z),
        bottomRadius: cupolaR,
        topRadius: cupolaR * 0.92,
        height: radius * 0.18,
        sides: 8,
        aoMultiplier: aoMultiplier,
      );
      addPrism(
        baseCenter: vm.Vector3(
          baseCenter.x,
          crownY - 0.10 + radius * 0.18,
          baseCenter.z,
        ),
        bottomRadius: cupolaR * 1.12,
        topRadius: 0.0,
        height: radius * 0.20,
        sides: 8,
        aoMultiplier: aoMultiplier,
      );
    }
  }

  /// **Primitive 4 — Monumental Octagonal Spire / Minaret (`torre / minarete`)**:
  ///
  /// Builds the limestone structural body of a stepped octagonal minaret
  /// (plinth, chamfered shaft, flared corbel transition, cantilevered balcony),
  /// while optionally placing the recessed dark lantern in [lanternBuilder],
  /// the conical roof cap in [capBuilder], and the needle finial in
  /// [finialBuilder] — matching the multi-material craft of historic Moorish /
  /// Byzantine theaters & shrines.
  void addOctagonalSpire({
    required vm.Vector3 baseCenter,
    double shaftRadius = 0.62,
    double shaftHeight = 7.4,
    double lanternHeight = 1.15,
    double capHeight = 1.9,
    double finialHeight = 1.1,
    VrArchitectureMeshBuilder? lanternBuilder,
    VrArchitectureMeshBuilder? capBuilder,
    VrArchitectureMeshBuilder? finialBuilder,
  }) {
    final plinthH = shaftHeight * 0.18;
    // Square stone plinth base.
    addBox(
      center: baseCenter + vm.Vector3(0, plinthH * 0.5, 0),
      width: shaftRadius * 2.45,
      height: plinthH,
      depth: shaftRadius * 2.45,
    );
    // Chamfered plinth cap transition.
    addPrism(
      baseCenter: baseCenter + vm.Vector3(0, plinthH, 0),
      bottomRadius: shaftRadius * 1.38,
      topRadius: shaftRadius * 1.02,
      height: shaftRadius * 0.55,
      sides: 8,
    );
    // Tall slender octagonal shaft with subtle entasis taper.
    final shaftStartY = plinthH + shaftRadius * 0.55;
    final bodyH = math.max(0.8, shaftHeight - shaftStartY);
    addPrism(
      baseCenter: baseCenter + vm.Vector3(0, shaftStartY, 0),
      bottomRadius: shaftRadius,
      topRadius: shaftRadius * 0.86,
      height: bodyH,
      sides: 8,
    );
    // Flared corbel bracket (`sherefe` gallery under-flare).
    final corbelY = baseCenter.y + shaftHeight;
    final corbelH = shaftRadius * 0.65;
    addPrism(
      baseCenter: vm.Vector3(baseCenter.x, corbelY, baseCenter.z),
      bottomRadius: shaftRadius * 0.88,
      topRadius: shaftRadius * 1.36,
      height: corbelH,
      sides: 8,
      aoMultiplier: 0.88,
    );
    // Cantilevered balcony parapet collar.
    final balconyY = corbelY + corbelH;
    final balconyH = shaftRadius * 0.36;
    addPrism(
      baseCenter: vm.Vector3(baseCenter.x, balconyY, baseCenter.z),
      bottomRadius: shaftRadius * 1.38,
      topRadius: shaftRadius * 1.38,
      height: balconyH,
      sides: 8,
    );

    // Recessed dark octagonal lantern gallery.
    final lanternY = balconyY + balconyH;
    (lanternBuilder ?? this).addPrism(
      baseCenter: vm.Vector3(baseCenter.x, lanternY, baseCenter.z),
      bottomRadius: shaftRadius * 1.08,
      topRadius: shaftRadius * 1.04,
      height: lanternHeight,
      sides: 8,
      aoMultiplier: 0.78,
    );

    // Overhanging conical spire cap (sage/oxidized copper).
    final capY = lanternY + lanternHeight;
    final targetCap = capBuilder ?? this;
    targetCap.addPrism(
      baseCenter: vm.Vector3(baseCenter.x, capY, baseCenter.z),
      bottomRadius: shaftRadius * 1.56,
      topRadius: shaftRadius * 1.38,
      height: shaftRadius * 0.28,
      sides: 8,
    );
    targetCap.addPrism(
      baseCenter: vm.Vector3(
        baseCenter.x,
        capY + shaftRadius * 0.28,
        baseCenter.z,
      ),
      bottomRadius: shaftRadius * 1.38,
      topRadius: shaftRadius * 0.14,
      height: capHeight,
      sides: 8,
    );

    // Slender spire finial needle.
    final finialY = capY + shaftRadius * 0.28 + capHeight;
    (finialBuilder ?? this).addPrism(
      baseCenter: vm.Vector3(baseCenter.x, finialY, baseCenter.z),
      bottomRadius: shaftRadius * 0.14,
      topRadius: 0.0,
      height: finialHeight,
      sides: 6,
    );
  }

  /// **Primitive 5 — Recessed Architectural Window Bay (`ventana hundida`)**:
  ///
  /// Adds outer stone jamb frames, protruding stone sill (`alféizar`),
  /// darkened inner recess cheeks, optional central mullion (`parteluz`), and
  /// an inset dark/blue glass pane in [glassBuilder] so facades read with real
  /// depth and shadow instead of flat painted quads.
  void addRecessedWindowBay({
    required vm.Vector3 center,
    required double width,
    required double height,
    double frameThickness = 0.14,
    double recessDepth = 0.22,
    double yawRadians = 0.0,
    bool withMullion = false,
    bool archedHeader = false,
    VrArchitectureMeshBuilder? glassBuilder,
  }) {
    final cy = math.cos(yawRadians);
    final sy = math.sin(yawRadians);
    vm.Vector3 xform(double lx, double ly, double lz) =>
        center + _rotY(vm.Vector3(lx, ly, lz), cy, sy);

    final hw = width * 0.5;
    final hh = height * 0.5;
    final ft = math.min(frameThickness, math.min(width, height) * 0.25);

    // Left & right protruding jamb surrounds.
    addBox(
      center: xform(-hw - ft * 0.5, 0, recessDepth * 0.5),
      width: ft,
      height: height + ft,
      depth: recessDepth,
      yawRadians: yawRadians,
    );
    addBox(
      center: xform(hw + ft * 0.5, 0, recessDepth * 0.5),
      width: ft,
      height: height + ft,
      depth: recessDepth,
      yawRadians: yawRadians,
    );
    // Projecting stone sill (`alféizar`).
    addBox(
      center: xform(0, -hh - ft * 0.5, recessDepth * 0.62),
      width: width + ft * 2.5,
      height: ft * 1.1,
      depth: recessDepth * 1.28,
      yawRadians: yawRadians,
    );
    // Header lintel or stepped crown.
    addBox(
      center: xform(0, hh + ft * 0.5, recessDepth * 0.56),
      width: width + ft * (archedHeader ? 2.6 : 2.2),
      height: ft * (archedHeader ? 1.35 : 1.0),
      depth: recessDepth * 1.15,
      yawRadians: yawRadians,
    );
    if (withMullion) {
      addBox(
        center: xform(0, 0, recessDepth * 0.35),
        width: ft * 0.72,
        height: height,
        depth: recessDepth * 0.7,
        yawRadians: yawRadians,
        aoMultiplier: 0.85,
      );
    }

    // Inset recessed dark / blue-tinted glass backing pane.
    (glassBuilder ?? this).addBox(
      center: xform(0, 0, 0.04),
      width: width,
      height: height,
      depth: 0.08,
      yawRadians: yawRadians,
      aoMultiplier: 0.72,
    );
  }

  /// **Primitive 6a — Multi-Tier Stepped Cornice (`cornisa escalonada`)**:
  ///
  /// Adds [tiers] progressively overhanging horizontal cornice ledges along X.
  void addSteppedCornice({
    required vm.Vector3 center,
    required double width,
    required double depth,
    double totalHeight = 0.52,
    double stepOutset = 0.16,
    int tiers = 3,
    double yawRadians = 0.0,
  }) {
    final n = math.max(1, tiers);
    final tierH = totalHeight / n;
    for (var i = 0; i < n; i++) {
      final grow = i * stepOutset * 2.0;
      addBox(
        center:
            center +
            vm.Vector3(0, -totalHeight * 0.5 + tierH * (i + 0.5), 0),
        width: width + grow,
        height: tierH,
        depth: depth + grow,
        yawRadians: yawRadians,
        aoMultiplier: 0.88 + 0.12 * (i / math.max(1, n - 1)),
      );
    }
  }

  /// **Primitive 6b — Pitched Sloped Canopy (`tejadillo inclinado terracota`)**:
  ///
  /// Projects outward along `+Z` (rotated by [yawRadians]) from the wall line
  /// at `z = 0` (`backHeight`) sloping down to `z = projection` (`frontEdgeHeight`).
  void addSlopedCanopy({
    required vm.Vector3 backCenter,
    required double width,
    required double projection,
    required double backHeight,
    double frontEdgeHeight = 0.14,
    double yawRadians = 0.0,
    double aoMultiplier = 1.0,
  }) {
    final hw = width * 0.5;
    if (hw <= 0.02 || projection <= 0.02 || backHeight <= 0.02) return;
    final cy = math.cos(yawRadians);
    final sy = math.sin(yawRadians);
    vm.Vector3 xform(double lx, double ly, double lz) =>
        backCenter + _rotY(vm.Vector3(lx, ly, lz), cy, sy);
    vm.Vector3 nform(double nx, double ny, double nz) =>
        _rotY(vm.Vector3(nx, ny, nz), cy, sy);

    final bbl = xform(-hw, 0, 0);
    final bbr = xform(hw, 0, 0);
    final btl = xform(-hw, backHeight, 0);
    final btr = xform(hw, backHeight, 0);
    final fbl = xform(-hw, 0, projection);
    final fbr = xform(hw, 0, projection);
    final ftl = xform(-hw, frontEdgeHeight, projection);
    final ftr = xform(hw, frontEdgeHeight, projection);

    final slopeDy = backHeight - frontEdgeHeight;
    final slopeN = nform(0, projection, slopeDy)..normalize();
    // Sloped top roof plane
    _addQuadOriented(ftl, ftr, btr, btl, slopeN, ao: aoMultiplier);
    // Front fascia
    _addQuadOriented(fbl, fbr, ftr, ftl, nform(0, 0, 1), ao: aoMultiplier * 0.94);
    // Underside soffit (shaded AO)
    _addQuadOriented(bbl, bbr, fbr, fbl, nform(0, -1, 0), ao: aoMultiplier * 0.74);
    // Left & right triangular/trapezoidal end cheeks
    _addQuadOriented(bbl, fbl, ftl, btl, nform(-1, 0, 0), ao: aoMultiplier * 0.90);
    _addQuadOriented(fbr, bbr, btr, ftr, nform(1, 0, 0), ao: aoMultiplier * 0.90);
  }

  /// Finalizes all accumulated architectural geometry into a single GPU-ready
  /// [VrArchitectureMeshData] with orthonormal glTF 2.0 tangents.
  VrArchitectureMeshData build() {
    final pos = Float32List.fromList(_positions);
    final nrm = Float32List.fromList(_normals);
    final uv = Float32List.fromList(_uvs);
    final col = Float32List.fromList(_colors);
    final idx = List<int>.from(_indices, growable: false);
    final tan = idx.isEmpty
        ? Float32List(0)
        : VrMeshTangents.compute(
            positions: pos,
            normals: nrm,
            texCoords: uv,
            indices: idx,
          );
    return VrArchitectureMeshData(
      positions: pos,
      normals: nrm,
      texCoords: uv,
      colors: col,
      tangents: tan,
      indices: idx,
      boundsMin: _positions.isEmpty
          ? vm.Vector3.zero()
          : vm.Vector3(_minX, _minY, _minZ),
      boundsMax: _positions.isEmpty
          ? vm.Vector3.zero()
          : vm.Vector3(_maxX, _maxY, _maxZ),
    );
  }
}

/// CityEngine-CGA-inspired procedural facade bay grammar operating directly on
/// [VrArchitectureMeshBuilder] instances.
abstract final class VrFacadeGrammar {
  /// Subdivides [spanWidth] into [bayCount] evenly spaced recessed windows with
  /// optional vertical separating pilasters.
  static void addWindowTier({
    required VrArchitectureMeshBuilder stone,
    required VrArchitectureMeshBuilder glass,
    required vm.Vector3 center,
    required double spanWidth,
    required int bayCount,
    required double windowWidth,
    required double windowHeight,
    double yawRadians = 0.0,
    double recessDepth = 0.20,
    bool withMullions = false,
    bool archedHeaders = false,
    bool addPilasters = false,
    double pilasterHeight = 0.0,
  }) {
    if (bayCount <= 0 || spanWidth <= 0.2) return;
    final cy = math.cos(yawRadians);
    final sy = math.sin(yawRadians);
    final step = spanWidth / bayCount;
    for (var i = 0; i < bayCount; i++) {
      final lx = -spanWidth * 0.5 + step * (i + 0.5);
      final worldPos =
          center +
          vm.Vector3(lx * cy, 0, -lx * sy);
      stone.addRecessedWindowBay(
        center: worldPos,
        width: math.min(windowWidth, step * 0.66),
        height: windowHeight,
        recessDepth: recessDepth,
        yawRadians: yawRadians,
        withMullion: withMullions,
        archedHeader: archedHeaders,
        glassBuilder: glass,
      );
    }
    if (addPilasters && pilasterHeight > 0.1) {
      for (var i = 0; i <= bayCount; i++) {
        final lx = -spanWidth * 0.5 + step * i;
        final worldPos =
            center +
            vm.Vector3(lx * cy, 0, -lx * sy);
        stone.addBox(
          center: worldPos,
          width: 0.26,
          height: pilasterHeight,
          depth: 0.26,
          yawRadians: yawRadians,
        );
      }
    }
  }

  /// Subdivides [spanWidth] into [bayCount] true 3D semicircular arches.
  static void addArcadeRow({
    required VrArchitectureMeshBuilder stone,
    required vm.Vector3 baseCenter,
    required double spanWidth,
    required double wallHeight,
    required double wallThickness,
    required int bayCount,
    required double archSpringHeight,
    double yawRadians = 0.0,
    double archivoltOutset = 0.10,
    int archSegments = 10,
  }) {
    if (bayCount <= 0 || spanWidth <= 0.4) return;
    final cy = math.cos(yawRadians);
    final sy = math.sin(yawRadians);
    final bayW = spanWidth / bayCount;
    final archW = bayW * 0.68;
    for (var i = 0; i < bayCount; i++) {
      final lx = -spanWidth * 0.5 + bayW * (i + 0.5);
      final pos = baseCenter + vm.Vector3(lx * cy, 0, -lx * sy);
      stone.addArchedWall(
        baseCenter: pos,
        width: bayW,
        height: wallHeight,
        thickness: wallThickness,
        archWidth: archW,
        archSpringHeight: archSpringHeight,
        archSegments: archSegments,
        yawRadians: yawRadians,
        archivoltOutset: archivoltOutset,
      );
    }
  }
}

/// Multi-material architectural batch ready to mount into any `flutter_scene`
/// [Scene] in `~6` GPU draw calls (maintaining `90–120 FPS` in stereo VR).
final class VrMonumentBatchSpec {
  const VrMonumentBatchSpec({
    required this.name,
    required this.meshData,
    required this.baseColor,
    required this.roughness,
    required this.metallic,
    this.emissiveColor,
  });

  final String name;
  final VrArchitectureMeshData meshData;
  final vm.Vector4 baseColor;
  final double roughness;
  final double metallic;
  final vm.Vector4? emissiveColor;

  PhysicallyBasedMaterial createMaterial() {
    final mat = PhysicallyBasedMaterial()
      ..baseColorFactor = baseColor
      ..roughnessFactor = roughness
      ..metallicFactor = metallic
      ..vertexColorWeight = 1.0;
    if (emissiveColor != null) {
      mat.emissiveFactor = emissiveColor!;
    }
    return mat;
  }
}

/// Complete procedural architectural monument packaged as a minimal set of
/// material-batched meshes.
final class VrMonumentBlueprint {
  const VrMonumentBlueprint({
    required this.id,
    required this.batches,
    required this.boundsMin,
    required this.boundsMax,
  });

  final String id;
  final List<VrMonumentBatchSpec> batches;
  final vm.Vector3 boundsMin;
  final vm.Vector3 boundsMax;

  int get drawCallCount => batches.length;
  int get totalVertices =>
      batches.fold<int>(0, (sum, b) => sum + b.meshData.vertexCount);
  int get totalTriangles =>
      batches.fold<int>(0, (sum, b) => sum + b.meshData.triangleCount);

  /// Instantiates this blueprint into a `flutter_scene` [Node] hierarchy with
  /// static directional shadows enabled and zero raycast overhead.
  Node mountToNode({
    String? name,
    vm.Matrix4? transform,
    bool shadowStatic = true,
    bool raycastable = false,
  }) {
    final root = Node(name: name ?? id);
    if (transform != null) {
      root.localTransform = transform;
    }
    for (final batch in batches) {
      if (batch.meshData.isEmpty) continue;
      final material = batch.createMaterial();
      final lower = batch.name.toLowerCase();
      if (lower.contains('glass')) {
        VrPbrDefinitions.ensureFeatures(material, const {
          PhysicallyBasedFeature.clearcoat,
        });
        material
          ..clearcoat = 0.72
          ..clearcoatRoughness = 0.08;
      } else if (lower.contains('velvet') ||
          lower.contains('curtain') ||
          lower.contains('fabric')) {
        VrPbrDefinitions.ensureFeatures(material, const {
          PhysicallyBasedFeature.sheen,
        });
        material
          ..sheenColor = vm.Vector4(
            (batch.baseColor.r * 1.15).clamp(0.0, 1.0),
            (batch.baseColor.g * 1.15).clamp(0.0, 1.0),
            (batch.baseColor.b * 1.15).clamp(0.0, 1.0),
            1.0,
          )
          ..sheenRoughness = 0.62;
      }
      final node = Node(
        name: '${id}_${batch.name}',
        mesh: Mesh(batch.meshData.toMeshGeometry(), material),
      )
        ..shadowStatic = shadowStatic
        ..raycastable = raycastable;
      root.add(node);
      if (Scene.isReadyToRender && !lower.contains('glass')) {
        final surface = _surfaceForMonumentBatch(lower, batch.metallic);
        if (surface != null) {
          unawaited(
            PbrTextureLibrary.apply(
              material,
              PbrTextureRequest(surface, seed: batch.name.hashCode.abs() % 97 + 1),
              isCurrent: () => node.parent != null,
              tint: batch.baseColor,
              normalScale: lower.contains('terracotta') || lower.contains('brick')
                  ? 0.78
                  : 0.58,
              roughnessFactor: batch.roughness.clamp(0.2, 1.0),
              metallicFactor: batch.metallic,
            ),
          );
        }
      }
    }
    return root;
  }

  static PbrSurface? _surfaceForMonumentBatch(String lower, double metallic) {
    if (lower.contains('copper') ||
        lower.contains('bronze') ||
        lower.contains('gold') ||
        lower.contains('brass') ||
        lower.contains('metal') ||
        metallic >= 0.45) {
      return PbrSurface.metalPlates;
    }
    if (lower.contains('terracotta') || lower.contains('brick')) {
      return PbrSurface.bricks;
    }
    if (lower.contains('wood') || lower.contains('oak') || lower.contains('stage')) {
      return PbrSurface.planks;
    }
    if (lower.contains('velvet') || lower.contains('curtain') || lower.contains('fabric')) {
      return PbrSurface.fabric;
    }
    if (lower.contains('slate') || lower.contains('stone') || lower.contains('floor')) {
      return PbrSurface.flagstones;
    }
    if (lower.contains('marble')) {
      return PbrSurface.marble;
    }
    return PbrSurface.plaster;
  }
}

/// Signature architectural monuments built purely from [VrArchitectureMeshBuilder]
/// & [VrFacadeGrammar].
abstract final class VrMonumentBuilder {
  /// Builds the **Grand Byzantine-Moorish Monumental Theater** (inspired by
  /// historic Shrine Auditorium / domed civic theaters) in just **6 material
  /// batches**:
  /// 1. Ivory Limestone (`limestone`): stage fly-tower with pilasters, side
  ///    wings, grand front pavilion, 3 arched gable facades with stepped
  ///    archivolts, 4 octagonal minaret shafts & grand entry steps.
  /// 2. Oxidized Copper / Sage Patina (`copper_dome`): vaulted auditorium
  ///    barrel roof, central ribbed dome + clerestory drum, stage skylight
  ///    monitor, and 4 conical minaret spires.
  /// 3. Terracotta (`terracotta`): pitched perimeter canopies, corner eaves,
  ///    and decorative arched frieze moldings.
  /// 4. Dark Slate (`slate`): recessed minaret lantern galleries, main portal
  ///    doors, and shadow reveals.
  /// 5. Cerulean Transom Glass (`blue_glass`): signature arched blue entrance
  ///    transom and clerestory window panes.
  /// 6. Warm Bronze (`bronze`): slender minaret finials and central dome crown.
  ///
  /// Default footprint: ~`18 m × 30 m`, height `~16.5 m` (centered at origin
  /// with front grand facade facing `+Z`).
  static VrMonumentBlueprint buildGrandByzantineTheater({
    String id = 'grand_byzantine_theater',
    double scale = 1.0,
  }) {
    final s = scale.clamp(0.25, 4.0);
    final limestone = VrArchitectureMeshBuilder(
      uvTileMeters: 2.4 * s,
      groundAoHeight: 1.4 * s,
      groundAoStrength: 0.24,
      soffitAoStrength: 0.22,
    );
    final copper = VrArchitectureMeshBuilder(
      uvTileMeters: 3.0 * s,
      groundAoHeight: 0.6 * s,
      groundAoStrength: 0.14,
      soffitAoStrength: 0.18,
    );
    final terracotta = VrArchitectureMeshBuilder(
      uvTileMeters: 1.6 * s,
      groundAoHeight: 0.5 * s,
      groundAoStrength: 0.18,
      soffitAoStrength: 0.26,
    );
    final slate = VrArchitectureMeshBuilder(
      uvTileMeters: 1.5 * s,
      groundAoHeight: 0.6 * s,
      groundAoStrength: 0.22,
      soffitAoStrength: 0.18,
    );
    final blueGlass = VrArchitectureMeshBuilder(
      uvTileMeters: 1.0 * s,
      groundAoHeight: 0.3 * s,
      groundAoStrength: 0.10,
      soffitAoStrength: 0.10,
    );
    final bronze = VrArchitectureMeshBuilder(
      uvTileMeters: 1.0 * s,
      groundAoHeight: 0.2 * s,
      groundAoStrength: 0.12,
      soffitAoStrength: 0.14,
    );

    // 1. Stone monumental plinth & front ceremonial steps
    limestone.addBox(
      center: vm.Vector3(0, 0.22 * s, 0),
      width: 20.6 * s,
      height: 0.44 * s,
      depth: 32.0 * s,
      omitBottom: true,
    );
    for (var step = 0; step < 4; step++) {
      final frac = step / 4.0;
      limestone.addBox(
        center: vm.Vector3(0, (0.44 + step * 0.12) * s, (13.4 + (3 - step) * 0.40) * s),
        width: (5.8 + (3 - step) * 0.36) * s,
        height: 0.12 * s,
        depth: 0.46 * s,
      );
      if (frac > 10) break;
    }

    // 2. Rear Stage Fly-Tower (`caja escénica` at -Z) with vertical pilasters & roof monitor
    limestone.addBox(
      center: vm.Vector3(0, 7.0 * s, -10.4 * s),
      width: 15.8 * s,
      height: 13.2 * s,
      depth: 6.4 * s,
    );
    limestone.addSteppedCornice(
      center: vm.Vector3(0, 13.7 * s, -10.4 * s),
      width: 16.0 * s,
      depth: 6.6 * s,
      totalHeight: 0.56 * s,
      stepOutset: 0.16 * s,
    );
    // Vertical buttress pilasters across stage tower flanks & back
    for (var i = -3; i <= 3; i++) {
      limestone.addBox(
        center: vm.Vector3(i * 2.2 * s, 6.9 * s, -7.12 * s),
        width: 0.34 * s,
        height: 12.6 * s,
        depth: 0.28 * s,
      );
    }
    // Fly-tower roof skylight monitor (oxidized copper)
    copper.addBox(
      center: vm.Vector3(0, 14.35 * s, -10.4 * s),
      width: 4.8 * s,
      height: 0.90 * s,
      depth: 2.8 * s,
    );
    copper.addPrism(
      baseCenter: vm.Vector3(0, 14.80 * s, -10.4 * s),
      bottomRadius: 2.9 * s,
      topRadius: 1.5 * s,
      height: 0.65 * s,
      sides: 4,
      yawOffsetRadians: math.pi / 4,
    );
    // Stage tower side utility wing (-X) & recessed service windows
    limestone.addBox(
      center: vm.Vector3(-8.4 * s, 4.1 * s, -5.8 * s),
      width: 2.6 * s,
      height: 7.4 * s,
      depth: 4.6 * s,
    );
    VrFacadeGrammar.addWindowTier(
      stone: limestone,
      glass: slate,
      center: vm.Vector3(-7.95 * s, 4.2 * s, -10.4 * s),
      spanWidth: 4.4 * s,
      bayCount: 2,
      windowWidth: 0.72 * s,
      windowHeight: 1.35 * s,
      yawRadians: -math.pi * 0.5,
      recessDepth: 0.18 * s,
    );

    // 3. Main Auditorium Hall & Sweeping Barrel Vault (`bóveda de cañón`)
    limestone.addBox(
      center: vm.Vector3(0, 4.4 * s, -2.0 * s),
      width: 14.4 * s,
      height: 8.0 * s,
      depth: 10.6 * s,
    );
    copper.addBarrelVault(
      springBaseCenter: vm.Vector3(0, 8.35 * s, -2.0 * s),
      spanWidth: 14.2 * s,
      riseHeight: 3.4 * s,
      length: 10.8 * s,
      arcSegments: 16,
      ribCount: 5,
      ribDepth: 0.16 * s,
      ribWidth: 0.30 * s,
    );

    // 4. Front Monumental Domed Pavilion (`z ∈ [3.2 .. 13.0]`)
    limestone.addBox(
      center: vm.Vector3(0, 4.3 * s, 8.0 * s),
      width: 13.8 * s,
      height: 7.8 * s,
      depth: 9.6 * s,
    );
    limestone.addSteppedCornice(
      center: vm.Vector3(0, 8.25 * s, 8.0 * s),
      width: 14.0 * s,
      depth: 9.8 * s,
      totalHeight: 0.44 * s,
      stepOutset: 0.14 * s,
    );

    // Grand Front Arched Gable Facade (+Z), Left (-X), and Right (+X) Arched Gables
    limestone.addArchedWall(
      baseCenter: vm.Vector3(0, 6.2 * s, 12.6 * s),
      width: 9.6 * s,
      height: 4.9 * s,
      thickness: 0.72 * s,
      archWidth: 6.4 * s,
      archSpringHeight: 0.8 * s,
      archSegments: 14,
      archivoltOutset: 0.18 * s,
      archivoltBandWidth: 0.42 * s,
    );
    // Decorative terracotta archivolt collar on front gable
    terracotta.addBarrelVault(
      springBaseCenter: vm.Vector3(0, 7.0 * s, 12.92 * s),
      spanWidth: 7.3 * s,
      riseHeight: 3.65 * s,
      length: 0.32 * s,
      arcSegments: 14,
      ribCount: 0,
      capEnds: false,
    );
    // Recessed arched clerestory lancet windows inside the front arch tympanum
    VrFacadeGrammar.addWindowTier(
      stone: limestone,
      glass: slate,
      center: vm.Vector3(0, 8.55 * s, 12.22 * s),
      spanWidth: 5.2 * s,
      bayCount: 5,
      windowWidth: 0.56 * s,
      windowHeight: 2.0 * s,
      recessDepth: 0.24 * s,
      archedHeaders: true,
    );

    // Side grand arched gables (-X and +X)
    for (final side in [-1.0, 1.0]) {
      final yaw = side < 0 ? -math.pi * 0.5 : math.pi * 0.5;
      limestone.addArchedWall(
        baseCenter: vm.Vector3(side * 6.85 * s, 6.0 * s, 8.0 * s),
        width: 8.6 * s,
        height: 4.5 * s,
        thickness: 0.64 * s,
        archWidth: 5.6 * s,
        archSpringHeight: 0.7 * s,
        archSegments: 12,
        yawRadians: yaw,
        archivoltOutset: 0.14 * s,
        archivoltBandWidth: 0.36 * s,
      );
      VrFacadeGrammar.addWindowTier(
        stone: limestone,
        glass: slate,
        center: vm.Vector3(side * 6.52 * s, 8.1 * s, 8.0 * s),
        spanWidth: 4.6 * s,
        bayCount: 5,
        windowWidth: 0.50 * s,
        windowHeight: 1.75 * s,
        yawRadians: yaw,
        recessDepth: 0.20 * s,
      );
      // Lower & middle recessed window rows along the pavilion sides
      VrFacadeGrammar.addWindowTier(
        stone: limestone,
        glass: slate,
        center: vm.Vector3(side * 6.92 * s, 5.1 * s, 8.0 * s),
        spanWidth: 7.4 * s,
        bayCount: 6,
        windowWidth: 0.62 * s,
        windowHeight: 1.25 * s,
        yawRadians: yaw,
        recessDepth: 0.18 * s,
      );
      VrFacadeGrammar.addWindowTier(
        stone: limestone,
        glass: slate,
        center: vm.Vector3(side * 6.92 * s, 2.3 * s, 8.0 * s),
        spanWidth: 7.4 * s,
        bayCount: 5,
        windowWidth: 0.74 * s,
        windowHeight: 1.55 * s,
        yawRadians: yaw,
        recessDepth: 0.20 * s,
      );
      // Terracotta pitched perimeter canopy (`tejadillo`) along each side
      terracotta.addSlopedCanopy(
        backCenter: vm.Vector3(side * 6.9 * s, 3.65 * s, 8.0 * s),
        width: 9.2 * s,
        projection: 1.15 * s,
        backHeight: 0.62 * s,
        frontEdgeHeight: 0.16 * s,
        yawRadians: yaw,
      );
    }

    // 5. Grand Front Entrance Portal (+Z) with Cerulean Blue Arched Transom
    limestone.addBox(
      center: vm.Vector3(0, 3.35 * s, 13.05 * s),
      width: 5.2 * s,
      height: 5.9 * s,
      depth: 0.85 * s,
    );
    terracotta.addSlopedCanopy(
      backCenter: vm.Vector3(0, 6.25 * s, 12.95 * s),
      width: 5.6 * s,
      projection: 1.35 * s,
      backHeight: 0.72 * s,
      frontEdgeHeight: 0.18 * s,
    );
    // Flanking front lower canopies
    for (final side in [-1.0, 1.0]) {
      terracotta.addSlopedCanopy(
        backCenter: vm.Vector3(side * 4.8 * s, 3.65 * s, 12.8 * s),
        width: 4.4 * s,
        projection: 1.10 * s,
        backHeight: 0.58 * s,
        frontEdgeHeight: 0.16 * s,
      );
      VrFacadeGrammar.addWindowTier(
        stone: limestone,
        glass: slate,
        center: vm.Vector3(side * 4.8 * s, 2.1 * s, 12.82 * s),
        spanWidth: 3.4 * s,
        bayCount: 2,
        windowWidth: 0.78 * s,
        windowHeight: 1.95 * s,
        recessDepth: 0.22 * s,
      );
    }
    // Iconic arched cerulean-blue transom window + dark recessed grand portal door
    limestone.addRecessedWindowBay(
      center: vm.Vector3(0, 4.35 * s, 13.45 * s),
      width: 2.3 * s,
      height: 1.65 * s,
      frameThickness: 0.16 * s,
      recessDepth: 0.24 * s,
      withMullion: true,
      archedHeader: true,
      glassBuilder: blueGlass,
    );
    limestone.addRecessedWindowBay(
      center: vm.Vector3(0, 1.95 * s, 13.45 * s),
      width: 2.5 * s,
      height: 2.95 * s,
      frameThickness: 0.18 * s,
      recessDepth: 0.28 * s,
      glassBuilder: slate,
    );

    // 6. Central Ribbed Dome (`cúpula nervada`) + Clerestory Drum over Pavilion
    copper.addRibbedDome(
      baseCenter: vm.Vector3(0, 8.45 * s, 8.0 * s),
      radius: 4.8 * s,
      domeHeight: 4.35 * s,
      drumHeight: 1.35 * s,
      radialSegments: 24,
      latitudeRings: 9,
      ribCount: 16,
      ribProtrusion: 0.14 * s,
      includeCupola: true,
    );
    // Clerestory recessed windows around dome drum
    for (var i = 0; i < 12; i++) {
      final a = (2.0 * math.pi * i) / 12.0;
      final r = 4.92 * s;
      slate.addBox(
        center: vm.Vector3(
          r * math.cos(a),
          9.12 * s,
          8.0 * s + r * math.sin(a),
        ),
        width: 0.42 * s,
        height: 0.78 * s,
        depth: 0.14 * s,
        yawRadians: math.pi * 0.5 - a,
      );
    }
    // Central dome crowning bronze finial
    bronze.addPrism(
      baseCenter: vm.Vector3(0, 15.8 * s, 8.0 * s),
      bottomRadius: 0.12 * s,
      topRadius: 0.0,
      height: 1.35 * s,
      sides: 6,
    );

    // 7. Four Corner Monumental Octagonal Minarets / Spires
    for (final (mx, mz) in [
      (-6.8 * s, 12.4 * s),
      (6.8 * s, 12.4 * s),
      (-6.8 * s, 3.6 * s),
      (6.8 * s, 3.6 * s),
    ]) {
      limestone.addOctagonalSpire(
        baseCenter: vm.Vector3(mx, 0.44 * s, mz),
        shaftRadius: 0.70 * s,
        shaftHeight: 11.4 * s,
        lanternHeight: 1.35 * s,
        capHeight: 2.15 * s,
        finialHeight: 1.25 * s,
        lanternBuilder: slate,
        capBuilder: copper,
        finialBuilder: bronze,
      );
    }

    final batches = <VrMonumentBatchSpec>[
      VrMonumentBatchSpec(
        name: 'limestone',
        meshData: limestone.build(),
        baseColor: vm.Vector4(0.86, 0.79, 0.67, 1.0), // Warm sunlit ivory limestone
        roughness: 0.86,
        metallic: 0.02,
      ),
      VrMonumentBatchSpec(
        name: 'copper_dome',
        meshData: copper.build(),
        baseColor: vm.Vector4(0.68, 0.79, 0.76, 1.0), // Oxidized copper / sage patina
        roughness: 0.54,
        metallic: 0.16,
      ),
      VrMonumentBatchSpec(
        name: 'terracotta',
        meshData: terracotta.build(),
        baseColor: vm.Vector4(0.80, 0.52, 0.44, 1.0), // Warm architectural terracotta
        roughness: 0.82,
        metallic: 0.02,
      ),
      VrMonumentBatchSpec(
        name: 'slate',
        meshData: slate.build(),
        baseColor: vm.Vector4(0.24, 0.27, 0.32, 1.0), // Recessed lantern & portal slate
        roughness: 0.76,
        metallic: 0.08,
      ),
      VrMonumentBatchSpec(
        name: 'blue_glass',
        meshData: blueGlass.build(),
        baseColor: vm.Vector4(0.28, 0.58, 0.86, 1.0), // Cerulean Moorish arched transom
        roughness: 0.18,
        metallic: 0.12,
        emissiveColor: vm.Vector4(0.05, 0.14, 0.24, 1.0),
      ),
      VrMonumentBatchSpec(
        name: 'bronze',
        meshData: bronze.build(),
        baseColor: vm.Vector4(0.76, 0.66, 0.46, 1.0), // Warm architectural bronze
        roughness: 0.36,
        metallic: 0.78,
      ),
    ];

    var bMin = vm.Vector3(double.infinity, double.infinity, double.infinity);
    var bMax = vm.Vector3(
      double.negativeInfinity,
      double.negativeInfinity,
      double.negativeInfinity,
    );
    for (final b in batches) {
      if (b.meshData.isEmpty) continue;
      bMin = vm.Vector3(
        math.min(bMin.x, b.meshData.boundsMin.x),
        math.min(bMin.y, b.meshData.boundsMin.y),
        math.min(bMin.z, b.meshData.boundsMin.z),
      );
      bMax = vm.Vector3(
        math.max(bMax.x, b.meshData.boundsMax.x),
        math.max(bMax.y, b.meshData.boundsMax.y),
        math.max(bMax.z, b.meshData.boundsMax.z),
      );
    }
    return VrMonumentBlueprint(
      id: id,
      batches: batches,
      boundsMin: bMin,
      boundsMax: bMax,
    );
  }

  /// Builds a **Neo-Byzantine Grand Theater Interior Shell** tailored for
  /// VR Cinema (`14.4 m × 20.8 m`, screen at `z = -10.5`):
  /// - Darkened vaulted barrel ceiling (`bóveda de cañón`) with raised ribs
  /// - Central overhead ribbed rotunda dome (`cúpula nervada`)
  /// - Side arched box colonnades (`palcos con arcos`) & stepped cornices
  /// - Sculpted Moorish-Byzantine proscenium arch framing the cinema screen
  /// - Subtle warm gold cove uplight accents (preserving deep movie contrast)
  static VrMonumentBlueprint buildGrandTheaterCinemaInterior({
    String id = 'grand_theater_cinema_interior',
  }) {
    final plaster = VrArchitectureMeshBuilder(
      uvTileMeters: 2.2,
      groundAoHeight: 1.0,
      groundAoStrength: 0.26,
      soffitAoStrength: 0.16,
    );
    final vaultCopper = VrArchitectureMeshBuilder(
      uvTileMeters: 2.8,
      groundAoHeight: 0.4,
      groundAoStrength: 0.12,
      soffitAoStrength: 0.10,
    );
    final warmTrim = VrArchitectureMeshBuilder(
      uvTileMeters: 1.6,
      groundAoHeight: 0.6,
      groundAoStrength: 0.20,
      soffitAoStrength: 0.18,
    );
    final coveGlow = VrArchitectureMeshBuilder(
      uvTileMeters: 1.0,
      groundAoHeight: 0.2,
      groundAoStrength: 0.0,
      soffitAoStrength: 0.0,
    );

    // 1. Vaulted interior barrel ceiling spanning the auditorium (y=6.6 -> 9.6)
    vaultCopper.addBarrelVault(
      springBaseCenter: vm.Vector3(0, 6.65, -0.8),
      spanWidth: 14.3,
      riseHeight: 2.95,
      length: 20.6,
      arcSegments: 16,
      ribCount: 6,
      ribDepth: 0.20,
      ribWidth: 0.34,
      interiorOnly: true,
    );

    // 2. Central interior ribbed rotunda dome recessed above the seating bay
    vaultCopper.addRibbedDome(
      baseCenter: vm.Vector3(0, 7.65, 1.4),
      radius: 4.4,
      domeHeight: 2.75,
      radialSegments: 20,
      latitudeRings: 7,
      ribCount: 12,
      ribProtrusion: 0.14,
      interiorOnly: true,
      includeCupola: false,
    );

    // 3. Side arched box-loge colonnades along left (-X) and right (+X) walls
    for (final side in [-1.0, 1.0]) {
      final yaw = side < 0 ? math.pi * 0.5 : -math.pi * 0.5;
      VrFacadeGrammar.addArcadeRow(
        stone: plaster,
        baseCenter: vm.Vector3(side * 6.95, 2.6, -0.8),
        spanWidth: 18.0,
        wallHeight: 3.9,
        wallThickness: 0.44,
        bayCount: 5,
        archSpringHeight: 2.05,
        yawRadians: yaw,
        archivoltOutset: 0.12,
        archSegments: 10,
      );
      // Continuous stepped cornice cornice ledge along upper gallery
      warmTrim.addSteppedCornice(
        center: vm.Vector3(side * 6.82, 6.55, -0.8),
        width: 0.55,
        depth: 20.2,
        totalHeight: 0.42,
        stepOutset: 0.09,
      );
      // Warm theatrical balcony parapet molding
      warmTrim.addBox(
        center: vm.Vector3(side * 6.72, 2.55, -0.8),
        width: 0.42,
        height: 0.30,
        depth: 19.6,
      );
      // Subtle dim gold cove light strip tucked along upper cornice
      coveGlow.addBox(
        center: vm.Vector3(side * 6.66, 6.74, -0.8),
        width: 0.08,
        height: 0.07,
        depth: 18.4,
      );
    }

    // 4. Sculpted Grand Proscenium Arch framing the cinema screen at z = -10.85
    plaster.addArchedWall(
      baseCenter: vm.Vector3(0, 0.0, -10.85),
      width: 14.4,
      height: 9.2,
      thickness: 0.48,
      archWidth: 10.6,
      archSpringHeight: 4.1,
      archSegments: 16,
      archivoltOutset: 0.18,
      archivoltBandWidth: 0.36,
    );
    // Flanking decorative bronze pilasters framing the screen
    for (final side in [-1.0, 1.0]) {
      warmTrim.addPrism(
        baseCenter: vm.Vector3(side * 5.65, 0.0, -10.55),
        bottomRadius: 0.36,
        topRadius: 0.32,
        height: 6.4,
        sides: 8,
      );
      warmTrim.addSteppedCornice(
        center: vm.Vector3(side * 5.65, 6.50, -10.55),
        width: 0.92,
        depth: 0.92,
        totalHeight: 0.32,
        stepOutset: 0.08,
      );
    }

    final batches = <VrMonumentBatchSpec>[
      VrMonumentBatchSpec(
        name: 'auditorium_plaster',
        meshData: plaster.build(),
        // Low-albedo warm charcoal-sandstone so cinema screen contrast stays rich
        baseColor: vm.Vector4(0.11, 0.10, 0.12, 1.0),
        roughness: 0.88,
        metallic: 0.02,
      ),
      VrMonumentBatchSpec(
        name: 'vault_dome',
        meshData: vaultCopper.build(),
        // Deep oxidized twilight teal-slate vault overhead
        baseColor: vm.Vector4(0.06, 0.09, 0.11, 1.0),
        roughness: 0.64,
        metallic: 0.14,
      ),
      VrMonumentBatchSpec(
        name: 'warm_trim',
        meshData: warmTrim.build(),
        // Muted burnished bronze-terracotta cornice & proscenium columns
        baseColor: vm.Vector4(0.18, 0.12, 0.08, 1.0),
        roughness: 0.52,
        metallic: 0.32,
      ),
      VrMonumentBatchSpec(
        name: 'cove_glow',
        meshData: coveGlow.build(),
        baseColor: vm.Vector4(0.28, 0.18, 0.08, 1.0),
        roughness: 0.70,
        metallic: 0.0,
        emissiveColor: vm.Vector4(0.32, 0.18, 0.055, 1.0),
      ),
    ];

    var bMin = vm.Vector3(double.infinity, double.infinity, double.infinity);
    var bMax = vm.Vector3(
      double.negativeInfinity,
      double.negativeInfinity,
      double.negativeInfinity,
    );
    for (final b in batches) {
      if (b.meshData.isEmpty) continue;
      bMin = vm.Vector3(
        math.min(bMin.x, b.meshData.boundsMin.x),
        math.min(bMin.y, b.meshData.boundsMin.y),
        math.min(bMin.z, b.meshData.boundsMin.z),
      );
      bMax = vm.Vector3(
        math.max(bMax.x, b.meshData.boundsMax.x),
        math.max(bMax.y, b.meshData.boundsMax.y),
        math.max(bMax.z, b.meshData.boundsMax.z),
      );
    }
    return VrMonumentBlueprint(
      id: id,
      batches: batches,
      boundsMin: bMin,
      boundsMax: bMax,
    );
  }
}
