# vrlizate_scene

![Arquitectura de vrlizate_scene](doc/overview.png)

Adaptador estereoscópico de alto rendimiento sobre **Flutter GPU (`flutter_scene`)** para el motor [`vrlizate`](../vrlizate/README.md). Renderiza escenas 3D PBR, glTF/GLB, avatares procedurales, agua Fresnel, sombras y UI espacial en dos ojos a 60–120 Hz con seguimiento 3DoF/6DoF, gestos **vMudras** y control térmico automático.

> Versión actual: **1.0.0** (rama `feature/flutter-scene-0.25.1` lista sobre `flutter_scene ^0.25.1`). Consulta [CHANGELOG.md](CHANGELOG.md). Requiere Dart `^3.14.0`, Flutter `>=3.50.0` (compatible `>=3.47.6`) y backend Impeller / Flutter GPU.

---

## ¿Qué resuelve y cuándo usarlo?

- **Vista VR estéreo lista para producción (`StereoSceneView`):** espacio nativo de **mano derecha (`+X` derecha, `+Y` arriba, `-Z` frente)** sobre `flutter_scene ^0.25.1`, proyección asimétrica *off-axis* (convergencia 1.8 m), IPD configurable, compositor estéreo de **1 sola pasada GPU (`VrStereoCompositePostProcess`: SGSR1 + Lens Warp + CA)**, perfiles ópticos (`VrHeadsetProfile`), mirada (*gaze dwell*), láser de mano/mando y gestos **vMudras** integrados.
- **PBR GPU, vegetación SSS, agua Fresnel y Realidad Mixta:** definiciones PBR estáticas compatibles con `@RecordUse()` (`VrPbrDefinitions`), auto-cooking KTX2 `ASTC 4×4` + Toksvig en `RetainedSceneAdapter`, follaje procedural con *Subsurface Scattering* (`diffuseTransmission`), agua animada (`VrAnimatedWaterController`), niebla atmosférica (`VrLook.inheritFog`), ajuste a superficies reales y guardián físico (`VrRoomBoundaryGuardian`).
- **Avatares y actores GLB eficientes:** 6 especies procedurales (`VrAvatarNode`) y caché LRU de modelos GLB (`VrGlbTemplateCache`) con mezcla de animaciones (`VrActorAnimation`).
- **Calidad adaptativa ADPF y transiciones de portal:** presets `low` (0.60×), `medium` (1.00×), `high` (MSAA + `contactShadows`) y `ultra` (1.15× + bloom), gobernador térmico con **Android ADPF (`getThermalHeadroom` + `PerformanceHintManager`)** y transiciones `portalIris` / `smoothFade`.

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
| `VrPbrDefinitions` | Definiciones estáticas `FmatMaterial.define(...)` compatibles con `@RecordUse()` (`clearcoat`, `sheen`, `foliage`, `lightmap`, `specularMap`, `transmission`) sin compilaciones mid-frame. |
| `VrStereoCompositePostProcess` | Compositor estéreo fusionado en 1 sola pasada GPU (`shaders/vr_stereo_composite.frag`: SGSR1 + Lens Warp + CA) que ahorra un render target DRAM y elimina el doble remuestreo. |
| `VrSceneMeshBatch` | Instancia una geometría repetida con un único material (`shadowStatic: true` opcional) para ahorrar *draw calls* y re-renderizado de sombras. |
| `VrSceneRegion` & `VrDistanceBand` | Histéresis por distancia para alternar detalle cercano, proxy lejano o desmontado. |
| `VrHeadsetProfile` | Presets ópticos calibrados (`googleCardboardV2`, `boboVrZ6`, `vrBox2`) para IPD, FOV y distorsión. |
| `VrFixedFoveation` | Foveación fija opcional (~72 % de píxeles a 0.6/0.6); medir FPS antes de activar por escena. |
| `VrDirectionalShadowSettings` & `VrContactShadowSpec` | Sombras direccionales con caché `shadowStatic`, `contactShadows` en pantalla o huellas de contacto ligeras bajo avatares y props. |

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
