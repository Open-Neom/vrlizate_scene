import 'dart:math' as math;

import 'package:vector_math/vector_math.dart' as vm;
import 'package:vrlizate_avatar/vrlizate_avatar.dart';

import 'vr_avatar_geometry.dart';

enum VrAvatarSurface { body, shade, accent, ink, pearl, shadow, skin, hair, iris }

/// Localized idle-animation role evaluated in place on retained instance slots.
enum VrAvatarMotion {
  ground,
  body,
  head,
  leftArm,
  rightArm,
  leftLeg,
  rightLeg,
  leftFeature,
  rightFeature,
  crownFeature,
  tail,
  hoverCore,
}

/// One retained instance; its ID and batch stay stable during recolor/resize.
class VrAvatarPart {
  const VrAvatarPart({
    required this.id,
    required this.shape,
    required this.surface,
    required this.transform,
    required this.pivot,
    this.motion = VrAvatarMotion.body,
    this.nearOnly = false,
  });

  final String id;
  final VrAvatarShape shape;
  final VrAvatarSurface surface;
  final vm.Matrix4 transform;
  final vm.Vector3 pivot;
  final VrAvatarMotion motion;
  final bool nearOnly;
}

/// CPU-only authoring plan. Coordinates use meters, +Y up, +Z facing forward.
///
/// All shapes fit their unit bounds. The complete silhouette is fitted to the
/// requested height with its lowest point at y=0; enlarged ears/foliage are
/// included. Width/depth are capped for a shared 2.8 m presentation space.
/// [bounds] is conservative and includes all near-detail pieces.
class VrAvatarPlan {
  VrAvatarPlan._(this.parts, this.bounds, this.horizontalRadius);

  final List<VrAvatarPart> parts;
  final vm.Aabb3 bounds;
  final double horizontalRadius;

  Iterable<VrAvatarPart> partsFor(VrAvatarDetail detail) =>
      parts.where((part) => detail == VrAvatarDetail.near || !part.nearOnly);

  int triangleCount(VrAvatarDetail detail) =>
      partsFor(detail).length * (detail == VrAvatarDetail.near ? 224 : 48);

  int batchCount(VrAvatarDetail detail) =>
      partsFor(detail).map((part) => (part.shape, part.surface)).toSet().length;

  static VrAvatarPlan build(VrAvatarAppearance appearance) =>
      _AvatarAuthor(appearance).build();
}

class _AvatarAuthor {
  _AvatarAuthor(this.appearance);
  final VrAvatarAppearance appearance;
  final _parts = <VrAvatarPart>[];
  late final h = appearance.headScale;
  late final f = appearance.featureScale;
  late final species = appearance.species;
  static const round = VrAvatarShape.round;
  static const petal = VrAvatarShape.petal;
  static const box = VrAvatarShape.softBox;
  static const body = VrAvatarSurface.body;
  static const shade = VrAvatarSurface.shade;
  static const accent = VrAvatarSurface.accent;
  static const ink = VrAvatarSurface.ink;
  static const pearl = VrAvatarSurface.pearl;
  static const shadow = VrAvatarSurface.shadow;
  static const skin = VrAvatarSurface.skin;
  static const hair = VrAvatarSurface.hair;
  static const iris = VrAvatarSurface.iris;

  static final _waistPivot = vm.Vector3(0, .31, 0);

  void add(
    String id,
    VrAvatarShape shape,
    VrAvatarSurface surface,
    double x,
    double y,
    double z,
    double sx,
    double sy,
    double sz, {
    double roll = 0,
    double pitch = 0,
    double yaw = 0,
    bool head = false,
    bool nearOnly = false,
    VrAvatarMotion? motion,
    vm.Vector3? pivot,
  }) {
    var px = pivot?.x ?? x;
    var py = pivot?.y ?? y;
    var pz = pivot?.z ?? z;
    if (head) {
      x *= h;
      y = .77 + (y - .77) * h;
      z *= h;
      sx *= h;
      sy *= h;
      sz *= h;
      if (pivot != null) {
        px *= h;
        py = .77 + (py - .77) * h;
        pz *= h;
      } else {
        px = 0;
        py = .69;
        pz = 0;
      }
    }
    final transform = vm.Matrix4.translationValues(x, y, z);
    if (yaw != 0) transform.rotateY(yaw);
    if (pitch != 0) transform.rotateX(pitch);
    if (roll != 0) transform.rotateZ(roll);
    transform.multiply(vm.Matrix4.diagonal3Values(sx, sy, sz));
    _parts.add(
      VrAvatarPart(
        id: id,
        shape: shape,
        surface: surface,
        transform: transform,
        pivot: vm.Vector3(px, py, pz),
        motion: motion ?? (head ? VrAvatarMotion.head : VrAvatarMotion.body),
        nearOnly: nearOnly,
      ),
    );
  }

  /// Exact analytic +Z surface height of the avatar's front silhouette at (x, y).
  /// Accounts for both torso and the raised chest patch so conformal markings
  /// never clip into the chest mesh.
  double _frontZ(double x, double y) {
    if (species == VrAvatarSpecies.orb) {
      final r = .31 * h;
      final dy = y - .62;
      final rem = r * r - x * x - dy * dy;
      return rem > 0 ? math.sqrt(rem) : 0;
    }
    final rxT = species == VrAvatarSpecies.sprout ? .180 : .185;
    const ryT = .190;
    const rzT = .130;
    final dyT = y - .475;
    final uT = 1.0 - (x * x) / (rxT * rxT) - (dyT * dyT) / (ryT * ryT);
    var z = uT > 0 ? rzT * math.sqrt(uT) : 0.0;
    if (species != VrAvatarSpecies.sprout) {
      final dyC = y - .470;
      final uC = 1.0 - (x * x) / (.120 * .120) - (dyC * dyC) / (.130 * .130);
      if (uC > 0) {
        z = math.max(z, .105 + .035 * math.sqrt(uC));
      }
    }
    return z;
  }

