import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart'
    show DeviceOrientation, HapticFeedback, SystemChrome, SystemUiMode;
import 'package:flutter_scene/scene.dart';
import 'package:vector_math/vector_math.dart' as vm;
import 'package:vrlizate/vrlizate.dart'
    show
        CameraRig,
        ControllerHand,
        GazePointer,
        HeadTracker,
        RotationTarget,
        InertialTapDetector,
        VrAimHistory,
        VrAimRaySample,
        VrGamepadButton,

        VrGamepadStick,
        VrHandPosture,
        VrHandSwimLocomotionDetector,
        VrHysteresisPinchDetector,
        VrPinchEvent,
        VrPinchFinger,
        VrPinchGestureKind,
        VrPinchTapAndTypeDetector,
        VrSensorCapabilities,
        VrSpatialInputState,
        VrSwimLocomotionUpdate,
        VrInputArbiter,
        VrInputEvent,
        VrInputSource,
        VrInputType;
import 'package:vrlizate_mudras/vrlizate_mudras.dart'
    show VrMudraHandInput, VrMudraSemanticAction, VrMudraFrameState;
import 'package:vrlizate_widgets/vrlizate_widgets.dart'
    show VrButton3D, VrTextLabel;

import 'pbr_texture_library.dart';
import 'quality_preset.dart';
import 'vr_ktx2_texture.dart';
import 'vr_device_performance.dart';
import 'vr_fixed_foveation.dart';
import 'vr_frame_quality.dart';
import 'vr_gpu_resource_gate.dart';
import 'simulated_hand_visuals.dart';
import 'stereo_head_rig.dart';
import 'vr_hand_pinch_grab_controller.dart';
import 'vr_hand_laser.dart';
import 'vr_spatial_tracking.dart';
import 'vr_look.dart';
import 'vr_world_navigation_scope.dart';
import 'vr_world_panel_host.dart';
import 'vr_input_session_scope.dart';
import 'vr_controller_feedback.dart';
import 'vr_controller_feedback_visuals.dart';
import 'vr_scene_input_controller.dart';
import 'vr_scene_home_control_lifecycle.dart';
import 'vr_stereo_scene_layers.dart';
import 'vr_stereo_safe_viewport_frame.dart';
import 'vr_sgsr_upscale_post_process.dart';
import 'vr_stereo_composite_post_process.dart';
import 'vr_graphics_comfort_settings.dart';
import 'stereo_hud_overlay.dart';
import 'vr_predictive_motion_culler.dart';
import 'vr_scene_pointer_interaction.dart';
import 'vr_viewer_profile.dart';
import 'vr_zenith_recenter.dart';
import '../ui/vr_hand_hold_visual_state.dart';
import '../ui/vr_hand_widget_pinch_dispatcher.dart';
import '../utils/constants/vr_scene_constants.dart';
import 'openxr/vr_openxr_swapchain_bridge.dart';

/// Menu holds and clicks advance only with a new measurement from this hand.
/// Fused predictions can change position or relax a pinch while repeating the
/// contributing cameras' capture time.
class _HandPinchCaptureClock {
  static const maxAgeUs = 250000;
  int? stamp;
  double lastReceipt = 0;
  double eventTime = 0;
  bool waitForOpen = false;

  void cancel({required bool pressed}) {
    waitForOpen |= pressed;
  }

  bool isMeasured(int? next, int snapshot) =>
      next != null &&
      next >= 0 &&
      next <= snapshot &&
      snapshot - next < maxAgeUs &&
      (stamp == null || next >= stamp!);

  bool hasGap(int next, double now) =>
      stamp != null && (next - stamp! >= maxAgeUs || now - lastReceipt >= .25);

  void advance(int next, double now) {
    final previous = stamp;
    eventTime = previous == null || hasGap(next, now)
        ? now
        : eventTime + (next - previous) / Duration.microsecondsPerSecond;
    stamp = next;
    lastReceipt = now;
  }
}

/// Stereoscopic VR view over a flutter_scene [Scene], driven by the
/// vrlizate input stack.
///
/// Renders [scene] as two half-screen eye views via [StereoHeadRig] and a
/// vrlizate `HeadTracker` (gyroscope), with touch-drag fallback. When
/// [gazeEnabled], a center-gaze raycast runs every frame through the
/// vrlizate `GazePointer` (adaptive dwell + grace period): dwell on a named
/// `Node` long enough and [onGazeSelect] fires — no joystick, no buttons.
///
/// Only nodes with a non-empty `Node.name` are gaze-interactive.
class StereoSceneView extends StatefulWidget {
  /// Optional host hook fired whenever dynamic scaling steps down visual
  /// quality (or remains under pressure at [VrQualityTier.low]), allowing
  /// background co-processors (such as on-device AI weights) to evict RAM.
  static void Function(VrQualityPreset nextPreset)? onGlobalQualityStepDown;

  const StereoSceneView({
    super.key,
    required this.scene,
    this.rig,
    this.headTracker,
    this.ipd,
    this.stereoImageInset,
    this.touchFallback = true,
    this.doubleTapToRecenter = true,
    this.zenithRecenter = true,
    this.showAlignmentDivider = true,
    this.enableTempleTap = true,
    this.templeDoubleTapToRecenter = vrSceneDefaultTempleDoubleTapToRecenter,
    this.enableHandTracking = true,
    this.handGlowColor = const Color(0xFF00E5FF),
    this.gazeEnabled = true,
    this.enableHaptics = true,
    this.gazeDwellSeconds = VrSceneConstants.defaultGazeDwellSeconds,
    this.onGazeSelect,
    this.onGazeHoverChanged,
    this.onControllerSelectMiss,
    this.showManualReticle = false,
    this.handLaserFocus,
    this.gazeFilter,
    this.showReticle = true,
    this.showHomeControl = vrSceneDefaultShowHomeControl,
    this.showControllerFeedback = true,
    this.showGamepadLaserBeam = true,
    this.quality,
    this.fixedFoveation,
    this.sgsrUpscale,
    this.dynamicScaling = true,
    this.targetRefreshRateHz,
    this.readThermalStatus,
    this.readThermalHeadroom,
    this.qualityContext,
    this.onQualityChanged,
    this.onTick,
    this.onNavigationApplied,
    this.look,
    this.convergenceDistance = 1.8,
    this.arbiter,
    this.openXrBridge,
    this.onInteractionRay,
    this.onWorldPanelVisibilityChanged,
    this.locomotionEnabled = true,
    this.lookInputEnabled = true,
    this.edgeTurnEnabled = true,
    this.onUnhandledTempleTap,
    this.enablePinchObjectGrab = true,
    this.fingerSpecificPinches = false,
    this.pinchGrabFilter,
    this.resolvePinchGrabTarget,
    this.customPinchGrabPicker,
    this.onPinchGrabUpdate,
    this.onHandPinchEvent,
  });

  /// Tools such as PinchType need distinct finger codes. Ordinary scene
  /// interactions instead treat the four thumb contacts as one button.
  final bool fingerSpecificPinches;

  /// Whether holding a pinch while aiming at an interactive 3D
  /// object grabs and moves it in 3D (X/Y + live metric depth Z).
  final bool enablePinchObjectGrab;

  /// Optional predicate deciding which 3D scene [Node]s can be grabbed and
  /// repositioned via hand pinch (defaults to [VrHandPinchGrabController.defaultCanGrabNode]).
  final bool Function(Node node)? pinchGrabFilter;

  /// Optional resolver mapping a grabbed child handle [Node] (for example, a
  /// giant floating 3D window's move bar) to the container [Node] that should
  /// actually translate in world space.
  final Node? Function(Node hitNode)? resolvePinchGrabTarget;

  /// Optional custom picker evaluated before default raycast when starting a
  /// 3D Pinch-Grab (supports proximity reach or generous cone selection for
  /// movable props and interactive NPC parts).
  final Node? Function(vm.Ray pickRay, vm.Vector3? handWorldPosition)?
  customPinchGrabPicker;

  /// Optional callback invoked on pinch-grab start, 3D move, and release.
  final void Function(VrPinchGrabUpdate update)? onPinchGrabUpdate;

  /// Optional callback receiving semantic mouse-style pinch events (`tap` =
  /// primary click, `doubleTap` = secondary click, `holdProgress` / `holdCommit`)
  /// together with the active 3D pick ray and live world-space hand tip.
  final void Function(
    VrPinchEvent event,
    vm.Ray pickRay,
    vm.Vector3? handWorldPosition,
  )?
  onHandPinchEvent;

  /// Reserved experimental OpenXR integration hook; currently unused.
  ///
  /// Supplying this does not bypass Canvas or activate native XR rendering.
  /// This widget still uses the ordinary flutter_scene stereo render path.
  final VrOpenXrSwapchainBridge? openXrBridge;

  /// Current controller ray (or head gaze), before demo listeners and per tick.
  /// The ray is reused: copy its vectors if retaining it for drag/input logic.
  final void Function(vm.Ray ray)? onInteractionRay;

  /// Suspend host-owned locomotion and forward controller events to the
  /// scene arbiter while a modal world surface owns input.
  final ValueChanged<bool>? onWorldPanelVisibilityChanged;

  /// Observe accepted virtual motion, for example to constrain walking to a
  /// room or track a traversal. Motion from head tracking is independent.
  final VrScenePlanarNavigation? onNavigationApplied;

  /// Disable for grid puzzles, seated experiences and vehicle-owned motion.
  final bool locomotionEnabled;

  /// Whether the look stick rotates the view; head tracking is unaffected.
  final bool lookInputEnabled;

  /// Face a sustained left-stick rim direction during smooth locomotion.
  /// Disable for experiences that assign their own meaning to the left stick.
  final bool edgeTurnEnabled;

  /// Optional input arbiter for unified multimodal priority & gaze suppression.
  ///
  /// When provided, dwell progress and auto-selection are cleanly suppressed
  /// while higher priority inputs (e.g. 2nd phone remote, touch) are actively interacting.
  final VrInputArbiter? arbiter;

  /// Zero-parallax distance in meters before optical image inset (default 1.8m).
  ///
  /// An off-axis projection keeps the cameras parallel and aligns the views
  /// at this depth. Null or non-positive values disable the convergence shift.
  /// Physical lens calibration remains necessary for viewing comfort.
  /// A shared [VrViewerProfileScope] overrides this value and the rig's FOV.
  final double? convergenceDistance;

  /// Interpupillary distance in meters (defaults to 0.064m / 64mm).
  /// An explicit value overrides the shared viewer profile's IPD.
  final double? ipd;

  /// Optical image-center correction. Positive values move both eye images
  /// inward without changing the virtual cameras' anatomical IPD.
  /// An explicit value overrides the shared viewer profile's inset.
  final double? stereoImageInset;

  /// Whether double-tapping on screen recenters the horizontal gaze heading.
  final bool doubleTapToRecenter;

  /// Whether looking straight up (more than ~55° above the horizon for 0.8 s)
  /// triggers hands-free recentering. Looking down never triggers it, so the
  /// downward-gaze controller feedback window is unaffected.
  final bool zenithRecenter;

  /// Whether a physical tap on the visor/temple triggers gaze selection.
  final bool enableTempleTap;

  /// Explicit opt-in for inertial double-tap recentering. Turning the head can
  /// produce acceleration peaks; those must not reset heading by default.
  /// Does not affect screen double taps or explicit controller commands.
  final bool templeDoubleTapToRecenter;

  /// Called for a visor tap when this view has no actionable target. Retained
  /// game hosts can dispatch their primary action through the shared arbiter.
  /// The current interaction ray is published before this callback.
  final VoidCallback? onUnhandledTempleTap;

  /// Whether to render decorative, head-relative holographic hands.
  ///
  /// This legacy option displays a simulated idle pose; it does not enable
  /// optical hand tracking or consume measured hand landmarks.
  final bool enableHandTracking;

  /// Color accent for the 3D holographic hands glowing energy joints.
  final Color handGlowColor;

  /// Whether to render a central physical alignment divider and notch ticks.
  final bool showAlignmentDivider;

  /// Whether tactile haptic feedback is enabled for gaze dwell and interactions.
  final bool enableHaptics;

  /// The flutter_scene scene to render in stereo.
  final Scene scene;

  /// External rig; when omitted an owned one is created (eye height 1.6 m).
  final StereoHeadRig? rig;

  /// External head tracker; when omitted an owned one is created and
  /// started/stopped with this widget's lifecycle.
  ///
  /// Providing a custom tracker opts out of [VrSpatialTrackingScope]: its
  /// target ownership is external and must not compete with absolute VIO.
  final HeadTracker? headTracker;

  /// Whether touch-drag rotates the view as a gyroscope fallback.
  final bool touchFallback;

  /// Whether center-gaze raycasting + dwell selection is active.
  final bool gazeEnabled;

  /// Base dwell time in seconds before a gaze selects its target.
  final double gazeDwellSeconds;

  /// Called when a named node is dwell-selected.
  final void Function(Node node)? onGazeSelect;

  /// Called when the gazed node changes (null when gaze leaves all nodes).
  final void Function(Node? node)? onGazeHoverChanged;

  /// Observes an exact optical ray hit on a particular node. Other scene
  /// geometry never needs a Flutter hit test for this indicator.
  final ({Node target, ValueChanged<bool> onChanged})? handLaserFocus;

  /// Optional scene-node filter used by gaze raycasting.
  ///
  /// A world-space modal can restrict gaze to its own controls while open,
  /// preventing scenery from stealing the reticle without making the modal
  /// follow the user's head.
  final bool Function(Node node)? gazeFilter;

  /// Whether to draw the center reticle with dwell progress.
  final bool showReticle;

  /// Keep the aiming point when a controller disables timed gaze selection.
  /// This does not enable dwell or change the laser position.
  final bool showManualReticle;

  /// Default A action in head-aim mode, after panels and scene targets decline.
  /// A missed laser or hand selection must never invoke this action.
  final VoidCallback? onControllerSelectMiss;

  /// Whether to add the renderer's floating, world-locked HOME button.
  /// Defaults to `false` because holding `B` / Back already prompts returning
  /// to VRlizate Home. Opt in with `true` only if an experience needs an
  /// explicit floating 3D HOME plate. Resource-loading/failure recovery still
  /// exposes the navigation back action.
  final bool showHomeControl;

  /// Whether to allocate and draw the controller's 3D status overlay.
  /// Input drivers, controller events and pointer interaction remain active.
  final bool showControllerFeedback;

  /// Draws a luminous stereoscopic laser beam from the user's right hand to
  /// the 3D pointer hit whenever a hardware controller (e.g. LinYuvo KS31-04
  /// `ZR` laser) is actively pointing. Hosts that render their own 3D mesh
  /// beam (such as `VirtualHomeScene`) may set this to `false`; the overlay
  /// laser still automatically activates over floating World Panels.
  final bool showGamepadLaserBeam;

  /// Quality preset; when null a conservative preset is selected.
  final VrQualityPreset? quality;

  /// Opt-in spatial foveation experiment: sharp center, lower-resolution
  /// periphery, both rendered in the SAME frame. Null keeps two uniform eyes.
  /// Uses four views and can cost more on geometry/shadow-bound scenes.
  /// See [VrFixedFoveation] for restrictions on screen-space effects.
  final VrFixedFoveation? fixedFoveation;

  /// Optional single-pass Qualcomm SGSR 1 (`BSD-3-Clause`) spatial upscaler.
  ///
  /// When active and supported by the Impeller shader backend, renders the 3D
  /// scene at `sgsrUpscale.internalRenderScale` (e.g. `0.75x`, cutting ~`43.8%`
  /// of shaded 3D fragments) and reconstructs edges to native DPR while keeping
  /// gaze reticles and controller overlays at crisp `1.0x` native resolution.
  final VrSgsrUpscaleConfig? sgsrUpscale;

