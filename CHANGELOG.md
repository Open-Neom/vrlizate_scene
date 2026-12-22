# Changelog

## Unreleased (flutter_scene 0.25.1 & SOTA P0) - 2026-12-22

- **Upgrade to `flutter_scene ^0.25.1` (`scene3d 0.25.0`, `scene_core 0.25.0`) & native right-handed coordinates (`+X` right, `+Y` up, `-Z` forward):**
  - Update `StereoHeadRig.screenRight`, world-panel optics/UVs (`VrWorldPanelHost`, `VrWorldPanelSurface`), `VrSceneInputController`, ARCore/VIO `VrSpatialTracking` (removing artificial Z/X reflection matrices), `SimulatedHandVisuals`, `VrControllerFeedbackVisuals`, `VrSpatialPhotoMeshBuilder`, and `VrRetainedSceneAdapter` quads to right-handed coordinates, removing legacy `scaleByVector3(-1, 1, 1)` mirror hacks.
  - Add static `@RecordUse()`-compatible PBR definitions in `VrPbrDefinitions` (`lib/src/vr_pbr_definitions.dart`) and wire them across `VrNaturalBiome`, `VrArchitectureGeometry`, `VrWaterSurface`, `VrSceneMaterialCache`, `SimulatedHandVisuals`, `VrAvatarNode`, and `VrPeerAvatarStage`.
  - Migrate engine 2D value types (`Size2D`, `Rect2D`, `Vector2`, `SamplingQuality`), call `FlutterScene.ensureInitialized()` in `VrGpuResourceGate` and test helpers, and keep `LatheGeometry` disambiguated.
- **Single-pass fused stereo post-process (`vr_stereo_composite.frag` + `VrStereoCompositePostProcess`):**
  - Fuse SGSR1 spatial upscaling, Brown-Conrady lens warp, and chromatic aberration into one GPU pass inside `StereoSceneView`, eliminating a full-screen DRAM intermediate render target and double resampling blur.
- **ADPF thermal headroom governor & GPU shadows/foliage:**
  - Upgrade `VrFrameQualityMonitor` to consume Android ADPF `getThermalHeadroom(10)` and `PerformanceHintManager` signals, stepping down proactively at `headroom >= 0.95` and recovering in `15 s` at `headroom <= 0.78` even under `THERMAL_STATUS_LIGHT` (`1`).
  - Add `shadowStatic` support to `VrSceneMeshBatch`, enable `contactShadows` in `VrDirectionalShadowSettings` on `high`/`ultra` tiers, preserve world fog via `VrLook.inheritFog`, and enable thin *Subsurface Scattering* (`diffuseTransmission`) on procedural foliage in `VrNaturalBiome`.

## 1.0.0 - 2026-11-25

- Integrate live `vrlizate_mudras` engine into `StereoSceneView` with Single Gesture Owner gating, Dhyana activation, `Padacāra` finger-walk, Chakra-Turn 360° world rotation, Astrolabe HUD, Anjali/Hakini hooks, isotropic `worldLandmarks21` propagation, and 1D/2D/3D multi-view HUD badge.
- Add Mixed Reality & spatial authoring capabilities: `VrArHandOcclusionMask` (real hand occlusion & translucent AR passthrough silhouettes), Wall/Desk Surface Snap, Depth Occlusion Grid, Spatial Multi-Window Manager, 2D-to-3D Spatial Photo Mesh Builder, and mouse-style pinch routing / 3D pinch-grab depth manipulation / Air Paint live repaint.
- Add volumetric avatar-personalized hands, avatar anti-overlap separation, two-hand breaststroke swim locomotion HUD, and `StereoSceneView.defaultReadThermalStatus` for automatic thermal quality recovery across all scenes.
- Promote automatic KTX2 `ASTC 4×4` + Toksvig PBR cooking in `RetainedSceneAdapter`, GPU Fresnel animated water (`VrAnimatedWaterController`, `VrWaterNormalBank`), and atmospheric height-fog (`VrAtmosphericFogProfile`), and remove obsolete OpenGLES Y-flip in SGSR1/lens-warp shaders.
- Disable floating 3D HOME button by default (Hold-`B` returns home cleanly) and route hands-free modal confirm/cancel cleanly.
- Require `vrlizate ^1.13.0` for procedural curves, edge-turn input and renderer
  sessions; the previous `^1.12.0` lower bound admitted an incompatible engine.