  /// Places a thin surface-conforming marking at (x, y) on the outer front
  /// surface, orienting its local +Z axis along the outward normal of [_frontZ].
  void addSurfaceMark(
    String id,
    VrAvatarShape shape,
    VrAvatarSurface surface, {
    required double x,
    required double y,
    required double width,
    required double height,
    double thickness = .015,
    double normalOffset = .0055,
    double roll = 0,
    required VrAvatarMotion motion,
    required vm.Vector3 pivot,
  }) {
    final z0 = _frontZ(x, y);
    final dzdx = (_frontZ(x + .004, y) - _frontZ(x - .004, y)) / .008;
    final dzdy = (_frontZ(x, y + .004) - _frontZ(x, y - .004)) / .008;
    final nx = -dzdx;
    final ny = -dzdy;
    const nz = 1.0;
    final nLen = math.sqrt(nx * nx + ny * ny + nz * nz);
    final unitNx = nx / nLen;
    final unitNy = ny / nLen;
    final unitNz = nz / nLen;
    final pitch = -math.asin(unitNy.clamp(-1.0, 1.0));
    final yaw = math.atan2(unitNx, unitNz);
    add(
      id,
      shape,
      surface,
      x + unitNx * normalOffset,
      y + unitNy * normalOffset,
      z0 + unitNz * normalOffset,
      width,
      height,
      thickness,
      yaw: yaw,
      pitch: pitch,
      roll: roll,
      nearOnly: true,
      motion: motion,
      pivot: pivot,
    );
  }

  VrAvatarPlan build() {
    if (species == VrAvatarSpecies.orb) {
      _orb();
    } else {
      _body();
      switch (species) {
        case VrAvatarSpecies.human:
          _human();
        case VrAvatarSpecies.robot:
          _robot();
        case VrAvatarSpecies.fox:
          _fox();
        case VrAvatarSpecies.axolotl:
          _axolotl();
        case VrAvatarSpecies.sprout:
          _sprout();
        case VrAvatarSpecies.orb:
          break;
      }
      _face();
    }
    _cosmetic();
    _pattern();
    final raw = _bounds(_parts);
    final scale = appearance.heightMeters / (raw.max.y - raw.min.y);
    final rawRadius =
        math.sqrt(
          math.pow(math.max(raw.min.x.abs(), raw.max.x.abs()), 2) +
              math.pow(math.max(raw.min.z.abs(), raw.max.z.abs()), 2),
        ) *
        scale;
    // Fit the complete yaw envelope, including an asymmetric fox tail.
    final horizontal = math.min(1.0, 1.4 / rawRadius);
    final sxz = scale * horizontal;
    final fit = vm.Matrix4.diagonal3Values(sxz, scale, sxz)
      ..multiply(vm.Matrix4.translationValues(0, -raw.min.y, 0));
    final fitted = List<VrAvatarPart>.unmodifiable([
      for (final part in _parts)
        VrAvatarPart(
          id: part.id,
          shape: part.shape,
          surface: part.surface,
          transform: fit * part.transform,
          pivot: vm.Vector3(
            part.pivot.x * sxz,
            (part.pivot.y - raw.min.y) * scale,
            part.pivot.z * sxz,
          ),
          motion: part.motion,
          nearOnly: part.nearOnly,
        ),
    ]);
    final bounds = _bounds(fitted);
    final radius = math.sqrt(
      math.pow(math.max(bounds.min.x.abs(), bounds.max.x.abs()), 2) +
          math.pow(math.max(bounds.min.z.abs(), bounds.max.z.abs()), 2),
    );
    return VrAvatarPlan._(fitted, bounds, radius);
  }

  void _cosmetic() {
    final id = appearance.cosmeticId;
    if (id == null) return;
    final orb = species == VrAvatarSpecies.orb;
    final motion = orb ? VrAvatarMotion.hoverCore : VrAvatarMotion.body;
    final pivot = orb ? vm.Vector3(0, .62, 0) : _waistPivot;
    final y = orb ? .48 : .54;
    void part(
      String suffix,
      VrAvatarShape shape,
      VrAvatarSurface surface,
      double x,
      double py,
      double z,
      double sx,
      double sy,
      double sz, {
      double roll = 0,
      VrAvatarMotion? animation,
      vm.Vector3? at,
    }) {
      add(
        'cosmetic_${id}_$suffix',
        shape,
        surface,
        x,
        py,
        z,
        sx,
        sy,
        sz,
        roll: roll,
        motion: animation ?? motion,
        pivot: at ?? pivot,
      );
    }

    switch (id) {
      case VrAvatarCosmeticCatalog.canopy:
        final z = _frontZ(-.065, y) + .026;
        part('seal', round, ink, -.065, y, z, .115, .115, .028);
        for (final side in [-1.0, 1.0]) {
          part(
            'leaf_$side',
            petal,
            accent,
            -.065 + side * .025,
            y + .008,
            z + .021,
            .046,
            .085,
            .014,
            roll: -side * .45,
          );
        }
      case VrAvatarCosmeticCatalog.aurora:
        final top = _bounds(_parts).max.y;
        final r = orb ? .32 * h : .24 * h;
        final at = orb ? pivot : vm.Vector3(0, .69, 0);
        final animation = orb ? motion : VrAvatarMotion.head;
        for (var n = 0; n < 4; n++) {
          final angle = math.pi * n / 3;
          part(
            'arc_$n',
            petal,
            accent,
            math.cos(angle) * r,
            top + .02 + math.sin(angle) * .065,
            .025,
            .105,
            .034,
            .045,
            roll: angle - math.pi / 2,
            at: at,
            animation: animation,
          );
        }
      case VrAvatarCosmeticCatalog.neon:
        final x = orb ? .35 * h : .255;
        final py = orb ? .62 : .61;
        part('mount', box, shade, x, py + .075, .025, .04, .26, .04);
        for (var n = 0; n < 3; n++) {
          final size = .05 - n * .008;
          part(
            'signal_$n',
            round,
            accent,
            x,
            py + .19 + n * .053,
            .025,
            size,
            size,
            size,
          );
        }
      case VrAvatarCosmeticCatalog.wayfinder:
        final z = _frontZ(0, y) + .026;
        part('disc', round, shade, 0, y, z, .15, .15, .028);
        // Two symmetric petals supply four compass points with two fewer
        // retained instances than four separate needles.
        for (var n = 0; n < 2; n++) {
          final a = n * math.pi / 2;
          part(
            'point_$n',
            petal,
            accent,
            0,
            y,
            z + .023,
            .038,
            .15,
            .016,
            roll: -a,
          );
        }
        part('centre', round, pearl, 0, y, z + .038, .024, .024, .014);
    }
  }

