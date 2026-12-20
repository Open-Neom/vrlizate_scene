import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:vrlizate_scene/vrlizate_scene.dart';

void main() {
  test('tree maps tile on both axes and bark relief follows the trunk', () {
    for (final seed in [19, 54, 71]) {
      for (final request in [
        PbrTextureRequest.treeBark(seed: seed),
        PbrTextureRequest.broadleaf(seed: seed),
      ]) {
        final maps = PbrTextureSynth.generate(request);
        final n = maps.size;
        expect(n, 256);
        for (final bytes in [
          maps.albedo,
          maps.normal,
          maps.metallicRoughness,
        ]) {
          for (final vertical in [true, false]) {
            var seam = 0;
            var interior = 0;
            for (var y = 0; y < n; y++) {
              for (var x = 0; x < n; x++) {
                final next = vertical
                    ? (y + 1) % n * n + x
                    : y * n + (x + 1) % n;
                for (var c = 0; c < 3; c++) {
                  final delta =
                      (bytes[4 * (y * n + x) + c] - bytes[4 * next + c]).abs();
                  if ((vertical ? y : x) == n - 1) {
                    seam += delta;
                  } else {
                    interior += delta;
                  }
                }
              }
            }
            expect(
              seam / (3 * n),
              lessThan(2 * interior / (3 * n * (n - 1)) + 1),
            );
          }
        }
        if (request.surface != PbrSurface.treeBark) continue;
        var across = 0;
        var along = 0;
        for (var i = 0; i < n * n; i++) {
          final off = 4 * i;
          across += (maps.normal[off] - 128).abs();
          along += (maps.normal[off + 1] - 128).abs();
        }
        expect(across, greaterThan(2 * along));
      }
    }
  });

  for (final (recipe, distant) in const [
    (PbrTextureRequest.treeBark(), [.175, .110, .056]),
    (PbrTextureRequest.broadleaf(), [.091, .174, .040]),
  ]) {
    test(
      '${recipe.surface} stays matte and near the distant tint through its mips',
      () {
        final packed = PbrTextureSynth.generateCompressedKtx2(
          PbrCompressedKtx2Request(recipe),
        );
        for (final level in [0, 2, 4]) {
          Uint8List decode(Uint8List bytes) =>
              VrKtx2Codec.decodeUniversalKtx2Level(bytes, level: level).rgba;
          final rgb = decode(packed.albedoKtx2);
          final orm = decode(packed.ormKtx2);
          final linear = List.filled(3, 0.0);
          var metal = 0;
          var rough = 0;
          final count = rgb.length ~/ 4;
          for (var i = 0; i < rgb.length; i += 4) {
            rough += orm[i + 1];
            metal += orm[i + 2];
            for (var c = 0; c < 3; c++) {
              final srgb = rgb[i + c] / 255;
              final diffuse = math.pow((srgb + .055) / 1.055, 2.4);
              linear[c] += diffuse * (.25 + .75 * orm[i] / 255) / count;
            }
          }
          expect(rough / count, greaterThan(190));
          expect(metal / count, lessThan(5));
          for (var c = 0; c < 3; c++) {
            expect(linear[c], closeTo(distant[c], .008));
          }
        }
      },
    );
  }
  test('opaque foliage can be baked once and shared in VRLW', () {
    const recipe = PbrTextureRequest.broadleaf(size: 64);
    final maps = PbrTextureSynth.generate(recipe);
    expect(maps.albedo, PbrTextureSynth.generate(recipe).albedo);
    expect(
      maps.albedo,
      isNot(
        equals(
          PbrTextureSynth.generate(
            const PbrTextureRequest.broadleaf(size: 64, seed: 3),
          ).albedo,
        ),
      ),
    );
    final skin = PbrWorldTextures.bake('forest.leaves', recipe);
    expect(skin.resources, hasLength(3));
    for (final id in ['crown', 'hedge']) {
      final bound = skin.bind({'prototypeId': id, 'model': '$id.mesh'});
      expect(bound['prototypeId'], id);
      expect(bound['baseColorTexture'], isNotNull);
      expect(bound['metallicRoughnessTexture'], bound['occlusionTexture']);
    }
  });
}