  /// When true, sustained build/raster overruns reduce quality one tier.
  /// Monitoring pauses with the app lifecycle, disabled TickerMode, or a
  /// covering route (including non-opaque dialogs).
  final bool dynamicScaling;

  /// Intended render cadence for adaptive quality. Null uses the current
  /// display refresh rate (60 Hz only when the engine reports no valid rate).
  /// Set this when the app intentionally renders below the display cadence.
  /// This does not change the display mode or request an OS refresh rate.
  final double? targetRefreshRateHz;

  /// Optional fresh thermal severity reader using the Android 0–6 scale.
  /// Return null when no current reading is available. With adaptive quality
  /// enabled, thermal pressure can reduce quality, and cooling plus sustained
  /// frame headroom can restore it up to the requested preset.
  /// Optional host-registered fallback thermal status reader used by all
  /// [StereoSceneView] instances that do not pass an explicit
  /// [readThermalStatus]. Enables automatic thermal quality recovery
  /// (`onRecovery`) across every scene rather than one-way degradation.
  static Future<int?> Function()? defaultReadThermalStatus;

  /// Optional host-registered Android ADPF predictive thermal headroom reader
  /// (`PowerManager.getThermalHeadroom(10)`). Allows faster, accurate quality
  /// recovery on flagships without getting trapped at `low` under benign LIGHT
  /// thermal status (`1`), and proactive step-down before hard throttling.
  static Future<double?> Function()? defaultReadThermalHeadroom;

  /// Optional host-registered Android ADPF `PerformanceHintManager` callbacks
  /// (`setPerformanceHintTargetUs` / `reportPerformanceHintWorkUs`).
  static void Function(int targetBudgetUs)? defaultOnPerformanceHintTarget;
  static void Function(int actualWorkUs)? defaultOnPerformanceHintWork;

  final Future<int?> Function()? readThermalStatus;
  final Future<double?> Function()? readThermalHeadroom;

  /// Change this value when replacing content within a retained [scene].
  /// The new workload starts with fresh frame and thermal evidence.
  final Object? qualityContext;

  /// Called when the effective preset changes or is applied to a new scene.
  final void Function(VrQualityPreset preset)? onQualityChanged;

  /// Extra per-frame hook (elapsed, deltaSeconds).
  final void Function(Duration elapsed, double deltaSeconds)? onTick;

  /// Optional shared visual look (tone mapping, bloom, vignette, fog, AO).
  /// Re-applied whenever the effective quality preset changes, so expensive
  /// features (bloom, AO) stay in sync with dynamic downscaling.
  final VrLook? look;

  @override
  State<StereoSceneView> createState() => _StereoSceneResourceGateState();
}

/// A stable HeadTracker target, so changing scopes never starts a second IMU
/// backend. Spatial tracking observes the IMU for fallback without adding it to
/// a currently measured camera orientation.
class _SpatialRotationTarget implements RotationTarget {
  _SpatialRotationTarget(this.rig);
  final StereoHeadRig rig;
  VrSpatialTrackingController? spatial;
  RotationTarget get target => spatial ?? rig;
  @override
  void rotate(double yaw, double pitch) => target.rotate(yaw, pitch);
  @override
  void setOrientation(double yaw, double pitch) =>
      target.setOrientation(yaw, pitch);
  @override
  void setPitch(double pitch) => target.setPitch(pitch);
  @override
  void recenter() => target.recenter();
  @override
  void reset() => target.reset();
}

class _StereoSceneResourceGateState extends State<StereoSceneView> {
  @override
  Widget build(BuildContext context) => VrGpuResourceGate(
    onBack: VrWorldNavigationScope.maybeOf(context)?.onHome,
    builder: (_) => _ReadyStereoSceneView(configuration: widget),
  );
}

/// Do not start scene rendering, sensors or input listeners while resource
/// initialization has failed. Their existing lifecycle begins only on success.
class _ReadyStereoSceneView extends StatefulWidget {
  const _ReadyStereoSceneView({required this.configuration});
  final StereoSceneView configuration;

  @override
  State<_ReadyStereoSceneView> createState() => _StereoSceneViewState();
}