  void _groundContact({bool orb = false}) {
    // Broad soft ambient-occlusion pool flush with y = 0 on the pedestal.
    add(
      'ground_shadow',
      round,
      shadow,
      0,
      .003,
      orb ? 0 : .018,
      orb ? .44 : .48,
      .006,
      orb ? .44 : .38,
      motion: VrAvatarMotion.ground,
      pivot: vm.Vector3.zero(),
    );
  }

  void _body() {
    _groundContact();
    final robot = species == VrAvatarSpecies.robot;
    final plant = species == VrAvatarSpecies.sprout;
    final human = species == VrAvatarSpecies.human;
    final mainShape = robot ? box : round;

    if (human) {
      // Sleek articulated stylized human silhouette (tapered chest/waist,
      // 2-segment thigh+calf legs, 2-segment upper+forearm, contoured hands).
      add(
        'torso',
        round,
        body,
        0,
        .505,
        0,
        .315,
        .245,
        .205,
        motion: VrAvatarMotion.body,
        pivot: _waistPivot,
      );
      add(
        'waist',
        round,
        body,
        0,
        .392,
        -.002,
        .235,
        .135,
        .168,
        motion: VrAvatarMotion.body,
        pivot: _waistPivot,
      );
      add(
        'pelvis',
        round,
        shade,
        0,
        .318,
        -.004,
        .268,
        .118,
        .188,
        motion: VrAvatarMotion.body,
        pivot: _waistPivot,
      );
      add(
        'collar',
        round,
        accent,
        0,
        .628,
        .008,
        .205,
        .062,
        .168,
        motion: VrAvatarMotion.body,
        pivot: _waistPivot,
      );
      add(
        'chest',
        round,
        accent,
        0,
        .495,
        .086,
        .185,
        .205,
        .055,
        motion: VrAvatarMotion.body,
        pivot: _waistPivot,
      );
      for (final side in [-1.0, 1.0]) {
        final tag = side < 0 ? 'left' : 'right';
        final armPivot = vm.Vector3(side * .168, .585, 0);
        final armMotion = side < 0
            ? VrAvatarMotion.leftArm
            : VrAvatarMotion.rightArm;
        final legPivot = vm.Vector3(side * .086, .295, 0);
        final legMotion = side < 0
            ? VrAvatarMotion.leftLeg
            : VrAvatarMotion.rightLeg;

        // Articulated 2-segment leg (thigh + calf + contoured shoe)
        add(
          '${tag}_leg',
          round,
          shade,
          side * .086,
          .228,
          .004,
          .106,
          .172,
          .112,
          motion: legMotion,
          pivot: legPivot,
        );
        add(
          '${tag}_calf',
          round,
          shade,
          side * .084,
          .116,
          -.004,
          .084,
          .152,
          .090,
          nearOnly: true,
          motion: legMotion,
          pivot: legPivot,
        );
        add(
          '${tag}_foot',
          round,
          accent,
          side * .084,
          .034,
          .036,
          .102,
          .068,
          .188,
          motion: legMotion,
          pivot: legPivot,
        );

        // Articulated 2-segment arm (shoulder + upper arm + forearm + palm hand)
        add(
          '${tag}_shoulder_cap',
          round,
          body,
          side * .168,
          .580,
          .002,
          .102,
          .094,
          .104,
          roll: -side * .24,
          motion: armMotion,
          pivot: armPivot,
        );
        add(
          '${tag}_arm',
          round,
          body,
          side * .196,
          .492,
          .008,
          .082,
          .175,
          .086,
          roll: side * .12,
          pitch: -.04,
          motion: armMotion,
          pivot: armPivot,
        );
        add(
          '${tag}_forearm',
          round,
          skin,
          side * .214,
          .376,
          .022,
          .068,
          .152,
          .072,
          roll: side * .06,
          pitch: -.10,
          nearOnly: true,
          motion: armMotion,
          pivot: armPivot,
        );
        add(
          '${tag}_hand',
          round,
          skin,
          side * .222,
          .296,
          .034,
          .064,
          .082,
          .054,
          motion: armMotion,
          pivot: armPivot,
        );
      }
      add(
        'neck',
        round,
        skin,
        0,
        .668,
        .002,
        .106,
        .102,
        .108,
        motion: VrAvatarMotion.body,
        pivot: _waistPivot,
      );
      return;
    }

    // Torso with integrated pelvis and collar transitions so limbs connect.
    add(
      'torso',
      mainShape,
      body,
      0,
      .475,
      0,
      plant ? .36 : .37,
      .38,
      .26,
      motion: VrAvatarMotion.body,
      pivot: _waistPivot,
    );
    add(
      'pelvis',
      mainShape,
      shade,
      0,
      .31,
      -.004,
      .295,
      .14,
      .22,
      motion: VrAvatarMotion.body,
      pivot: _waistPivot,
    );
    add(
      'collar',
      mainShape,
      shade,
      0,
      .635,
      .005,
      .245,
      .075,
      .195,
      motion: VrAvatarMotion.body,
      pivot: _waistPivot,
    );
    if (!plant) {
      add(
        'chest',
        round,
        accent,
        0,
        .47,
        .105,
        .24,
        .26,
        .07,
        motion: VrAvatarMotion.body,
        pivot: _waistPivot,
      );
    }
    for (final side in [-1.0, 1.0]) {
      final tag = side < 0 ? 'left' : 'right';
      final armPivot = vm.Vector3(side * .172, .58, 0);
      final armMotion = side < 0
          ? VrAvatarMotion.leftArm
          : VrAvatarMotion.rightArm;
      final legPivot = vm.Vector3(side * .096, .27, 0);
      final legMotion = side < 0
          ? VrAvatarMotion.leftLeg
          : VrAvatarMotion.rightLeg;

      add(
        '${tag}_hip',
        round,
        shade,
        side * .096,
        .27,
        0,
        .132,
        .105,
        .136,
        nearOnly: true,
        motion: legMotion,
        pivot: legPivot,
      );
      add(
        '${tag}_leg',
        mainShape,
        body,
        side * .096,
        .172,
        0,
        .126,
        .268,
        .136,
        motion: legMotion,
        pivot: legPivot,
      );
      add(
        '${tag}_foot',
        round,
        plant ? shade : accent,
        side * .096,
        .048,
        .038,
        .156,
        .096,
        .23,
        motion: legMotion,
        pivot: legPivot,
      );
      if (plant) {
        add(
          '${tag}_shoulder_bud',
          round,
          shade,
          side * .142,
          .515,
          .01,
          .072,
          .072,
          .072,
          nearOnly: true,
          motion: armMotion,
          pivot: armPivot,
        );
        add(
          '${tag}_arm_leaf',
          petal,
          side < 0 ? body : accent,
          side * (.195 + .038 * f),
          .495,
          .015,
          .175 * f,
          .34 * f,
          .065 * f,
          roll: -side * .64,
          yaw: side * .16,
          motion: armMotion,
          pivot: armPivot,
        );
      } else {
        // Sloped shoulder cap bridges upper torso and arm without any air gap.
        add(
          '${tag}_shoulder_cap',
          mainShape,
          shade,
          side * .172,
          .582,
          .004,
          .122,
          .108,
          .124,
          roll: -side * .28,
          motion: armMotion,
          pivot: armPivot,
        );
        add(
          '${tag}_arm',
          mainShape,
          body,
          side * .212,
          .462,
          .012,
          .112,
          .295,
          .122,
          roll: side * .13,
          pitch: -.05,
          motion: armMotion,
          pivot: armPivot,
        );
        add(
          '${tag}_hand',
          round,
          species == VrAvatarSpecies.human ? skin : accent,
          side * .234,
          .318,
          .024,
          .116,
          .112,
          .12,
          motion: armMotion,
          pivot: armPivot,
        );
        if (robot) {
          add(
            '${tag}_shoulder',
            round,
            ink,
            side * .195,
            .575,
            0,
            .095,
            .095,
            .11,
            motion: armMotion,
            pivot: armPivot,
          );
          add(
            '${tag}_knee',
            round,
            ink,
            side * .096,
            .165,
            .062,
            .068,
            .068,
            .042,
            motion: legMotion,
            pivot: legPivot,
          );
        }
      }
    }
    add(
      'neck',
      round,
      species == VrAvatarSpecies.human ? skin : body,
      0,
      .67,
      0,
      .128,
      .105,
      .132,
      motion: VrAvatarMotion.body,
      pivot: _waistPivot,
    );
  }

