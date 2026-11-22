import 'package:flutter_scene/scene.dart' as fs;
import 'package:vector_math/vector_math.dart' as vm;

/// Reusable atmospheric exponential height-fog profile with sky-color blending
/// and directional golden sun in-scattering for both retained scenes and
/// `.vrlw` portable worlds.
final class VrAtmosphericFogProfile {
  const VrAtmosphericFogProfile({
    required this.enabled,
    required this.color,
    required this.density,
    required this.maxOpacity,
    required this.heightFalloff,
    required this.cutoffDistance,
    required this.skyColorInfluence,
    required this.sunInScatter,
  });

  final bool enabled;
  final vm.Vector3 color;
  final double density;
  final double maxOpacity;
  final double heightFalloff;
  final double cutoffDistance;
  final double skyColorInfluence;
  final double sunInScatter;

  /// Derives calibrated atmospheric height-fog for a biome/world identifier
  /// when a `.vrlw` bundle does not declare explicit fog parameters.
  factory VrAtmosphericFogProfile.forWorldId(
    String worldId, {
    vm.Vector3? horizonColor,
  }) {
    final id = worldId.toLowerCase();
    final baseColor = horizonColor?.clone() ?? vm.Vector3(0.46, 0.62, 0.82);

    if (id.contains('lunar') ||
        id.contains('spaceport') ||
        id.contains('orbital') ||
        id.contains('astral')) {
      return VrAtmosphericFogProfile(
        enabled: true,
        color: horizonColor?.clone() ?? vm.Vector3(0.035, 0.055, 0.115),
        density: 0.0022,
        maxOpacity: 0.45,
        heightFalloff: 0.02,
        cutoffDistance: 420.0,
        skyColorInfluence: 0.15,
        sunInScatter: 0.08,
      );
    }
    if (id.contains('volcanic')) {
      return VrAtmosphericFogProfile(
        enabled: true,
        color: horizonColor?.clone() ?? vm.Vector3(0.42, 0.15, 0.06),
        density: 0.0085,
        maxOpacity: 0.78,
        heightFalloff: 0.06,
        cutoffDistance: 320.0,
        skyColorInfluence: 0.24,
        sunInScatter: 0.28,
      );
    }
    if (id.contains('cavern') || id.contains('fungal')) {
      return VrAtmosphericFogProfile(
        enabled: true,
        color: horizonColor?.clone() ?? vm.Vector3(0.07, 0.16, 0.24),
        density: 0.011,
        maxOpacity: 0.82,
        heightFalloff: 0.03,
        cutoffDistance: 240.0,
        skyColorInfluence: 0.14,
        sunInScatter: 0.06,
      );
    }
    if (id.contains('coral')) {
      return VrAtmosphericFogProfile(
        enabled: true,
        color: horizonColor?.clone() ?? vm.Vector3(0.06, 0.34, 0.45),
        density: 0.012,
        maxOpacity: 0.84,
        heightFalloff: 0.02,
        cutoffDistance: 220.0,
        skyColorInfluence: 0.20,
        sunInScatter: 0.14,
      );
    }
    if (id.contains('neon') || id.contains('cypherpunk')) {
      return VrAtmosphericFogProfile(
        enabled: true,
        color: horizonColor?.clone() ?? vm.Vector3(0.20, 0.09, 0.28),
        density: 0.0072,
        maxOpacity: 0.72,
        heightFalloff: 0.055,
        cutoffDistance: 300.0,
        skyColorInfluence: 0.22,
        sunInScatter: 0.12,
      );
    }
    if (id.contains('desert') || id.contains('oasis')) {
      return VrAtmosphericFogProfile(
        enabled: true,
        color: horizonColor?.clone() ?? vm.Vector3(0.76, 0.66, 0.50),
        density: 0.0052,
        maxOpacity: 0.68,
        heightFalloff: 0.045,
        cutoffDistance: 360.0,
        skyColorInfluence: 0.28,
        sunInScatter: 0.26,
      );
    }
    // Default outdoor valley / forest / alpine / meadow / temple aerial depth.
    return VrAtmosphericFogProfile(
      enabled: true,
      color: baseColor,
      density: 0.0058,
      maxOpacity: 0.72,
      heightFalloff: 0.045,
      cutoffDistance: 350.0,
      skyColorInfluence: 0.28,
      sunInScatter: 0.22,
    );
  }

  /// Applies this atmospheric fog configuration onto a GPU [fs.Scene].
  void applyTo(fs.Scene scene) => applyToFog(scene.fog);

  /// Applies this atmospheric fog configuration directly onto a [fs.Fog] block.
  void applyToFog(fs.Fog fog) {
    final active = enabled && density > 0.0;
    fog
      ..enabled = active
      ..mode = fs.FogMode.exponential
      ..density = density.clamp(0.0, 0.2)
      ..maxOpacity = maxOpacity.clamp(0.0, 1.0)
      ..heightFalloff = heightFalloff.clamp(0.0, 2.0)
      ..cutoffDistance = cutoffDistance.clamp(10.0, 5000.0)
      ..skyColorInfluence = active ? skyColorInfluence.clamp(0.0, 1.0) : 0.0
      ..sunInScatter = active ? sunInScatter.clamp(0.0, 1.0) : 0.0
      ..color = color.clone();
  }

  /// Smoothly updates fog horizon tint & sun in-scattering during a live
  /// day-night cycle without overriding explicit fog density/falloff settings.
  static void syncDynamicHorizon(
    fs.Scene scene, {
    required vm.Vector3 horizonColor,
    required double sunAltitude,
    double baseSunInScatter = 0.22,
  }) => syncDynamicHorizonFog(
    scene.fog,
    horizonColor: horizonColor,
    sunAltitude: sunAltitude,
    baseSunInScatter: baseSunInScatter,
  );

  /// Headless-testable variant of [syncDynamicHorizon] operating directly on [fs.Fog].
  static void syncDynamicHorizonFog(
    fs.Fog fog, {
    required vm.Vector3 horizonColor,
    required double sunAltitude,
    double baseSunInScatter = 0.22,
  }) {
    if (!fog.enabled) return;
    fog.color.setFrom(horizonColor);
    // Warm golden scattering peaks near sunrise/sunset, settles softly at night.
    final twilightBoost = 1.0 - (sunAltitude.abs() / 0.45).clamp(0.0, 1.0);
    final daylight = ((sunAltitude + 0.12) / 0.45).clamp(0.0, 1.0);
    fog.sunInScatter =
        (baseSunInScatter * (0.25 + 0.75 * daylight + 0.55 * twilightBoost))
            .clamp(0.0, 0.65);
  }
}
