import 'dart:math' as math;
import 'dart:typed_data';

import 'vr_ktx2_texture.dart';

/// Procedural, seamlessly tiling PBR texture sets — albedo, tangent-space
/// normal and metallic-roughness — generated in pure Dart.
///
/// Every surface is authored as a height field plus an albedo and a
/// roughness function over the unit tile. Noise is *periodic* (the lattice
/// wraps at the tile border) so the maps tile without seams at any repeat
/// count. The normal map is derived from the height field in the OpenGL
/// convention (+G toward the top image row), the same convention as the
/// ambientCG `NormalGL` maps the app already ships. The metallic-roughness
/// map follows glTF: roughness in G, metallic in B.
///
/// Pure and deterministic: `generate(request)` returns the same bytes for
/// the same request, so it is fully testable headless and safe to run in an
/// isolate (see `PbrTextureLibrary`).
enum PbrSurface {
  /// Running-bond bricks with mortar, per-brick tint and bevelled edges.
  bricks,

  /// Large irregular flagstones with chamfered joints.
  flagstones,

  /// Vertical wooden planks with grain and gaps.
  planks,

  /// Riveted metal panels with seams and scratches (metallic).
  metalPlates,

  /// Polished marble with turbulent veins.
  marble,

  /// Grass clumps: fine blades over low mounds.
  grass,

  /// Rocky terrain with craters: planets, asteroids, cave rock.
  rock,

  /// Fine woven carpet / seat fabric.
  fabric,

  /// Lightly troweled plaster or painted concrete.
  plaster,

  /// Loose sand with wind ripples.
  sand,

  /// Industrial sci-fi floor grating with beveled border ribs, recessed
  /// ventilation slots (AO-darkened), and diamond tread micro-relief.
  sciFiGrating,

  /// Modular sci-fi bulkhead panels with 45°-chamfered seams, panel sub-bays,
  /// brushed anodized metallic finish, and recessed fastener dimples.
  techPanels,

  /// Woven hexagonal carbon-composite armor with alternating anisotropic
  /// roughness and subtle hex-cell bevel relief.
  carbonHex,

  /// Banded gas-giant atmosphere with latitudinal jet streams, Kelvin-Helmholtz
  /// shear eddies, and cyclonic storm ovals.
  gasGiantBands,

  /// Multi-band architectural sci-fi trim sheet (ribbed kickplate, chamfered
  /// hull bays, recessed vent louvers, diagonal hazard chevrons, and structural
  /// beam flange) enabling modular worlds to share one batched material.
  sciFiTrimSheet,

  /// Longitudinal succulent ribs with staggered, soft areoles.
  cactus,

  /// Eroded sandstone with mineral bands and a low-gloss grain.
  sandstone,

  /// Faceted Voronoi ice / gemstone crystal with glossy faces and frosted veins.
  voronoiCrystal,

  /// Cooled dark basalt plates split by incandescent Voronoi magma cracks.
  magmaCracks,

  /// Weathered medieval cobblestones with organic moss filling damp joints.
  mossyCobble,

  /// Deep vertical furrowed tree bark with fibrous grain and wood knots.
  treeBark,

  /// Anisotropic brushed champagne-gold / bronze alloy with fine micro-scratches.
  brushedGold,

  /// Cyberpunk anodized slate with orthogonal metallic traces and glowing vias.
  circuitNeon,

  /// Opaque, overlapping leaves for a broadleaf crown or hedge.
  broadleaf,
}

/// Everything a generator needs, in plain values so it crosses isolates.
class PbrTextureRequest {
  const PbrTextureRequest(
    this.surface, {
    this.size = 512,
    this.seed = 1,
    this.primary = 0xFFB0B0B0,
    this.secondary = 0xFF606060,
    this.repeats = 1,
    this.reliefStrength = 1.0,
    this.toksvigStrength = 0.55,
  }) : assert(size >= 8 && size <= 2048),
       assert(repeats >= 1 && repeats <= 16),
       assert(toksvigStrength >= 0.0 && toksvigStrength <= 2.0);

  /// One wrap around a stem (U), with V following its length. The mean
  /// albedo approximates linear RGB (0.15, 0.38, 0.22) for untextured LODs.
  const PbrTextureRequest.cactus({int size = 256, int seed = 56})
    : this(
        PbrSurface.cactus,
        size: size,
        seed: seed,
        primary: 0xFF86BB98,
        secondary: 0xFF4C8764,
      );

  /// Weathered bark, one wrap around the trunk and two along its height.
  /// Keep the untextured proxy close to the mean lit color of the wood.
  const PbrTextureRequest.treeBark({int size = 256, int seed = 54})
    : this(
        PbrSurface.treeBark,
        size: size,
        seed: seed,
        primary: 0xFFB49A77,
        secondary: 0xFF57391D,
        repeats: 4,
      );

  /// Layered, folded leaves baked into one opaque crown material.
  const PbrTextureRequest.broadleaf({int size = 256, int seed = 57})
    : this(
        PbrSurface.broadleaf,
        size: size,
        seed: seed,
        primary: 0xFFA4CD63,
        secondary: 0xFF254122,
        repeats: 14,
        reliefStrength: 1.25,
      );

  /// Warm sediment, calibrated for two horizontal wraps per outcrop.
  const PbrTextureRequest.sandstone({int size = 256, int seed = 54})
    : this(
        PbrSurface.sandstone,
        size: size,
        seed: seed,
        primary: 0xFFBA9267,
        secondary: 0xFF493321,
      );

  final PbrSurface surface;

  /// Square texture edge in pixels (power of two recommended).
  final int size;

  /// Noise seed; different seeds give different but equally tiling maps.
  final int seed;

  /// Dominant sRGB color (0xAARRGGBB).
  final int primary;

  /// Secondary sRGB color: mortar, veins, gaps, dark grains.
  final int secondary;

  /// How many pattern cells (brick courses, planks, stones) fit across one
  /// tile. Doubling it halves the apparent feature size for the same UV
  /// scale.
  final int repeats;

  /// Multiplier on the normal-map slope; 1 is the authored relief.
  final double reliefStrength;

  /// Sub-pixel Toksvig normal-variance-to-roughness regularization (`0` disables,
  /// `0.55` default) eliminating binocular VR specular shimmer on sharp ridges.
  final double toksvigStrength;
}

/// Isolate-friendly request for generating a coupled Toksvig mip pyramid and
/// encoding all 3 PBR maps (`albedo`, `normal`, `orm`) into hardware-transcodable
/// `KTX2` containers off the UI thread.
final class PbrCompressedKtx2Request {
  const PbrCompressedKtx2Request(
    this.request, {
    this.maxColorDimension,
    this.maxNormalDimension,
    this.maxOrmDimension,
    this.mipToksvigStrength = 1.0,
  });

  final PbrTextureRequest request;
  final int? maxColorDimension;
  final int? maxNormalDimension;
  final int? maxOrmDimension;
  final double mipToksvigStrength;
}

/// Encoded KTX2 payloads (`4x4` block-compressed with pre-filtered Toksvig mips)
/// returned by [PbrTextureSynth.generateCompressedKtx2].
final class PbrCompressedKtx2Set {
  const PbrCompressedKtx2Set({
    required this.albedoKtx2,
    required this.normalKtx2,
    required this.ormKtx2,
  });

  final Uint8List albedoKtx2;
  final Uint8List normalKtx2;
  final Uint8List ormKtx2;
}

/// The generated maps of one request. Pixels are RGBA8, row-major, straight
/// alpha, `size × size` each.
class PbrTextureSet {
  const PbrTextureSet({
    required this.size,
    required this.albedo,
    required this.normal,
    required this.metallicRoughness,
  });

  final int size;

