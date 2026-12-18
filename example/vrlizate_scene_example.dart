import 'package:vector_math/vector_math.dart' as vm;
import 'package:vrlizate_scene/vrlizate_scene.dart';

/// Escenario 1: Guardián de límites físicos de sala y estimación de iluminación AR/MR.
/// Alinea el piso virtual con el piso real y avisa suavemente al acercarse a paredes.
void scenarioRoomBoundaryGuardian() {
  final guardian = VrRoomBoundaryGuardian(
    warningRadiusMeters: 0.80,
    criticalRadiusMeters: 0.35,
  );

  guardian.updatePlanes([
    VrRoomPlane(
      id: 'floor_main',
      isVertical: false,
      center: vm.Vector3(0, 0.0, 0),
      extentX: 4.0,
      extentZ: 4.0,
      normal: vm.Vector3(0, 1, 0),
    ),
    VrRoomPlane(
      id: 'wall_north',
      isVertical: true,
      center: vm.Vector3(0, 1.4, -2.0),
      extentX: 3.2,
      extentZ: 2.4,
      normal: vm.Vector3(0, 0, 1),
    ),
  ]);

  final safeState = guardian.evaluate(vm.Vector3(0, 1.6, 0.0));
  final closeState = guardian.evaluate(vm.Vector3(0, 1.6, -1.75));
  assert(guardian.floorY == 0.0);
  assert(!safeState.hasWarning && closeState.hasWarning);
  print(
    '[1] Piso real Y=${guardian.floorY} m | Centro alerta=${safeState.hasWarning} | '
    'Cerca de pared opacidad=${closeState.warningOpacity.toStringAsFixed(2)}',
  );
}

/// Escenario 2: Transiciones suaves de portal (`portalIris` / `smoothFade`) con deformación de FOV.
void scenarioPortalTransitionController() {
  final transition = VrSceneTransitionController(
    style: VrSceneTransitionStyle.portalIris,
    durationMs: 400,
    baseFovDegrees: 90.0,
  );

  transition.beginEnter(targetId: 'world.cyber_arena');
  transition.advanceMs(200); // Mitad de la transición (50 %)
  assert(transition.isTransitioning);
  assert(transition.irisAperture < 1.0);
  assert(transition.effectiveFovDegrees < 90.0);

  transition.advanceMs(250); // Completado (100 %)
  assert(!transition.isTransitioning && transition.progress == 1.0);
  print(
    '[2] Portal "${transition.targetId}" completado: '
    'progreso=${transition.progress}, apertura iris=${transition.irisAperture.toStringAsFixed(2)}',
  );
}

/// Escenario 3: Selección de perfil óptico de visor smartphone (IPD, FOV y distorsión).
void scenarioHeadsetOpticsProfiles() {
  const cardboard = VrHeadsetProfile.googleCardboardV2;
  const bobo = VrHeadsetProfile.boboVrZ6;
  const vrBox = VrHeadsetProfile.vrBox2;

  assert(bobo.fovDegrees > cardboard.fovDegrees);
  assert(cardboard.fovDegrees > vrBox.fovDegrees);
  print(
    '[3] Perfiles ópticos listos: ${vrBox.name} (${vrBox.fovDegrees}°), '
    '${cardboard.name} (${cardboard.fovDegrees}°), ${bobo.name} (${bobo.fovDegrees}°)',
  );
}

void main() {
  scenarioRoomBoundaryGuardian();
  scenarioPortalTransitionController();
  scenarioHeadsetOpticsProfiles();
}