- Harden `VrPhysicalGuardianService` (filter obstacle confidence `< 0.30`, separate manual passthrough blend from temporary Guardian proximity floor, and respect `VrPassthroughMode.off`) and bound voxel/contour retention in `VrSyntheticLidarScanner` and `VrMultiCameraSpaceMapper` (`A06`, `A10`).

- Promote `vrlizate_scene` to stable `1.0.0` aligned with the Open Neom modular architecture (`lib/utils/constants/`, `lib/utils/enums/`, `lib/domain/models/`, `lib/domain/services/`, `lib/ui/`).
- Hide center gaze dwell reticle (`_ReticlePainter`) when a remote phone controller or gamepad suppresses gaze dwell (`isGazeSuppressed`), while keeping 3D laser pointer aiming reticles active.
- Bound `VrSyntheticLidarScanner` acoustic sonar surface ring buffer (`8` surfaces) and contour segment history (`32` segments) and wrap `VrSpatialPassthroughOverlay` eye viewports in `RepaintBoundary` to prevent memory leaks and frame drops during stereo passthrough.
- Add 6-Channel Synthetic LiDAR & Multi-Sensor Spatial Mapping (`VrSyntheticLidarScanner`, `VrMultiCameraSpaceMapper`, `VrAcousticSonarEcho`, `VrRfRadioBeaconSample`, `VrEnvironmentalHardwareSample`, `VrSpatialWireframePainter`, `VrSonarEcholocationPainter`) fusing Tri-Camera CV, Ultrasonic FMCW Sonar, Wi-Fi/BLE RSSI+CSI+RTT, Barometer, Magnetometer, PDAF Focus Distance, ALS/IR, UWB, and IMU Floor Vibrometry into a 360° 16×6 depth grid.
- Add `VrDeviceSensorPairProfile` (including `s25VisorWithMotoEdgeJoystick`) and `VrSpatialCaptureScheduler` for multi-rate CPU/NPU/GPU workload balancing across the Visor and Joystick smartphones.
- Add `VrPhysicalGuardianService`, `VrGuardianAlertLevel`, and `VrGuardianProximityState` for automatic passthrough fade-in when approaching physical walls/furniture and comfort vignette during fast locomotion.
- Add `VrSceneConstants` and `VrSceneTranslationConstants` centralizing stereo convergence, IPD, gaze dwell (`2.6 s`), Button B + gaze drag hold (`0.85 s`), lighting preset parameters, and transition constants.
- Add `VrLightingPreset` (`daylight`, `neonArcade`, `warmGallery`, `deepSpace`, `sunset`) with deterministic ambient/directional colors and intensities.
- Add `VrSceneTransitionStyle` (`instant`, `smoothFade`, `portalIris`, `zoomSlide`) and `VrSceneTransitionController` for smooth transition progress (`0.0..1.0`), fade opacity, iris aperture, and FOV warp when entering/exiting apps or portals.
- Add `VrAvatarNode.setPose` support (`VrAvatarPose` & `VrShoulderKinematics`),
  `VrLimbKinematics` / `VrFirstPersonFeetRig` for two-point capsule limbs and
  first-person VR gait, and `VrExplodedSceneRig` / `VrGrowthSchedule` for
  interactive exploded views, vertical scan reveals, and staggered world pop-in.

- Integrate left-stick rim turning into walking scenes using virtual body yaw,
  preserving tracked head motion and the requested travel direction. Expose
  `edgeTurnEnabled`; seated/custom locomotion stays independent. Clear input
  on suspension/recenter so an old turn cannot resume with the scene.

- Add an exact-model `VrDevicePerformanceCatalog` and host-injected
  `VrDevicePerformanceScope` for startup quality. Explicit scene quality takes
  precedence; subsequent adaptive quality is preserved. Catalogued panel Hz
  are capabilities, not measured application FPS.

