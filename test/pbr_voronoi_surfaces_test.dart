import 'package:flutter_test/flutter_test.dart';
import 'package:vrlizate_scene/src/pbr_texture_synth.dart';

void main() {
  const newSurfaces = <(PbrSurface, int, int)>[
    (PbrSurface.voronoiCrystal, 0xFF67E8F9, 0xFFE0F7FA),
    (PbrSurface.magmaCracks, 0xFF1F1D20, 0xFFFF5A1F),
    (PbrSurface.mossyCobble, 0xFF6B7280, 0xFF3F6212),
    (PbrSurface.treeBark, 0xFF5C4033, 0xFF2E1E17),
    (PbrSurface.brushedGold, 0xFFE6C267, 0xFF9C7A2F),
    (PbrSurface.circuitNeon, 0xFF0E172A, 0xFF00E5FF),
  ];

  test('all 6 new Voronoi/FBM PBR surfaces generate deterministic non-flat maps', () {
    for (final (surface, primary, secondary) in newSurfaces) {
      final req = PbrTextureRequest(
        surface,
        size: 64,
        seed: 42,
        primary: primary,
        secondary: secondary,
        repeats: 4,
      );
      final a = PbrTextureSynth.generate(req);
      final b = PbrTextureSynth.generate(req);

      expect(a.albedo, hasLength(64 * 64 * 4));
      expect(a.normal, hasLength(64 * 64 * 4));
      expect(a.metallicRoughness, hasLength(64 * 64 * 4));
      // Deterministic across runs.
      expect(a.albedo, orderedEquals(b.albedo));
      expect(a.normal, orderedEquals(b.normal));
      // Non-trivial albedo and normal relief variation.
      final uniqueR = <int>{};
      // A horizontal brushed surface varies primarily across the grain (Y).
      final normalAxis = surface == PbrSurface.brushedGold ? 1 : 0;
      final uniqueSlope = <int>{};
      for (var i = 0; i < a.albedo.length; i += 4) {
        uniqueR.add(a.albedo[i]);
        uniqueSlope.add(a.normal[i + normalAxis]);
      }
      expect(uniqueR.length, greaterThan(4), reason: '$surface albedo too flat');
      expect(uniqueSlope.length, greaterThan(4), reason: '$surface normal too flat');
    }
  });

  test('brushedGold is highly metallic while treeBark is matte dielectric', () {
    final gold = PbrTextureSynth.generate(
      const PbrTextureRequest(
        PbrSurface.brushedGold,
        size: 32,
        primary: 0xFFE6C267,
        secondary: 0xFF9C7A2F,
      ),
    );
    final bark = PbrTextureSynth.generate(
      const PbrTextureRequest(
        PbrSurface.treeBark,
        size: 32,
        primary: 0xFF5C4033,
        secondary: 0xFF2E1E17,
      ),
    );
    // ORM layout: R=AO, G=Roughness, B=Metallic.
    var goldMetalSum = 0;
    var barkMetalSum = 0;
    var barkRoughSum = 0;
    final count = 32 * 32;
    for (var i = 0; i < count; i++) {
      goldMetalSum += gold.metallicRoughness[i * 4 + 2];
      barkMetalSum += bark.metallicRoughness[i * 4 + 2];
      barkRoughSum += bark.metallicRoughness[i * 4 + 1];
    }
    expect(goldMetalSum / count, greaterThan(220));
    expect(barkMetalSum / count, lessThan(10));
    expect(barkRoughSum / count, greaterThan(190));
  });
}
