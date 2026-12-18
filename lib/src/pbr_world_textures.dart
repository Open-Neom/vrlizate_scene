import 'dart:convert';
import 'dart:typed_data';

import 'pbr_texture_synth.dart';

/// Authoring bridge from a Scene recipe to VRLW v1 source resources.
///
/// Bake once per material, outside the render loop. Append [resources] once
/// per world, then reuse [bind] for each compatible single-material prototype.
/// The GLB needs UV0 and a tangent frame. Do not apply to mixed-material models
/// (a prototype binding covers all parts) or replace authored embedded maps.
/// The world and package codecs still enforce aggregate budgets and capabilities.
final class PbrWorldTextures {
  PbrWorldTextures._(this.resources, this._slots);

  final List<Map<String, Object>> resources;
  final Map<String, String> _slots;

  /// The base profile uses RGBA8. Compressed data requires worlds.ktx2.
  /// Both formats keep color in sRGB and the normal and ORM maps linear.
  factory PbrWorldTextures.bake(
    String id,
    PbrTextureRequest recipe, {
    bool ktx2 = false,
  }) {
    if (!RegExp(r'^[A-Za-z0-9][A-Za-z0-9._:-]{0,120}$').hasMatch(id)) {
      throw ArgumentError.value(id, 'id', 'Invalid VRLW texture ID prefix');
    }
    final n = recipe.size;
    if (n < 8 || n > (ktx2 ? 2048 : 512) || (ktx2 && (n & (n - 1)) != 0)) {
      throw ArgumentError.value(n, 'size', 'Unsupported portable texture size');
    }
    final Uint8List color, normal, orm;
    if (ktx2) {
      final maps = PbrTextureSynth.generateCompressedKtx2(
        PbrCompressedKtx2Request(recipe),
      );
      color = maps.albedoKtx2;
      normal = maps.normalKtx2;
      orm = maps.ormKtx2;
    } else {
      final maps = PbrTextureSynth.generate(recipe);
      color = maps.albedo;
      normal = maps.normal;
      orm = maps.metallicRoughness;
    }
    Map<String, Object> resource(String key, Uint8List bytes) =>
        Map.unmodifiable({
          'id': '$id.$key',
          'type': ktx2 ? 'texture.ktx2' : 'texture.rgba8',
          'width': n,
          'height': n,
          'data': base64Encode(bytes),
        });
    return PbrWorldTextures._(
      List.unmodifiable([
        resource('albedo', color),
        resource('normal', normal),
        resource('orm', orm),
      ]),
      {
        'baseColorTexture': '$id.albedo',
        'normalTexture': '$id.normal',
        'metallicRoughnessTexture': '$id.orm',
        'occlusionTexture': '$id.orm',
      },
    );
  }

  /// Creates a new binding and preserves the model, LOD and other user fields.
  /// Reject slot collisions rather than silently replacing an authored map.
  Map<String, Object?> bind(Map<String, Object?> prototype) {
    for (final slot in _slots.keys) {
      if (prototype.containsKey(slot)) {
        throw ArgumentError('Prototype already binds $slot');
      }
    }
    return {...prototype, ..._slots};
  }
}