- Add opt-in `VrFixedFoveation` to `StereoSceneView`: lower-resolution full-eye
  backgrounds plus projection-matched sharp centers, rendered together in one
  frame. Defaults reduce nominal color-target pixels to 72%; extra geometry,
  shadow and composition passes require device A/B testing. No temporal reuse,
  hardware VRS or eye tracking. Viewport-local effects need a separate adapter.

- Add `VrSceneRegion` for near detail, far proxy and detached visual regions,
  with bounds-based distance and hysteresis. Rendering, data retention and
  gameplay state keep separate lifecycles.
- Add procedural `VrAvatarNode` (`human`, `robot`, `orb`, `fox`, `axolotl`, `sprout`) with shared GPU geometry, instanced submission and near/far LOD.
- Add `VrActorAnimation` for semantic crossfading (`idle`, `walk`, `wave`) of imported GLB clips and `VrGlbTemplateCache` for bounded LRU template reuse.
- Add `VrStereoSceneLayers` and `VrSceneHomeControlLifecycle` for composable stereo scene overlays and world-space HOME control lifecycle.

## 0.5.0 - 2026-09-22

- Use engine build/raster timings and a refresh-rate budget for sustained quality
  reduction; pause/reset evaluation with lifecycle and visibility. Isolate the
  reticle repaint and retain its pointer callback.
- Reveal connected controller feedback at 30° physical downward head pitch and
  hide below 20°. Stick-controlled camera pitch does not trigger visibility;
  explicit legacy gaze-window parameters retain their previous behavior.

- Require Flutter 3.47.0 or newer, matching the flutter_scene dependency's
  minimum supported SDK.
- Respect persistent connected-controller dwell suppression for scene controls
  and system HOME; regression coverage preserves hover and fresh resume.
- Re-export world-panel text specifications/builders for consistent readable
  application surfaces and GPU-independent layout tests.
- Disabling gaze discards hover, partial dwell and grace at the next input tick;
  returning from preparation requires a fresh dwell and never calls parents
  during widget build. System HOME remains usable when gameplay gaze is off.
- Keep desktop touch/gamepad preview usable without starting unregistered
  native motion-sensor plugins; mobile head tracking and temple taps remain.

- Add retained core scene adapter with identity-cached GPU resources, explicit
  unsupported-renderable diagnostics and injectable headless test resources.
- Add validated viewer profiles/scopes, independent vehicle body yaw, optional
  locomotion/look input and a single unhandled-temple-tap callback.
- Keep reticles at actual hit depth even when gameplay owns dwell activation.
- Default medium renders at native resolution; high disables bloom. Display
  pixel density and refresh rate no longer imply a GPU performance tier.
- Gate renderer/sensor/input startup on confirmed shader readiness, with timeout,
  explicit retry and a readable recovery screen instead of a silent black world.

- Require vrlizate 1.12.0 for shared spatial input and consumed events.
- Integrate held input at frame cadence, correct renderer-relative axes and
  separate gamepad sticks. Select the current remote ray, not cached head gaze.
- HOME/recenter run before gameplay; consumed actions do not activate twice.
  `onInteractionRay` supplies a borrowed ray for application manipulation.
- Project the active controller reticle per eye and suppress automatic dwell
  while pointing. World-locked controls keep their spatial placement.
- Mark OpenXR and quad layers experimental. They do not constitute a native
  compositor or prove zero-copy rendering. Native fallback must be explicit.
- Fix render-loop start/dispose races, frame ownership on failures and signed
  OpenXR FOV projection. `dispose` is asynchronous; await it for session cleanup.
- ES: locomoción por tiempo, rayo compartido, HOME prioritario y selección única.
  OpenXR sigue siendo infraestructura experimental; no un backend entregado.

## 0.4.0 — 2026-09-05

### Added

- `VrWorldNavigationScope` supplies a host-owned HOME action to stereo scenes.
  The HOME button is placed once in world space and remains selectable by gaze
  independently of application targets.
- Re-export world action panels/poses and advanced 3D controls from
  `vrlizate_widgets`, alongside the multimodal driver/arbiter interfaces.
- `StereoHeadRig.screenRight` exposes the renderer's screen-horizontal axis
  separately from the underlying rig's local `right` direction.
- Projection regression tests cover near/far disparity, convergence,
  off-center and rotated poses, and agreement between reticles and gaze rays.

### Fixed