  void _human() {
    final jaw = appearance.jawWidth.clamp(0.75, 1.25);
    final noseScale = appearance.noseScale.clamp(0.75, 1.30);
    // Sleek realistic stylized human cranium proportions (replacing wide
    // bobblehead spheres so Home NPCs & multiplayer peers look refined).
    final (headW, headH, headD) = switch (appearance.faceShape) {
      VrAvatarFaceShape.balanced => (.285, .335, .265),
      VrAvatarFaceShape.oval => (.268, .352, .260),
      VrAvatarFaceShape.angular => (.295, .332, .268),
      VrAvatarFaceShape.round => (.305, .322, .274),
      VrAvatarFaceShape.heart => (.288, .340, .264),
    };
    add(
      'head',
      round,
      skin,
      0,
      .80,
      .005,
      headW * (0.88 + 0.12 * jaw),
      headH,
      headD,
      head: true,
    );
    _humanHair();
    _humanFacialHair();
    for (final side in [-1.0, 1.0]) {
      add(
        'brow_$side',
        box,
        hair,
        side * .058,
        .848,
        .130,
        .044,
        .011,
        .014,
        roll: -side * (.08 - appearance.browTilt * .20),
        head: true,
        nearOnly: true,
      );
      add(
        'ear_$side',
        round,
        skin,
        side * (.142 + .006 * f),
        .792,
        -.004,
        .034 * f,
        .074 * f,
        .044 * f,
        head: true,
      );
      add(
        'ear_inner_$side',
        round,
        shade,
        side * (.146 + .006 * f),
        .792,
        .002,
        .018 * f,
        .042 * f,
        .024 * f,
        head: true,
        nearOnly: true,
      );
    }
    add(
      'nose',
      round,
      skin,
      0,
      .785,
      .138,
      .028 * noseScale,
      .050 * noseScale,
      .032 * noseScale,
      head: true,
    );
  }