  /// sRGB color.
  final Uint8List albedo;

  /// Tangent-space normal, OpenGL convention, `n * 0.5 + 0.5`.
  final Uint8List normal;

  /// glTF ORM layout: R ambient occlusion, G roughness, B metallic, A 255.
  final Uint8List metallicRoughness;
}

/// Pure generator. See [generate].
abstract final class PbrTextureSynth {
  /// Generates every map of [request]. CPU only; a 512² set takes tens of
  /// milliseconds, so callers run it through `compute` at runtime.
  static PbrTextureSet generate(PbrTextureRequest request) {
    final n = request.size;
    final field = _Field(n, request);
    switch (request.surface) {
      case PbrSurface.bricks:
        _bricks(field);
      case PbrSurface.flagstones:
        _flagstones(field);
      case PbrSurface.planks:
        _planks(field);
      case PbrSurface.metalPlates:
        _metalPlates(field);
      case PbrSurface.marble:
        _marble(field);
      case PbrSurface.grass:
        _grass(field);
      case PbrSurface.rock:
        _rock(field);
      case PbrSurface.fabric:
        _fabric(field);
      case PbrSurface.plaster:
        _plaster(field);
      case PbrSurface.sand:
        _sand(field);
      case PbrSurface.sciFiGrating:
        _sciFiGrating(field);
      case PbrSurface.techPanels:
        _techPanels(field);
      case PbrSurface.carbonHex:
        _carbonHex(field);
      case PbrSurface.gasGiantBands:
        _gasGiantBands(field);
      case PbrSurface.sciFiTrimSheet:
        _sciFiTrimSheet(field);
      case PbrSurface.cactus:
        _cactus(field);
      case PbrSurface.sandstone:
        _sandstone(field);
      case PbrSurface.voronoiCrystal:
        _voronoiCrystal(field);
      case PbrSurface.magmaCracks:
        _magmaCracks(field);
      case PbrSurface.mossyCobble:
        _mossyCobble(field);
      case PbrSurface.treeBark:
        _treeBark(field);
      case PbrSurface.brushedGold:
        _brushedGold(field);
      case PbrSurface.broadleaf:
        _broadleaf(field);
      case PbrSurface.circuitNeon:
        _circuitNeon(field);
    }
    final normal = field.normalBytes(request.reliefStrength);
    final orm = request.toksvigStrength > 0.0
        ? VrToksvigFilter.regularizeBaseOrmRoughness(
            normalRgba: normal,
            ormRgba: field.metallicRoughnessBytes(),
            width: n,
            height: n,
            strength: request.toksvigStrength,
          )
        : field.metallicRoughnessBytes();
    return PbrTextureSet(
      size: n,
      albedo: field.albedoBytes(),
      normal: normal,
      metallicRoughness: orm,
    );
  }

  /// Generates [req.request], builds coupled linear-sRGB + multi-level Toksvig
  /// mip chains (applying asymmetric resolution caps when set), and encodes
  /// all three maps into `4x4` block-compressed `KTX2` containers.
  static PbrCompressedKtx2Set generateCompressedKtx2(
    PbrCompressedKtx2Request req,
  ) {
    final base = generate(req.request);
    final chains = VrToksvigFilter.generateCoupledPbrMipChain(
      albedoRgba: base.albedo,
      normalRgba: base.normal,
      ormRgba: base.metallicRoughness,
      width: base.size,
      height: base.size,
      toksvigStrength: req.mipToksvigStrength,
      maxColorDimension: req.maxColorDimension,
      maxNormalDimension: req.maxNormalDimension,
      maxOrmDimension: req.maxOrmDimension,
    );
    return PbrCompressedKtx2Set(
      albedoKtx2: VrKtx2Codec.encodeMipChainToKtx2(chains.albedo, srgb: true),
      normalKtx2: VrKtx2Codec.encodeMipChainToKtx2(chains.normal, srgb: false),
      ormKtx2: VrKtx2Codec.encodeMipChainToKtx2(chains.orm, srgb: false),
    );
  }

  // ─── Surfaces ──────────────────────────────────────────────────────

  static void _bricks(_Field f) {
    final r = f.request;
    final courses = 4 * r.repeats; // rows per tile
    final columns = 2 * r.repeats; // bricks per row
    final brick = _Rgb.of(r.primary);
    final mortar = _Rgb.of(r.secondary);
    const mortarFraction = 0.10;
    f.each((u, v, px) {
      final row = (v * courses).floor();
      final rowV = v * courses - row;
      final offset = row.isOdd ? 0.5 : 0.0;
      final t = u * columns + offset;
      final col = t.floor() % columns;
      final cellU = t - t.floor();
      // Distance to the nearest mortar line, in cell units.
      final du = math.min(cellU, 1 - cellU);
      final dv = math.min(rowV, 1 - rowV);
      final inset = math.min(du, dv);
      final edge = mortarFraction / 2;
      final bevel = _smoothstep(edge, edge + 0.08, inset);
      final inMortar = inset < edge;
      final surface = f.fbm(u, v, octaves: 4, cells: 8 * r.repeats);
      final grain = f.fbm(u, v, octaves: 2, cells: 64 * r.repeats);
      final tint = 0.82 + 0.36 * f.hash(col + row * 131, row, 7);
      if (inMortar) {
        px.height = 0.15 + 0.10 * surface;
        px.albedo = mortar.scaled(0.9 + 0.2 * surface);
        px.roughness = 0.95;
        px.ao = 0.56 + 0.12 * surface;
      } else {
        px.height = 0.15 + 0.85 * bevel - 0.08 * surface + 0.03 * grain;
        px.albedo = brick.scaled(tint * (0.94 + 0.12 * grain));
        px.roughness = 0.82 + 0.12 * surface;
        px.ao = 0.72 + 0.28 * bevel - 0.04 * (1 - grain);
      }
    });
  }

  static void _flagstones(_Field f) {
    final r = f.request;
    final cells = 3 * r.repeats;
    final stone = _Rgb.of(r.primary);
    final joint = _Rgb.of(r.secondary);
    f.each((u, v, px) {
      // Jittered grid: each cell's corner moves by a hashed offset so the
      // joints wander; the jitter is periodic because the hash wraps.
      final cx = (u * cells).floor();
      final cy = (v * cells).floor();
      var best = double.infinity;
      var second = double.infinity;
      var owner = 0;
      for (var j = -1; j <= 1; j++) {
        for (var i = -1; i <= 1; i++) {
          final gx = cx + i;
          final gy = cy + j;
          final wx = ((gx % cells) + cells) % cells;
          final wy = ((gy % cells) + cells) % cells;
          final jx = gx + 0.25 + 0.5 * f.hash(wx, wy, 3);
          final jy = gy + 0.25 + 0.5 * f.hash(wx, wy, 5);
          final dx = u * cells - jx;
          final dy = v * cells - jy;
          final d = dx * dx + dy * dy;
          if (d < best) {
            second = best;
            best = d;
            owner = wx + wy * 977;
          } else if (d < second) {
            second = d;
          }
        }
      }
      // Distance to the cell boundary ≈ difference of the two nearest sites.
      final ridge = math.sqrt(second) - math.sqrt(best);
      final jointW = 0.06;
      final chamfer = _smoothstep(jointW, jointW + 0.12, ridge);
      final surface = f.fbm(u, v, octaves: 5, cells: 6 * r.repeats);
      final tint = 0.8 + 0.4 * f.hash(owner, 11, 13);
      if (ridge < jointW) {
        px.height = 0.05 + 0.08 * surface;
        px.albedo = joint.scaled(0.85 + 0.3 * surface);
        px.roughness = 0.95;
        px.ao = 0.52 + 0.14 * surface;
      } else {
        px.height = 0.05 + 0.9 * chamfer + 0.12 * (surface - 0.5);
        px.albedo = stone.scaled(tint * (0.9 + 0.2 * surface));
        px.roughness = 0.62 + 0.25 * surface;
        px.ao = 0.74 + 0.26 * chamfer;
      }
    });
  }