- Corrected the left/right eye baseline to match flutter_scene's view convention,
  fixing inverted stereo depth.
- Replaced toe-in cameras with parallel cameras and an asymmetric off-axis
  projection. This preserves the configured convergence plane and image inset
  without vertical disparity in projected panel corners.
- Corrected signed binocular angular parallax, including disabled/infinite
  convergence; non-finite convergence settings no longer poison camera rays.
- Suppress dwell before advancing its state, so releasing a higher-priority
  controller restarts selection on the same target after hysteresis. Hover is
  preserved and suppressed dwell does not mark the target as already selected.
- Decorative hand visuals no longer intercept raycasts. They share three meshes
  and reuse scratch vectors and node transforms during animation.

### Packaging and documented limits

- Prepare the package for pub.dev with hosted dependencies on
  `vrlizate ^1.11.0` and `vrlizate_widgets ^0.3.0`; local workspace overrides
  are excluded from the archive.
- Document simulated hands, orientation-only tracking, frame-interval quality
  heuristics and the absence of a frame-rate guarantee.
- Document that the custom projection currently bypasses directional shadows,
  SSAO and SSR in flutter_scene 0.22.2, and that exposed lens-distortion
  coefficients are not applied. Remove earlier claims that convergence
  guarantees freedom from double vision or eye fatigue.
- Record the tested SDK and the companion Home's unresolved low-end
  profile-performance limitation.

The historical 0.3.0 notes below describe the earlier implementation. Its toe-in
and guaranteed-comfort claims are superseded by the corrections and limitations
in 0.4.0.

## 0.3.0 — 2026-09-03

### Added
- **Stereoscopic Optical Convergence (`StereoHeadRig.convergenceDistance = 1.8m`)**:
  - Replaced parallel infinity-only cameras with exact toe-in convergence aiming at a comfortable 1.8m focal plane (vergence-accommodation conflict mitigation).
  - Eliminates diplopia (double vision) and eye fatigue for near- and mid-field objects (1.0m to 2.5m).
  - Added analytical angular screen parallax function `parallaxAtDistance(distanceMeters)`: crossed (negative / pop-out), zero (focal comfort plane), and uncrossed (positive / deep into the scene).
  - Exposed per-eye convergence gaze rays (`leftGazeRay`, `rightGazeRay`) intersecting exactly at the convergence point.
- **Zero-GC `VrInputArbiter` Gaze Dwell Suppression**:
  - `StereoSceneView` now integrates with `VrInputArbiter`: automatically suppresses gaze dwell progression and accidental clicks whenever active higher-priority input sources (remote smartphone joystick, physical gamepad, laser pointer) are engaged.
- **Community Input Interfaces Re-Export**:
  - Re-exported `VrInputDriver`, `VrInputSink`, `VrGamepadDriver`, `VrGamepadButton`, and `VrGamepadStick` from `package:vrlizate_scene/vrlizate_scene.dart`.

## 0.2.0 — 2026-08-27

### Added
- **Dual Stereoscopic Reticles (`StereoSceneView`)**: Center-gaze reticle rendered into both eye viewports at 25% (left) and 75% (right) screen width with animated dwell arc.
- **Physical Visor Alignment Guide (`showAlignmentDivider = true`)**: Central 3px black divider with top and bottom cyan alignment notch ticks to prevent optical cross-bleed and assist physical visor centering.
- **Hands-Free Zenith Recenter (`zenithRecenter = true`)**: Tilting head upwards (>55° pitch) presents a calibration target with 0.8s dwell to recalibrate the forward heading hands-free.
- **Double-Tap Recenter (`doubleTapToRecenter = true`)**: Double-tapping the screen recalibrates orientation with medium haptic pulse.
- **Micro-Haptics Integration (`enableHaptics = true`)**: Integrated tactile feedback on dwell progress and selection.
- **Refined Smart Quality Tiers (`VrQualityPreset.detectTier`)**: Differentiates high-DPR flagships (≥90Hz & DPR ≥ 2.7) from budget 90Hz panels (Moto G20) which auto-select the optimized `low` preset (no MSAA/Bloom, 0.75x resolution).
- **Fast Dynamic Scaling**: Frame evaluation window tuned to ~1.2s for responsive throttling.
