import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:vrlizate_scene/vrlizate_scene.dart';

void main() {
  test('bark wraps on both axes with finer detail across the grain', () {
    for (final seed in [19, 54, 71]) {
      final request = PbrTextureRequest.treeBark(seed: seed);
      final maps = PbrTextureSynth.generate(request);
      final n = maps.size;
      expect(n, 256);
      for (final bytes in [maps.albedo, maps.normal, maps.metallicRoughness]) {
        for (final vertical in [true, false]) {
          var seam = 0;
          var interior = 0;
          for (var y = 0; y < n; y++) {
            for (var x = 0; x < n; x++) {
              final next = vertical ? (y + 1) % n * n + x : y * n + (x + 1) % n;
              for (var c = 0; c < 3; c++) {
                final delta = (bytes[4 * (y * n + x) + c] - bytes[4 * next + c])
                    .abs();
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
      var across = 0;
      var along = 0;
      for (var i = 0; i < n * n; i++) {
        final off = 4 * i;
        across += (maps.normal[off] - 128).abs();
        along += (maps.normal[off + 1] - 128).abs();
      }
      expect(across, greaterThan(2 * along));
    }
  });

  test(
    'compressed bark stays matte and near the distant tint through its mips',
    () {
      final packed = PbrTextureSynth.generateCompressedKtx2(
        const PbrCompressedKtx2Request(PbrTextureRequest.treeBark()),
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
        const distant = [.175, .110, .056];
        for (var c = 0; c < 3; c++) {
          expect(linear[c], closeTo(distant[c], .008));
        }
      }
    },
  );
}