  static void _planks(_Field f) {
    final r = f.request;
    final planks = 4 * r.repeats;
    final wood = _Rgb.of(r.primary);
    final dark = _Rgb.of(r.secondary);
    f.each((u, v, px) {
      final p = (u * planks).floor();
      final pu = u * planks - p;
      final gap = 0.035;
      final inGap = pu < gap / 2 || pu > 1 - gap / 2;
      final phase = f.hash(p, 1, 17);
      // Grain: rings along the plank, warped by low-frequency noise.
      final warp = f.fbm(u, v, octaves: 3, cells: 3 * r.repeats);
      final rings =
          0.5 + 0.5 * math.sin((v * 22 + warp * 6 + phase * 40) * math.pi);
      final fibre = f.fbm(u * 1, v * 8, octaves: 3, cells: 12 * r.repeats);
      final ringMix = 0.35 * rings + 0.25 * fibre;
      final tint = 0.85 + 0.3 * phase;
      if (inGap) {
        px.height = 0.0;
        px.albedo = dark.scaled(0.6);
        px.roughness = 0.9;
        px.ao = 0.48;
      } else {
        final edgeRelief = _smoothstep(
          gap / 2,
          gap * 2.2,
          math.min(pu, 1 - pu),
        );
        px.height = 0.7 + 0.12 * (1 - rings) + 0.05 * fibre;
        px.albedo = _Rgb.lerp(wood, dark, ringMix * 0.7).scaled(tint);
        px.roughness = 0.55 + 0.2 * rings;
        px.ao = (0.84 + 0.16 * edgeRelief - 0.05 * rings).clamp(0.65, 1.0);
      }
    });
  }

  static void _metalPlates(_Field f) {
    final r = f.request;
    final panels = 2 * r.repeats;
    final metal = _Rgb.of(r.primary);
    final seamColor = _Rgb.of(r.secondary);
    f.each((u, v, px) {
      final pu = u * panels - (u * panels).floor();
      final pv = v * panels - (v * panels).floor();
      final seam = 0.03;
      final du = math.min(pu, 1 - pu);
      final dv = math.min(pv, 1 - pv);
      final inSeam = du < seam / 2 || dv < seam / 2;
      // Rivets inset from every panel corner.
      const rivetInset = 0.09;
      const rivetRadius = 0.028;
      var rivet = 0.0;
      for (final ru in [rivetInset, 1 - rivetInset]) {
        for (final rv in [rivetInset, 1 - rivetInset]) {
          final d = math.sqrt((pu - ru) * (pu - ru) + (pv - rv) * (pv - rv));
          if (d < rivetRadius) {
            final t = d / rivetRadius;
            rivet = math.max(rivet, math.sqrt(math.max(0, 1 - t * t)));
          }
        }
      }
      final wear = f.fbm(u, v, octaves: 4, cells: 5 * r.repeats);
      // Directional scratches: stretched noise.
      final scratch = f.fbm(u * 1, v * 0.08, octaves: 2, cells: 90 * r.repeats);
      final scratchMask = _smoothstep(0.62, 0.7, scratch);
      final panelId = (u * panels).floor() + (v * panels).floor() * 31;
      final tint = 0.92 + 0.16 * f.hash(panelId, 2, 23);
      if (inSeam) {
        px.height = 0.2;
        px.albedo = seamColor;
        px.roughness = 0.75;
        px.metallic = 1.0;
        px.ao = 0.54;
      } else {
        final seamRelief = _smoothstep(seam / 2, seam * 2.4, math.min(du, dv));
        px.height =
            0.6 + 0.35 * rivet + 0.03 * (wear - 0.5) - 0.02 * scratchMask;
        px.albedo = metal.scaled(tint * (0.95 + 0.1 * wear));
        px.roughness = 0.32 + 0.25 * wear + 0.3 * scratchMask;
        px.metallic = 1.0;
        px.ao = (0.86 + 0.14 * seamRelief - 0.06 * scratchMask).clamp(0.6, 1.0);
      }
    });
  }

  static void _marble(_Field f) {
    final r = f.request;
    final base = _Rgb.of(r.primary);
    final vein = _Rgb.of(r.secondary);
    f.each((u, v, px) {
      final turb = f.fbm(u, v, octaves: 6, cells: 3 * r.repeats);
      // Integer half-period counts keep the vein wave periodic over the tile
      // (an odd multiple of π across u would leave a seam).
      final veinPhase =
          (u * 4 + v * 2) * math.pi * r.repeats + turb * 5 * math.pi;
      final veins = math.pow(0.5 + 0.5 * math.sin(veinPhase), 6).toDouble();
      final fine = f.fbm(u, v, octaves: 3, cells: 24 * r.repeats);
      final cloud = f.fbm(u, v, octaves: 4, cells: 2 * r.repeats);
      px.albedo = _Rgb.lerp(
        base.scaled(0.92 + 0.12 * cloud),
        vein,
        (veins * 0.85 + 0.1 * fine).clamp(0.0, 1.0),
      );
      px.height = 0.5 + 0.02 * fine - 0.03 * veins;
      px.roughness = 0.18 + 0.12 * veins + 0.05 * fine;
      px.ao = 1.0 - 0.10 * veins;
    });
  }

  static void _grass(_Field f) {
    final r = f.request;
    final green = _Rgb.of(r.primary);
    final dry = _Rgb.of(r.secondary);
    f.each((u, v, px) {
      final mounds = f.fbm(u, v, octaves: 3, cells: 4 * r.repeats);
      final clumps = f.fbm(u, v, octaves: 4, cells: 16 * r.repeats);
      final blades = f.fbm(u * 1, v * 3, octaves: 2, cells: 96 * r.repeats);
      final dryness = _smoothstep(0.55, 0.8, clumps);
      px.height = 0.3 + 0.3 * mounds + 0.25 * clumps + 0.15 * blades;
      px.albedo = _Rgb.lerp(green, dry, dryness).scaled(0.85 + 0.3 * blades);
      px.roughness = 0.9 + 0.1 * blades;
      px.ao = (0.62 + 0.22 * mounds + 0.16 * blades).clamp(0.55, 1.0);
    });
  }

  static void _cactus(_Field f) {
    final r = f.request;
    final crest = _Rgb.of(r.primary);
    final groove = _Rgb.of(r.secondary);
    const wool = _Rgb(.88, .79, .54);
    final ribs = 10 * r.repeats;
    final rows = 13 * r.repeats;
    f.each((u, v, px) {
      // Slightly wander the ribs without breaking the circumferential seam.
      final drift = f.noise(u, v, 4 * r.repeats, 31) - .5;
      final phase = u * ribs + .12 * drift;
      final column = phase.floor() % ribs;
      final x = phase - phase.floor() - .5;
      final ridge = .5 + .5 * math.cos(2 * math.pi * x);

      // Each crest has a staggered chain of soft wool pads. Wrap the cell
      // indices too, so the height, albedo and roughness tile together.
      final row = v * rows + f.hash(column, 0, 37);
      final y = row - row.floor() - .5;
      final variation = f.hash(column, row.floor() % rows, 41) - .5;
      final dy = (y + .22 * variation) * 1.25;
      final pad = 1.0 - _smoothstep(.001, .021, x * x + dy * dy);
      final fleck = f.fbm(u, v, octaves: 3, cells: 18 * r.repeats) - .5;
      final skin = _Rgb.lerp(
        groove,
        crest,
        .16 + .76 * ridge,
      ).scaled(1 + .12 * drift + .16 * fleck);
      px.height = .18 + .58 * ridge + .13 * pad + .055 * fleck;
      px.albedo = _Rgb.lerp(skin, wool, pad * (.72 + .24 * variation));
      px.roughness = .78 - .12 * ridge + .08 * fleck + .18 * pad;
      px.ao = .86 + .14 * ridge;
    });
  }