  void _humanHair() {
    switch (appearance.hairStyle) {
      case VrAvatarHairStyle.classic:
        add(
          'hair_cap',
          round,
          hair,
          0,
          .905,
          -.012,
          .375,
          .18,
          .335,
          pitch: -.08,
          head: true,
        );
        add(
          'hair_fringe',
          petal,
          hair,
          .015,
          .915,
          .122,
          .26,
          .085,
          .12,
          pitch: .36,
          roll: -.12,
          head: true,
          nearOnly: true,
        );
      case VrAvatarHairStyle.shortFade:
        add(
          'hair_cap',
          round,
          hair,
          0,
          .922,
          -.008,
          .340,
          .135,
          .310,
          pitch: -.05,
          head: true,
        );
        add(
          'hair_top_fade',
          box,
          hair,
          0,
          .958,
          .018,
          .240,
          .078,
          .225,
          head: true,
          nearOnly: true,
        );
      case VrAvatarHairStyle.curly:
        add(
          'hair_cap',
          round,
          hair,
          0,
          .912,
          -.010,
          .385,
          .195,
          .345,
          head: true,
        );
        for (final side in [-1.0, 1.0]) {
          add(
            'hair_curl_$side',
            round,
            hair,
            side * .135,
            .935,
            .055,
            .155,
            .135,
            .150,
            head: true,
            nearOnly: true,
          );
        }
        add(
          'hair_curl_front',
          round,
          hair,
          0,
          .952,
          .088,
          .165,
          .120,
          .140,
          head: true,
          nearOnly: true,
        );
      case VrAvatarHairStyle.ponytail:
        add(
          'hair_cap',
          round,
          hair,
          0,
          .908,
          -.010,
          .370,
          .175,
          .335,
          pitch: -.06,
          head: true,
        );
        add(
          'hair_ponytail',
          petal,
          hair,
          0,
          .810,
          -.215,
          .150,
          .310,
          .140,
          pitch: .48,
          head: true,
          motion: VrAvatarMotion.crownFeature,
          pivot: vm.Vector3(0, .89, -.15),
        );
      case VrAvatarHairStyle.longWave:
        add(
          'hair_cap',
          round,
          hair,
          0,
          .905,
          -.015,
          .392,
          .195,
          .352,
          head: true,
        );
        for (final side in [-1.0, 1.0]) {
          add(
            'hair_wave_$side',
            petal,
            hair,
            side * .175,
            .745,
            -.035,
            .135,
            .340,
            .170,
            roll: -side * .12,
            head: true,
            nearOnly: true,
          );
        }
        add(
          'hair_wave_back',
          round,
          hair,
          0,
          .745,
          -.145,
          .330,
          .320,
          .130,
          head: true,
          nearOnly: true,
        );
      case VrAvatarHairStyle.mohawk:
        add(
          'hair_cap',
          petal,
          hair,
          0,
          .965,
          .012,
          .095,
          .220,
          .315,
          pitch: .10,
          head: true,
        );
        add(
          'hair_mohawk_crest',
          petal,
          hair,
          0,
          .985,
          -.065,
          .082,
          .185,
          .220,
          pitch: -.32,
          head: true,
          nearOnly: true,
        );
      case VrAvatarHairStyle.bob:
        add(
          'hair_cap',
          round,
          hair,
          0,
          .900,
          -.012,
          .395,
          .195,
          .355,
          head: true,
        );
        for (final side in [-1.0, 1.0]) {
          add(
            'hair_bob_$side',
            round,
            hair,
            side * .175,
            .795,
            -.018,
            .112,
            .215,
            .210,
            head: true,
            nearOnly: true,
          );
        }
      case VrAvatarHairStyle.afro:
        add(
          'hair_cap',
          round,
          hair,
          0,
          .915,
          -.025,
          .465,
          .335,
          .430,
          head: true,
        );
      case VrAvatarHairStyle.bald:
        // Subtle crown shine keeps head contour clean without hair volume
        add(
          'hair_cap',
          round,
          skin,
          0,
          .925,
          -.005,
          .28,
          .06,
          .24,
          head: true,
          nearOnly: true,
        );
    }
  }

  void _humanFacialHair() {
    switch (appearance.facialHair) {
      case VrAvatarFacialHair.none:
        return;
      case VrAvatarFacialHair.stubble:
        add(
          'beard_stubble',
          round,
          hair,
          0,
          .706,
          .118,
          .225,
          .082,
          .125,
          head: true,
          nearOnly: true,
        );
      case VrAvatarFacialHair.goatee:
        add(
          'beard_goatee',
          round,
          hair,
          0,
          .694,
          .138,
          .112,
          .082,
          .088,
          head: true,
          nearOnly: true,
        );
      case VrAvatarFacialHair.fullBeard:
        add(
          'beard_full',
          round,
          hair,
          0,
          .702,
          .112,
          .275,
          .135,
          .155,
          head: true,
          nearOnly: true,
        );
      case VrAvatarFacialHair.mustache:
        add(
          'beard_mustache',
          box,
          hair,
          0,
          .748,
          .160,
          .118,
          .022,
          .028,
          head: true,
          nearOnly: true,
        );
    }
  }

