import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:vrlizate_scene/vrlizate_scene.dart';

void main() {
  const recipe = PbrTextureRequest.cactus(size: 64);

  test('portable PBR reuses the Scene pixels and a single packed ORM', () {
    final skin = PbrWorldTextures.bake('oasis.stem', recipe);
    final live = PbrTextureSynth.generate(recipe);
    expect(skin.resources, hasLength(3));
    final maps = {
      for (final resource in skin.resources)
        resource['id'] as String: base64Decode(resource['data'] as String),
    };
    final old = <String, Object?>{
      'model': 'cactus.glb',
      'prototypeId': 'cactus',
      'castsShadows': true,
    };
    final binding = skin.bind(old);
    expect(old.containsKey('normalTexture'), isFalse);
    expect(binding['castsShadows'], isTrue);
    expect(maps[binding['baseColorTexture']], live.albedo);
    expect(maps[binding['normalTexture']], live.normal);
    expect(maps[binding['occlusionTexture']], live.metallicRoughness);
    expect(binding['metallicRoughnessTexture'], binding['occlusionTexture']);
    expect(() => skin.bind(binding), throwsArgumentError);
    expect(
      () => skin.bind({...old, 'normalTexture': 'author.normal'}),
      throwsArgumentError,
    );
  });

  test(
    'KTX2 remains opt-in and each channel is encoded with its own semantics',
    () {
      final skin = PbrWorldTextures.bake('plant', recipe, ktx2: true);
      final encoded = PbrTextureSynth.generateCompressedKtx2(
        const PbrCompressedKtx2Request(recipe),
      );
      expect(
        skin.resources.map((r) => r['type']),
        everyElement('texture.ktx2'),
      );
      expect(skin.resources.map((r) => base64Decode(r['data'] as String)), [
        encoded.albedoKtx2,
        encoded.normalKtx2,
        encoded.ormKtx2,
      ]);
    },
  );

  test('invalid IDs and out-of-budget sizes fail before baking', () {
    for (final id in ['', 'plant/green', 'a' * 122]) {
      expect(() => PbrWorldTextures.bake(id, recipe), throwsArgumentError);
    }
    expect(
      () => PbrWorldTextures.bake(
        'plant',
        const PbrTextureRequest.cactus(size: 1024),
      ),
      throwsArgumentError,
    );
    expect(
      () => PbrWorldTextures.bake(
        'plant',
        const PbrTextureRequest.cactus(size: 33),
        ktx2: true,
      ),
      throwsArgumentError,
    );
  });
}