  static void _sandstone(_Field f) {
    final r = f.request;
    final light = _Rgb.of(r.primary);
    final dark = _Rgb.of(r.secondary);
    f.each((u, v, px) {
      final outcrop = f.fbm(u, v, octaves: 4, cells: 3 * r.repeats) - .5;
      final grains = f.fbm(u, v, octaves: 3, cells: 35 * r.repeats) - .5;
      // Warp the strata using low-frequency, periodic noise. Avoid sharp
      // contour lines, particularly on devices sampling only the base mip.
      final warp = f.noise(u, v, 2 * r.repeats, 43) - .5;
      final h = v * r.repeats + .17 * warp + .038 * outcrop;
      final band = math.sin(h * 8 * math.pi);
      final bedding = math.sin(h * 22 * math.pi + band);
      final silt = .11 * band + .055 * bedding;
      final tone = (.51 + .62 * outcrop + silt + .23 * grains).clamp(0.0, 1.0);
      px.albedo = _Rgb.lerp(dark, light, tone);
      px.height = .5 + .54 * outcrop + .58 * silt + .13 * grains;
      px.roughness = .87 - .08 * outcrop + .11 * grains;
      px.ao = .83 + .17 * tone;
    });
  }

  static void _rock(_Field f) {
    final r = f.request;
    final light = _Rgb.of(r.primary);
    final dark = _Rgb.of(r.secondary);
    final craters = 6 * r.repeats;
    f.each((u, v, px) {
      final terrain = f.fbm(u, v, octaves: 6, cells: 4 * r.repeats);
      var h = terrain;
      // Craters: periodic set of rims with bowls.
      for (var i = 0; i < craters; i++) {
        final cx = f.hash(i, 41, 3);
        final cy = f.hash(i, 43, 5);
        final radius = 0.04 + 0.1 * f.hash(i, 47, 7);
        var dx = (u - cx).abs();
        var dy = (v - cy).abs();
        if (dx > 0.5) dx = 1 - dx;
        if (dy > 0.5) dy = 1 - dy;
        final d = math.sqrt(dx * dx + dy * dy) / radius;
        if (d < 1.3) {
          final bowl = d < 1 ? -(1 - d * d) * 0.35 : 0;
          final rim = math.exp(-((d - 1) * (d - 1)) / 0.02) * 0.18;
          h += bowl + rim;
        }
      }
      final grit = f.fbm(u, v, octaves: 2, cells: 48 * r.repeats);
      px.height = (h * 0.8 + 0.1 * grit).clamp(0.0, 1.0);
      px.albedo = _Rgb.lerp(dark, light, px.height).scaled(0.9 + 0.2 * grit);
      px.roughness = 0.85 + 0.15 * grit;
      px.ao = (0.58 + 0.42 * px.height).clamp(0.52, 1.0);
    });
  }

  static void _fabric(_Field f) {
    final r = f.request;
    final base = _Rgb.of(r.primary);
    final shade = _Rgb.of(r.secondary);
    final weave = 48 * r.repeats;
    f.each((u, v, px) {
      final warp = 0.5 + 0.5 * math.sin(u * weave * 2 * math.pi);
      final weft = 0.5 + 0.5 * math.sin(v * weave * 2 * math.pi);
      final over = ((u * weave).floor() + (v * weave).floor()).isEven;
      final thread = over ? warp * 0.7 + weft * 0.3 : weft * 0.7 + warp * 0.3;
      final fuzz = f.fbm(u, v, octaves: 3, cells: 20 * r.repeats);
      px.height = 0.4 + 0.4 * thread + 0.1 * fuzz;
      px.albedo = _Rgb.lerp(
        shade,
        base,
        0.6 + 0.4 * thread,
      ).scaled(0.9 + 0.2 * fuzz);
      px.roughness = 0.95;
      px.ao = (0.68 + 0.32 * thread).clamp(0.62, 1.0);
    });
  }

  static void _plaster(_Field f) {
    final r = f.request;
    final base = _Rgb.of(r.primary);
    final stain = _Rgb.of(r.secondary);
    f.each((u, v, px) {
      final trowel = f.fbm(u, v, octaves: 4, cells: 3 * r.repeats);
      final fine = f.fbm(u, v, octaves: 3, cells: 40 * r.repeats);
      final staining = _smoothstep(0.6, 0.85, trowel);
      px.height = 0.5 + 0.06 * (trowel - 0.5) + 0.02 * (fine - 0.5);
      px.albedo = _Rgb.lerp(
        base,
        stain,
        staining * 0.5,
      ).scaled(0.95 + 0.08 * fine);
      px.roughness = 0.85 + 0.1 * fine;
      px.ao = (0.93 + 0.07 * fine).clamp(0.88, 1.0);
    });
  }

  static void _sand(_Field f) {
    final r = f.request;
    final light = _Rgb.of(r.primary);
    final shade = _Rgb.of(r.secondary);
    f.each((u, v, px) {
      final warp = f.fbm(u, v, octaves: 3, cells: 2 * r.repeats);
      final ripplePhase =
          (v * 14 + u * 4) * math.pi * r.repeats + warp * 2.5 * math.pi;
      final ripples = 0.5 + 0.5 * math.sin(ripplePhase);
      final grains = f.fbm(u, v, octaves: 2, cells: 80 * r.repeats);
      px.height = 0.35 + 0.35 * ripples + 0.1 * grains + 0.1 * warp;
      px.albedo = _Rgb.lerp(
        shade,
        light,
        0.55 + 0.45 * ripples,
      ).scaled(0.95 + 0.1 * grains);
      px.roughness = 0.92 + 0.08 * grains;
      px.ao = (0.78 + 0.22 * ripples).clamp(0.74, 1.0);
    });
  }

  static void _sciFiGrating(_Field f) {
    final r = f.request;
    final cells = 2 * r.repeats;
    final metal = _Rgb.of(r.primary);
    final recess = _Rgb.of(r.secondary);
    f.each((u, v, px) {
      final cu = u * cells - (u * cells).floor();
      final cv = v * cells - (v * cells).floor();
      final frameDist = math.min(
        math.min(cu, 1.0 - cu),
        math.min(cv, 1.0 - cv),
      );
      final crossRibDist = math.min((cu - 0.5).abs(), (cv - 0.5).abs());
      final wear = f.fbm(u, v, octaves: 3, cells: 8 * r.repeats);

      // Outer structural frame or central cross-rib:
      if (frameDist < 0.11 || crossRibDist < 0.055) {
        final bevel = frameDist < 0.11
            ? _smoothstep(0.015, 0.055, frameDist)
            : _smoothstep(0.008, 0.032, crossRibDist);
        // Subtle diamond tread bumps along structural frame:
        final treadPhaseU = math.sin(u * cells * 16.0 * math.pi).abs();
        final treadPhaseV = math.sin(v * cells * 16.0 * math.pi).abs();
        final tread = _smoothstep(0.62, 0.92, treadPhaseU * treadPhaseV);
        px.height = 0.68 + 0.22 * bevel + 0.08 * tread + 0.02 * (wear - 0.5);
        px.albedo = metal.scaled(0.88 + 0.18 * bevel + 0.08 * tread);
        px.metallic = 0.92;
        px.roughness = (0.34 + 0.20 * (1.0 - tread) + 0.10 * wear).clamp(
          0.18,
          0.75,
        );
        px.ao = 0.80 + 0.20 * bevel;
        return;
      }

      // Recessed louver / slot grid inside each sub-quadrant:
      final slotPhase = 0.5 + 0.5 * math.cos(cv * 12.0 * 2.0 * math.pi);
      final barMask = _smoothstep(0.32, 0.68, slotPhase);
      px.height = 0.08 + 0.44 * barMask;
      px.albedo = _Rgb.lerp(recess.scaled(0.45), metal.scaled(0.76), barMask);
      px.metallic = 0.35 + 0.55 * barMask;
      px.roughness = 0.78 - 0.34 * barMask + 0.08 * wear;
      px.ao = 0.32 + 0.52 * barMask;
    });
  }