  void _eyewear() {
    if (appearance.eyewear == VrAvatarEyewear.none ||
        species == VrAvatarSpecies.orb) {
      return;
    }
    switch (appearance.eyewear) {
      case VrAvatarEyewear.none:
        return;
      case VrAvatarEyewear.roundGlasses:
        for (final side in [-1.0, 1.0]) {
          add(
            'glasses_lens_$side',
            round,
            ink,
            side * .088,
            .816,
            .178,
            .086,
            .076,
            .014,
            head: true,
            nearOnly: true,
          );
        }
        add(
          'glasses_bridge',
          box,
          ink,
          0,
          .820,
          .182,
          .064,
          .012,
          .014,
          head: true,
          nearOnly: true,
        );
      case VrAvatarEyewear.visorShades:
        add(
          'shades_visor',
          box,
          ink,
          0,
          .818,
          .178,
          .265,
          .072,
          .032,
          head: true,
          nearOnly: true,
        );
      case VrAvatarEyewear.cyberGoggles:
        add(
          'goggles_frame',
          box,
          ink,
          0,
          .820,
          .176,
          .282,
          .086,
          .042,
          head: true,
          nearOnly: true,
        );
        add(
          'goggles_strip',
          box,
          accent,
          0,
          .820,
          .196,
          .245,
          .028,
          .014,
          head: true,
          nearOnly: true,
        );
    }
  }

  void _robot() {
    final antennaPivot = vm.Vector3(0, .94, 0);
    add('head', box, body, 0, .80, 0, .39, .31, .30, head: true);
    add(
      'visor_bezel',
      box,
      shade,
      0,
      .81,
      .134,
      .335,
      .17,
      .048,
      head: true,
      nearOnly: true,
    );
    add('visor', box, ink, 0, .81, .142, .31, .148, .045, head: true);
    add(
      'antenna_base',
      box,
      shade,
      0,
      .952,
      0,
      .085,
      .036,
      .085,
      head: true,
      nearOnly: true,
    );
    add(
      'antenna_stem',
      round,
      ink,
      0,
      .955 + .035 * f,
      0,
      .026,
      .09 * f,
      .026,
      head: true,
      motion: VrAvatarMotion.crownFeature,
      pivot: antennaPivot,
    );
    add(
      'antenna_light',
      round,
      accent,
      0,
      .955 + .085 * f,
      0,
      .066 * f,
      .066 * f,
      .066 * f,
      head: true,
      motion: VrAvatarMotion.crownFeature,
      pivot: antennaPivot,
    );
    add(
      'chest_light',
      box,
      pearl,
      0,
      .49,
      .142,
      .105,
      .044,
      .022,
      motion: VrAvatarMotion.body,
      pivot: _waistPivot,
    );
  }

  void _fox() {
    add('head', round, body, 0, .79, .015, .43, .32, .33, head: true);
    for (final side in [-1.0, 1.0]) {
      final earPivot = vm.Vector3(side * .135, .91, -.005);
      final earMotion = side < 0
          ? VrAvatarMotion.leftFeature
          : VrAvatarMotion.rightFeature;
      add(
        'ear_base_$side',
        round,
        shade,
        side * .142,
        .915,
        -.008,
        .105,
        .068,
        .088,
        roll: -side * .18,
        head: true,
        nearOnly: true,
        motion: earMotion,
        pivot: earPivot,
      );
      add(
        'ear_$side',
        petal,
        body,
        side * .145,
        .91 + .055 * f,
        -.005,
        .185 * f,
        .285 * f,
        .125 * f,
        head: true,
        roll: -side * .16,
        motion: earMotion,
        pivot: earPivot,
      );
      add(
        'inner_ear_$side',
        petal,
        accent,
        side * .145,
        .915 + .055 * f,
        .048 * f,
        .10 * f,
        .19 * f,
        .035 * f,
        head: true,
        roll: -side * .16,
        motion: earMotion,
        pivot: earPivot,
      );
      add(
        'muzzle_$side',
        round,
        pearl,
        side * .066,
        .738,
        .158,
        .185,
        .126,
        .165,
        head: true,
        roll: side * .22,
      );
      add(
        'cheek_$side',
        petal,
        accent,
        side * .188,
        .742,
        .055,
        .108,
        .195,
        .088,
        head: true,
        roll: side * .88,
      );
    }
    // Sculpted central snout bridge unites the muzzle cheeks into a true snout.
    add(
      'snout_bridge',
      round,
      pearl,
      0,
      .748,
      .176,
      .138,
      .096,
      .135,
      head: true,
    );
    add('nose', round, ink, 0, .762, .242, .058, .044, .042, head: true);
    final tailPivot = vm.Vector3(.08, .33, -.12);
    add(
      'tail_base',
      round,
      shade,
      .15,
      .34,
      -.15,
      .21 * f,
      .22 * f,
      .22 * f,
      roll: -.38,
      motion: VrAvatarMotion.tail,
      pivot: tailPivot,
    );
    add(
      'tail',
      petal,
      body,
      .28,
      .45,
      -.22,
      .27 * f,
      .50 * f,
      .24 * f,
      roll: -.54,
      motion: VrAvatarMotion.tail,
      pivot: tailPivot,
    );
    add(
      'tail_tip',
      petal,
      pearl,
      .39,
      .64,
      -.22,
      .185 * f,
      .265 * f,
      .175 * f,
      roll: -.54,
      motion: VrAvatarMotion.tail,
      pivot: tailPivot,
    );
  }

