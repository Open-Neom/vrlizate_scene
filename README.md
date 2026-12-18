# vrlizate_scene

![Arquitectura de vrlizate_scene](doc/overview.png)

Adaptador estereoscópico de alto rendimiento sobre **Flutter GPU (`flutter_scene`)** para el motor [`vrlizate`](../vrlizate/README.md). Renderiza escenas 3D PBR, glTF/GLB, avatares procedurales, agua Fresnel, sombras y UI espacial en dos ojos a 60–120 Hz con seguimiento 3DoF/6DoF, gestos **vMudras** y control térmico automático.

> Versión actual: **1.0.0**. Consulta [CHANGELOG.md](CHANGELOG.md). Requiere Dart `^3.10.0`, Flutter `>=3.47.0` y backend Impeller / Flutter GPU.

---

## ¿Qué resuelve y cuándo usarlo?

- **Vista VR estéreo lista para producción (`StereoSceneView`):** proyección asimétrica *off-axis* (convergencia 1.8 m), IPD configurable, perfiles ópticos de visores smartphone (`VrHeadsetProfile`), mirada (*gaze dwell*), láser de mano/mando y gestos **vMudras** integrados.
- **PBR GPU, agua Fresnel y Realidad Mixta:** auto-cooking KTX2 `ASTC 4×4` + Toksvig en `RetainedSceneAdapter`, agua animada (`VrAnimatedWaterController`), niebla atmosférica, ajuste a superficies reales y guardián de límites físicos (`VrRoomBoundaryGuardian`).
- **Avatares y actores GLB eficientes:** 6 especies procedurales (`VrAvatarNode`) y caché LRU de modelos GLB (`VrGlbTemplateCache`) con mezcla de animaciones (`VrActorAnimation`).
- **Calidad adaptativa y transiciones de portal:** presets `low` (0.60×), `medium` (1.00×), `high` (MSAA) y `ultra` (1.15× + bloom), recuperación térmica (`VrThermalGovernor`) y transiciones `portalIris` / `smoothFade`.

---

## Instalación

```yaml
dependencies:
  vrlizate_scene: ^1.0.0
```

---

## Ejemplos de implementación

Consulta los escenarios ejecutables en [example/vrlizate_scene_example.dart](example/vrlizate_scene_example.dart) y los patrones de widget a continuación.

### 1. Renderizar una escena estereoscópica interactiva (`StereoSceneView`)

```dart
import 'package:flutter/material.dart';
import 'package:flutter_scene/scene.dart';
import 'package:vrlizate_scene/vrlizate_scene.dart';

Widget buildVrExperience(Scene scene, VoidCallback onHome) {
  return VrWorldNavigationScope(
    onHome: onHome,
    child: StereoSceneView(
      scene: scene,
      quality: VrQualityPreset.medium,
      enableHandTracking: false,
      gazeDwellSeconds: 1.2,
      onGazeSelect: (node) {
        // Maneja selección por mirada/láser sobre nodos con raycastable = true
      },
    ),
  );
}
```

### 2. Guardián de sala física AR/MR y transiciones de portal

```dart
import 'package:vector_math/vector_math.dart' as vm;
import 'package:vrlizate_scene/vrlizate_scene.dart';

final guardian = VrRoomBoundaryGuardian(warningRadiusMeters: 0.80);
guardian.updatePlanes([
  VrRoomPlane(
    id: 'wall_north',
    isVertical: true,
    center: vm.Vector3(0, 1.4, -2.0),
    extentX: 3.2,
    extentZ: 2.4,
    normal: vm.Vector3(0, 0, 1),
  ),
]);
final state = guardian.evaluate(vm.Vector3(0, 1.6, -1.75)); // state.hasWarning == true

final transition = VrSceneTransitionController(
  style: VrSceneTransitionStyle.portalIris,
  durationMs: 400,
)..beginEnter(targetId: 'world.cyber_arena');
transition.advanceMs(200); // irisAperture < 1.0 y FOV warp suave
```

### 3. Avatar procedural 3D + caché compartida de modelos GLB

```dart
final avatar = VrAvatarNode(
  appearance: VrAvatarAppearance(
    species: VrAvatarSpecies.axolotl,
    bodyColorArgb: 0xff8258c9,
    accentColorArgb: 0xff7ef0dd,
    heightMeters: 1.7,
    pattern: VrAvatarPattern.spots,
  ),
  detail: VrAvatarDetail.near,
  animateIdle: true,
);
// Para modelos GLB reutilizables, clona desde VrGlbTemplateCache y adjunta
// VrActorAnimation a cada instancia (nunca a la plantilla compartida).
```

---

## Recursos compartidos y optimización

| Componente | Uso recomendado |
| --- | --- |
| `PbrTextureLibrary` & `PbrWorldTextures` | Reutiliza mapas PBR y recetas compartidas entre Scene, `.vrlw` y `.vrlz` ([docs/pbr_world_textures.md](docs/pbr_world_textures.md)). |
| `VrSceneMeshBatch` | Instancia una geometría repetida con un único material para ahorrar *draw calls*. |
| `VrSceneRegion` & `VrDistanceBand` | Histéresis por distancia para alternar detalle cercano, proxy lejano o desmontado. |
| `VrHeadsetProfile` | Presets ópticos calibrados (`googleCardboardV2`, `boboVrZ6`, `vrBox2`) para IPD, FOV y distorsión. |
| `VrFixedFoveation` | Foveación fija opcional (~72 % de píxeles a 0.6/0.6); medir FPS antes de activar por escena. |
| `VrDirectionalShadowSettings` & `VrContactShadowSpec` | Sombras direccionales globales o huellas de contacto ligeras bajo avatares y props. |

Consulta también [docs/adaptive_thermal_quality.md](docs/adaptive_thermal_quality.md) para el control térmico y recuperación de calidad.

---

## Capacidades experimentales y límites de alcance

Los siguientes componentes son utilidades experimentales/heurísticas y **no** sustituyen sistemas certificados de seguridad física ni drivers nativos completos:

- **`VrPhysicalGuardianService` (experimental):** respeta `VrPassthroughMode.off` por defecto salvo que el host habilite explícitamente `allowGuardianPassthroughWhenOff`.
- **`VrMultiCameraSpaceMapper` y `VrSyntheticLidarScanner` (experimentales):** producen estimaciones heurísticas acotadas (`isHeuristicEstimate == true`), no mediciones de un escáner LiDAR físico.
- **`VrOpenXrNativeBridge` (experimental):** contrato de ciclo de vida en Dart sin biblioteca FFI OpenXR nativa certificada.

---

## Verificación

```sh
flutter pub get
flutter analyze
flutter test
```

## Licencia

Apache License 2.0 — consulta [LICENSE](LICENSE).