  static void _techPanels(_Field f) {
    final r = f.request;
    final bays = 2 * r.repeats;
    final armor = _Rgb.of(r.primary);
    final groove = _Rgb.of(r.secondary);
    f.each((u, v, px) {
      final bx = (u * bays).floor();
      final by = (v * bays).floor();
      final pu = u * bays - bx;
      final pv = v * bays - by;

      final du = math.min(pu, 1.0 - pu);
      final dv = math.min(pv, 1.0 - pv);
      final edge = math.min(du, dv);

      // Asymmetric sub-panel seam inside each bay for architectural interest:
      final splitU = 0.35 + 0.30 * f.hash(bx, by, 41);
      final hasSubSplit = f.hash(bx, by, 43) > 0.30;
      final subDist = hasSubSplit && pv > 0.18 && pv < 0.82
          ? (pu - splitU).abs()
          : 1.0;

      final seamDist = math.min(edge, subDist);
      final brushed = f.fbm(u, v * 0.25, octaves: 3, cells: 24 * r.repeats);
      final grain = f.fbm(u, v, octaves: 4, cells: 6 * r.repeats);
      final bayTint = 0.90 + 0.18 * f.hash(bx + by * 19, 7, 53);

      // Corner fastener dimples:
      const inset = 0.085;
      const rad = 0.024;
      var dimple = 0.0;
      for (final cx in const [inset, 1.0 - inset]) {
        for (final cy in const [inset, 1.0 - inset]) {
          final d = math.sqrt((pu - cx) * (pu - cx) + (pv - cy) * (pv - cy));
          if (d < rad) {
            dimple = 1.0 - (d / rad);
          }
        }
      }

      if (seamDist < 0.022) {
        px.height = 0.10;
        px.albedo = groove.scaled(0.58);
        px.metallic = 0.72;
        px.roughness = 0.68;
        px.ao = 0.42;
      } else {
        final chamfer = _smoothstep(0.022, 0.068, seamDist);
        px.height =
            (0.22 + 0.68 * chamfer - 0.26 * dimple + 0.05 * (brushed - 0.5))
                .clamp(0.05, 1.0);
        px.albedo = _Rgb.lerp(
          groove,
          armor,
          0.25 + 0.75 * chamfer,
        ).scaled(bayTint * (0.94 + 0.12 * brushed));
        px.metallic = 0.86;
        px.roughness = (0.28 + 0.18 * grain + 0.14 * (1.0 - chamfer)).clamp(
          0.16,
          0.68,
        );
        px.ao = (0.64 + 0.36 * chamfer - 0.18 * dimple).clamp(0.45, 1.0);
      }
    });
  }

  static void _carbonHex(_Field f) {
    final r = f.request;
    final cols = 6 * r.repeats;
    final rows = 6 * r.repeats;
    final hi = _Rgb.of(r.primary);
    final lo = _Rgb.of(r.secondary);
    f.each((u, v, px) {
      // Seamless staggered brick/hex-cell lattice with integer periodic wrap:
      final gx = u * cols;
      final gy = v * rows;
      var best = 1e9;
      var second = 1e9;
      var cellParity = 0;
      final ix = gx.floor();
      final iy = gy.floor();
      for (var dy = -1; dy <= 1; dy++) {
        final ry = iy + dy;
        final wy = ((ry % rows) + rows) % rows;
        final shift = (wy.isOdd) ? 0.5 : 0.0;
        for (var dx = -1; dx <= 1; dx++) {
          final rx = ix + dx;
          final wx = ((rx % cols) + cols) % cols;
          final sx = rx + 0.5 + shift - (rx + shift >= cols ? 0.0 : 0.0);
          final sy = ry + 0.5;
          final ddx = gx - sx;
          final ddy = (gy - sy) * 0.88;
          final d2 = ddx * ddx + ddy * ddy;
          if (d2 < best) {
            second = best;
            best = d2;
            cellParity = (wx + wy) & 1;
          } else if (d2 < second) {
            second = d2;
          }
        }
      }
      final border = math.sqrt(second) - math.sqrt(best);
      final bevel = _smoothstep(0.03, 0.16, border);
      final weaveAngle = cellParity == 0 ? (u + v) : (u - v + 1.0);
      final microWeave =
          0.5 + 0.5 * math.cos(weaveAngle * cols * 4.0 * 2.0 * math.pi);
      px.height = 0.20 + 0.62 * bevel + 0.12 * microWeave;
      px.albedo = _Rgb.lerp(
        lo,
        hi,
        (0.35 + 0.45 * bevel + 0.20 * microWeave) *
            (cellParity == 0 ? 1.0 : 0.88),
      );
      px.metallic = 0.55 + 0.25 * bevel;
      px.roughness = cellParity == 0
          ? (0.22 + 0.14 * (1.0 - microWeave))
          : (0.36 + 0.14 * microWeave);
      px.ao = 0.55 + 0.45 * bevel;
    });
  }

  static void _gasGiantBands(_Field f) {
    final r = f.request;
    final zoneColor = _Rgb.of(r.primary);
    final beltColor = _Rgb.of(r.secondary);
    f.each((u, v, px) {
      // Periodic Kelvin-Helmholtz shear turbulence along latitude `v`:
      final macroShear = f.fbm(u, v, octaves: 4, cells: 3 * r.repeats);
      final eddy = f.fbm(u * 2.0, v, octaves: 3, cells: 8 * r.repeats);
      final latWarp =
          v +
          0.045 * math.sin(u * 2.0 * math.pi * r.repeats + macroShear * 5.0) +
          0.025 * (eddy - 0.5);

      final band1 = 0.5 + 0.5 * math.cos(latWarp * 6.0 * 2.0 * math.pi * r.repeats);
      final band2 = 0.5 + 0.5 * math.sin(latWarp * 11.0 * 2.0 * math.pi * r.repeats);
      var mix = (0.65 * band1 + 0.35 * band2).clamp(0.0, 1.0);

      // Anticyclonic storm oval (Great Red/Blue Spot analog) centered cleanly inside tile:
      final su = ((u - 0.62 + 1.5) % 1.0) - 0.5;
      final sv = v - 0.58;
      final ovalDist = math.sqrt((su * su) / (0.11 * 0.11) + (sv * sv) / (0.055 * 0.055));
      if (ovalDist < 1.0) {
        final swirl = 0.5 + 0.5 * math.cos((1.0 - ovalDist) * 4.0 * math.pi);
        final weight = _smoothstep(1.0, 0.2, ovalDist);
        mix = (mix * (1.0 - weight) + (0.25 + 0.65 * swirl) * weight).clamp(
          0.0,
          1.0,
        );
      }

      px.height = 0.42 + 0.32 * mix + 0.14 * eddy;
      px.albedo = _Rgb.lerp(
        beltColor,
        zoneColor,
        mix,
      ).scaled(0.92 + 0.14 * eddy);
      px.metallic = 0.0;
      px.roughness = 0.68 + 0.20 * (1.0 - mix);
      px.ao = 0.88 + 0.12 * mix;
    });
  }

