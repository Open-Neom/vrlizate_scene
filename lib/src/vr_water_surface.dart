import 'dart:math' as math;

import 'package:flutter_scene/scene.dart' as fs;
import 'package:vector_math/vector_math.dart' as vm;

import 'vr_pbr_definitions.dart';
import 'package:vrlizate/vrlizate.dart' show VrWaterNormalSynth;

/// Shared GPU bank of seamlessly looping crossing-wave normal maps for water
/// surfaces across native `flutter_scene` demos, Home reflecting pools, and
/// `.vrlw` portable worlds.
///
/// Allocates 6 `64×64` RGBA8 tangent-space normal maps once per process
/// (~96 KiB VRAM total) and swaps texture references at ~9 Hz with zero
/// per-frame GPU allocations.
abstract final class VrWaterNormalBank {
  static List<fs.TextureSource>? _frames;

  /// Returns the cached GPU water normal frames, or `null` in headless tests
  /// when Flutter GPU has not initialized static resources.
  static List<fs.TextureSource>? ensureFrames() {
    if (!fs.Scene.isReadyToRender) return null;
    return _frames ??= List<fs.TextureSource>.unmodifiable([
      for (var i = 0; i < VrWaterNormalSynth.defaultFrameCount; i++)
        fs.Texture2D.fromPixels(
          VrWaterNormalSynth.generateNormalBytes(
            size: VrWaterNormalSynth.defaultNormalSize,
            phase: (i / VrWaterNormalSynth.defaultFrameCount) * math.pi * 2.0,
          ),
          VrWaterNormalSynth.defaultNormalSize,
          VrWaterNormalSynth.defaultNormalSize,
          content: fs.TextureContent.normal,
          sampling: const fs.TextureSampling(maxAnisotropy: 4),
        ),
    ]);
  }

  /// Drops cached references (primarily for tests / GPU context resets).
  static void clearCache() {
    _frames = null;
  }
}

/// Token-aware classifier for detecting water surfaces in portable `.vrlw`
/// prototype IDs, GLB node names, and material names without false positives
/// on words like `seating`, `search`, `season`, or `waterwheel`.
abstract final class VrWaterSurfaceClassifier {
  static const Set<String> _waterTokens = {
    'water',
    'lake',
    'river',
    'pond',
    'pool',
    'ocean',
    'sea',
    'canal',
    'stream',
    'lagoon',
    'oasis',
    'waterfall',
    'fountain',
    'agua',
    'lago',
    'rio',
    'estanque',
    'piscina',
    'mar',
  };

  static const Set<String> _excludeTokens = {
    'wheel',
    'mill',
    'lily',
    'lilies',
    'rim',
    'edge',
    'border',
    'wall',
    'bridge',
    'boat',
    'dock',
    'pier',
    'rock',
    'stone',
    'bank',
    'shore',
    'sign',
    'pump',
    'tower',
    'fall', // keep 'waterfall' whole token, exclude 'fall' alone
  };

  static final RegExp _tokenBoundary = RegExp(
    r'[^a-zA-Z0-9]+|(?<=[a-z])(?=[A-Z])',
  );

  /// Returns `true` when any supplied identifier describes an actual water
  /// surface rather than a surrounding rim/prop/structure.
  static bool isWaterSurface({
    String? prototypeId,
    String? nodeName,
    String? materialName,
  }) {
    final tokens = <String>{
      ..._tokenize(prototypeId),
      ..._tokenize(nodeName),
      ..._tokenize(materialName),
    };
    if (tokens.isEmpty) return false;
    final hasWater = tokens.any(_waterTokens.contains);
    if (!hasWater) return false;
    final hasStructuralExclusion = tokens.any(_excludeTokens.contains);
    return !hasStructuralExclusion;
  }

  static Iterable<String> _tokenize(String? raw) {
    if (raw == null || raw.isEmpty) return const [];
    return raw
        .split(_tokenBoundary)
        .map((t) => t.toLowerCase())
        .where((t) => t.isNotEmpty);
  }
}

/// Drives zero-allocation normal-map wave cycling across one or more GPU
/// [fs.PhysicallyBasedMaterial] water surfaces.
final class VrAnimatedWaterController {
  VrAnimatedWaterController({
    this.frameIntervalSeconds = 0.11,
    this.baseNormalScale = 0.95,
    this.defaultTileScale = 8.0,
  });

  final double frameIntervalSeconds;
  final double baseNormalScale;
  final double defaultTileScale;
  final List<fs.PhysicallyBasedMaterial> _materials = [];
  double _clock = 0.0;
  int _frameIndex = 0;

  int get materialCount => _materials.length;
  int get activeFrameIndex => _frameIndex;

  /// Registers [material] for animated Fresnel normal-map water ripples.
  /// Applies physically calibrated water optics (`ior = 1.333`, `clearcoat`,
  /// low roughness) without allocating textures if the GPU is not ready.
  void register(
    fs.PhysicallyBasedMaterial material, {
    vm.Vector2? normalTileScale,
  }) {
    if (_materials.contains(material)) return;
    material
      ..ior = 1.333
      ..roughnessFactor = math.min(material.roughnessFactor, 0.14)
      ..normalScale = baseNormalScale;
    if (fs.Scene.isReadyToRender) {
      VrPbrDefinitions.ensureFeatures(material, const {
        fs.PhysicallyBasedFeature.clearcoat,
      });
      material
        ..clearcoat = math.max(material.clearcoat, 0.42)
        ..clearcoatRoughness = math.min(material.clearcoatRoughness, 0.09);
    }
    final scale = normalTileScale ?? vm.Vector2.all(defaultTileScale);
    if (material.normalTextureTransform.scale.x == 1.0 &&
        material.normalTextureTransform.scale.y == 1.0) {
      material.normalTextureTransform = fs.TextureTransform(scale: scale);
    }
    final frames = VrWaterNormalBank.ensureFrames();
    if (frames != null && frames.isNotEmpty) {
      material.normalTexture = frames[_frameIndex % frames.length];
    }
    _materials.add(material);
  }

  /// Advances ripple normal phase cleanly at `~9 Hz`. Safe in headless tests.
  void update(double dt) {
    if (_materials.isEmpty || !dt.isFinite || dt <= 0) return;
    _clock += dt.clamp(0.0, 0.1);
    final pulse = 0.92 + 0.14 * math.sin(_clock * math.pi * 6.0);
    var frameChanged = false;
    if (_clock >= frameIntervalSeconds) {
      _clock %= frameIntervalSeconds;
      _frameIndex = (_frameIndex + 1) % VrWaterNormalSynth.defaultFrameCount;
      frameChanged = true;
    }
    final frames = VrWaterNormalBank.ensureFrames();
    for (final mat in _materials) {
      mat.normalScale = baseNormalScale * pulse;
      if (frameChanged && frames != null && frames.isNotEmpty) {
        mat.normalTexture = frames[_frameIndex % frames.length];
      }
    }
  }

  void clear() {
    _materials.clear();
    _clock = 0.0;
    _frameIndex = 0;
  }
}
