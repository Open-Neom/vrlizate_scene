import 'package:flutter_test/flutter_test.dart';
import 'package:vrlizate_scene/vrlizate_scene.dart';

void main() {
  test('one cactus wrap has ten raised ribs and a muted green LOD match', () {
    const request = PbrTextureRequest.cactus();
    final maps = PbrTextureSynth.generate(request);
    expect(maps.size, 256);
    final n = maps.size;
    final totals = [0, 0, 0];
    final green = List<int>.filled(n, 0);
    var warmPads = 0;
    var invalid = 0;
    for (var i = 0; i < n * n; i++) {
      final p = 4 * i;
      for (var c = 0; c < 3; c++) {
        totals[c] += maps.albedo[p + c];
      }
      green[i % n] += maps.albedo[p + 1];
      if (maps.albedo[p] > maps.albedo[p + 1]) warmPads++;
      // Suppress mirror-like or metallic flecks and overly steep normals.
      if (maps.metallicRoughness[p + 1] < 150 ||
          maps.metallicRoughness[p + 2] != 0 ||
          maps.normal[p + 2] < 225) {
        invalid++;
      }
    }
    expect(invalid, 0);
    expect(warmPads, inInclusiveRange(50, n * n ~/ 20));
    const target = [108, 166, 129];
    for (var c = 0; c < 3; c++) {
      expect(totals[c] / (n * n), closeTo(target[c], 8));
    }
    // Count rising crossings, including the UV seam.
    var ribs = 0;
    for (var x = 0; x < n; x++) {
      if (green[x] < 166 * n && green[(x + 1) % n] >= 166 * n) ribs++;
    }
    expect(ribs, 10);
  });

  test('cactus maps can be regenerated per seed and shared by cache key', () {
    const request = PbrTextureRequest.cactus(size: 64);
    const other = PbrTextureRequest.cactus(size: 64, seed: 62);
    final first = PbrTextureSynth.generate(request);
    final second = PbrTextureSynth.generate(request);
    expect(first.albedo, second.albedo);
    expect(first.normal, second.normal);
    expect(first.metallicRoughness, second.metallicRoughness);
    expect(
      PbrTextureLibrary.cacheKey(request),
      isNot(PbrTextureLibrary.cacheKey(other)),
    );
    expect(first.albedo, isNot(equals(PbrTextureSynth.generate(other).albedo)));
  });
}