  static void _sciFiTrimSheet(_Field f) {
    final r = f.request;
    final hull = _Rgb.of(r.primary);
    final accent = _Rgb.of(r.secondary);
    f.each((u, v, px) {
      final wear = f.fbm(u, v, octaves: 3, cells: 8 * r.repeats);
      final brush = f.fbm(u * 2.0, v * 0.25, octaves: 2, cells: 48 * r.repeats);

      // Horizontal seam grooves separating the 5 architectural trim bands
      // (including top/bottom wrap at v=0 / v=1 so vertical tiling is seamless).
      const cuts = <double>[0.0, 0.18, 0.48, 0.64, 0.78, 1.0];
      var minCutDist = 1.0;
      for (final c in cuts) {
        final d = (v - c).abs();
        if (d < minCutDist) minCutDist = d;
      }
      final seamBevel = _smoothstep(0.004, 0.014, minCutDist);

      if (minCutDist < 0.004) {
        px.height = 0.10;
        px.albedo = hull.scaled(0.38);
        px.metallic = 0.70;
        px.roughness = 0.72;
        px.ao = 0.46;
        return;
      }

      if (v < 0.18) {
        // Band 0: Ribbed kickplate / heavy floor trim.
        final ribs = 16 * r.repeats;
        final ru = (u * ribs) - (u * ribs).floor();
        final ribShape = _smoothstep(0.14, 0.34, math.min(ru, 1.0 - ru));
        px.height = (0.32 + 0.50 * ribShape) * seamBevel + 0.04 * brush;
        px.albedo = hull.scaled((0.72 + 0.24 * ribShape) * (0.94 + 0.10 * wear));
        px.metallic = 0.86;
        px.roughness = 0.34 + 0.20 * (1.0 - ribShape) + 0.08 * wear;
        px.ao = (0.56 + 0.44 * ribShape * seamBevel).clamp(0.48, 1.0);
      } else if (v < 0.48) {
        // Band 1: Modular chamfered bulkhead bays with corner fasteners.
        final bays = 4 * r.repeats;
        final bu = (u * bays) - (u * bays).floor();
        final bv = (v - 0.18) / 0.30;
        final edge = math.min(
          math.min(bu, 1.0 - bu),
          math.min(bv, 1.0 - bv),
        );
        final chamfer = _smoothstep(0.03, 0.11, edge);
        var fastener = 0.0;
        for (final fu in const <double>[0.10, 0.90]) {
          for (final fv in const <double>[0.16, 0.84]) {
            final d = math.sqrt((bu - fu) * (bu - fu) + (bv - fv) * (bv - fv));
            if (d < 0.035) {
              fastener = 1.0 - d / 0.035;
            }
          }
        }
        px.height =
            (0.28 + 0.58 * chamfer - 0.24 * fastener) * seamBevel +
            0.03 * brush;
        px.albedo = hull.scaled(
          (0.84 + 0.16 * chamfer - 0.18 * fastener) * (0.95 + 0.08 * wear),
        );
        px.metallic = 0.88;
        px.roughness = 0.28 + 0.14 * brush + 0.18 * fastener;
        px.ao = (0.62 + 0.38 * chamfer - 0.22 * fastener).clamp(0.50, 1.0);
      } else if (v < 0.64) {
        // Band 2: Recessed ventilation louvers.
        final slats = 8 * r.repeats;
        final su = (u * slats) - (u * slats).floor();
        final lv = (v - 0.48) / 0.16;
        final louver = 0.5 + 0.5 * math.sin(lv * 4.0 * 2.0 * math.pi);
        final inFrame = su < 0.08 || su > 0.92;
        if (inFrame) {
          px.height = 0.76 * seamBevel;
          px.albedo = hull.scaled(0.88);
          px.metallic = 0.85;
          px.roughness = 0.32 + 0.10 * wear;
          px.ao = 0.88;
        } else {
          px.height = (0.16 + 0.46 * louver) * seamBevel;
          px.albedo = _Rgb.lerp(accent.scaled(0.35), hull, louver * 0.75);
          px.metallic = 0.78;
          px.roughness = 0.42 + 0.24 * (1.0 - louver);
          px.ao = (0.48 + 0.44 * louver).clamp(0.46, 1.0);
        }
      } else if (v < 0.78) {
        // Band 3: Diagonal hazard chevron warning strip (dielectric painted coat).
        final phase = (u * 12.0 * r.repeats + (v - 0.64) * 18.0) % 1.0;
        final stripe = _smoothstep(0.46, 0.54, (phase - 0.5).abs() * 2.0);
        px.height = (0.68 + 0.06 * stripe) * seamBevel + 0.02 * wear;
        px.albedo = _Rgb.lerp(
          accent,
          hull.scaled(0.28),
          stripe,
        ).scaled(0.92 + 0.12 * wear);
        px.metallic = 0.14;
        px.roughness = 0.44 + 0.20 * wear;
        px.ao = (0.82 + 0.18 * seamBevel).clamp(0.70, 1.0);
      } else {
        // Band 4: Brushed structural flange / crown beam.
        final bv = (v - 0.78) / 0.22;
        final ridge = 1.0 - (bv - 0.5).abs() * 1.4;
        px.height = (0.52 + 0.34 * ridge.clamp(0.0, 1.0)) * seamBevel + 0.03 * brush;
        px.albedo = _Rgb.lerp(hull, accent, 0.18).scaled(0.92 + 0.10 * brush);
        px.metallic = 0.92;
        px.roughness = 0.24 + 0.12 * brush + 0.08 * wear;
        px.ao = (0.76 + 0.24 * seamBevel).clamp(0.66, 1.0);
      }
    });
  }

  static void _voronoiCrystal(_Field f) {
    final base = _Rgb.of(f.request.primary);
    final vein = _Rgb.of(f.request.secondary);
    final cells = math.max(3, f.request.repeats);
    f.each((u, v, px) {
      final cell = f.voronoi(u, v, cells, 610);
      final edge = _smoothstep(0.02, 0.14, cell.edge);
      final facet = 0.78 + 0.34 * cell.cellId;
      final sparkle = f.fbm(u, v, octaves: 3, cells: cells * 3);
      px.height = 0.25 + 0.65 * edge * (0.75 + 0.25 * cell.cellId) + 0.10 * sparkle;
      final crystalRgb = base.scaled(facet);
      px.albedo = _Rgb.lerp(vein, crystalRgb, edge);
      px.roughness = 0.14 + 0.34 * (1.0 - edge) + 0.08 * sparkle;
      px.metallic = 0.08 + 0.14 * edge;
      px.ao = 0.72 + 0.28 * edge;
    });
  }

  static void _magmaCracks(_Field f) {
    final rock = _Rgb.of(f.request.primary);
    final magma = _Rgb.of(f.request.secondary);
    final cells = math.max(3, f.request.repeats);
    f.each((u, v, px) {
      final warpU = (u + (f.fbm(u, v, octaves: 3, cells: cells * 2) - 0.5) * 0.06) % 1.0;
      final warpV = (v + (f.fbm(u + 0.37, v + 0.19, octaves: 3, cells: cells * 2) - 0.5) * 0.06) % 1.0;
      final cell = f.voronoi(warpU < 0 ? warpU + 1.0 : warpU, warpV < 0 ? warpV + 1.0 : warpV, cells, 720);
      final plate = _smoothstep(0.03, 0.15, cell.edge);
      final rockGrain = f.fbm(u, v, octaves: 4, cells: cells * 4);
      final glowHeat = 1.0 - _smoothstep(0.0, 0.16, cell.edge);
      px.height = 0.12 + 0.72 * plate + 0.16 * rockGrain;
      final basalt = rock.scaled(0.70 + 0.40 * rockGrain);
      final molten = magma.scaled(1.15 + 0.25 * (1.0 - cell.edge));
      px.albedo = _Rgb.lerp(basalt, molten, glowHeat);
      px.roughness = 0.88 - 0.64 * glowHeat;
      px.metallic = 0.06;
      px.ao = 0.55 + 0.45 * plate;
    });
  }