  void _axolotl() {
    add('head', round, body, 0, .80, .015, .47, .30, .33, head: true);
    for (final side in [-1.0, 1.0]) {
      final gillPivot = vm.Vector3(side * .205, .80, -.012);
      final gillMotion = side < 0
          ? VrAvatarMotion.leftFeature
          : VrAvatarMotion.rightFeature;
      add(
        'gill_root_$side',
        round,
        shade,
        side * .21,
        .80,
        -.012,
        .075,
        .135,
        .082,
        head: true,
        nearOnly: true,
        motion: gillMotion,
        pivot: gillPivot,
      );
      for (var index = 0; index < 3; index++) {
        final angle = (index - 1) * .62;
        final anchorX = side * .212;
        final centerX = anchorX + side * .088 * f * math.cos(angle);
        final centerY = .80 + .115 * f * math.sin(angle);
        add(
          'gill_${side}_$index',
          petal,
          accent,
          centerX,
          centerY,
          -.015,
          .088 * f,
          .275 * f,
          .082 * f,
          head: true,
          roll: -side * (math.pi / 2 - angle),
          motion: gillMotion,
          pivot: gillPivot,
        );
        add(
          'gill_tip_${side}_$index',
          petal,
          pearl,
          centerX + side * .068 * f * math.cos(angle),
          centerY + .068 * f * math.sin(angle),
          .006,
          .054 * f,
          .155 * f,
          .038 * f,
          head: true,
          roll: -side * (.52 - angle),
          nearOnly: true,
          motion: gillMotion,
          pivot: gillPivot,
        );
      }
      add(
        'cheek_$side',
        round,
        accent,
        side * .152,
        .752,
        .158,
        .086,
        .044,
        .025,
        head: true,
      );
    }
    final tailPivot = vm.Vector3(0, .31, -.13);
    add(
      'tail_base',
      round,
      shade,
      0,
      .305,
      -.14,
      .145,
      .135,
      .145,
      nearOnly: true,
      motion: VrAvatarMotion.tail,
      pivot: tailPivot,
    );
    add(
      'tail',
      petal,
      body,
      0,
      .31,
      -.245,
      .138 * f,
      .42 * f,
      .128 * f,
      pitch: .95,
      motion: VrAvatarMotion.tail,
      pivot: tailPivot,
    );
    add(
      'tail_fin',
      petal,
      accent,
      0,
      .365,
      -.305,
      .038 * f,
      .415 * f,
      .195 * f,
      pitch: .95,
      motion: VrAvatarMotion.tail,
      pivot: tailPivot,
    );
  }

  void _sprout() {
    final crownPivot = vm.Vector3(0, .95, 0);
    add('head', round, body, 0, .80, .015, .39, .35, .32, head: true);
    // Botanical calyx cup joins the stem and crown leaves cleanly to the head.
    add(
      'crown_calyx',
      round,
      shade,
      0,
      .955,
      -.005,
      .135,
      .065,
      .135,
      head: true,
      motion: VrAvatarMotion.crownFeature,
      pivot: crownPivot,
    );
    add(
      'stem',
      round,
      shade,
      0,
      .965 + .025 * f,
      0,
      .042,
      .12 * f,
      .042,
      head: true,
      motion: VrAvatarMotion.crownFeature,
      pivot: crownPivot,
    );
    for (final side in [-1.0, 1.0]) {
      add(
        'crown_leaf_$side',
        petal,
        accent,
        side * .085 * f,
        .99 + .065 * f,
        0,
        .188 * f,
        .295 * f,
        .064 * f,
        head: true,
        roll: -side * .64,
        motion: VrAvatarMotion.crownFeature,
        pivot: crownPivot,
      );
      add(
        'leaf_vein_$side',
        petal,
        pearl,
        side * .085 * f,
        .99 + .065 * f,
        .034 * f,
        .018 * f,
        .215 * f,
        .01 * f,
        head: true,
        roll: -side * .64,
        nearOnly: true,
        motion: VrAvatarMotion.crownFeature,
        pivot: crownPivot,
      );
      add(
        'collar_sepal_$side',
        petal,
        shade,
        side * .092,
        .64,
        .042,
        .095,
        .11,
        .045,
        roll: -side * .92,
        pitch: .38,
        nearOnly: true,
        motion: VrAvatarMotion.body,
        pivot: _waistPivot,
      );
    }
    add(
      'crown_leaf_center',
      petal,
      body,
      0,
      1.005 + .08 * f,
      -.024,
      .13 * f,
      .315 * f,
      .068 * f,
      head: true,
      pitch: -.2,
      motion: VrAvatarMotion.crownFeature,
      pivot: crownPivot,
    );
  }

  void _face() {
    final robot = species == VrAvatarSpecies.robot;
    final human = species == VrAvatarSpecies.human;
    for (final side in [-1.0, 1.0]) {
      if (human) {
        add(
          'eye_sclera_$side',
          round,
          pearl,
          side * .058,
          .814,
          .131,
          .042,
          .028,
          .014,
          head: true,
          nearOnly: true,
        );
        add(
          'eye_iris_$side',
          round,
          iris,
          side * .058,
          .814,
          .136,
          .025,
          .026,
          .014,
          head: true,
          nearOnly: true,
        );
      }
      add(
        'eye_$side',
        round,
        robot ? accent : ink,
        side * (human ? .058 : .088),
        .814,
        human ? .140 : .168,
        human ? .014 : .044,
        robot ? .04 : (human ? .015 : .056),
        human ? .013 : .024,
        head: true,
      );
      add(
        'eye_glint_$side',
        round,
        pearl,
        side * (human ? .058 : .088) - .005,
        .821,
        human ? .146 : .184,
        human ? .007 : .013,
        human ? .008 : .016,
        .006,
        head: true,
        nearOnly: true,
      );
    }
    if (species != VrAvatarSpecies.fox) {
      add(
        'smile_left',
        round,
        ink,
        human ? -.014 : -.018,
        .730,
        human ? .132 : .155,
        human ? .032 : .046,
        human ? .010 : .015,
        human ? .012 : .018,
        head: true,
        roll: -.14,
      );
      add(
        'smile_right',
        round,
        ink,
        human ? .014 : .018,
        .730,
        human ? .132 : .155,
        human ? .032 : .046,
        human ? .010 : .015,
        human ? .012 : .018,
        head: true,
        roll: .14,
      );
      if (human) {
        add(
          'mouth_lower',
          round,
          ink,
          0,
          .724,
          .154,
          .048,
          .010,
          .016,
          head: true,
          nearOnly: true,
        );
      }
    }
    _eyewear();
  }

