import 'package:flutter_scene/scene.dart' as fs;

/// Reusable [fs.PhysicallyBasedMaterial] feature definitions for `flutter_scene`
/// 0.25+.
///
/// Each static constant uses a `const` feature set so `flutter_scene`'s
/// `@RecordUse()` build hook compiles specialized shaders for every PBR
/// combination used across VRlizate without runtime feature-missing errors.
abstract final class VrPbrDefinitions {
  /// Default metallic-roughness + normal map definition.
  static final fs.FmatDefinition<fs.PhysicallyBasedFeature> standard =
      fs.PhysicallyBasedMaterial.standard;

  /// Metallic-roughness + normal map + clearcoat (glass, water, ice, lacquered
  /// props, irises, hair highlights).
  static final fs.FmatDefinition<fs.PhysicallyBasedFeature> clearcoat =
      fs.FmatMaterial.define(
        fs.PhysicallyBasedMaterial.source,
        features: const {
          fs.PhysicallyBasedFeature.normalMap,
          fs.PhysicallyBasedFeature.clearcoat,
        },
      );

  /// Metallic-roughness + normal map + velvet/cloth/skin sheen.
  static final fs.FmatDefinition<fs.PhysicallyBasedFeature> sheen =
      fs.FmatMaterial.define(
        fs.PhysicallyBasedMaterial.source,
        features: const {
          fs.PhysicallyBasedFeature.normalMap,
          fs.PhysicallyBasedFeature.sheen,
        },
      );

  /// Metallic-roughness + normal map + clearcoat + sheen (holographic hands and
  /// layered dielectric props).
  static final fs.FmatDefinition<fs.PhysicallyBasedFeature> clearcoatSheen =
      fs.FmatMaterial.define(
        fs.PhysicallyBasedMaterial.source,
        features: const {
          fs.PhysicallyBasedFeature.normalMap,
          fs.PhysicallyBasedFeature.clearcoat,
          fs.PhysicallyBasedFeature.sheen,
        },
      );

  /// Thin-surface subsurface foliage / grass (`diffuseTransmission`).
  static final fs.FmatDefinition<fs.PhysicallyBasedFeature> foliage =
      fs.FmatMaterial.define(
        fs.PhysicallyBasedMaterial.source,
        features: const {
          fs.PhysicallyBasedFeature.normalMap,
          fs.PhysicallyBasedFeature.diffuseTransmission,
        },
      );

  /// Metallic-roughness + normal map + baked lightmap (`TEXCOORD_1`).
  static final fs.FmatDefinition<fs.PhysicallyBasedFeature> lightmap =
      fs.FmatMaterial.define(
        fs.PhysicallyBasedMaterial.source,
        features: const {
          fs.PhysicallyBasedFeature.normalMap,
          fs.PhysicallyBasedFeature.lightmap,
        },
      );

  /// Metallic-roughness + normal map + specular map textures.
  static final fs.FmatDefinition<fs.PhysicallyBasedFeature> specularMap =
      fs.FmatMaterial.define(
        fs.PhysicallyBasedMaterial.source,
        features: const {
          fs.PhysicallyBasedFeature.normalMap,
          fs.PhysicallyBasedFeature.specularMap,
        },
      );

  /// Metallic-roughness + normal map + clearcoat + lightmap.
  static final fs.FmatDefinition<fs.PhysicallyBasedFeature> clearcoatLightmap =
      fs.FmatMaterial.define(
        fs.PhysicallyBasedMaterial.source,
        features: const {
          fs.PhysicallyBasedFeature.normalMap,
          fs.PhysicallyBasedFeature.clearcoat,
          fs.PhysicallyBasedFeature.lightmap,
        },
      );

  /// Metallic-roughness + normal map + optical transmission.
  static final fs.FmatDefinition<fs.PhysicallyBasedFeature> transmission =
      fs.FmatMaterial.define(
        fs.PhysicallyBasedMaterial.source,
        features: const {
          fs.PhysicallyBasedFeature.normalMap,
          fs.PhysicallyBasedFeature.transmission,
        },
      );

  static final Map<int, fs.FmatDefinition<fs.PhysicallyBasedFeature>>
  _dynamicCache = <int, fs.FmatDefinition<fs.PhysicallyBasedFeature>>{};

  /// Selects a pre-recorded static definition when [features] matches a known
  /// VRlizate combination, or caches a runtime definition for arbitrary glTF
  /// material feature combinations.
  static fs.FmatDefinition<fs.PhysicallyBasedFeature> forFeatures(
    Iterable<fs.PhysicallyBasedFeature> features,
  ) {
    final normalized = <fs.PhysicallyBasedFeature>{
      fs.PhysicallyBasedFeature.normalMap,
      ...features,
    };
    final mask = _maskOf(normalized);
    if (mask == _maskOf(standard.features)) return standard;
    if (mask == _maskOf(clearcoat.features)) return clearcoat;
    if (mask == _maskOf(sheen.features)) return sheen;
    if (mask == _maskOf(clearcoatSheen.features)) return clearcoatSheen;
    if (mask == _maskOf(foliage.features)) return foliage;
    if (mask == _maskOf(lightmap.features)) return lightmap;
    if (mask == _maskOf(specularMap.features)) return specularMap;
    if (mask == _maskOf(clearcoatLightmap.features)) return clearcoatLightmap;
    if (mask == _maskOf(transmission.features)) return transmission;
    return _dynamicCache.putIfAbsent(
      mask,
      () => fs.FmatMaterial.define(
        fs.PhysicallyBasedMaterial.source,
        features: normalized,
      ),
    );
  }

  /// Returns a definition containing all features of [base] plus [extra].
  static fs.FmatDefinition<fs.PhysicallyBasedFeature> withAdded(
    fs.FmatDefinition<fs.PhysicallyBasedFeature> base,
    Iterable<fs.PhysicallyBasedFeature> extra,
  ) {
    if (extra.every(base.has)) return base;
    return forFeatures({...base.features, ...extra});
  }

  /// Ensures [material]'s definition supports every feature in [extra] without
  /// replacing its definition when already satisfied.
  static void ensureFeatures(
    fs.PhysicallyBasedMaterial material,
    Iterable<fs.PhysicallyBasedFeature> extra,
  ) {
    final upgraded = withAdded(material.definition, extra);
    if (!identical(upgraded, material.definition)) {
      material.definition = upgraded;
    }
  }

  static int _maskOf(Iterable<fs.PhysicallyBasedFeature> features) {
    var mask = 0;
    for (final f in features) {
      final index = fs.PhysicallyBasedFeature.values.indexOf(f);
      if (index >= 0) mask |= 1 << index;
    }
    return mask;
  }
}