  static void _mossyCobble(_Field f) {
    final stone = _Rgb.of(f.request.primary);
    final moss = _Rgb.of(f.request.secondary);
    final cells = math.max(4, f.request.repeats);
    f.each((u, v, px) {
      final cell = f.voronoi(u, v, cells, 830);
      final cobble = _smoothstep(0.05, 0.19, cell.edge);
      final grain = f.fbm(u, v, octaves: 4, cells: cells * 3);
      final mossPatch = _smoothstep(0.35, 0.72, f.fbm(u + 0.13, v + 0.41, octaves: 3, cells: cells));
      final mossMask = ((1.0 - cobble) * 0.9 + mossPatch * (1.0 - cobble * 0.65)).clamp(0.0, 1.0);
      px.height = 0.18 + 0.68 * cobble + 0.14 * grain;
      final stoneCol = stone.scaled(0.76 + 0.34 * cell.cellId + 0.10 * (grain - 0.5));
      final mossCol = moss.scaled(0.78 + 0.38 * grain);
      px.albedo = _Rgb.lerp(stoneCol, mossCol, mossMask);
      px.roughness = 0.74 + 0.20 * mossMask;
      px.metallic = 0.02;
      px.ao = 0.48 + 0.52 * cobble;
    });
  }

  static void _treeBark(_Field f) {
    final ridge = _Rgb.of(f.request.primary);
    final furrow = _Rgb.of(f.request.secondary);
    final cells = math.max(4, f.request.repeats);
    f.each((u, v, px) {
      // The same warped coordinates drive both the deep folds and the
      // finer splits. Integer periods keep all channels continuous at UV0.
      final warp = f.fbm(u, v, octaves: 3, cells: cells) - .5;
      final x = u + .09 * warp;
      final major = f.fbm(
        x,
        v,
        octaves: 4,
        cells: cells * 3,
        cellsY: (cells * .75).round(),
      );
      final grain = f.noise(x, v, cells * 12, 910, cellsY: cells * 2);
      final fibers = f.noise(x, v, cells * 24, 926, cellsY: cells * 6);
      final fold = _smoothstep(.30, .74, major);
      // Interrupt the grooves where the trunk swells. The narrow splits
      // catch less skylight without painting a directional shadow on bark.
      final split = (1 - _smoothstep(.10, .32, grain)) * (1 - .65 * fold);
      final relief = .14 + .68 * fold + .10 * grain + .08 * fibers;
      px.height = relief - .12 * split;
      px.albedo = _Rgb.lerp(furrow, ridge, fold).scaled(
        .80 + .20 * grain + .14 * fibers - .12 * split,
      );
      px.roughness = .92 - .12 * fold + .05 * (fibers - .5) + .04 * split;
      px.metallic = 0.0;
      px.ao = .44 + .56 * fold - .12 * split;
    });
  }

  static void _broadleaf(_Field f) {
    final r = f.request;
    final sun = _Rgb.of(r.primary);
    final shade = _Rgb.of(r.secondary);
    final cells = math.max(4, r.repeats);
    // Two leaves per cell. Precompute their orientations once per tile.
    // Maximum extent plus jitter stays below one cell on either axis.
    final leaves = [
      for (var i = 0; i < cells * cells * 2; ++i)
        _Leaf(f, i % cells, i ~/ cells),
    ];
    f.each((u, v, px) {
      final clump = f.fbm(u, v, octaves: 3, cells: 3);
      final x = u * cells;
      final y = v * cells;
      final ix = x.floor();
      final iy = y.floor();
      var height = 0.0;
      var tint = 0.0;
      for (var j = iy - 1; j <= iy + 1; ++j) {
        for (var i = ix - 1; i <= ix + 1; ++i) {
          final start = (j % cells) * cells + i % cells;
          for (var k = start; k < leaves.length; k += cells * cells) {
            final leaf = leaves[k];
            final dx = x - i - leaf.x;
            final dy = y - j - leaf.y;
            final along = (dx * leaf.c + dy * leaf.s) / leaf.length;
            if (along.abs() >= 1) continue;
            final across = (dy * leaf.c - dx * leaf.s) / leaf.width;
            final fold = 1 - along * along - across.abs();
            if (fold <= 0) continue;
            final edge = _smoothstep(0, .20, fold);
            final h = edge * (.34 + .34 * leaf.depth + .32 * fold);
            if (h <= height) continue;
            height = h;
            tint = edge * (.31 + .36 * leaf.depth + .15 * fold + .13 * across);
          }
        }
      }
      final undergrowth = f.noise(u, v, cells * 3, 137);
      final tone = (.54 * clump + .69 * tint + .20 * undergrowth - .15)
          .clamp(0.0, 1.0);
      px.albedo = _Rgb.lerp(shade, sun, tone);
      px.height = .18 + .40 * clump + .32 * height;
      px.roughness = .92 - .22 * height;
      px.ao = .65 + .13 * clump + .22 * height;
    });
  }

  static void _brushedGold(_Field f) {
    final gold = _Rgb.of(f.request.primary);
    final shadow = _Rgb.of(f.request.secondary);
    final streaks = math.max(8, f.request.repeats * 4);
    f.each((u, v, px) {
      // Fine horizontal anisotropic brushing streaks.
      final brush = f.noise(u, v, (streaks * .375).round(), 940, cellsY: streaks * 3);
      final micro = f.fbm(u, v, octaves: 3, cells: streaks ~/ 4, cellsY: streaks);
      final sheen = 0.45 * brush + 0.55 * micro;
      px.height = 0.42 + 0.16 * sheen;
      px.albedo = _Rgb.lerp(shadow, gold, 0.35 + 0.65 * sheen);
      px.roughness = 0.20 + 0.16 * (1.0 - sheen);
      px.metallic = 0.94;
      px.ao = 0.90 + 0.10 * sheen;
    });
  }

  static void _circuitNeon(_Field f) {
    final board = _Rgb.of(f.request.primary);
    final trace = _Rgb.of(f.request.secondary);
    final grid = math.max(4, f.request.repeats);
    f.each((u, v, px) {
      final gx = u * grid;
      final gy = v * grid;
      final ix = gx.floor();
      final iy = gy.floor();
      final fx = gx - ix;
      final fy = gy - iy;
      final h = f.hash(ix % grid, iy % grid, 980);
      final diag = ((fx - fy).abs() < 0.065) && h > 0.52;
      final horiz = (fy - 0.5).abs() < 0.055 && h <= 0.68;
      final vert = (fx - 0.5).abs() < 0.055 && h >= 0.32;
      final dx = fx - 0.5;
      final dy = fy - 0.5;
      final distCenter = math.sqrt(dx * dx + dy * dy);
      final via = distCenter < 0.14 && h > 0.42;
      final isTrace = diag || horiz || vert || via;
      final micro = f.noise(u, v, grid * 4, 985);
      px.height = isTrace ? (via ? 0.86 : 0.72) : (0.28 + 0.08 * micro);
      px.albedo = isTrace
          ? trace.scaled(via ? 1.15 : 0.95)
          : board.scaled(0.82 + 0.24 * micro);
      px.roughness = isTrace ? 0.22 : 0.62;
      px.metallic = isTrace ? 0.86 : 0.18;
      px.ao = isTrace ? 1.0 : 0.74;
    });
  }