  void _orb() {
    _groundContact(orb: true);
    final corePivot = vm.Vector3(0, .62, 0);
    add(
      'core',
      round,
      body,
      0,
      .62,
      0,
      .62 * h,
      .62 * h,
      .62 * h,
      motion: VrAvatarMotion.hoverCore,
      pivot: corePivot,
    );
    add(
      'equator_ring',
      round,
      shade,
      0,
      .61,
      0,
      .648 * h,
      .095 * h,
      .642 * h,
      pitch: .08,
      motion: VrAvatarMotion.hoverCore,
      pivot: corePivot,
    );
    add(
      'visor_bezel',
      box,
      shade,
      0,
      .63,
      .278 * h,
      .435 * h,
      .152 * h,
      .058 * h,
      nearOnly: true,
      motion: VrAvatarMotion.hoverCore,
      pivot: corePivot,
    );
    add(
      'visor',
      box,
      ink,
      0,
      .63,
      .29 * h,
      .41 * h,
      .13 * h,
      .055 * h,
      motion: VrAvatarMotion.hoverCore,
      pivot: corePivot,
    );
    for (final side in [-1.0, 1.0]) {
      final finPivot = vm.Vector3(side * .29 * h, .61, 0);
      add(
        'eye_$side',
        round,
        accent,
        side * .10 * h,
        .64,
        .325 * h,
        .052 * h,
        .045 * h,
        .025 * h,
        motion: VrAvatarMotion.hoverCore,
        pivot: corePivot,
      );
      add(
        'orbit_fin_$side',
        petal,
        accent,
        side * (.30 + .055 * f),
        .61,
        0,
        .14 * f,
        .36 * f,
        .12 * f,
        roll: -side * 1.3,
        motion: side < 0
            ? VrAvatarMotion.leftFeature
            : VrAvatarMotion.rightFeature,
        pivot: finPivot,
      );
    }
    add(
      'hover_stem',
      petal,
      accent,
      0,
      .16,
      0,
      .095,
      .32,
      .095,
      motion: VrAvatarMotion.ground,
      pivot: vm.Vector3(0, .16, 0),
    );
    add(
      'hover_collar',
      round,
      shade,
      0,
      .315,
      0,
      .165,
      .045,
      .165,
      nearOnly: true,
      motion: VrAvatarMotion.hoverCore,
      pivot: corePivot,
    );
    add(
      'hover_pearl',
      round,
      pearl,
      0,
      .34,
      0,
      .075,
      .075,
      .075,
      motion: VrAvatarMotion.hoverCore,
      pivot: corePivot,
    );
    add(
      'crown_glint',
      round,
      pearl,
      -.11 * h,
      .80,
      .22 * h,
      .14 * h,
      .065 * h,
      .03 * h,
      nearOnly: true,
      motion: VrAvatarMotion.hoverCore,
      pivot: corePivot,
    );
  }

  void _pattern() {
    if (appearance.pattern == VrAvatarPattern.solid) return;
    final orb = species == VrAvatarSpecies.orb;
    final motion = orb ? VrAvatarMotion.hoverCore : VrAvatarMotion.body;
    final pivot = orb ? vm.Vector3(0, .62, 0) : _waistPivot;
    final thickness = orb ? .012 : .015;
    final offset = orb ? .0045 : .0055;

    if (appearance.pattern == VrAvatarPattern.spots) {
      final spots = orb
          ? <(double, double, double)>[
              (-.11 * h, .52, .054 * h),
              (.11 * h, .52, .054 * h),
              (0.0, .48, .058 * h),
              (-.09 * h, .44, .048 * h),
              (.09 * h, .44, .048 * h),
            ]
          : const <(double, double, double)>[
              (-.064, .522, .054),
              (.064, .512, .052),
              (-.012, .465, .058),
              (.062, .418, .050),
              (-.064, .412, .050),
            ];
      for (var i = 0; i < spots.length; i++) {
        final (x, y, size) = spots[i];
        addSurfaceMark(
          'spot_$i',
          round,
          i.isEven ? shade : pearl,
          x: x,
          y: y,
          width: size,
          height: size,
          thickness: thickness,
          normalOffset: offset,
          motion: motion,
          pivot: pivot,
        );
      }
    } else {
      for (var i = 0; i < 3; i++) {
        final y = orb ? (.52 - i * .045) : (.520 - i * .052);
        final width = orb
            ? (i == 1 ? .17 * h : .145 * h)
            : (i == 1 ? .148 : .132);
        addSurfaceMark(
          'stripe_$i',
          round,
          i == 1 ? pearl : shade,
          x: 0,
          y: y,
          width: width,
          height: .025,
          thickness: thickness,
          normalOffset: offset,
          motion: motion,
          pivot: pivot,
        );
      }
      for (final side in [-1.0, 1.0]) {
        addSurfaceMark(
          'stripe_flank_$side',
          round,
          pearl,
          x: side * (orb ? .15 * h : .116),
          y: orb ? .49 : .468,
          width: orb ? .095 * h : .086,
          height: .024,
          thickness: thickness,
          normalOffset: offset,
          roll: -side * .14,
          motion: motion,
          pivot: pivot,
        );
      }
    }
  }
}

vm.Aabb3 _bounds(Iterable<VrAvatarPart> parts) {
  final bounds = vm.Aabb3.minMax(
    vm.Vector3.all(double.infinity),
    vm.Vector3.all(double.negativeInfinity),
  );
  for (final part in parts) {
    // Bounding corners deliberately overestimate curved surfaces and remain
    // valid when a host swaps near/far meshes or rotates ears and leaves.
    for (final x in [-.5, .5]) {
      for (final y in [-.5, .5]) {
        for (final z in [-.5, .5]) {
          bounds.hullPoint(part.transform.transformed3(vm.Vector3(x, y, z)));
        }
      }
    }
  }
  return bounds;
}