class _StereoSceneViewState extends State<_ReadyStereoSceneView>
    with WidgetsBindingObserver {
  static final Stopwatch _mudraClock = Stopwatch()..start();
  StereoSceneView get view => widget.configuration;
  late final StereoHeadRig _rig =
      view.rig ??
      StereoHeadRig(
        ipd: view.ipd ?? CameraRig.defaultIpd,
        convergenceDistance: view.convergenceDistance,
      );
  late final HeadTracker _headTracker =
      view.headTracker ?? HeadTracker(target: _rotationTarget);
  late final _SpatialRotationTarget _rotationTarget = _SpatialRotationTarget(
    _rig,
  );
  VrSpatialTrackingController? _spatial;
  VrSpatialTrackingScope? _spatialScope;
  VrSceneRigSpatialBridge? _spatialBridge;
  final _spatialEyeCenter = vm.Vector3.zero();
  VrSceneHandPoseBridge? _handBridge;
  bool _lensWarpActive = false;
  VrHandLaserController? _handLaser;
  bool? _pointingRight;
  bool _handLaserFocused = false;
  vm.Vector3? _worldLaserStart;
  VrAimRaySample? _pinchAim;
  final _handLaserTracker = VrHandLaserTracker();
  double? _laserPinchStart;
  bool? _laserPressRight;
  bool _laserPressLostAim = false;
  bool _beaconHandPointingWasActive = false;
  bool _beaconHandPinchWasDown = false;
  final VrAimHistory _handAimHistory = VrAimHistory(keepSeconds: 0.25);
  final VrHysteresisPinchDetector _handPinchDetector =
      VrHysteresisPinchDetector(closeStrength: VrHandLaserAim.closeStrength, openStrength: VrHandLaserAim.openStrength);
  final VrPinchTapAndTypeDetector _pinchTapAndTypeDetector =
      VrPinchTapAndTypeDetector(closeStrength: 0.72, openStrength: 0.45);
  // Optional debug output only at interaction edges. No images or positions.
  static const _tracePinch = kDebugMode && bool.fromEnvironment('VRLIZATE_PINCH_LOG');
  final _leftPinchClock = _HandPinchCaptureClock();
  final _rightPinchClock = _HandPinchCaptureClock();
  final VrHandPinchGrabController _pinchGrabController =
      VrHandPinchGrabController();
  final VrHandSwimLocomotionDetector _swimDetector =
      VrHandSwimLocomotionDetector();
  bool _swimWasEmitting = false;
  int _lastSwimStrokeCount = 0;
  bool _mudraWalkWasEmitting = false;
  int _lastMudraStepCount = 0;
  bool _mudraLookWasEmitting = false;
  final Map<String, dynamic> _beaconHandPointerPayload = <String, dynamic>{};
  bool _ownedHeadTrackerStarted = false;
  bool _appResumed =
      WidgetsBinding.instance.lifecycleState == null ||
      WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
  late final GazePointer _gaze = GazePointer(
    cameraRig: _rig.cameraRig,
    dwellDuration: view.gazeDwellSeconds,
    enableHaptics: view.enableHaptics,
  );

  final Map<String, Node> _nodesByName = {};
  final _gazeLifecycle = VrSceneGazeLifecycle();
  bool _sgsrShaderReady = false;
  bool _compositeSgsrReady = false;

  void _onSgsrShaderReadyChanged(bool ready) {
    if (_sgsrShaderReady == ready || !mounted) return;
    setState(() => _sgsrShaderReady = ready);
  }

  void _onCompositeSgsrReadyChanged(bool ready) {
    if (_compositeSgsrReady == ready || !mounted) return;
    setState(() => _compositeSgsrReady = ready);
  }

  bool _isSgsrActiveReady(
    VrSgsrUpscaleConfig cfg, {
    required bool isHandheldMono,
  }) {
    if (!cfg.isActive) return false;
    final fused = VrStereoCompositePostProcess.canFuse(
      lensWarpEnabled: !isHandheldMono,
      profile: _viewerProfile,
      sgsrConfig: cfg,
      stereoSplit: !isHandheldMono,
    );
    return fused ? _compositeSgsrReady : _sgsrShaderReady;
  }
  final ValueNotifier<double> _dwellProgress = ValueNotifier(0);
  final ValueNotifier<double> _zenithProgress = ValueNotifier(0);
  final ValueNotifier<double> _comfortVignetteAlpha = ValueNotifier(0);
  double _lastMotionYaw = 0.0;
  final vm.Vector3 _lastMotionEye = vm.Vector3.zero();
  bool _hasMotionSample = false;
  int _perfFrameCount = 0;
  double _perfAccumSec = 0.0;
  final VrZenithRecenterDetector _zenith = VrZenithRecenterDetector();

  InertialTapDetector? _tapDetector;
  VrQualityPreset? _basePreset;
  VrAdaptiveQuality? _adaptiveQuality;
  VrQualityPreset? get _preset => _adaptiveQuality?.current;
  VrWorldNavigationScope? _worldNavigation;
  late var _worldPanel = _createWorldPanel();
  VrWorldPanelHost _createWorldPanel() => VrWorldPanelHost(
    scene: view.scene,
    rig: _rig,
    lensProfile: () => _lensWarpActive ? _viewerProfile : null,
    viewerProfile: () => view.fixedFoveation == null ? _viewerProfile : null,
    onVisibility: (open) {
      _handLaser?.worldPanelActive = open;
      view.onWorldPanelVisibilityChanged?.call(open);
      _leftPinchClock.cancel(pressed: true);
      _rightPinchClock.cancel(pressed: true);
      _pinchTapAndTypeDetector.reset();
      _handPinchDetector.reset();
      _pinchGrabController.reset();
      _beaconHandPinchWasDown = false;
      _laserPressRight = null;
      _laserPinchStart = null;
      _pinchAim = null;
      _handAimHistory.clear();
      _swimDetector.reset();
      if (open) {
        _publishMudraAxes(VrMudraFrameState.idle);
        if (_swimWasEmitting) {
          _swimWasEmitting = false;
          _activeArbiter?.emit(type: VrInputType.navigate, source: VrInputSource.cameraHand,
              active: false, data: const {'stick': VrGamepadStick.left, 'x': 0.0, 'y': 0.0, 'swimLocomotion': true});
        }
      }
      _input.reset();
      _worldLaserStart = null;
      _pointingRight = null;
      _handLaser?.clear(this);
      _gazeLifecycle.invalidateTarget();
    },
  );
  Node? _screenTapPanel;
  bool get _systemGazeEnabled =>
      view.showHomeControl && _worldNavigation != null;
  VrButton3D? _worldHomeButton;
  vm.Vector3? _worldHomeCenter;
  List<Node> _worldHomeNodes = const [];
  late final _worldHomeLifecycle = VrSceneHomeControlLifecycle(
    enabled: view.showHomeControl,
  );

  static const String _worldHomeNodeName = '__vrlizate_system_home__';
  VrInputArbiter? _activeArbiter;
  late final VrSceneInputController _input = VrSceneInputController(
    rig: _rig,
    locomotionEnabled: view.locomotionEnabled,
    lookInputEnabled: view.lookInputEnabled,
    edgeTurnEnabled: view.edgeTurnEnabled,
    pick: _pickInputNode,
    activate: (node) {
      _activateGazeNode(node);
      if (view.enableHaptics) HapticFeedback.selectionClick();
    },
    recenter: _recenter,
    isSystemNode: (node) => node.name == _worldHomeNodeName,
  );
  final _PointerRepaint _pointerRepaint = _PointerRepaint();
  final vm.Vector3 _pointerPosition = vm.Vector3.zero();
  double _pointerDistance = 1.8;
  final VrScenePointerResolver _pointerResolver = VrScenePointerResolver();
  final vm.Vector3 _lastGeometryRayOrigin = vm.Vector3.zero();
  final vm.Vector3 _lastGeometryRayDir = vm.Vector3(0, 0, -1);
  SceneRaycastHit? _cachedGeometryHit;
  bool _hasGeometryRayCache = false;
  int _geometryPickAgeFrames = 0;
  final VrSceneViewerProfileBinding _profileBinding =
      VrSceneViewerProfileBinding();
  VrViewerProfile? _viewerProfile;
  ValueListenable<VrControllerFeedbackState>? _feedbackSource;
  VrControllerFeedbackVisuals? _feedbackVisuals;
  Scene? _feedbackScene;
  final _PointerRepaint _feedbackRepaint = _PointerRepaint();
  bool _feedbackCreationFailed = false;

  /// The quality preset currently in effect.
  VrQualityPreset? get effectivePreset => _preset;

  final _qualityPolicy = VrFrameQualityPolicy();
  final _predictiveCuller = VrPredictiveMotionCuller();
  static const _stableTurnTargets = bool.fromEnvironment(
    'VRLIZATE_STABLE_TURN_TARGETS',
  );
  late final _qualityMonitor = VrFrameQualityMonitor(
    policy: _qualityPolicy,
    onPressure: _reduceQuality,
    onRecovery: _recoverQuality,
  );
  late final vm.Vector3? Function() _readPointerPosition = () =>
      _input.pointerActive ? _pointerPosition : null;
  late final bool Function() _hideManualReticle = () =>
      !view.showManualReticle && (_activeArbiter?.isGazeSuppressed ?? false);
  bool _lastGazeSuppressed = false;

  void _syncQualityPreference({bool newScene = false}) {
    final base = _basePreset;
    if (base == null) return;
    final preferred = VrGraphicsComfortSettings.instance.resolvePreset(
      base,
      isHandheldMono: vrHandheldConsoleMode.value,
    );
    final previous = _preset;
    final quality = _adaptiveQuality ??= VrAdaptiveQuality(preferred);
    quality.updatePreference(preferred, dynamicScaling: view.dynamicScaling);
    if (newScene || previous != quality.current) _applyPreset(quality.current);
  }

  void _applyPreset(VrQualityPreset preset) {
    PbrTextureLibrary.defaultQualityTier = preset.tier;
    _qualityPolicy.reset();
    _qualityMonitor.resetThermalEvidence();
    view.scene.antiAliasingMode = preset.antiAliasing;
    view.scene.postProcess.bloom.enabled = preset.bloomEnabled;
    view.look?.applyToScene(view.scene, preset);
    view.onQualityChanged?.call(preset);
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (view.rig == null) {
      _rig.eyeCenter.setValues(0, 1.6, 0);
    }
    if (view.ipd != null) {
      _rig.ipd = view.ipd!;
    }
    if (view.stereoImageInset != null) {
      _rig.stereoImageInset = view.stereoImageInset!;
    }
    // Native desktop has no sensors_plus motion backend. Keep the tracker for
    // touch/recenter and preserve explicitly supplied custom sensor streams.
    // Preserve custom tracker ownership. Owned trackers are gated by route,
    // TickerMode and lifecycle in didChangeDependencies below.
    if (view.headTracker != null && _headTracker.canStart) _headTracker.start();

    _syncTempleTapDetector();

    _gaze.onDwellProgress = (_, p) {
      if (_activeArbiter != null && _activeArbiter!.isGazeSuppressed) {
        if (_dwellProgress.value != 0) _dwellProgress.value = 0;
        return;
      }
      _dwellProgress.value = p;
    };
    _gaze.onGazeExit = (id) {
      _dwellProgress.value = 0;
      if (id == _worldHomeNodeName) {
        _worldHomeButton?.onHoverExit(id);
      } else {
        // Clear a prior app hover even when gaze was just disabled. This runs
        // from the input tick, never synchronously in didUpdateWidget.
        view.onGazeHoverChanged?.call(null);
      }
    };
    _gaze.onGazeSelect = (id) {
      if (_activeArbiter != null && _activeArbiter!.isGazeSuppressed) {
        _dwellProgress.value = 0;
        return;
      }
      _dwellProgress.value = 0;
      final node = _nodesByName[id];
      if (node != null) _activateGazeNode(node);
    };
    _gaze.onGazeEnter = (id) {
      final node = _nodesByName[id];
      if (id == _worldHomeNodeName) {
        _worldHomeButton?.onHoverEnter(id);
      } else if (view.gazeEnabled) {
        view.onGazeHoverChanged?.call(node);
      }
    };

    if (view.enableHandTracking) {
      _handRig = SimulatedHandVisuals(view.scene.root, view.handGlowColor);
    }
    vrHandheldConsoleMode.addListener(_onDisplayModeChanged);
    VrGraphicsComfortSettings.instance.addListener(_onGraphicsSettingsChanged);
    _enforceImmersiveLandscape();
  }

  void _enforceImmersiveLandscape() {
    if (kIsWeb) return;
    if (defaultTargetPlatform != TargetPlatform.android &&
        defaultTargetPlatform != TargetPlatform.iOS) {
      return;
    }
    if (WidgetsBinding.instance.runtimeType.toString().contains('Test')) {
      return;
    }
    unawaited(
      SystemChrome.setPreferredOrientations(const [
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ]),
    );
    unawaited(
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky),
    );
  }

  void _onDisplayModeChanged() {
    if (!mounted) return;
    _enforceImmersiveLandscape();
    _syncSpatialTracking();
    // Mono timings cannot qualify stereo for recovery or vice versa.
    _qualityPolicy.reset();
    _qualityMonitor.resetThermalEvidence();
    _syncQualityPreference();
    setState(() {});
  }

  void _onGraphicsSettingsChanged() {
    if (!mounted) return;
    final settings = VrGraphicsComfortSettings.instance;
    if (!settings.comfortVignetteEnabled && _comfortVignetteAlpha.value != 0) {
      _comfortVignetteAlpha.value = 0.0;
    }
    _syncQualityPreference();
    _syncSpatialTracking();
    setState(() {});
  }

  SimulatedHandVisuals? _handRig;

  void _onArbiterEvent(VrInputEvent event) {
    if (!mounted || !_sceneActive) return;
    _input.handleEvent(event);
    final fallback = view.onControllerSelectMiss;
    if (fallback != null &&
        !event.handled &&
        event.active &&
        event.type == VrInputType.select &&
        (event.source == VrInputSource.gamepad ||
            event.source == VrInputSource.remotePhone) &&
        !_worldPanel.isModal &&
        !_input.pointerActive) {
      event.consume();
      fallback();
    }
  }

  // The hand laser uses the same input state. An idle phone packet must
  // not borrow that ray, steal the cursor, or move a held controller panel.
  bool get _controllerPointing =>
      _input.pointerActive && _input.state.pointerSource != VrInputSource.cameraHand;

  void _onSystemInputEvent(VrInputEvent event) {
    if (!mounted || !_sceneActive) return;
    final panelTakesInput =
        _worldPanel.isModal ||
        _worldPanel.isGrabbed ||
        (_worldPanel.isInteractiveOpen &&
            (event.type == VrInputType.select ||
                event.type == VrInputType.trigger ||
                event.type == VrInputType.grip) &&
            _worldPanel.hitTest(_input.ray) != null);
    if (!panelTakesInput &&
        _worldPanel.isInteractiveOpen &&
        !event.handled) {
      if (event.type == VrInputType.pointerMove) {
        _input.handleSystemEvent(event);
        if (_controllerPointing) {
          _worldPanel.pointerHover(_input.ray);
        } else if (event.source != VrInputSource.cameraHand) {
          _worldPanel.controllerPointerLost();
        }
        view.onInteractionRay?.call(_input.ray);
        return;
      }
      if (event.type == VrInputType.trigger && !event.active) {
        final button = event.data?['button'];
        if (button == null || button == VrGamepadButton.r2 || button == 'r2') {
          _worldPanel.remoteTrigger(
            _input.ray,
            false,
            pointing: _controllerPointing,
          );
        }
      }
    }
    if (panelTakesInput && !event.handled) {
      event.consume();
      switch (event.type) {
        case VrInputType.pointerMove:
          _input.state.handleEvent(event);
          if (_controllerPointing) {
            _worldPanel.pointerHover(_input.ray);
          } else if (event.source != VrInputSource.cameraHand) {
            _worldPanel.controllerPointerLost();
          }
        case VrInputType.select:
          if (event.active) {
            _worldPanel.activateRay(_input.ray, pointing: _controllerPointing);
          }
        case VrInputType.trigger:
          final button = event.data?['button'];
          if (button == null || button == VrGamepadButton.r2 || button == 'r2') {
            _worldPanel.remoteTrigger(
              _input.ray, event.active, pointing: _controllerPointing,
            );
          }
        case VrInputType.grip:
          _worldPanel.remoteGrip(
            _input.ray, event.active, pointing: _controllerPointing,
          );
        case VrInputType.back:
          _worldPanel.remoteBack(event.active);
        case VrInputType.navigate:
          _worldPanel.controllerNavigate(_input.ray, event);
        default:
          break;
      }
      return;
    }
    _input.handleSystemEvent(event);
    view.onInteractionRay?.call(_input.ray);
  }

  void _updateActiveArbiter() {
    final nextArbiter = view.arbiter ?? VrInputSessionScope.arbiterOf(context);
    if (nextArbiter != _activeArbiter) {
      _activeArbiter?.removeListener(_onArbiterEvent);
      _activeArbiter?.removeListener(_onSystemInputEvent);
      _input.reset();
      _activeArbiter = nextArbiter;
      _activeArbiter?.addListener(_onSystemInputEvent, first: true);
      _activeArbiter?.addListener(_onArbiterEvent);
    }
  }

  void _updateFeedbackSource() {
    final next = view.showControllerFeedback
        ? VrControllerFeedbackScope.maybeOf(context)?.state
        : null;
    if (identical(next, _feedbackSource)) return;
    _feedbackSource?.removeListener(_onFeedbackChanged);
    _feedbackSource = next;
    _feedbackCreationFailed = false;
    if (next == null) {
      _feedbackVisuals?.dispose();
      _feedbackVisuals = null;
      _feedbackScene = null;
      _feedbackRepaint.markDirty();
      return;
    }
    next.addListener(_onFeedbackChanged);
    _onFeedbackChanged();
  }

  void _onFeedbackChanged() {
    if (!mounted || !view.showControllerFeedback) return;
    final feedback = _feedbackSource?.value;
    if (feedback == null) return;
    // Do not allocate GPU assets for views that never use a remote controller.
    if (_feedbackVisuals == null &&
        feedback.shown &&
        !_feedbackCreationFailed) {
      try {
        // An independent GPU scene owns independent color/depth targets.
        // Its alpha-transparent output is composed after the world. Merely
        // disabling picking on a world node cannot prevent floor occlusion.
        final overlay = Scene()
          ..skybox = null
          ..environment = EnvironmentMap.empty()
          ..toneMapping = ToneMappingMode.linear
          ..antiAliasingMode = AntiAliasingMode.none;
        final visuals = VrControllerFeedbackVisuals(overlay.root);
        _feedbackScene = overlay;
        _feedbackVisuals = visuals;
        visuals.ready.catchError((Object error, StackTrace stack) {
          if (mounted && identical(_feedbackVisuals, visuals)) {
            debugPrint(
              'Controller feedback labels unavailable: $error\n$stack',
            );
          }
        });
      } catch (error, stack) {
        _feedbackCreationFailed = true;
        debugPrint('Controller feedback unavailable: $error\n$stack');
        return;
      }
    }
    _feedbackVisuals?.setState(feedback);
    _feedbackVisuals?.updatePose(_rig);
    _feedbackRepaint.markDirty();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final handLaser = VrHandLaserScope.maybeOf(context);
    if (!identical(handLaser, _handLaser)) _handLaser?.clear(this);
    _handLaser = handLaser;
    _syncSpatialTracking();
    _syncQualityMonitoring();
    _updateActiveArbiter();
    _updateFeedbackSource();
    final profile = VrViewerProfileScope.maybeOf(context)?.profile;
    if (profile != _viewerProfile) {
      _viewerProfile = profile;
      _applyViewerProfile();
    }
    final next = VrWorldNavigationScope.maybeOf(context);
    if (next?.onHome != _worldNavigation?.onHome ||
        next?.homeLabel != _worldNavigation?.homeLabel) {
      _removeWorldHome();
      _worldNavigation = next;
    }
  }

  void _applyViewerProfile() => _profileBinding.apply(
    _rig,
    _viewerProfile,
    explicitIpd: view.ipd,
    explicitInset: view.stereoImageInset,
  );

  @override
  void didUpdateWidget(covariant _ReadyStereoSceneView oldWidget) {
    super.didUpdateWidget(oldWidget);
    final previous = oldWidget.configuration;
    final sceneChanged = !identical(previous.scene, view.scene);
    if (sceneChanged || previous.qualityContext != view.qualityContext) {
      _qualityPolicy.reset();
      _qualityMonitor.resetThermalEvidence();
    }
    if (previous.enableTempleTap != view.enableTempleTap ||
        previous.templeDoubleTapToRecenter != view.templeDoubleTapToRecenter) {
      _syncTempleTapDetector();
    }
    if (previous.showHomeControl != view.showHomeControl || sceneChanged) {
      _worldHomeLifecycle.setEnabled(view.showHomeControl);
      _removeWorldHome();
    }
    if (sceneChanged) {
      _worldPanel.dispose();
      _worldPanel = _createWorldPanel();
      _hasGeometryRayCache = false;
      _cachedGeometryHit = null;
      _handRig?.dispose();
      _handRig = (view.enableHandTracking || _handBridge != null)
          ? SimulatedHandVisuals(
              view.scene.root,
              view.handGlowColor,
              hideWhenUntracked: !view.enableHandTracking,
            )
          : null;
      _feedbackVisuals?.dispose();
      _feedbackVisuals = null;
      _feedbackScene = null;
      _feedbackCreationFailed = false;
      _onFeedbackChanged();
    }
    if (previous.showControllerFeedback != view.showControllerFeedback) {
      _updateFeedbackSource();
    }
    _gazeLifecycle.configurationChanged(
      previousGazeEnabled: previous.gazeEnabled,
      gazeEnabled: view.gazeEnabled,
    );
    _input.locomotionEnabled = view.locomotionEnabled;
    _input.lookInputEnabled = view.lookInputEnabled;
    _input.edgeTurnEnabled = view.edgeTurnEnabled;
    if (view.arbiter != previous.arbiter) {
      _updateActiveArbiter();
    }
    if (view.quality != previous.quality) {
      _basePreset = VrDevicePerformanceScope.initialPresetOf(
        context,
        explicitQuality: view.quality,
      );
    }
    if (sceneChanged ||
        view.quality != previous.quality ||
        view.dynamicScaling != previous.dynamicScaling) {
      _syncQualityPreference(newScene: sceneChanged);
    }
    if (view.ipd != previous.ipd && view.ipd != null) {
      _rig.ipd = view.ipd!;
    }
    if (view.stereoImageInset != previous.stereoImageInset &&
        view.stereoImageInset != null) {
      _rig.stereoImageInset = view.stereoImageInset!;
    }
    if (_viewerProfile == null &&
        view.convergenceDistance != previous.convergenceDistance) {
      _rig.convergenceDistance = view.convergenceDistance;
    }
    if (view.ipd != previous.ipd ||
        view.stereoImageInset != previous.stereoImageInset) {
      _applyViewerProfile();
    }
    if (view.look != previous.look && view.look != null) {
      view.look!.applyToScene(view.scene, _preset ?? VrQualityPreset.medium);
    }
    _syncQualityMonitoring();
    _syncSpatialTracking();
  }

  void _recenter() {
    _input.reset();
    _predictiveCuller.reset();
    _headTracker.recenter();
    // Owned trackers reach the rig through the proxy, exactly once. An
    // external tracker may have an unrelated target and retains legacy use.
    if (view.headTracker != null) _rig.recenter();
  }

  void _syncTempleTapDetector() {
    // Dispose first so a deferred tap from a former opt-in cannot recenter
    // after the option is disabled or the selection callback is replaced.
    _tapDetector?.dispose();
    _tapDetector = null;
    if (!view.enableTempleTap || !VrSensorCapabilities.supportsDeviceMotion)
      return;
    final detector = InertialTapDetector();
    configureVrSceneTempleTapCallbacks(
      detector,
      doubleTapToRecenter: view.templeDoubleTapToRecenter,
      select: _handleTempleTap,
      recenter: () {
        if (!mounted || !_sceneActive) return;
        _recenter();
        if (view.enableHaptics) HapticFeedback.mediumImpact();
      },
    );
    _tapDetector = detector..start();
  }

  // The optical frame adds/removes padding and a MediaQuery between mono
  // and stereo. Keep the GPU view, its ticker and repaint listener together.
  final _sceneViewKey = GlobalKey(debugLabel: 'stereo-scene-view');
  bool _sceneActive = false;

  void _syncSpatialTracking() {
    final scope = VrSpatialTrackingScope.maybeOf(context);
    _spatialBridge = scope?.source is VrSceneRigSpatialBridge
        ? scope!.source as VrSceneRigSpatialBridge
        : null;
    _handBridge = scope?.source is VrSceneHandPoseBridge
        ? scope!.source as VrSceneHandPoseBridge
        : null;
    if (_handBridge != null && _handRig == null) {
      _handRig = SimulatedHandVisuals(
        view.scene.root,
        view.handGlowColor,
        hideWhenUntracked: !view.enableHandTracking,
      );
    } else if (_handRig != null) {
      _handRig!.hideWhenUntracked = !view.enableHandTracking;
    }
    final sceneActive =
        _appResumed &&
        TickerMode.valuesOf(context).enabled &&
        (ModalRoute.isCurrentOf(context) ?? true);
    _worldPanel.bindView(viewId: View.of(context).viewId, route: ModalRoute.of(context), active: sceneActive);
    if (!sceneActive) {
      if (_sceneActive) {
        _leftPinchClock.cancel(pressed: _pinchTapAndTypeDetector.activeFingerFor(ControllerHand.left) != null);
        _rightPinchClock.cancel(pressed: _pinchTapAndTypeDetector.activeFingerFor(ControllerHand.right) != null);
        _pinchTapAndTypeDetector.reset();
      }
      _input.reset();
      _handLaser?.clear(this);
      _worldLaserStart = null;
      _pointingRight = null;
      if (_handLaserFocused) {
        _handLaserFocused = false;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && !_handLaserFocused) view.handLaserFocus?.onChanged(false);
        });
      }
    }
    if (sceneActive && !_sceneActive) {
      _enforceImmersiveLandscape();
    }
    _sceneActive = sceneActive;
    if (view.headTracker == null) {
      final allowGyroInHandheld =
          VrGraphicsComfortSettings.instance.handheldGyroAimEnabled;
      final shouldTrackHead =
          sceneActive && (!vrHandheldConsoleMode.value || allowGyroInHandheld);
      if (shouldTrackHead &&
          !_ownedHeadTrackerStarted &&
          _headTracker.canStart) {
        _headTracker.start();
        _ownedHeadTrackerStarted = true;
      } else if (!shouldTrackHead && _ownedHeadTrackerStarted) {
        _headTracker.stop();
        _ownedHeadTrackerStarted = false;
      }
      if (vrHandheldConsoleMode.value && !allowGyroInHandheld) {
        _rig.setPitch(0.0);
      }
    }
    final active =
        scope != null &&
        scope.enabled &&
        view.headTracker == null &&
        sceneActive &&
        !vrHandheldConsoleMode.value;
    final previous = _spatialScope;
    if (active &&
        _spatial != null &&
        identical(previous?.source, scope.source) &&
        previous?.cameraToEyeTranslation == scope.cameraToEyeTranslation &&
        previous?.cameraToEyeRotation == scope.cameraToEyeRotation) {
      return;
    }
    _rotationTarget.spatial = null;
    final old = _spatial;
    _spatial = null;
    _spatialScope = null;
    if (old != null) unawaited(old.detach());
    if (!active) return;
    final controller = VrSpatialTrackingController(
      rig: _rig,
      source: scope.source,
      cameraToEyeTranslation: scope.cameraToEyeTranslation,
      cameraToEyeRotation: scope.cameraToEyeRotation,
    );
    _spatial = controller;
    _spatialScope = scope;
    _rotationTarget.spatial = controller;
    unawaited(controller.attach());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _appResumed = state == AppLifecycleState.resumed;
    if (mounted) _syncSpatialTracking();
  }

  @override
  void dispose() {
    _worldPanel.dispose();
    _handLaser?.clear(this);
    if (vrActiveHandHoldHud.value.active) {
      vrActiveHandHoldHud.value = VrHandHoldVisualState.idle;
    }
    if (vrActiveSwimState.value.isActive) {
      vrActiveSwimState.value = VrSwimLocomotionUpdate.idle;
    }
    vrHandheldConsoleMode.removeListener(_onDisplayModeChanged);
    VrGraphicsComfortSettings.instance.removeListener(
      _onGraphicsSettingsChanged,
    );
    WidgetsBinding.instance.removeObserver(this);
    _rotationTarget.spatial = null;
    final spatial = _spatial;
    _spatial = null;
    if (spatial != null) unawaited(spatial.detach());
    _qualityMonitor.dispose();
    _feedbackSource?.removeListener(_onFeedbackChanged);
    _feedbackSource = null;
    _feedbackVisuals?.dispose();
    _feedbackVisuals = null;
    _feedbackScene = null;
    _feedbackRepaint.dispose();
    _activeArbiter?.removeListener(_onArbiterEvent);
    _activeArbiter?.removeListener(_onSystemInputEvent);
    _activeArbiter = null;
    _input.reset();
    _removeWorldHome();
    _handRig?.dispose();
    _tapDetector?.dispose();
    if (view.headTracker == null) _headTracker.stop();
    _dwellProgress.dispose();
    _zenithProgress.dispose();
    _comfortVignetteAlpha.dispose();
    _pointerRepaint.dispose();
    super.dispose();
  }

  void _tick(Duration elapsed, double dt) {
    if (!_sceneActive) return;
    _spatial?.tick();
    final systemGazeEnabled = _systemGazeEnabled;
    _gazeLifecycle.beforeTick(
      _gaze,
      gazeEnabled: view.gazeEnabled,
      systemGazeEnabled: systemGazeEnabled,
    );
    final hadPointer = _input.pointerActive;
    _input.update(dt, onNavigationApplied: view.onNavigationApplied);
    final spatialBridge = _spatialBridge;
    if (spatialBridge != null) {
      final nativeVioActive = _spatial?.isTracking ?? false;
      final verticalOffset = _rig.locomotionVerticalOffset;
      final trackedEyeCenter = verticalOffset == 0
          ? _rig.eyeCenter
          : (_spatialEyeCenter
              ..setFrom(_rig.eyeCenter)
              ..y -= verticalOffset);
      final physicalDelta = spatialBridge.syncRigPoseAndSampleLocomotion(
        rigEyeCenter: trackedEyeCenter,
        rigYaw: _rig.yaw,
        rigBodyYaw: _rig.bodyYaw,
        rigPitch: _rig.pitch,
        dtSeconds: dt,
        nativeVioTracking: nativeVioActive,
      );
      if (!nativeVioActive && physicalDelta.length2 > 1e-9) {
        _rig.eyeCenter.x += physicalDelta.x;
        _rig.eyeCenter.z += physicalDelta.z;
        if (physicalDelta.y.abs() > 1e-4) {
          final trackedHeight = trackedEyeCenter.y + physicalDelta.y;
          _rig.eyeCenter.y = trackedHeight.clamp(0.85, 2.15) + verticalOffset;
        }
      }
    }
    final t = elapsed.inMicroseconds / 1000000.0;
    if (t > 0.20 &&
        systemGazeEnabled &&
        _worldHomeButton == null &&
        !_worldHomeLifecycle.creating) {
      _createWorldHome();
    }
    _worldHomeButton?.update(dt);
    final trackedHands = _handBridge?.sampleTrackedHands();
    if (_handRig != null) {
      _handRig!.update(
        _rig.eyeCenter,
        _rig.cameraRig.rotation,
        t,
        trackedHands: trackedHands,
        handOverlayActive: _handLaser?.handOverlayActive ?? false,
      );
    }
    if (_worldPanel.isOpen) {
      _worldPanel.tickDepth(
        _input.ray, dt, pointing: _controllerPointing,
      );
      if (_worldPanel.updateDensity(dt)) {
        // Rebuild the existing SceneView once per settled density change.
        // The panel component and the route it hosts keep their identity.
        setState(() {});
      }
    }
    _syncTrackedHandInteraction(trackedHands, t);
    view.onInteractionRay?.call(_input.ray);

    // Hands-free zenith recenter (looking up > 55°). CameraRig pitch is
    // positive *downward* — the same convention the controller feedback's
    // 20°-from-feet window relies on — so the detector arms on the negative
    // side; the previous positive-side test fired while looking down at
    // that controller.
    if (view.zenithRecenter) {
      if (_zenith.update(_rig.pitch, dt)) {
        _recenter();
        if (view.enableHaptics) {
          HapticFeedback.mediumImpact();
        }
      }
      final progress = _zenith.progress;
      if (_zenithProgress.value != progress) _zenithProgress.value = progress;
    }

    var handLaserFocused = false;
    if (view.gazeEnabled || systemGazeEnabled || _input.pointerActive || _worldPanel.isOpen) {
      final ray = _input.ray;
      final node = _pickInputNode(ray);
      if (_input.pointerActive) {
        _pointerPosition.setFrom(ray.direction);
        _pointerPosition.scale(_pointerDistance);
        _pointerPosition.add(ray.origin);
        final right = _pointingRight;
        if (_input.state.pointerSource == VrInputSource.cameraHand &&
            right != null) {
          _worldLaserStart = ray.origin.clone();
          _handLaser?.publish(
            this,
            _rig,
            right,
            _pointerPosition,
            activeOptics: _lensWarpActive ? _viewerProfile : null,
            inset: view.stereoImageInset,
          );
          _reportVisibleHandLaser(ray.origin, t);
          final focus = view.handLaserFocus;
          if (focus != null && identical(node, focus.target) &&
              vrIsSystemModalOpen?.call() != true) {
            final hand = right ? trackedHands?.right : trackedHands?.left;
            final laser = _handLaser;
            final widgetHasPress = laser != null &&
                laser.widgetPinchDown(right) && laser.ownsWidgetPinch(right);
            if (hand != null && !widgetHasPress &&
                laser?.hitWidget?.call(right, hand) != true) {
              handLaserFocused = true;
            }
          }
        } else if (_input.state.pointerSource == VrInputSource.gamepad &&
            (view.showGamepadLaserBeam || _worldPanel.isOpen)) {
          _worldLaserStart =
              _rig.eyeCenter +
              _rig.screenRight * 0.20 +
              _rig.up * -0.26 +
              _rig.forward * 0.28;
        }
      }
      String? id;
      if (node != null && node.name.isNotEmpty) {
        id = node.name;
        _nodesByName[id] = node;
      }
      final gazeSuppressed = _activeArbiter?.isGazeSuppressed ?? false;
      if (gazeSuppressed != _lastGazeSuppressed) {
        _lastGazeSuppressed = gazeSuppressed;
        _pointerRepaint.markDirty();
      }
      if (gazeSuppressed && _dwellProgress.value != 0.0) {
        _dwellProgress.value = 0.0;
      }
      _gaze.update(
        dt,
        id,
        dwellEnabled: !_worldPanel.isModal && (node == null || !identical(node, _worldPanel.node)) && !_input.pointerActive && !gazeSuppressed,
      );
    }
    if (handLaserFocused != _handLaserFocused) {
      _handLaserFocused = handLaserFocused;
      view.handLaserFocus?.onChanged(handLaserFocused);
    }
    if (_input.pointerActive || hadPointer) _pointerRepaint.markDirty();
    view.onTick?.call(elapsed, dt);
    _predictiveCuller.update(
      forward: _rig.forward,
      screenRight: _rig.screenRight,
      up: _rig.up,
      eyeCenter: _rig.eyeCenter,
      dtSeconds: dt,
      fovRadiansY: _rig.cameraRig.fovY,
    );
    if (_stableTurnTargets) {
      _predictiveCuller.observeTurnPacing(view.scene.pacedFrameCount);
    }
    // Vehicle demos may update bodyYaw and eye position in their onTick.
    final hadFeedback = _feedbackVisuals?.root.visible ?? false;
    _feedbackVisuals?.updatePose(_rig);
    final hasFeedback = _feedbackVisuals?.root.visible ?? false;
    if (hadFeedback || hasFeedback) {
      _feedbackRepaint.markDirty();
    }

    // Dynamic anti-nausea peripheral comfort vignette (stereo VR only) &
    // optional 2 Hz live FPS telemetry when enabled in Settings.
    final gfxSettings = VrGraphicsComfortSettings.instance;
    final isStereo = !vrHandheldConsoleMode.value;
    if (dt > 1e-4 && dt.isFinite) {
      if (!_hasMotionSample) {
        _lastMotionYaw = _rig.yaw;
        _lastMotionEye.setFrom(_rig.eyeCenter);
        _hasMotionSample = true;
      } else {
        var dyaw = (_rig.yaw - _lastMotionYaw) % (2 * pi);
        if (dyaw > pi) dyaw -= 2 * pi;
        if (dyaw < -pi) dyaw += 2 * pi;
        final yawRate = dyaw.abs() / dt;
        final dx = _rig.eyeCenter.x - _lastMotionEye.x;
        final dz = _rig.eyeCenter.z - _lastMotionEye.z;
        final linSpeed = sqrt(dx * dx + dz * dz) / dt;
        _lastMotionYaw = _rig.yaw;
        _lastMotionEye.setFrom(_rig.eyeCenter);

        final targetAlpha = gfxSettings.computeComfortVignetteTarget(
          yawRateRadPerSec: yawRate,
          linearSpeedMetersPerSec: linSpeed,
          isStereo: isStereo,
        );
        final rate = targetAlpha > _comfortVignetteAlpha.value ? 10.0 : 5.5;
        final nextAlpha =
            _comfortVignetteAlpha.value +
            (targetAlpha - _comfortVignetteAlpha.value) *
                (1.0 - exp(-rate * dt));
        final snapped = nextAlpha < 0.008 ? 0.0 : nextAlpha;
        if ((snapped - _comfortVignetteAlpha.value).abs() > 0.004 ||
            (snapped == 0.0 && _comfortVignetteAlpha.value != 0.0)) {
          _comfortVignetteAlpha.value = snapped;
        }
      }

      if (gfxSettings.showPerformanceHud) {
        _perfFrameCount++;
        _perfAccumSec += dt;
        if (_perfAccumSec >= 0.5) {
          final fps = (_perfFrameCount / _perfAccumSec).clamp(1.0, 240.0);
          final frameMs = 1000.0 / fps;
          final activePreset = _preset ?? VrQualityPreset.medium;
          final sgsrCfg =
              view.sgsrUpscale ??
              gfxSettings.resolveSgsrConfig(activePreset, isStereo: isStereo);
          final effScale =
              _isSgsrActiveReady(sgsrCfg, isHandheldMono: !isStereo)
              ? sgsrCfg.internalRenderScale
              : 1.0;
          final texStats = VrKtx2TextureLoader.stats.value;
          final texTag = texStats.ktx2UploadedCount > 0
              ? texStats.hardwareFormatLabel
              : null;
          gfxSettings.publishTelemetry(
            VrLiveFrameMetrics(
              fps: fps,
              frameMs: frameMs,
              tier: activePreset.tier,
              sgsrScale: effScale,
              isStereo: isStereo,
              textureFormatTag: texTag,
            ),
          );
          _perfFrameCount = 0;
          _perfAccumSec = 0.0;
        }
      }
    }
  }

  double _lastHandViewportCheck = -1;
  void _reportVisibleHandLaser(vm.Vector3 start, double now) {
    final laser = _handLaser;
    if (laser == null) return;
    if (now - _lastHandViewportCheck < .10 && (laser.status.value == VrHandLaserStatus.pointing || laser.status.value == VrHandLaserStatus.outsideView)) return;
    _lastHandViewportCheck = now;
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return;
    final mono = vrHandheldConsoleMode.value;
    final size = mono ? box.size : Size(box.size.width * .5, box.size.height);
    bool visible(StereoEye? eye) {
      final camera = eye == null ? _rig.centerCamera() : _rig.eyeCamera(eye);
      final optical = laser.cameraProjection;
      final a = optical == null
          ? camera.worldToScreen(start, size.toSize2D())?.toOffset()
          : optical.projectIndex(isRight: _pointingRight!, viewport: size);
      final b = laser.projectTarget(_pointingRight!, eye, size);
      return a != null && b != null && vrHandBeamInView(size, a, b);
    }
    final seen = mono ? visible(null) : visible(StereoEye.left) || visible(StereoEye.right);
    laser.report(seen ? VrHandLaserStatus.pointing : VrHandLaserStatus.outsideView);
  }

  bool _dispatchHandPinchEvent(VrPinchEvent pinchEvent) {
    final arbiter = _activeArbiter;
    if (arbiter == null) return false;
    final ev = arbiter.acquire(
      type: VrInputType.pinch,
      source: VrInputSource.cameraHand,
      data: pinchEvent.toEventPayload(),
      active: pinchEvent.isActiveEvent,
    );
    try {
      arbiter.submit(ev);
      return ev.handled;
    } finally {
      arbiter.pool.release(ev);
    }
  }

  final _panelHandFreshness = [VrHandLaserFreshness(), VrHandLaserFreshness()];

  final _noticeInput = VrSpatialInputState();
  final _noticeRay = vm.Ray.originDirection(vm.Vector3.zero(), vm.Vector3(0, 0, -1));

  void _syncWorldPanelHands(VrTrackedHandsSnapshot? hands, double now, {bool notice = false}) {
    final remote = _controllerPointing;
    final previous = _pointingRight;
    final selected = _handLaserTracker.resolve(hands, timeSeconds: now,
        previousRight: previous, tapReleased: previous != null && _beaconHandPinchWasDown,
        competingGesture: hands?.airPaintActive ?? false, otherPointer: remote, host: _handLaser);
    final input = notice ? _noticeInput : _input.state;
    if (selected != null) {
      if (!notice) {
        _pointingRight = selected.right;
        _beaconHandPinchWasDown = selected.hand.primaryPinchStrength >=
            (_beaconHandPinchWasDown ? VrHandLaserAim.openStrength : VrHandLaserAim.closeStrength);
      }
      _beaconHandPointerPayload
        ..['handOrigin'] = selected.aim.origin
        ..['laserX'] = selected.aim.x
        ..['laserY'] = selected.aim.y
        ..['relativeToHead'] = true;
      input.handleEvent(VrInputEvent(type: VrInputType.pointerMove,
          source: VrInputSource.cameraHand, data: _beaconHandPointerPayload));
      if (notice) input.writeRay(_noticeRay, origin: _rig.eyeCenter, forward: _rig.forward,
          screenRight: _rig.screenRight, up: _rig.up);
    } else if (!notice) {
      _pointingRight = null;
      _beaconHandPinchWasDown = false;
      _worldLaserStart = null;
      _handLaser?.clear(this);
      input.handleEvent(VrInputEvent(type: VrInputType.pointerMove,
          source: VrInputSource.cameraHand, active: false));
    }
    _worldPanel.beginHandFrame();
    for (var i = 0; i < 2; i++) {
      final right = i == 1;
      final s = right ? hands?.right : hands?.left;
      if (remote || hands?.airPaintActive == true || s == null ||
          _handLaser?.registered(right) == false ||
          !_panelHandFreshness[i].accepts(s, hands!.timestampMicros, now)) {
        _worldPanel.loseHand(right);
        continue;
      }
      final aim = selected?.right == right ? selected!.aim : VrHandLaserAim.fromHand(s, right: right);
      if (aim == null) {
        _worldPanel.loseHand(right);
        continue;
      }
      _worldPanel.updateHand(right: right,
          captureUs: s.holdCaptureTimestampMicros ?? s.captureTimestampMicros ?? -1,
          nowUs: hands.timestampMicros, tip: vrHeadRelativePointToWorld(_rig, aim.origin),
          strength: s.primaryPinchStrength,
          hasMeasuredTip: s.hasMeasuredTip,
          indexExtended: s.posture == VrHandPosture.pointing,
          ray: selected?.right == right ? (notice ? _noticeRay : _input.ray) : null);
    }
    if (remote) _worldPanel.pointerHover(_input.ray);
    _worldPanel.endHandFrame();
  }

  VrMudraHandInput? _mudraInput(VrTrackedHandSample? s, int? snapshotUs) {
    if (s == null || !s.isTracked) return null;
    return VrMudraHandInput(
      tracked: s.isTracked,
      captureTimestampMicros:
          s.captureTimestampMicros ?? snapshotUs,
      holdCaptureTimestampMicros: s.holdCaptureTimestampMicros,
      confidence: s.confidence,
      landmarks21Normalized: s.landmarks21Normalized,
      worldLandmarks21: s.worldLandmarks21,
      headRelativeMeters: s.headRelativeMeters,
      palmDepthMeters: s.palmDepthMeters,
      coarsePosture: s.posture,
      coarseOpenness: s.openness,
      coarsePinching: s.isPinching,
      remoteObservations: s.multiViewMudraObservations,
    );
  }

  void _publishMudraAxes(VrMudraFrameState mudraState) {
    if (mudraState.walk.isMoving || _mudraWalkWasEmitting) {
      _mudraWalkWasEmitting = mudraState.walk.isMoving;
      final navEvent = mudraState.toNavigationInputEvent();
      if (_activeArbiter != null) {
        _activeArbiter!.emit(
          type: navEvent.type,
          source: navEvent.source,
          data: navEvent.data,
          active: navEvent.active,
        );
      } else {
        _input.handleEvent(navEvent);
      }
    }
    if (mudraState.isLooking || _mudraLookWasEmitting) {
      _mudraLookWasEmitting = mudraState.isLooking;
      final lookEvent = mudraState.toLookInputEvent();
      if (_activeArbiter != null) {
        _activeArbiter!.emit(
          type: lookEvent.type,
          source: lookEvent.source,
          data: lookEvent.data,
          active: lookEvent.active,
        );
      } else {
        _input.handleEvent(lookEvent);
      }
    }
  }

  void _syncTrackedHandInteraction(
    VrTrackedHandsSnapshot? trackedHands,
    double timeSeconds,
  ) {
    if (_worldPanel.isOpen) {
      final modal = _worldPanel.isModal;
      final wasOwned = _worldPanel.ownsInteraction;
      // The modal owns commands, but its live reader still needs the newest
      // optical samples, including losses. Do this before a tap can close it.
      if (modal) {
        vrSharedMudraEngine.update(
          leftInput: _mudraInput(trackedHands?.left, trackedHands?.timestampMicros),
          rightInput: _mudraInput(trackedHands?.right, trackedHands?.timestampMicros),
          timeSeconds: _mudraClock.elapsedMicroseconds / Duration.microsecondsPerSecond,
          readOnly: true,
        );
      }
      _syncWorldPanelHands(trackedHands, timeSeconds, notice: !modal);
      if (modal || wasOwned || _worldPanel.ownsInteraction) {
        if (!modal && !wasOwned) {
          _leftPinchClock.cancel(pressed: true);
          _rightPinchClock.cancel(pressed: true);
          _pinchTapAndTypeDetector.reset();
          _handPinchDetector.reset();
        }
        return;
      }
    }
    // 1. Evaluate multi-finger Pinch Tap / Pinch Drag / PinchType for BOTH
    // tracked hands (even when hands rest comfortably below shoulder height so
    // resting-hand PinchType works in Wordsphere without gorilla arm).
    final emittedPinches = <VrPinchEvent>[];
    final separateFingers = view.fingerSpecificPinches || trackedHands?.airPaintActive == true;
    final handShortcut = !separateFingers && vrOnHandIndexHoldCommit != null;
    _handLaser?.observePinch(false, trackedHands?.left);
    _handLaser?.observePinch(true, trackedHands?.right);
    void evaluateHand(ControllerHand handId, VrTrackedHandSample? sample) {
      final clock = handId == ControllerHand.right ? _rightPinchClock : _leftPinchClock;
      final latched = _pinchTapAndTypeDetector.activeFingerFor(handId);
      // A missing finger source cancels its press even in scenes without a
      // menu shortcut. A predicted pose must not masquerade as a release.
      final stamp = sample?.holdCaptureTimestampMicros ?? sample?.captureTimestampMicros;
      if (sample == null || !sample.isTracked ||
          (stamp != null && !clock.isMeasured(stamp, trackedHands!.timestampMicros))) {
        clock.cancel(pressed: latched == VrPinchFinger.indexFinger);
        emittedPinches.addAll(
          _pinchTapAndTypeDetector.clearHand(
            handId,
            timeSeconds: timeSeconds,
          ),
        );
        return;
      }
      if (!handShortcut && clock.waitForOpen) {
        if (sample.primaryPinchStrength >= VrHandLaserAim.openStrength) return;
        clock.waitForOpen = false;
      }
      var eventTime = timeSeconds;
      var measuredIndex = true;
      if (handShortcut) {
        measuredIndex = stamp != null;
        if (stamp == null || clock.hasGap(stamp, timeSeconds)) {
          clock.cancel(pressed: latched == VrPinchFinger.indexFinger);
          if (latched == VrPinchFinger.indexFinger || stamp != null) {
            emittedPinches.addAll(_pinchTapAndTypeDetector.clearHand(handId, timeSeconds: clock.eventTime));
          }
        }
        if (stamp != null) {
          if (stamp == clock.stamp) return;
          clock.advance(stamp, timeSeconds);
          eventTime = clock.eventTime;
          if (sample.primaryPinchStrength < VrHandLaserAim.openStrength) {
            clock.waitForOpen = false;
          }
        }
      }
      final r = sample.headRelativeMeters;
      final d = (-r.z).clamp(0.20, 1.25);
      final lx = (r.x / d).clamp(-0.95, 0.95);
      final ly = ((r.y + 0.06) / d).clamp(-0.95, 0.95);
      // Preserve dedicated pose commands on coarse sources as well, where
      // the landmarks needed to detect an extended index may be absent.
      final excludeIndex = !separateFingers &&
          (sample.posture == VrHandPosture.fist ||
              (handShortcut && (!measuredIndex || clock.waitForOpen ||
                  sample.posture == VrHandPosture.peace ||
                  sample.posture == VrHandPosture.rockOn ||
                  sample.posture == VrHandPosture.thumbsUp)));
      final strengths = separateFingers
          ? sample.resolvedFingerStrengths
          : VrHandLaserAim.clickStrengths(sample);
      if (excludeIndex) {
        strengths.remove(VrPinchFinger.indexFinger);
        if (latched == VrPinchFinger.indexFinger) {
          clock.cancel(pressed: true);
          emittedPinches.addAll(_pinchTapAndTypeDetector.clearHand(handId, timeSeconds: eventTime));
        }
      }
      if (!separateFingers && latched != null && latched != VrPinchFinger.indexFinger) {
        emittedPinches.addAll(_pinchTapAndTypeDetector.clearHand(handId, timeSeconds: timeSeconds));
      }
      emittedPinches.addAll(
        _pinchTapAndTypeDetector.updateFromStrengths(
          hand: handId,
          fingerStrengths: strengths,
          indexClick: !separateFingers,
          allowHold: !separateFingers && sample.canHoldPinch,
          stationaryIndexShortcut: handShortcut || (!separateFingers &&
              _pointingRight == (handId == ControllerHand.right)),
          depthMeters: sample.palmDepthMeters,
          timeSeconds: eventTime,
          aimX: lx,
          aimY: ly,
          rayOrigin: _input.ray.origin,
          rayDirection: _input.ray.direction,
        ),
      );
      if (_tracePinch && latched == null &&
          _pinchTapAndTypeDetector.activeFingerFor(handId) != null) {
        debugPrint('[VR_PINCH] ${handId.name} down ${sample.primaryPinchFinger.name} '
            'pose=${sample.posture.name} aiming=${sample.isIndexAiming} laser=$_pointingRight focus=$_handLaserFocused');
      }
    }

    evaluateHand(ControllerHand.left, trackedHands?.left);
    evaluateHand(ControllerHand.right, trackedHands?.right);

    var indexPinchConsumed = false;
    ControllerHand? tappedIndex;
    var indexPrimaryTapFired = false;
    var indexSecondaryDoubleTapFired = false;
    VrHandHoldVisualState? nextHoldHud;
    ControllerHand? commitMenuHand;
    var commitBackHold = false;

    vm.Vector3? handWorldFor(ControllerHand handId) {
      final s = handId == ControllerHand.left
          ? trackedHands?.left
          : trackedHands?.right;
      if (s == null || !s.isTracked) return null;
      return vrHeadRelativePointToWorld(_rig, s.primaryPinchTipHeadRelativeMeters);
    }

    final airPainting = trackedHands?.airPaintActive ?? false;
    final systemModalOpen = vrIsSystemModalOpen?.call() == true;
    final prevMudra = vrSharedMudraEngine.latestState;
    final mudraOwnsHoldGestures = prevMudra.gate.holdProgress > 0.03 ||
        (handShortcut
            ? prevMudra.walk.isMoving || prevMudra.worldTurn.active ||
                (prevMudra.chargingRule != null &&
                    !(_pointingRight != null && prevMudra.chargingRule!.action == VrMudraSemanticAction.confirmSelect))
            : prevMudra.isArmed);

    for (final pinch in emittedPinches) {
      final ownedByWidget = pinch.finger == VrPinchFinger.indexFinger &&
          _handLaser?.ownsWidgetPinch(pinch.hand == ControllerHand.right) == true;
      if (_tracePinch && pinch.kind != VrPinchGestureKind.holdProgress &&
          pinch.kind != VrPinchGestureKind.dragUpdate) {
        debugPrint('[VR_PINCH] ${pinch.hand.name} ${pinch.kind.name} '
            'widget=$ownedByWidget focus=$_handLaserFocused');
      }
      final holding = pinch.kind == VrPinchGestureKind.holdProgress ||
          pinch.kind == VrPinchGestureKind.holdCommit;
      final backHold = !handShortcut && pinch.isDoublePinchHold;
      if (ownedByWidget && !(handShortcut && holding)) continue;
      final consumed = !systemModalOpen && !ownedByWidget && _dispatchHandPinchEvent(pinch);
      if (!systemModalOpen && !ownedByWidget && view.onHandPinchEvent != null) {
        view.onHandPinchEvent!(
          pinch,
          _input.ray,
          handWorldFor(pinch.hand),
        );
      }
      if (pinch.finger == VrPinchFinger.indexFinger) {
        if (consumed) {
          indexPinchConsumed = true;
        } else if (pinch.kind == VrPinchGestureKind.tap) {
          indexPrimaryTapFired = true;
          tappedIndex = pinch.hand;
        } else if (pinch.kind == VrPinchGestureKind.doubleTap) {
          indexSecondaryDoubleTapFired = true;
          tappedIndex = pinch.hand;
        } else if (pinch.kind == VrPinchGestureKind.holdProgress &&
            !airPainting &&
            !systemModalOpen &&
            !mudraOwnsHoldGestures &&
            (backHold || !_pinchGrabController.isGrabbing)) {
          nextHoldHud = VrHandHoldVisualState(
            active: true,
            progress: pinch.holdProgress,
            isBackHold: backHold,
            hand: pinch.hand,
            label: backHold
                ? 'Volver a VRlizate'
                : handShortcut
                    ? (pinch.hand == ControllerHand.right ? 'Apps' : 'Configuración')
                    : 'Menú VRlizate',
          );
        } else if (pinch.kind == VrPinchGestureKind.holdCommit &&
            !airPainting &&
            !systemModalOpen &&
            !mudraOwnsHoldGestures &&
            (backHold || !_pinchGrabController.isGrabbing)) {
          if (backHold) {
            commitBackHold = true;
          } else {
            commitMenuHand ??= pinch.hand;
          }
        }
      }
    }

    if (commitMenuHand != null) {
      if (vrActiveHandHoldHud.value.active) {
        vrActiveHandHoldHud.value = VrHandHoldVisualState.idle;
      }
      if (view.enableHaptics) HapticFeedback.heavyImpact();
      final shortcut = vrOnHandIndexHoldCommit;
      if (shortcut != null) {
        final hand = commitMenuHand == ControllerHand.right
            ? trackedHands?.right : trackedHands?.left;
        _worldPanel.setNearHand(hand?.hasMeasuredTip == true &&
            hand!.primaryPinchTipHeadRelativeMeters.z >= -.65);
        try {
          shortcut(commitMenuHand, context);
        } finally {
          _worldPanel.setNearHand(false);
        }
        if (_worldPanel.isModal) return;
      } else {
        vrOnHandMenuHoldCommit?.call();
      }
    } else if (commitBackHold) {
      if (vrActiveHandHoldHud.value.active) {
        vrActiveHandHoldHud.value = VrHandHoldVisualState.idle;
      }
      if (view.enableHaptics) HapticFeedback.heavyImpact();
      if (vrOnHandBackHoldCommit != null) {
        vrOnHandBackHoldCommit!();
      } else if (_activeArbiter != null) {
        _activeArbiter!.emit(
          type: VrInputType.back,
          source: VrInputSource.cameraHand,
          data: const <String, dynamic>{
            'handPinch': true,
            'doublePinchHold': true,
          },
        );
      }
    } else if (nextHoldHud != null) {
      if (vrActiveHandHoldHud.value != nextHoldHud) {
        vrActiveHandHoldHud.value = nextHoldHud;
      }
    } else if (vrActiveHandHoldHud.value.active &&
        (!handShortcut || _pinchTapAndTypeDetector.activeFingerFor(vrActiveHandHoldHud.value.hand) != VrPinchFinger.indexFinger ||
            _pinchTapAndTypeDetector.isDragging(vrActiveHandHoldHud.value.hand) ||
            (vrActiveHandHoldHud.value.hand == ControllerHand.right
                ? trackedHands?.right : trackedHands?.left)?.canHoldPinch != true ||
            systemModalOpen || mudraOwnsHoldGestures || airPainting)) {
      vrActiveHandHoldHud.value = VrHandHoldVisualState.idle;
    }

    // 1b. Combinatorial vMudras (`vrlizate_mudras`):
    //     - Dhyana Gate: stack one hand over the other (0.6 s) to arm/disarm.
    //     - Padacara Finger-Walk: alternate Index+Middle fingers to walk with
    //       intensity-proportional speed + Right Index 360° compass steering.
    //     - Discrete hold vMudras: Confirm, Passthrough, Recenter, Jump, Menu, Back.
    final leftHand = trackedHands?.left;
    final rightHand = trackedHands?.right;
    final mudraState = vrSharedMudraEngine.update(
      leftInput: _mudraInput(leftHand, trackedHands?.timestampMicros),
      rightInput: _mudraInput(rightHand, trackedHands?.timestampMicros),
      timeSeconds: _mudraClock.elapsedMicroseconds / Duration.microsecondsPerSecond,
      suppressed: airPainting || _pinchGrabController.isGrabbing,
      locomotionSuppressed: systemModalOpen,
    );
    if (mudraState.gate.justToggled && view.enableHaptics) {
      HapticFeedback.heavyImpact();
    }
    if (mudraState.walk.stepCount > _lastMudraStepCount) {
      _lastMudraStepCount = mudraState.walk.stepCount;
      if (view.enableHaptics) HapticFeedback.selectionClick();
    }
    _publishMudraAxes(mudraState);
    final mudraCmd = mudraState.triggeredEvent;
    if (mudraCmd != null) {
      if (view.enableHaptics) HapticFeedback.heavyImpact();
      switch (mudraCmd.action) {
        case VrMudraSemanticAction.toggleMenu:
          vrOnHandMenuHoldCommit?.call();
        case VrMudraSemanticAction.backExit:
          if (systemModalOpen && vrOnSystemModalCancel?.call() == true) {
            break;
          }
          if (vrOnHandBackHoldCommit != null) {
            vrOnHandBackHoldCommit!();
          } else {
            final ev = mudraCmd.toVrInputEvent();
            if (ev != null) {
              if (_activeArbiter != null) {
                _activeArbiter!.emit(
                  type: ev.type,
                  source: ev.source,
                  data: ev.data,
                );
              } else {
                _input.state.handleEvent(ev);
              }
            }
          }
        case VrMudraSemanticAction.togglePassthrough:
          vrOnMudraPassthroughToggle?.call();
        case VrMudraSemanticAction.anjaliGreet:
          vrOnMudraAnjaliGreet?.call();
          final ev = mudraCmd.toVrInputEvent();
          if (ev != null) {
            if (_activeArbiter != null) {
              _activeArbiter!.emit(
                type: ev.type,
                source: ev.source,
                data: ev.data,
              );
            } else {
              _input.state.handleEvent(ev);
            }
          }
        case VrMudraSemanticAction.hakiniInvokeItzli:
          vrOnMudraHakiniItzli?.call();
          final ev = mudraCmd.toVrInputEvent();
          if (ev != null) {
            if (_activeArbiter != null) {
              _activeArbiter!.emit(
                type: ev.type,
                source: ev.source,
                data: ev.data,
              );
            } else {
              _input.state.handleEvent(ev);
            }
          }
        case VrMudraSemanticAction.confirmSelect:
          if (_laserPressRight != null && !systemModalOpen) break;
          // An armed Gyan can confirm before the user opens their fingers.
          // Retire only its hand's pending click/hold, including on a modal.
          void consumeConfirmation(ControllerHand side, _HandPinchCaptureClock clock) {
            if (_pinchTapAndTypeDetector.activeFingerFor(side) != VrPinchFinger.indexFinger) return;
            clock.cancel(pressed: true);
            _pinchTapAndTypeDetector.clearHand(side, timeSeconds: timeSeconds);
          }
          if (!separateFingers) {
            if (mudraState.left.isConfirmationPinch) {
              consumeConfirmation(ControllerHand.left, _leftPinchClock);
            }
            if (mudraState.right.isConfirmationPinch) {
              consumeConfirmation(ControllerHand.right, _rightPinchClock);
            }
          }
          if (systemModalOpen && vrOnSystemModalConfirm?.call() == true) {
            break;
          }
          final confirmEv = mudraCmd.toVrInputEvent();
          if (confirmEv != null) {
            if (_activeArbiter != null) {
              _activeArbiter!.emit(
                type: confirmEv.type,
                source: confirmEv.source,
                data: confirmEv.data,
              );
            } else {
              _input.state.handleEvent(confirmEv);
            }
          }
        case VrMudraSemanticAction.recenterView:
        case VrMudraSemanticAction.jump:
        case VrMudraSemanticAction.customCommand:
          final ev = mudraCmd.toVrInputEvent();
          if (ev != null) {
            if (_activeArbiter != null) {
              _activeArbiter!.emit(
                type: ev.type,
                source: ev.source,
                data: ev.data,
              );
            } else {
              _input.state.handleEvent(ev);
            }
          }
      }
    }

    // 1c. Two-hand depth breaststroke ("Nado Espacial 3D") locomotion:
    //     Bring both hands together -> push forward into depth -> spread wide
    //     & pull back to glide forward smoothly across any VR world!
    //     Suppressed whenever Dhyana stacked-hand gate, finger-walk, Chakra-Turn,
    //     or a discrete vMudra is actively engaged to avoid any gesture collision.
    final swimSuppressedByMudra =
        mudraState.gate.stackedDetected ||
        mudraState.gate.justToggled ||
        mudraState.walk.isMoving ||
        mudraState.walk.stanceReady ||
        mudraState.worldTurn.active ||
        (mudraState.chargingRule != null &&
            !(_pointingRight != null && mudraState.chargingRule!.action == VrMudraSemanticAction.confirmSelect));
    final swimUpdate = _swimDetector.update(
      leftHeadRel: leftHand?.isTracked == true
          ? leftHand!.headRelativeMeters
          : null,
      rightHeadRel: rightHand?.isTracked == true
          ? rightHand!.headRelativeMeters
          : null,
      timeSeconds: timeSeconds,
      leftPinch: leftHand?.isTracked == true ? leftHand!.maxPinchStrength : 0.0,
      rightPinch: rightHand?.isTracked == true
          ? rightHand!.maxPinchStrength
          : 0.0,
      suppressed:
          airPainting ||
          _pinchGrabController.isGrabbing ||
          swimSuppressedByMudra,
    );
    if (vrActiveSwimState.value != swimUpdate) {
      vrActiveSwimState.value = swimUpdate;
    }
    if (swimUpdate.strokeCount > _lastSwimStrokeCount) {
      _lastSwimStrokeCount = swimUpdate.strokeCount;
      if (view.enableHaptics) HapticFeedback.mediumImpact();
    }
    if (swimUpdate.isMoving || _swimWasEmitting) {
      _swimWasEmitting = swimUpdate.isMoving;
      final swimPayload = <String, dynamic>{
        'stick': VrGamepadStick.left,
        'x': swimUpdate.isMoving ? swimUpdate.steerX : 0.0,
        'y': swimUpdate.isMoving ? swimUpdate.forwardThrottle : 0.0,
        'swimLocomotion': true,
        'swimPhase': swimUpdate.phase.name,
      };
      if (_activeArbiter != null) {
        _activeArbiter!.emit(
          type: VrInputType.navigate,
          source: VrInputSource.cameraHand,
          data: swimPayload,
          active: swimUpdate.isMoving,
        );
      } else {
        _input.handleEvent(
          VrInputEvent(
            type: VrInputType.navigate,
            source: VrInputSource.cameraHand,
            data: swimPayload,
            active: swimUpdate.isMoving,
          ),
        );
      }
    }

    // Only the pointing hand drives the world ray. Keep the same hand through
    // finger closure and the tap's release frame.
    final remotePhoneOwnsPointer =
        _input.pointerActive &&
        _input.state.pointerSource != VrInputSource.cameraHand;
    final blocked =
        airPainting ||
        mudraState.walk.stanceReady ||
        mudraState.walk.isMoving ||
        mudraState.worldTurn.active ||
        mudraState.gate.stackedDetected ||
        (mudraState.chargingRule != null &&
            !(_pointingRight != null && mudraState.chargingRule!.action == VrMudraSemanticAction.confirmSelect));
    // Remember the owner's close edge until release. Loss or another hand
    // taking over mid-pinch must never turn that press into a gaze click.
    bool indexPressDown(ControllerHand hand) =>
        _pinchTapAndTypeDetector.activeFingerFor(hand) == VrPinchFinger.indexFinger;
    if (!indexPrimaryTapFired && !indexSecondaryDoubleTapFired &&
        !indexPressDown(ControllerHand.right) && !indexPressDown(ControllerHand.left)) {
      _laserPressRight = null;
      _laserPressLostAim = false;
    } else if (_pointingRight != null &&
        _laserPressRight == null &&
        indexPressDown(_pointingRight! ? ControllerHand.right : ControllerHand.left)) {
      _laserPressRight = _pointingRight;
    }
    final resolved = _handLaserTracker.resolve(trackedHands, timeSeconds: timeSeconds,
        previousRight: _pointingRight, tapReleased: indexPrimaryTapFired || indexSecondaryDoubleTapFired,
        competingGesture: blocked, otherPointer: remotePhoneOwnsPointer, host: _handLaser);
    if (_laserPressRight != null && resolved?.right != _laserPressRight) {
      _laserPressLostAim = true;
    }
    final selectedRight = resolved?.right ?? false;
    final pointing = resolved?.hand;
    final aim = resolved?.aim;
    if (resolved == null) _handLaser?.report(_handLaserTracker.status);
    VrAimRaySample? prePinchSample;
    if (aim == null || pointing == null || remotePhoneOwnsPointer) {
      _handLaser?.clear(this);
      _worldLaserStart = null;
      _pointingRight = null;
      _pinchAim = null;
      _laserPinchStart = null;
      if (_beaconHandPointingWasActive) {
        _beaconHandPointingWasActive = false;
        _beaconHandPinchWasDown = false;
        _handAimHistory.clear();
        _handPinchDetector.reset();
        if (_activeArbiter != null) {
          _activeArbiter!.emit(
            type: VrInputType.pointerMove,
            source: VrInputSource.cameraHand,
            active: false,
          );
        } else {
          _input.state.handleEvent(
            VrInputEvent(
              type: VrInputType.pointerMove,
              source: VrInputSource.cameraHand,
              active: false,
            ),
          );
        }
      }
      final hasAnyTrackedHand = trackedHands?.hasTrackedHand == true;
      if (!hasAnyTrackedHand) {
        if (vrActiveHandHoldHud.value.active) {
          vrActiveHandHoldHud.value = VrHandHoldVisualState.idle;
        }
        if (_pinchGrabController.isGrabbing) {
          final endUpdate = _pinchGrabController.update(
            rig: _rig,
            trackedHands: null,
            pickTarget: () => null,
          );
          if (endUpdate != null) {
            view.onPinchGrabUpdate?.call(endUpdate);
          }
        }
        return;
      }
    } else {
      if (_pointingRight != selectedRight) {
        _handAimHistory.clear();
        _handPinchDetector.reset();
        _beaconHandPinchWasDown = false;
        _pinchAim = null;
      }
      _pointingRight = selectedRight;
      final liveLaserX = aim.x;
      final liveLaserY = aim.y;

      final pinching = _handPinchDetector.updateStrength(
        pointing.primaryPinchStrength,
      );
      // Record aim rays while fingers are open so pinching can rewind ~100 ms
      // to cancel the ~5.6 deg finger-closure pull on mobile cameras.
      if (!pinching) {
        _handAimHistory.add(
          VrAimRaySample(
            timeSeconds: timeSeconds,
            // Keep the origin in head coordinates, just like laser X/Y.
            origin: aim.origin,
            direction: _input.ray.direction.clone(),
            normalizedX: liveLaserX,
            normalizedY: liveLaserY,
          ),
        );
      }

      final justPinched = pinching && !_beaconHandPinchWasDown;
      if (justPinched) {
        _pinchAim = _handAimHistory.sampleAt(timeSeconds - .10);
        _laserPinchStart = timeSeconds;
        _laserPressRight = selectedRight;
      } else if (!pinching) {
        _laserPinchStart = null;
      }
      prePinchSample =
          (pinching || indexPrimaryTapFired || indexSecondaryDoubleTapFired)
          ? _pinchAim
          : null;
      // Rewind the entire ray. A live fingertip with a frozen direction
      // would translate the hit away from the highlighted object.
      _beaconHandPointerPayload['handOrigin'] =
          prePinchSample?.origin ?? aim.origin;
      _beaconHandPointerPayload['laserX'] =
          prePinchSample?.normalizedX ?? liveLaserX;
      _beaconHandPointerPayload['laserY'] =
          prePinchSample?.normalizedY ?? liveLaserY;
      _beaconHandPointerPayload['relativeToHead'] = true;
      _beaconHandPointingWasActive = true;
      _beaconHandPinchWasDown = pinching;

      if (_activeArbiter != null) {
        _activeArbiter!.emit(
          type: VrInputType.pointerMove,
          source: VrInputSource.cameraHand,
          data: _beaconHandPointerPayload,
          active: true,
        );
      } else {
        _input.state.handleEvent(
          VrInputEvent(
            type: VrInputType.pointerMove,
            source: VrInputSource.cameraHand,
            data: _beaconHandPointerPayload,
            active: true,
          ),
        );
      }
      if (_input.state.pointerSource != VrInputSource.cameraHand) {
        _handLaser?.report(VrHandLaserStatus.controllerActive);
      }
    }

    // Suppress accidental pinch clicks while actively walking / turning / gating
    // with vMudras so finger movement never double-triggers NPCs or wall cards.
    final suppressPinchClicksForMudra =
        mudraState.walk.isMoving ||
        mudraState.walk.stanceReady ||
        mudraState.worldTurn.active ||
        mudraState.gate.stackedDetected;

    // Hands-free escape/confirmation when a blocking system modal (e.g. Exit to
    // Home) is open: single Pinch confirms, Double Pinch cancels — never trapped!
    if (systemModalOpen) {
      if (indexPrimaryTapFired && !suppressPinchClicksForMudra) {
        if (vrOnSystemModalConfirm?.call() == true && view.enableHaptics) {
          HapticFeedback.heavyImpact();
        }
      } else if (indexSecondaryDoubleTapFired && !suppressPinchClicksForMudra) {
        if (vrOnSystemModalCancel?.call() == true && view.enableHaptics) {
          HapticFeedback.mediumImpact();
        }
      }
      return;
    }

    // Mouse-style Primary Click (single Pinch tap) & Secondary Click (Double Pinch).
    final ownerMatches =
        _pointingRight == null ||
        (_pointingRight == (tappedIndex == ControllerHand.right));
    final canSelect =
        !remotePhoneOwnsPointer &&
        !airPainting &&
        !_laserPressLostAim &&
        ownerMatches &&
        (_laserPressRight == null || _laserPressRight == _pointingRight) &&
        (_handLaser?.cameraProjection == null || _pointingRight != null);
    if (_tracePinch && indexPrimaryTapFired) {
      debugPrint('[VR_PINCH] selectable=$canSelect lost=$_laserPressLostAim '
          'consumed=$indexPinchConsumed gesture=$suppressPinchClicksForMudra '
          'grab=${_pinchGrabController.isGrabbing}');
    }
    if (indexPrimaryTapFired &&
        canSelect &&
        !indexPinchConsumed &&
        !suppressPinchClicksForMudra &&
        !_pinchGrabController.isGrabbing) {
      if (_activeArbiter != null) {
        _activeArbiter!.emit(
          type: VrInputType.select,
          source: VrInputSource.cameraHand,
          data: const <String, dynamic>{'handPinch': true},
        );
      } else {
        final node = _pickInputNode(_input.ray);
        if (node != null) {
          _activateGazeNode(node);
          if (view.enableHaptics) HapticFeedback.selectionClick();
        }
      }
    } else if (indexSecondaryDoubleTapFired &&
        canSelect &&
        !indexPinchConsumed &&
        !suppressPinchClicksForMudra &&
        !_pinchGrabController.isGrabbing) {
      if (view.enableHaptics) HapticFeedback.mediumImpact();
      if (_activeArbiter != null) {
        _activeArbiter!.emit(
          type: VrInputType.buttonY,
          source: VrInputSource.cameraHand,
          data: const <String, dynamic>{
            'handPinch': true,
            'secondaryPinch': true,
          },
        );
      }
    }

    // 3. Direct 3D Pinch-Grab & Move (X/Y + live metric palm depth Z):
    //    Holding Index–Thumb pinch moves the touched 3D object (or resolved
    //    container such as the giant 3D menu panel, planters, or props)
    //    wherever the hand moves in 3D space (suppressed during Air Paint or
    //    Double-Pinch Back Hold).
    if (view.enablePinchObjectGrab) {
      final pickRay = _input.ray;
      final activeHandWorld =
          handWorldFor(ControllerHand.right) ??
          handWorldFor(ControllerHand.left);
      final isBackHoldActive = nextHoldHud?.isBackHold == true;
      final grabUpdate = _pinchGrabController.update(
        rig: _rig,
        trackedHands: trackedHands,
        pickTarget: () =>
            view.customPinchGrabPicker?.call(pickRay, activeHandWorld) ??
            _pickInputNode(pickRay),
        canGrabNode: view.pinchGrabFilter,
        resolveGrabTarget: view.resolvePinchGrabTarget,
        suppressNewGrab:
            indexPinchConsumed ||
            airPainting ||
            (handShortcut && !_pinchTapAndTypeDetector.isDragging(ControllerHand.left) &&
                !_pinchTapAndTypeDetector.isDragging(ControllerHand.right)) ||
            isBackHoldActive ||
            (_pointingRight != null &&
                (_laserPinchStart == null ||
                    timeSeconds - _laserPinchStart! <=
                        _pinchTapAndTypeDetector.tapMaxDurationSeconds)) ||
            (_handLaser?.ownsWidgetPinch(true) == true &&
                rightHand?.isPrimaryPinching == true) ||
            (_handLaser?.ownsWidgetPinch(false) == true &&
                leftHand?.isPrimaryPinching == true) ||
            remotePhoneOwnsPointer,
      );
      if (grabUpdate != null) {
        if (grabUpdate.phase == VrPinchGrabPhase.start &&
            vrActiveHandHoldHud.value.active &&
            !vrActiveHandHoldHud.value.isBackHold) {
          vrActiveHandHoldHud.value = VrHandHoldVisualState.idle;
        }
        view.onPinchGrabUpdate?.call(grabUpdate);
        if (view.enableHaptics &&
            (grabUpdate.phase == VrPinchGrabPhase.start ||
                grabUpdate.phase == VrPinchGrabPhase.end)) {
          HapticFeedback.selectionClick();
        }
        if (_activeArbiter != null) {
          final ev = _activeArbiter!.acquire(
            type: VrInputType.pinch,
            source: VrInputSource.cameraHand,
            data: grabUpdate.toEventPayload(),
            active: grabUpdate.phase != VrPinchGrabPhase.end,
          );
          try {
            _activeArbiter!.submit(ev);
          } finally {
            _activeArbiter!.pool.release(ev);
          }
        }
      }
    }
  }

  void _handleTempleTap() {
    if (!mounted || !_sceneActive) return;
    view.onInteractionRay?.call(_input.ray);
    dispatchVrSceneTempleTap(
      pick: () => _pickInputNode(_input.ray),
      arbiter: _activeArbiter,
      onUnhandled: view.onUnhandledTempleTap,
      activate: (node) {
        _activateGazeNode(node);
        if (view.enableHaptics) HapticFeedback.selectionClick();
      },
    );
  }

  Node? _pickInputNode(vm.Ray ray) {
    if (_worldPanel.isOpen) {
      final hit = _worldPanel.hitTest(ray);
      if (hit != null) {
        _pointerDistance = hit.distance;
        return _worldPanel.node;
      }
      if (_worldPanel.isModal) {
        _pointerDistance = 1.8;
        return null;
      }
    }
    final homeCenter = _worldHomeCenter;
    var aimingAtHome = false;
    if (view.showHomeControl &&
        _worldNavigation != null &&
        homeCenter != null) {
      final toHome = homeCenter - ray.origin;
      if (toHome.length2 > 0.0001) {
        toHome.normalize();
        aimingAtHome = toHome.dot(ray.direction) > 0.96;
      }
    }
    final systemHit = aimingAtHome
        ? view.scene.raycast(
            ray,
            where: (node) => node.name == _worldHomeNodeName,
          )
        : null;
    final target = _pointerResolver.resolve(
      systemHit: systemHit,
      gazeEnabled: view.gazeEnabled,
      pointerActive: _input.pointerActive,
      fallbackDistance: _rig.convergenceDistance ?? 1.8,
      pickSelectable: () => view.scene.raycast(
        ray,
        where: (node) =>
            node.name.isNotEmpty &&
            !node.name.startsWith(VrControllerFeedbackVisuals.nodePrefix) &&
            node.name != _worldHomeNodeName &&
            (view.gazeFilter?.call(node) ?? true),
      ),
      pickGeometry: () {
        if (_hasGeometryRayCache && _geometryPickAgeFrames < 3) {
          final dx = ray.origin.x - _lastGeometryRayOrigin.x;
          final dy = ray.origin.y - _lastGeometryRayOrigin.y;
          final dz = ray.origin.z - _lastGeometryRayOrigin.z;
          final originMoved2 = dx * dx + dy * dy + dz * dz;
          final dirCos = ray.direction.dot(_lastGeometryRayDir);
          if (originMoved2 <= 4e-6 && (1.0 - dirCos) <= 3.5e-6) {
            _geometryPickAgeFrames++;
            return _cachedGeometryHit;
          }
        }
        _lastGeometryRayOrigin.setFrom(ray.origin);
        _lastGeometryRayDir.setFrom(ray.direction);
        _geometryPickAgeFrames = 0;
        _hasGeometryRayCache = true;
        return _cachedGeometryHit = view.scene.raycast(
          ray,
          where: (node) =>
              !node.name.startsWith(VrControllerFeedbackVisuals.nodePrefix) &&
              node.name != _worldHomeNodeName &&
              (view.gazeFilter?.call(node) ?? true),
        );
      },
    );
    _pointerDistance = _pointerResolver.distance;
    return target;
  }

  void _activateGazeNode(Node node) {
    if (identical(node, _worldPanel.node)) {
      _worldPanel.activateRay(_input.ray);
      return;
    }
    if (_worldPanel.isModal) return;
    if (node.name == _worldHomeNodeName) {
      if (view.showHomeControl) {
        _worldHomeButton?.onSelect(_worldHomeNodeName);
      }
      return;
    }
    if (view.gazeEnabled) view.onGazeSelect?.call(node);
  }

  Future<void> _createWorldHome() async {
    final navigation = _worldNavigation;
    if (!view.showHomeControl || navigation == null || !mounted) return;
    final generation = _worldHomeLifecycle.begin();
    if (generation == null) return;
    final scene = view.scene;
    try {
      final button = VrButton3D(
        name: _worldHomeNodeName,
        label: 'Volver al Home',
        center: vm.Vector3.zero(),
        color: vm.Vector4(0.02, 0.70, 0.88, 1),
        width: 0.52,
        height: 0.18,
        onPressed: navigation.onHome,
      );
      final label = await VrTextLabel.create(
        navigation.homeLabel,
        center: vm.Vector3.zero(),
        height: 0.062,
        fontSize: 80,
        color: Colors.white,
        fontWeight: FontWeight.w800,
        maxWidthPx: 700,
        name: _worldHomeNodeName,
      );
      if (!mounted ||
          !view.showHomeControl ||
          !_worldHomeLifecycle.accepts(generation) ||
          !identical(scene, view.scene) ||
          _worldNavigation == null) {
        return;
      }

      final distance = _rig.convergenceDistance ?? 1.8;
      final center =
          _rig.eyeCenter +
          _rig.forward * distance +
          _rig.right * 0.62 +
          _rig.up * 0.42;
      final pose = _WorldLockedBasis.facing(
        eye: _rig.eyeCenter,
        center: center,
      );
      button.nodes.first.localTransform = pose.transformAt(0, 0, 0);
      label.node.localTransform = pose.transformAt(0, 0, 0.04)
        ..rotateX(pi / 2);

      _worldHomeButton = button;
      _worldHomeCenter = center.clone();
      _worldHomeNodes = [...button.nodes, label.node];
      for (final node in _worldHomeNodes) {
        scene.add(node);
      }
    } catch (error, stackTrace) {
      debugPrint('Could not create world HOME control: $error\n$stackTrace');
    } finally {
      _worldHomeLifecycle.finish(generation);
    }
  }

  void _removeWorldHome() {
    _worldHomeLifecycle.invalidate();
    if (_gaze.gazeTargetId == _worldHomeNodeName) {
      _gazeLifecycle.invalidateTarget();
    }
    for (final node in _worldHomeNodes) {
      // The configuration may already point at a replacement scene.
      node.parent?.remove(node);
    }
    _worldHomeNodes = const [];
    _worldHomeButton = null;
    _worldHomeCenter = null;
    _nodesByName.remove(_worldHomeNodeName);
  }

  @override
  void didChangeMetrics() {
    if (mounted) _syncQualityMonitoring();
  }

  void _syncQualityMonitoring() {
    final displayHz = View.of(context).display.refreshRate;
    final target =
        view.targetRefreshRateHz ??
        (displayHz.isFinite && displayHz > 0 ? displayHz : 60.0);
    if (_qualityPolicy.targetRefreshRateHz != target) {
      _qualityMonitor.resetThermalEvidence();
    }
    _qualityPolicy.targetRefreshRateHz = target;
    _qualityMonitor.setThermalStatusReader(
      view.readThermalStatus ?? StereoSceneView.defaultReadThermalStatus,
    );
    _qualityMonitor.setThermalHeadroomReader(
      view.readThermalHeadroom ?? StereoSceneView.defaultReadThermalHeadroom,
    );
    _qualityMonitor.setPerformanceHintCallbacks(
      onTarget: StereoSceneView.defaultOnPerformanceHintTarget,
      onWork: StereoSceneView.defaultOnPerformanceHintWork,
    );
    _qualityMonitor.setActiveForContext(context, enabled: view.dynamicScaling);
  }

  void _reduceQuality() {
    final quality = _adaptiveQuality;
    if (!mounted || !view.dynamicScaling || quality == null) return;
    final previous = quality.current;
    quality.reduce();
    if (quality.current != previous) {
      setState(() => _applyPreset(quality.current));
    }
    StereoSceneView.onGlobalQualityStepDown?.call(quality.current);
  }

  void _recoverQuality() {
    final quality = _adaptiveQuality;
    if (!mounted || !view.dynamicScaling || quality == null) return;
    final previous = quality.current;
    quality.recover();
    if (quality.current != previous) {
      setState(() => _applyPreset(quality.current));
    }
  }

  @override
  Widget build(BuildContext context) {
    // The device catalog seeds a new scene only. Rebuilds retain any quality
    // reduction already selected by the frame monitor or an explicit override.
    final isHandheldMono = vrHandheldConsoleMode.value;
    final gfxSettings = VrGraphicsComfortSettings.instance;
    if (_preset == null) {
      _basePreset = VrDevicePerformanceScope.initialPresetOf(
        context,
        explicitQuality: view.quality,
      );
      _syncQualityPreference();
    }
    final preset = _preset!;
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final sgsrConfig =
        view.sgsrUpscale ??
        gfxSettings.resolveSgsrConfig(preset, isStereo: !isHandheldMono);
    final fuseComposite = VrStereoCompositePostProcess.canFuse(
      lensWarpEnabled: !isHandheldMono,
      profile: _viewerProfile,
      sgsrConfig: sgsrConfig,
      stereoSplit: !isHandheldMono,
    );
    final activeSgsrScale =
        _isSgsrActiveReady(sgsrConfig, isHandheldMono: isHandheldMono)
        ? sgsrConfig.internalRenderScale
        : 1.0;

    final eyeDensity = dpr * preset.pixelRatioScale * activeSgsrScale;
    final canSupersample = preset.tier == VrQualityTier.high || preset.tier == VrQualityTier.ultra;
    // Keep one stable SceneView and ticker even when the experiment is toggled.
    final scene = LayoutBuilder(
      key: _sceneViewKey,
      builder: (context, constraints) => SceneView(
        view.scene,
        viewsBuilder: (_) {
          if (isHandheldMono) {
            if (!constraints.biggest.isEmpty) {
              _worldPanel.updateViewport(
                constraints.biggest,
                eyeDensity,
                mono: true,
                supersample: preset.tier.index >= VrQualityTier.high.index,
              );
            }
            return _rig.buildMonoViews();
          }
          final eyes = _rig.buildStereoViews();
          if (constraints.biggest.isEmpty) return eyes;
          _worldPanel.updateViewport(constraints.biggest, eyeDensity,
              supersample: canSupersample);
          final baseOpticalCenters = [
            Offset(0.5 + _rig.stereoImageInset / 2, 0.5),
            Offset(0.5 - _rig.stereoImageInset / 2, 0.5),
          ];
          final cullState = _predictiveCuller.state;
          final opticalCenters = _predictiveCuller.shiftOpticalCenters(
            baseOpticalCenters,
          );
          final foveation = view.fixedFoveation;
          if (foveation != null) {
            return foveation.buildViews(
              eyes,
              viewportSize: constraints.biggest,
              inheritedRenderScale: view.scene.renderScale,
              centers: opticalCenters,
            );
          }
          final profile = _viewerProfile;
          final baseW = profile?.activeLensWidthFraction ?? 1.0;
          final baseH = profile?.activeLensHeightFraction ?? 1.0;
          final effW = (baseW * cullState.saccadicScissorScale).clamp(
            0.45,
            1.0,
          );
          final effH = (baseH * cullState.saccadicScissorScale).clamp(
            0.45,
            1.0,
          );
          if (effW < 0.999 ||
              effH < 0.999 ||
              cullState.dynamicFarCullMeters != null) {
            final conv = _rig.convergenceDistance;
            final convClipShift =
                (conv != null && conv.isFinite && conv > 0.05)
                ? (_rig.ipd * 0.5 / conv)
                : 0.0;
            final cropped = VrFixedFoveation.cropStereoViewsToActiveLens(
              eyes,
              viewportSize: constraints.biggest,
              widthFraction: effW,
              heightFraction: effH,
              inheritedRenderScale: _stableTurnTargets
                  ? _predictiveCuller.stableTurnRenderScale(
                      inheritedRenderScale: view.scene.renderScale,
                      lensWidth: baseW,
                      lensHeight: baseH,
                    )
                  : view.scene.renderScale,
              centers: opticalCenters,
              cullingPlanesBuilder: (eyeIndex, cropRect, fullEyeAspect) =>
                  VrPredictiveMotionCuller.buildPredictiveEyeCullingPlanes(
                    eyePosition: _rig.eyePosition(
                      eyeIndex == 0 ? StereoEye.left : StereoEye.right,
                    ),
                    forward: _rig.forward,
                    screenRight: _rig.screenRight,
                    up: _rig.up,
                    fovRadiansY: _rig.cameraRig.fovY,
                    fullEyeAspectRatio: fullEyeAspect,
                    normalizedCropRect: cropRect,
                    horizontalClipShift: _rig.stereoImageInset + convClipShift,
                    dynamicFarCullMeters: cullState.dynamicFarCullMeters,
                  ),
            );
            if (cropped.length == 2) {
              _worldPanel.updateViewport(
                constraints.biggest,
                eyeDensity,
                left: cropped.first.viewport?.toRect(),
                right: cropped.last.viewport?.toRect(),
                supersample: canSupersample,
              );
            }
            return cropped;
          }
          return eyes;
        },
        pixelRatio: eyeDensity,
        onTick: _tick,
      ),
    );

    final effectiveGaze = view.gazeEnabled || _systemGazeEnabled;
    final canShowHandLaser = _handBridge != null;
    final baseStereoTree = VrStereoCompositePostProcess(
      onFilterActiveChanged: (value) => _lensWarpActive = value,
      onSgsrReadyChanged: _onCompositeSgsrReadyChanged,
      lensWarpEnabled: !isHandheldMono,
      profile: _viewerProfile,
      stereoImageInsetOverride: view.stereoImageInset,
      sgsrConfig: fuseComposite ? sgsrConfig : null,
      effectiveRenderScale: preset.pixelRatioScale * activeSgsrScale,
      stereoSplit: !isHandheldMono,
      child: VrStereoSceneLayers(
        // Keep this wrapper even when both gestures are disabled. The viewport
        // and its captured native children must survive presentation changes.
        scene: LayoutBuilder(
          builder: (sceneCtx, sceneConstraints) => GestureDetector(
            behavior: HitTestBehavior.opaque,
            // Direct tap on any 3D world-anchored panel (works in both 1D mono
            // and 2D/3D stereo without gluing 2D buttons to the phone glass).
            onTapUp: (details) {
              if (_worldPanel.isInteractiveOpen) {
                _worldPanel.tapViewport(
                  details.localPosition,
                  sceneConstraints.biggest,
                  mono: isHandheldMono,
                );
              }
            },
            // A user holding the phone can still reach spatial settings when
            // neither optical input nor a second controller is available.
            onLongPress: isHandheldMono || vrOnHandIndexHoldCommit == null
                ? null
                : () {
                    if (!_worldPanel.isModal) {
                      vrOnHandIndexHoldCommit?.call(ControllerHand.left, context);
                    }
                  },
            onPanStart: (d) {
              if (_worldPanel.isInteractiveOpen) {
                _worldPanel.startViewportHandleDrag(
                  d.localPosition,
                  sceneConstraints.biggest,
                  mono: isHandheldMono,
                );
              }
            },
            onPanUpdate: (d) {
              if (_worldPanel.isGrabbed) {
                _worldPanel.updateViewportHandleDrag(
                  d.localPosition,
                  sceneConstraints.biggest,
                  mono: isHandheldMono,
                );
              } else if (view.touchFallback) {
                _headTracker.applyTouchDelta(d.delta.dx, d.delta.dy);
              }
            },
            onPanEnd: (_) => _worldPanel.endViewportHandleDrag(),
            onPanCancel: () => _worldPanel.endViewportHandleDrag(),
            onDoubleTap: view.doubleTapToRecenter
                ? () {
                    _recenter();
                    if (view.enableHaptics) {
                      HapticFeedback.mediumImpact();
                    }
                  }
                : null,
            child: MetaData(
              metaData: vrSceneBackgroundSurfaceMarker,
              behavior: HitTestBehavior.translucent,
              child: VrSgsrUpscalePostProcess(
                config: fuseComposite ? VrSgsrUpscaleConfig.disabled : sgsrConfig,
                effectiveRenderScale: preset.pixelRatioScale * activeSgsrScale,
                stereoSplit: !isHandheldMono,
                onShaderReadyChanged: _onSgsrShaderReadyChanged,
                child: scene,
              ),
            ),
          ),
        ),
        controllerFeedback: view.showControllerFeedback && !isHandheldMono
            ? IgnorePointer(
                child: CustomPaint(
                  willChange: true,
                  painter: VrControllerFeedbackPainter(
                    repaint: _feedbackRepaint,
                    rig: _rig,
                    render: () => _feedbackScene?.renderViews,
                    visible: () => _feedbackVisuals?.root.visible ?? false,
                    // This small unlit model does not need the main scene's full
                    // high-DPI resolve buffers or MSAA on memory-limited phones.
                    pixelRatio: min(dpr * preset.pixelRatioScale, 1.5),
                  ),
                ),
              )
            : null,
        reticle:
            canShowHandLaser ||
                (view.showReticle && effectiveGaze) ||
                (view.showAlignmentDivider && !isHandheldMono) ||
                view.zenithRecenter
            ? RepaintBoundary(
                child: IgnorePointer(
                  child: CustomPaint(
                    painter: _ReticlePainter(
                      progress: _dwellProgress,
                      zenithProgress: _zenithProgress,
                      showDivider: view.showAlignmentDivider && !isHandheldMono,
                      showReticle: view.showReticle && effectiveGaze,
                      mono: isHandheldMono,
                      stereoImageInset: _rig.stereoImageInset,
                      pointerRepaint: _pointerRepaint,
                      pointerPosition: _readPointerPosition,
                      handLaserStart: () =>
                          (_input.state.pointerSource ==
                                      VrInputSource.cameraHand &&
                                  _handLaser?.cameraProjection == null) ||
                              (_input.state.pointerSource ==
                                      VrInputSource.gamepad &&
                                  (view.showGamepadLaserBeam ||
                                      _worldPanel.isOpen))
                          ? _worldLaserStart
                          : null,
                      isGazeSuppressed: _hideManualReticle,
                      rig: _rig,
                    ),
                  ),
                ),
              )
            : null,
      ),
    );

    return VrStereoSafeViewportFrame(
      isStereoOverride: !isHandheldMono,
      settings: gfxSettings,
      child: Stack(
        fit: StackFit.expand,
        children: [
          baseStereoTree,
          if (!isHandheldMono)
            ValueListenableBuilder<int>(
              valueListenable: VrWorldPanelHost.visibilityRevision,
              builder: (context, _, _) {
                if (!_worldPanel.isModal) return const SizedBox.shrink();
                return LayoutBuilder(
                  builder: (_, constraints) => GestureDetector(
                    key: const ValueKey('vr_world_panel_touch'),
                    excludeFromSemantics: true,
                    behavior: HitTestBehavior.opaque,
                    onTapDown: (_) => _screenTapPanel = _worldPanel.node,
                    onTapCancel: () => _screenTapPanel = null,
                    onTapUp: (details) {
                      final samePanel = identical(_screenTapPanel, _worldPanel.node);
                      _screenTapPanel = null;
                      if (samePanel) {
                        _worldPanel.tapViewport(details.localPosition, constraints.biggest);
                      }
                    },
                  ),
                );
              },
            ),
          if (!isHandheldMono && gfxSettings.comfortVignetteEnabled)
            IgnorePointer(
              child: ValueListenableBuilder<double>(
                valueListenable: _comfortVignetteAlpha,
                builder: (context, alpha, _) {
                  if (alpha <= 0.01) return const SizedBox.shrink();
                  return StereoHudOverlay(
                    alignment: Alignment.center,
                    padding: EdgeInsets.zero,
                    child: SizedBox.expand(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: RadialGradient(
                            radius: 0.88,
                            stops: const [0.46, 0.78, 1.0],
                            colors: [
                              Colors.transparent,
                              Colors.black.withValues(alpha: alpha * 0.55),
                              Colors.black.withValues(alpha: alpha),
                            ],
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
          if (gfxSettings.showPerformanceHud)
            IgnorePointer(
              child: StereoHudOverlay(
                alignment: Alignment.topCenter,
                padding: const EdgeInsets.only(top: 10),
                child: ValueListenableBuilder<VrLiveFrameMetrics>(
                  valueListenable: gfxSettings.telemetry,
                  builder: (context, metrics, _) {
                    final healthy = metrics.fps >= 52.0;
                    final accent = healthy
                        ? const Color(0xFF34D399)
                        : const Color(0xFFFBBF24);
                    return Container(
                      key: const ValueKey('vr_live_perf_hud_chip'),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0xCC060D1D),
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(
                          color: accent.withValues(alpha: 0.65),
                        ),
                      ),
                      child: Text(
                        metrics.compactLabel,
                        style: TextStyle(
                          color: accent,
                          fontSize: 10,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 0.3,
                          decoration: TextDecoration.none,
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _PointerRepaint extends ChangeNotifier {
  void markDirty() => notifyListeners();
}

/// Immutable basis captured once for a system control in world space.
class _WorldLockedBasis {
  const _WorldLockedBasis({
    required this.center,
    required this.right,
    required this.up,
    required this.normal,
  });

  final vm.Vector3 center;
  final vm.Vector3 right;
  final vm.Vector3 up;
  final vm.Vector3 normal;

  factory _WorldLockedBasis.facing({
    required vm.Vector3 eye,
    required vm.Vector3 center,
  }) {
    final normal = eye - center;
    if (normal.length2 < 0.0001) normal.setValues(0, 0, 1);
    normal.normalize();
    final right = vm.Vector3(0, 1, 0).cross(normal);
    if (right.length2 < 0.0001) right.setValues(1, 0, 0);
    right.normalize();
    final up = normal.cross(right)..normalize();
    return _WorldLockedBasis(
      center: center.clone(),
      right: right,
      up: up,
      normal: normal,
    );
  }

  vm.Matrix4 transformAt(double x, double y, double z) {
    final origin = center + right * x + up * y + normal * z;
    return vm.Matrix4.identity()
      ..setColumn(0, vm.Vector4(right.x, right.y, right.z, 0))
      ..setColumn(1, vm.Vector4(up.x, up.y, up.z, 0))
      ..setColumn(2, vm.Vector4(normal.x, normal.y, normal.z, 0))
      ..setColumn(3, vm.Vector4(origin.x, origin.y, origin.z, 1));
  }
}

/// Center gaze reticles for both stereoscopic eyes with a dwell-progress arc,
/// physical alignment divider, and zenith calibration target.
class _ReticlePainter extends CustomPainter {
  _ReticlePainter({
    required this.progress,
    required this.zenithProgress,
    this.showDivider = true,
    this.showReticle = true,
    this.mono = false,
    required this.stereoImageInset,
    required Listenable pointerRepaint,
    required this.pointerPosition,
    required this.handLaserStart,
    required this.isGazeSuppressed,
    required this.rig,
  }) : super(
         repaint: Listenable.merge([progress, zenithProgress, pointerRepaint]),
       );

  final ValueNotifier<double> progress;
  final ValueNotifier<double> zenithProgress;
  final bool showDivider;
  final bool showReticle;
  final bool mono;
  final double stereoImageInset;
  final vm.Vector3? Function() pointerPosition;
  final vm.Vector3? Function() handLaserStart;
  final bool Function() isGazeSuppressed;
  final StereoHeadRig rig;

  void _drawReticle(
    Canvas canvas,
    Offset center,
    double p,
    Paint ring,
    Paint dot,
    Paint arc,
  ) {
    canvas.drawCircle(center, 9, ring);
    canvas.drawCircle(center, 2.5, dot);
    if (p > 0) {
      canvas.drawArc(
        Rect.fromCircle(center: center, radius: 13),
        -3.141592653589793 / 2,
        p * 2 * 3.141592653589793,
        false,
        arc,
      );
    }
  }

  void _drawZenithTarget(Canvas canvas, Offset center, double p) {
    final ring = Paint()
      ..color = Colors.cyanAccent.withValues(alpha: 0.6)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2;
    final dot = Paint()..color = Colors.cyanAccent;
    final arc = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3
      ..strokeCap = StrokeCap.round;

    canvas.drawCircle(center, 16, ring);
    canvas.drawCircle(center, 3, dot);
    if (p > 0) {
      canvas.drawArc(
        Rect.fromCircle(center: center, radius: 21),
        -3.141592653589793 / 2,
        p * 2 * 3.141592653589793,
        false,
        arc,
      );
    }
  }

  @override
  void paint(Canvas canvas, Size size) {
    // 1. Central Physical Alignment Divider
    if (showDivider && !mono) {
      final dividerX = size.width * 0.5;
      final dividerPaint = Paint()
        ..color = Colors.black
        ..strokeWidth = 3;
      canvas.drawLine(
        Offset(dividerX, 0),
        Offset(dividerX, size.height),
        dividerPaint,
      );

      // Alignment Notch Ticks (top & bottom)
      final tickPaint = Paint()
        ..color = const Color(0xFF00E5FF).withValues(alpha: 0.4)
        ..strokeWidth = 2;
      canvas.drawLine(Offset(dividerX, 0), Offset(dividerX, 16), tickPaint);
      canvas.drawLine(
        Offset(dividerX, size.height - 16),
        Offset(dividerX, size.height),
        tickPaint,
      );
    }

    // 2. Stereoscopic or Mono Gaze Reticles
    final pointer = pointerPosition();
    final pointing = pointer != null;
    final start = handLaserStart();
    if (pointer != null && start != null) {
      paintVrWorldHandLaser(canvas, size, rig, start, pointer, mono: mono);
    }
    if (showReticle && (pointing || !isGazeSuppressed())) {
      final ring = Paint()
        ..color = (pointing ? Colors.cyanAccent : Colors.white).withValues(
          alpha: 0.75,
        )
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2;
      final dot = Paint()
        ..color = (pointing ? Colors.cyanAccent : Colors.white).withValues(
          alpha: 0.95,
        );
      final arc = Paint()
        ..color = Colors.cyanAccent
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3
        ..strokeCap = StrokeCap.round;
      final p = progress.value;

      if (mono) {
        var center = Offset(size.width * 0.5, size.height * 0.5);
        if (pointer != null) {
          final projected = rig
              .centerCamera()
              .worldToScreen(pointer, size.toSize2D())
              ?.toOffset();
          if (projected == null) return;
          center = projected;
        }
        _drawReticle(canvas, center, p, ring, dot, arc);
      } else {
        final insetPixels = size.width * 0.25 * stereoImageInset;
        var leftCenter = Offset(
          size.width * 0.25 + insetPixels,
          size.height * 0.5,
        );
        var rightCenter = Offset(
          size.width * 0.75 - insetPixels,
          size.height * 0.5,
        );
        if (pointer != null) {
          final eyeSize = Size2D(size.width / 2, size.height);
          final left = rig
              .eyeCamera(StereoEye.left)
              .worldToScreen(pointer, eyeSize)
              ?.toOffset();
          final right = rig
              .eyeCamera(StereoEye.right)
              .worldToScreen(pointer, eyeSize)
              ?.toOffset();
          if (left == null || right == null) return;
          leftCenter = left;
          rightCenter = right + Offset(size.width / 2, 0);
        }
        _drawReticle(canvas, leftCenter, p, ring, dot, arc);
        _drawReticle(canvas, rightCenter, p, ring, dot, arc);
      }
    }

    // 3. Hands-Free Zenith Recenter Target (when looking straight up)
    final zp = zenithProgress.value;
    if (zp > 0) {
      if (mono) {
        _drawZenithTarget(
          canvas,
          Offset(size.width * 0.5, size.height * 0.18),
          zp,
        );
      } else {
        final insetPixels = size.width * 0.25 * stereoImageInset;
        final leftZenith = Offset(
          size.width * 0.25 + insetPixels,
          size.height * 0.18,
        );
        final rightZenith = Offset(
          size.width * 0.75 - insetPixels,
          size.height * 0.18,
        );
        _drawZenithTarget(canvas, leftZenith, zp);
        _drawZenithTarget(canvas, rightZenith, zp);
      }
    }
  }

  @override
  bool shouldRepaint(_ReticlePainter oldDelegate) =>
      progress != oldDelegate.progress ||
      zenithProgress != oldDelegate.zenithProgress ||
      showDivider != oldDelegate.showDivider ||
      showReticle != oldDelegate.showReticle ||
      mono != oldDelegate.mono ||
      stereoImageInset != oldDelegate.stereoImageInset ||
      pointerPosition != oldDelegate.pointerPosition ||
      isGazeSuppressed != oldDelegate.isGazeSuppressed ||
      rig != oldDelegate.rig;
}