  static double _smoothstep(double a, double b, double x) {
    final t = ((x - a) / (b - a)).clamp(0.0, 1.0);
    return t * t * (3 - 2 * t);
  }
}

final class _Leaf {
  _Leaf(_Field field, int i, int j)
    : x = .20 + .60 * field.hash(i, j, 120),
      y = .20 + .60 * field.hash(i, j, 121),
      length = .47 + .21 * field.hash(i, j, 122),
      width = .20 + .14 * field.hash(i, j, 123),
      depth = field.hash(i, j, 124) {
    final angle = math.pi * 2 * field.hash(i, j, 125);
    c = math.cos(angle);
    s = math.sin(angle);
  }
  final double x, y, length, width, depth;
  late final double c, s;
}

/// One texel's authored values before encoding.
class _Texel {
  double height = 0.5;
  _Rgb albedo = const _Rgb(0.5, 0.5, 0.5);
  double roughness = 0.8;
  double metallic = 0.0;
  double ao = 1.0;
}

/// The working buffers of one texture set plus periodic noise helpers.
class _Field {
  _Field(this.size, this.request)
    : _height = Float32List(size * size),
      _albedo = Uint8List(size * size * 4),
      _rough = Uint8List(size * size * 4);

  final int size;
  final PbrTextureRequest request;
  final Float32List _height;
  final Uint8List _albedo;
  final Uint8List _rough;

  void each(void Function(double u, double v, _Texel px) author) {
    final px = _Texel();
    for (var y = 0; y < size; y++) {
      final v = (y + 0.5) / size;
      for (var x = 0; x < size; x++) {
        final u = (x + 0.5) / size;
        px
          ..height = 0.5
          ..albedo = const _Rgb(0.5, 0.5, 0.5)
          ..roughness = 0.8
          ..metallic = 0.0
          ..ao = 1.0;
        author(u, v, px);
        final i = y * size + x;
        _height[i] = px.height.clamp(0.0, 1.0);
        final o = i * 4;
        _albedo[o] = _byte(px.albedo.r);
        _albedo[o + 1] = _byte(px.albedo.g);
        _albedo[o + 2] = _byte(px.albedo.b);
        _albedo[o + 3] = 255;
        _rough[o] = _byte(px.ao);
        _rough[o + 1] = _byte(px.roughness);
        _rough[o + 2] = _byte(px.metallic);
        _rough[o + 3] = 255;
      }
    }
  }

  Uint8List albedoBytes() => _albedo;
  Uint8List metallicRoughnessBytes() => _rough;

  /// Central differences on the wrapped height field, OpenGL encoding.
  Uint8List normalBytes(double strength) {
    final out = Uint8List(size * size * 4);
    // Relief in texels: a full 0→1 step over one texel is a 45° slope at
    // strength 1 when the tile is 512 px, scaled so results match across
    // sizes.
    final k = strength * size / 512 * 2.2;
    for (var y = 0; y < size; y++) {
      final up = (y - 1 + size) % size;
      final down = (y + 1) % size;
      for (var x = 0; x < size; x++) {
        final left = (x - 1 + size) % size;
        final right = (x + 1) % size;
        final gx = _height[y * size + right] - _height[y * size + left];
        final gr = _height[down * size + x] - _height[up * size + x];
        var nx = -gx * k;
        var ny = gr * k; // +G points toward the top image row (GL).
        var nz = 1.0;
        final len = math.sqrt(nx * nx + ny * ny + nz * nz);
        nx /= len;
        ny /= len;
        nz /= len;
        final o = (y * size + x) * 4;
        out[o] = _byte(nx * 0.5 + 0.5);
        out[o + 1] = _byte(ny * 0.5 + 0.5);
        out[o + 2] = _byte(nz * 0.5 + 0.5);
        out[o + 3] = 255;
      }
    }
    return out;
  }

  /// Deterministic hash in [0, 1).
  double hash(int x, int y, int salt) {
    var h = x * 374761393 + y * 668265263 + (request.seed + salt) * 2147483647;
    h = (h ^ (h >> 13)) * 1274126177;
    h = h ^ (h >> 16);
    return (h & 0xFFFFFF) / 0x1000000;
  }

  /// Periodic value noise with independent whole-cell periods on each axis.
  double noise(double u, double v, int cells, int salt, {int? cellsY}) {
    final x = u * cells;
    final rows = cellsY ?? cells;
    final y = v * rows;
    final x0 = x.floor();
    final y0 = y.floor();
    final fx = x - x0;
    final fy = y - y0;
    final sx = fx * fx * (3 - 2 * fx);
    final sy = fy * fy * (3 - 2 * fy);
    int wrapX(int a) => a % cells;
    int wrapY(int a) => a % rows;
    final a = hash(wrapX(x0), wrapY(y0), salt);
    final b = hash(wrapX(x0 + 1), wrapY(y0), salt);
    final c = hash(wrapX(x0), wrapY(y0 + 1), salt);
    final d = hash(wrapX(x0 + 1), wrapY(y0 + 1), salt);
    final top = a + (b - a) * sx;
    final bottom = c + (d - c) * sx;
    return top + (bottom - top) * sy;
  }

  /// Fractal sum of [octaves] periodic noises, normalized to [0, 1].
  double fbm(double u, double v, {required int octaves, required int cells, int? cellsY}) {
    var sum = 0.0;
    var amplitude = 1.0;
    var total = 0.0;
    var c = cells;
    var rows = cellsY ?? cells;
    for (var i = 0; i < octaves; i++) {
      sum += amplitude * noise(u, v, c, 100 + i, cellsY: rows);
      total += amplitude;
      amplitude *= 0.5;
      c *= 2;
      rows *= 2;
    }
    return sum / total;
  }

  /// Periodic 2D Voronoi cellular noise returning distance to nearest feature
  /// point ([f1]), crisp border distance ([edge] = f2 - f1), and deterministic
  /// per-cell hash ([cellId] in `[0, 1)`).
  ({double f1, double edge, double cellId}) voronoi(
    double u,
    double v,
    int cells,
    int salt,
  ) {
    final x = u * cells;
    final y = v * cells;
    final ix = x.floor();
    final iy = y.floor();
    int wrap(int a) => ((a % cells) + cells) % cells;
    var d1 = 1e9;
    var d2 = 1e9;
    var bestId = 0.0;
    for (var dy = -1; dy <= 1; dy++) {
      for (var dx = -1; dx <= 1; dx++) {
        final cx = ix + dx;
        final cy = iy + dy;
        final wx = wrap(cx);
        final wy = wrap(cy);
        final px = cx + 0.12 + 0.76 * hash(wx, wy, salt);
        final py = cy + 0.12 + 0.76 * hash(wx, wy, salt + 17);
        final ox = x - px;
        final oy = y - py;
        final d = math.sqrt(ox * ox + oy * oy);
        if (d < d1) {
          d2 = d1;
          d1 = d;
          bestId = hash(wx, wy, salt + 53);
        } else if (d < d2) {
          d2 = d;
        }
      }
    }
    return (f1: d1, edge: (d2 - d1).clamp(0.0, 1.0), cellId: bestId);
  }

  static int _byte(double v) => (v.clamp(0.0, 1.0) * 255).round();
}

class _Rgb {
  const _Rgb(this.r, this.g, this.b);

  factory _Rgb.of(int argb) => _Rgb(
    ((argb >> 16) & 255) / 255,
    ((argb >> 8) & 255) / 255,
    (argb & 255) / 255,
  );

  final double r, g, b;

  _Rgb scaled(double k) => _Rgb(r * k, g * k, b * k);

  static _Rgb lerp(_Rgb a, _Rgb b, double t) =>
      _Rgb(a.r + (b.r - a.r) * t, a.g + (b.g - a.g) * t, a.b + (b.b - a.b) * t);
}
