import 'dart:math' as math;

import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_scene/scene.dart'
    show Node, OffsetToVector2, Scene, SizeToSize2D;
import 'package:vector_math/vector_math.dart' as vm;
import 'package:vrlizate/vrlizate.dart'
    show
        VrGamepadStick,
        VrInputEvent,
        VrInputSource,
        VrPinchTapAndTypeDetector,
        VrSpatialInputState;

import '../domain/services/vr_spatial_window_manager.dart';
import 'stereo_head_rig.dart';
import 'vr_lens_warp_post_process.dart';
import 'vr_viewer_profile.dart';
import 'vr_world_panel_surface.dart';
import 'vr_world_panel_optics.dart';

typedef VrWorldPanelHit = ({
  Offset uv,
  bool handle,
  double distance,
  vm.Vector3 world,
});

/// A live surface in the current scene. Its metric pose is independent of the
/// observer after opening. The same transform drives rendering, rays and touch.
class VrWorldPanelHost {
  VrWorldPanelHost({
    required this.scene,
    required this.rig,
    this.onVisibility,
    VrViewerProfile? Function()? lensProfile,
    this.viewerProfile,
  }) : _lensProfile = lensProfile;

  final VrViewerProfile? Function()? viewerProfile;
  final _optics = VrWorldPanelOptics();
  double _scale = 1;
  double _readingScale = 1;

  /// Minimum text scale for scrollable readers, fixed at opening to avoid
  /// reflow during a grab. Preserve any larger user accessibility setting.
  double get minimumReadingScale => _readingScale;
  bool _nearHand = false;
  double _qualityAge = 0, _pendingDensity = 0, _sampleElapsed = 0;
  bool _supersample = false;
  double get physicalWidth => _activeWidth * _scale;
  double get panelWidth => _activeWidth;
  double get panelHeight => _activeHeight;
  double get texturePixelRatio => _surface?.component.pixelRatio ?? 0;

  /// Updated by the renderer with actual normalized render targets. A
  /// transient turn crop changes input eligibility, never the window anchor.
  void updateViewport(
    Size size,
    double density, {
    Rect? left,
    Rect? right,
    bool supersample = false,
    bool mono = false,
  }) {
    _optics.update(size, density, left: left, right: right, mono: mono);
    _supersample = supersample;
  }

  void setNearHand(bool value) => _nearHand = value;

  /// Called only with a visible panel. Avoid repeated allocation on small
  /// depth fluctuations or while a pointer owns the surface.
  bool updateDensity(double dt) {
    final face = _surface;
    if (face == null || _owner != null || !dt.isFinite || dt <= 0) {
      _qualityAge = _sampleElapsed = 0;
      return false;
    }
    // Sample density at most 16 times a second, independent of display Hz.
    // Input and the stereo projection still follow every frame.
    _sampleElapsed += math.min(dt, .1);
    if (_sampleElapsed < .0625) return false;
    final elapsed = _sampleElapsed;
    _sampleElapsed = 0;
    final pixels =
        _optics.widestEyePixels(rig, _local, _activeWidth) *
        (width / _activeWidth).clamp(1.0, 2.0);
    final next = panelDensity(
      pixels,
      texturePixelRatio,
      supersample: _supersample,
    );
    if (next == texturePixelRatio || next != _pendingDensity) {
      _pendingDensity = next;
      _qualityAge = 0;
      return false;
    }
    _qualityAge += elapsed;
    if (_qualityAge < .32) return false;
    _qualityAge = 0;
    face.setDensity(next);
    return true;
  }

  @visibleForTesting
  static double panelDensity(
    double pixels,
    double current, {
    required bool supersample,
  }) {
    if (!pixels.isFinite || pixels <= 0) return current;
    if (supersample && pixels > (current > 1.5 ? 980 : 1120)) return 2;
    if (pixels < (current <= 1 ? 480 : 400)) return 1;
    if (pixels < (current <= 1.25 ? 660 : 590)) return 1.25;
    return 1.5;
  }

  final VrViewerProfile? Function()? _lensProfile;
  VrViewerProfile? get activeLensProfile => _lensProfile?.call();

  static final visibilityRevision = ValueNotifier<int>(0);

  static void _notifyVisibility() {
    final binding = SchedulerBinding.instance;
    if (binding.schedulerPhase == SchedulerPhase.persistentCallbacks) {
      binding.addPostFrameCallback((_) => visibilityRevision.value++);
    } else {
      visibilityRevision.value++;
    }
  }

  static VrWorldPanelHost? forView(int viewId) => _hosts[viewId]?.lastOrNull;

  /// Topmost currently active [VrWorldPanelHost] across all mounted 3D scenes,
  /// enabling global spatial launchers (e.g., Gigmeout / EMXI 3D world panels)
  /// to anchor widgets directly inside the live 3D virtual world.
  static VrWorldPanelHost? get activeHost {
    for (final list in _hosts.values.toList().reversed) {
      if (list.isNotEmpty) return list.last;
    }
    return null;
  }

  static const width = .70;
  static const height = width / 1.6;
  static const handleHeight = VrWorldPanelSurface.gripHeight;
  static const _hoverDepth = .016;
  static const _pressDepth = .005;
  static final _hosts = <int, List<VrWorldPanelHost>>{};

  static VrWorldPanelHost? maybeOf(BuildContext context) {
    final hosts = _hosts[View.of(context).viewId];
    if (hosts == null || hosts.isEmpty) return null;
    final route = ModalRoute.of(context);
    return hosts.reversed
            .where((h) => identical(h._route, route))
            .firstOrNull ??
        hosts.last;
  }

  final Scene scene;
  final StereoHeadRig rig;
  final void Function(bool open)? onVisibility;
  final _windows = VrSpatialWindowManager(maxConcurrentWindows: 1);
  int? _viewId;
  Route<dynamic>? _route;
  String? _id;
  VoidCallback? _closed;
  VrWorldPanelSurface? _surface;
  final _local = vm.Matrix4.identity();
  final _inverse = vm.Matrix4.identity();
  final _hands = [_PanelHand(), _PanelHand()];
  int? _owner;
  bool _grabbing = false;
  bool _directGrab = false;
  double _grabDistance = 0;
  double? _monoDragDepth;
  final _grabOffset = vm.Vector3.zero();
  double _depthAxis = 0;
  final _sticks = VrSpatialInputState();
  Offset? _stickUv;
  bool _gripHeld = false;
  bool _followingPointer = false;
  bool _remoteTrigger = false;
  bool _remoteBack = false;
  bool _remoteHoverThisFrame = false;

  double _activeWidth = width;
  double _activeHeight = height;
  bool _modal = true;
  bool get isOpen => _surface != null;
  bool _notice = false;
  bool belongsTo(Route<dynamic>? route) =>
      _viewId != null && identical(_route, route);
  bool get isModal => isOpen && _modal && !_notice;
  bool get isInteractiveOpen => isOpen && !_notice;
  String? get activePanelId => _id;
  bool get ownsInteraction => _owner != null;
  bool get isGrabbed => _grabbing;
  Node? get node => _surface?.node;
  vm.Vector3? get center => _id == null ? null : _windows.byId(_id!)?.position;
  VrWorldPanelHit? lastHit;

  void bindView({
    required int viewId,
    required Route<dynamic>? route,
    required bool active,
  }) {
    if (!active && _viewId == null) return;
    if (_viewId == viewId && identical(_route, route) && active) return;
    if (_viewId case final old?) {
      final hosts = _hosts[old];
      hosts?.remove(this);
      if (hosts?.isEmpty == true) _hosts.remove(old);
    }
    _viewId = active ? viewId : null;
    _route = route;
    if (active) (_hosts[viewId] ??= []).add(this);
    if (!active) close();
    _notifyVisibility();
  }

  void open({
    required String id,
    required Widget child,
    VoidCallback? onClosed,
    bool? withinReach,
    bool modal = true,
    double? widthMeters,
    double? heightMeters,
    double? preferredDistanceMeters,
    double rightOffsetMeters = 0.0,
    double? verticalOffsetMeters,
    vm.Vector3? preservePosition,
  }) => _openSurface(
    id,
    child,
    onClosed,
    notice: false,
    modal: modal,
    withinReach: withinReach ?? _nearHand,
    widthMeters: widthMeters,
    heightMeters: heightMeters,
    preferredDistanceMeters: preferredDistanceMeters,
    rightOffsetMeters: rightOffsetMeters,
    verticalOffsetMeters: verticalOffsetMeters,
    preservePosition: preservePosition,
  );

  /// Informational surfaces leave world navigation and system shortcuts live.
  /// A notice cannot displace another window; an explicit menu supersedes it.
  bool openNotice({
    required String id,
    required Widget child,
    VoidCallback? onClosed,
  }) {
    if (_viewId == null || isOpen) return false;
    _openSurface(id, child, onClosed, notice: true, modal: false);
    return true;
  }

  void _openSurface(
    String id,
    Widget child,
    VoidCallback? onClosed, {
    required bool notice,
    bool modal = true,
    bool withinReach = false,
    double? widthMeters,
    double? heightMeters,
    double? preferredDistanceMeters,
    double rightOffsetMeters = 0.0,
    double? verticalOffsetMeters,
    vm.Vector3? preservePosition,
  }) {
    if (_viewId == null) return;
    if (isOpen) close();
    _notice = notice;
    _modal = modal;
    _id = id;
    _closed = onClosed;
    _activeWidth = (widthMeters != null && widthMeters.isFinite && widthMeters > .12)
        ? widthMeters.clamp(.18, 1.40)
        : width;
    _activeHeight = (heightMeters != null && heightMeters.isFinite && heightMeters > .08)
        ? heightMeters.clamp(.10, 1.00)
        : height;
    final placement = notice
        ? (distance: .82, scale: 1.0)
        : _optics.placement(
            rig,
            width: _activeWidth,
            height: _activeHeight,
            grip: handleHeight,
            withinReach: withinReach,
            profile: viewerProfile?.call(),
            lens: activeLensProfile,
          );
    final effectiveDistance =
        (!notice &&
            preferredDistanceMeters != null &&
            preferredDistanceMeters.isFinite)
        ? math.max(placement.distance, preferredDistanceMeters.clamp(.55, 2.60))
        : placement.distance;
    _scale = placement.scale;
    _qualityAge = _sampleElapsed = 0;
    final pixels = _optics.projectedWidth(
      rig,
      physicalWidth,
      effectiveDistance,
    );
    // Aim for a 13 pixel em at 10 logical units in a 736-wide catalog.
    _readingScale = pixels > 0 ? (1.3 * 736 / pixels).clamp(1.0, 1.35) : 1;
    _pendingDensity = panelDensity(
      pixels * (width / _activeWidth).clamp(1.0, 2.0),
      1.5,
      supersample: _supersample,
    );
    _surface = VrWorldPanelSurface(
      initialRatio: _pendingDensity,
      id: id,
      child: child,
      widthMeters: _activeWidth,
      heightMeters: _activeHeight,
    );
    final window = _windows.openWindow(
      id: id,
      kind: VrSpatialWindowKind.custom,
      title: id,
      viewerEye: rig.eyeCenter,
      viewerForward: rig.forward,
      distanceMeters: effectiveDistance,
      widthMeters: physicalWidth,
      heightMeters: _activeHeight * _scale,
    );
    final vm.Vector3 position;
    if (preservePosition != null) {
      position = preservePosition.clone();
    } else {
      position = window.position
        ..y = rig.eyeCenter.y + (verticalOffsetMeters ?? -.12 * _scale);
      if (rightOffsetMeters != 0) {
        position.addScaled(rig.screenRight, rightOffsetMeters);
      }
      if (notice) {
        position.addScaled(rig.screenRight, -.57);
      }
    }
    if (notice) {
      _surface!.node.raycastable =
          false; // Analytic hit-test reserves the front only.
    }
    _moveTo(position);
    scene.root.add(_surface!.node);
    for (final hand in _hands) hand.reset();
    _notifyVisibility();
    if (modal && !notice) onVisibility?.call(true);
  }

  void close() {
    final surface = _surface;
    if (surface == null) return;
    final closed = _closed;
    _closed = null;
    _owner = null;
    _grabbing = false;
    _monoDragDepth = null;
    _depthAxis = 0;
    _sticks.reset();
    _stickUv = null;
    _gripHeld = _followingPointer = false;
    _remoteBack = false;
    _remoteTrigger = false;
    lastHit = null;
    _surface = null;
    for (var i = 0; i < _hands.length; i++)
      surface.cancel(pointer: _pointer(i));
    scene.root.remove(surface.node);
    surface.dispose();
    _windows.closeWindow(_id!);
    _id = null;
    _notifyVisibility();
    final wasModal = _modal && !_notice;
    _notice = false;
    _modal = true;
    _activeWidth = width;
    _activeHeight = height;
    if (wasModal) onVisibility?.call(false);
    closed?.call();
  }

  void dispose() {
    bindView(viewId: _viewId ?? 0, route: null, active: false);
    _windows.dispose();
  }

  void _moveTo(vm.Vector3 position) {
    _windows.moveWindow(
      id: _id!,
      targetPosition: position,
      viewerEye: rig.eyeCenter,
      allowWallSnap: false,
      constrainToRoomHeight: false,
    );
    final pose = _windows.byId(_id!)!;
    _local.setIdentity();
    _local.setTranslation(pose.position);
    _local.rotateY(pose.yawRadians);
    if (_scale != 1) _local.scaleByDouble(_scale, _scale, _scale, 1);
    _inverse.copyInverse(_local);
    _surface!.node.localTransform = _local.clone();
  }

  VrWorldPanelHit? _at(vm.Vector3 local, vm.Vector3 world, double distance) {
    if (local.x.abs() > _activeWidth / 2 ||
        local.y < -_activeHeight / 2 ||
        local.y > _activeHeight / 2 + handleHeight)
      return null;
    return (
      uv: Offset(.5 + local.x / _activeWidth, .5 - local.y / _activeHeight),
      handle: local.y > _activeHeight / 2,
      distance: distance,
      world: world,
    );
  }

  bool _otherGeometry(Node n) {
    if (n.name.startsWith('__vrlizate_controller')) return false;
    for (Node? p = n; p != null; p = p.parent) {
      if (identical(p, node)) return false;
    }
    return true;
  }

  bool _occluded(vm.Ray ray, double distance) =>
      distance > .002 &&
      scene.raycast(ray, maxDistance: distance - .002, where: _otherGeometry) !=
          null;

  /// Nearest intersection from the visible face. Opaque, raycastable geometry
  /// in front of the panel blocks input just as the scene depth blocks pixels.
  VrWorldPanelHit? hitTest(vm.Ray ray) {
    if (!isOpen) return null;
    final origin = _inverse.transformed3(ray.origin);
    final dir = _inverse.rotated3(ray.direction);
    if (origin.z < 0 || dir.z >= -.0001) return null;
    final t = -origin.z / dir.z;
    if (!t.isFinite || t < 0) return null;
    final at = _at(origin + dir * t, ray.origin + ray.direction * t, t);
    return at == null || _occluded(ray, t) ? null : at;
  }

  VrWorldPanelHit? _visibleHit(vm.Ray ray) {
    final hit = hitTest(ray);
    return hit != null && _optics.visible(hit.world, rig, activeLensProfile)
        ? hit
        : null;
  }

  VrWorldPanelHit? _near(vm.Vector3 tip) {
    final local = _inverse.transformed3(tip);
    if (local.z * _scale < -.04 || local.z * _scale > .12) return null;
    final planeLocal = local.clone()..z = 0;
    final world = _local.transformed3(planeLocal);
    final direction = world - rig.eyeCenter;
    final dist = direction.normalize();
    final at = _at(local, world, dist);
    return at == null ||
            !_optics.visible(world, rig, activeLensProfile) ||
            _occluded(vm.Ray.originDirection(rig.eyeCenter, direction), dist)
        ? null
        : at;
  }

  void _mark(VrWorldPanelHit? hit) {
    lastHit = hit;
    _surface?.point(hit?.uv);
  }

  void _startGrab(
    int owner,
    VrWorldPanelHit hit, {
    required bool direct,
    required vm.Vector3 anchor,
  }) {
    _owner = owner;
    _sticks.reset();
    if (owner != 2) _stickUv = null;
    _mark(hit);
    _surface?.setGrabbed(true);
    _depthAxis = 0;
    _grabbing = true;
    _directGrab = direct;
    _grabDistance = hit.distance;
    _grabOffset.setFrom(center! - anchor);
  }

  void _releaseGrab() {
    _owner = null;
    _grabbing = _gripHeld = _followingPointer = false;
    _monoDragDepth = null;
    _depthAxis = 0;
    _sticks.reset();
    _surface?.setGrabbed(false);
    _mark(null);
  }

  void _drag(vm.Vector3 anchor) => _place(anchor + _grabOffset);

  void _place(vm.Vector3 position) {
    final relative = position - rig.eyeCenter;
    final d = relative.length;
    // Keep the panel outside one's head and within the camera's working space.
    if (!d.isFinite || d < .001) return;
    final bounded = rig.eyeCenter + relative * (d.clamp(.22, 4.0) / d);
    _moveTo(bounded);
  }

  int _pointer(int index) => 0x565270 + index;

  void loseHand(bool right) {
    final i = right ? 1 : 0;
    if (_owner == i) {
      _surface?.cancel(pointer: _pointer(i));
      _releaseGrab();
    }
    _hands[i].reset();
  }

  void beginHandFrame() => _remoteHoverThisFrame = false;

  void endHandFrame() {
    if (_owner == null && !_remoteHoverThisFrame && _stickUv == null) {
      _mark(_hands[1].hover ?? _hands[0].hover);
    }
  }

  /// All hand interactions are based on fresh camera captures. Touch enters
  /// from in front and re-arms after withdrawing. A pinch that opened a panel
  /// must first open before it can click or grab the new surface.
  void updateHand({
    required bool right,
    required int captureUs,
    required int nowUs,
    required vm.Vector3 tip,
    required double strength,
    required bool indexExtended,
    bool hasMeasuredTip = true,
    vm.Ray? ray,
  }) {
    if (!isOpen) return;
    final i = right ? 1 : 0;
    final hand = _hands[i];
    if (!strength.isFinite ||
        (hasMeasuredTip && !tip.length2.isFinite) ||
        captureUs < 0 ||
        nowUs < captureUs ||
        nowUs - captureUs >= 250000 ||
        (hand.stamp != null && captureUs < hand.stamp!)) {
      loseHand(right);
      return;
    }
    if (!hasMeasuredTip) {
      hand.touchReady = false;
      // A remote palm must never complete or continue a direct interaction,
      // even if another camera repeats the previous exposure timestamp.
      if (_owner == i &&
          (hand.touching || (_grabbing ? _directGrab : hand.directPinch))) {
        loseHand(right);
        return;
      }
    }
    if (captureUs == hand.stamp) return;
    if (hand.stamp != null && captureUs - hand.stamp! >= 250000)
      loseHand(right);
    hand.stamp = captureUs;
    final down =
        strength >=
        (hand.down
            ? VrPinchTapAndTypeDetector.indexClickOpen
            : VrPinchTapAndTypeDetector.indexClickClose);
    if (!down) hand.armed = true;
    final pressed = hand.armed && down && !hand.down;
    final released = !down && hand.down;
    hand.down = down;
    if (_owner != null && _owner != i) return;

    final near = hasMeasuredTip ? _near(tip) : null;
    final hit = near ?? (ray == null ? null : _visibleHit(ray));
    hand.hover = hit;
    final depth = hasMeasuredTip ? _inverse.transformed3(tip).z * _scale : 0.0;
    if (depth > _hoverDepth) hand.touchReady = true;
    if (near == null && depth < 0) hand.touchReady = false;
    if (_owner == i && _grabbing) {
      if (!down || (!_directGrab && ray == null)) {
        _releaseGrab();
      } else {
        _drag(_directGrab ? tip : ray!.origin + ray.direction * _grabDistance);
      }
      return;
    }
    if (_owner == i) {
      if (hand.touching) {
        if (!indexExtended ||
            near == null ||
            near.handle ||
            depth > _hoverDepth) {
          if (indexExtended &&
              depth > _hoverDepth &&
              near != null &&
              !near.handle) {
            _surface!.up(near.uv, pointer: _pointer(i));
          } else {
            _surface!.cancel(pointer: _pointer(i));
          }
          hand.touching = false;
          _owner = null;
        } else {
          _surface!.move(near.uv, pointer: _pointer(i));
        }
      } else if (released ||
          hit == null ||
          hit.handle ||
          (hand.directPinch && near == null)) {
        final sameSource = !hand.directPinch || near != null;
        hand.directPinch = false;
        if (released && sameSource && hit != null && !hit.handle) {
          _surface!.up(hit.uv, pointer: _pointer(i));
        } else {
          _surface!.cancel(pointer: _pointer(i));
        }
        _owner = null;
      } else {
        _surface!.move(hit.uv, pointer: _pointer(i));
      }
      return;
    }
    if (hit == null) return;
    if (_stickUv == null) _mark(hit);
    if (pressed && hit.handle) {
      _startGrab(
        i,
        hit,
        direct: near != null,
        anchor: near != null ? tip : hit.world,
      );
    } else if (!hit.handle &&
        ((pressed && !_notice) ||
            (near != null &&
                hand.armed &&
                !down &&
                indexExtended &&
                hand.touchReady &&
                depth <= _pressDepth))) {
      _owner = i;
      _stickUv = null;
      _sticks.reset();
      _mark(hit);
      hand.touching = !pressed;
      hand.directPinch = pressed && near != null;
      hand.touchReady = false;
      _surface!.down(hit.uv, pointer: _pointer(i));
    }
  }

  void pointerHover(vm.Ray ray) {
    if (!isOpen || _owner != null && _owner != 2) return;
    _remoteHoverThisFrame = true;
    if (_grabbing && _owner == 2) {
      // A stick grab may not jump onto a different, newly visible ray.
      if (!_followingPointer) return;
      _drag(ray.origin + ray.direction * _grabDistance);
    } else {
      _stickUv = null;
      _mark(_visibleHit(ray));
    }
  }

  vm.Ray? _viewportRay(Offset point, Size size, {required bool mono}) {
    if (size.isEmpty ||
        !size.isFinite ||
        !(Offset.zero & size).contains(point)) {
      return null;
    }
    if (mono) {
      final camera = rig.centerCamera();
      final ray = camera.screenPointToRay(point.toVector2(), size.toSize2D());
      if (!ray.direction.length2.isFinite || ray.direction.length2 < 1e-12) {
        return null;
      }
      ray.direction.normalize();
      return ray;
    }
    final eyeSize = Size(size.width / 2, size.height);
    final left = point.dx < eyeSize.width;
    var eyePoint = Offset(point.dx - (left ? 0 : eyeSize.width), point.dy);
    final lens = activeLensProfile;
    if (lens != null) {
      final sample = VrLensWarpMath.evaluate(
        screenUv: Offset(point.dx / size.width, point.dy / size.height),
        viewportSize: size,
        profile: lens,
        stereoImageInsetOverride: rig.stereoImageInset,
      );
      if (sample.apertureMask <= 0 || sample.greenBorderMask <= 0) return null;
      eyePoint = Offset(
        sample.greenEyeUv.dx * eyeSize.width,
        sample.greenEyeUv.dy * eyeSize.height,
      );
    }
    if (!_optics.contains(
      Offset(eyePoint.dx / eyeSize.width, eyePoint.dy / eyeSize.height),
      left: left,
    )) {
      return null;
    }
    final camera = rig.eyeCamera(left ? StereoEye.left : StereoEye.right);
    final ray = camera.screenPointToRay(
      eyePoint.toVector2(),
      eyeSize.toSize2D(),
    );
    if (!ray.direction.length2.isFinite || ray.direction.length2 < 1e-12) {
      return null;
    }
    ray.direction.normalize();
    return ray;
  }

  /// Resolve a physical screen tap against the rendered 3D world panel (both
  /// 1D mono and 2D/3D stereo viewports). Returns `true` when the panel face
  /// consumed the tap.
  bool tapViewport(Offset point, Size size, {bool mono = false}) {
    if (!isInteractiveOpen || _owner != null) return false;
    final ray = _viewportRay(point, size, mono: mono);
    if (ray == null) return false;
    final hit = hitTest(ray);
    if (hit == null || hit.handle) return false;
    _surface!.tap(hit.uv);
    return true;
  }

  /// Starts dragging the 3D panel's top grab rail (`world_panel_handle`) via
  /// direct screen touch so users in 1D/stereo can move the widget to another
  /// spot in the virtual world.
  bool startViewportHandleDrag(Offset point, Size size, {bool mono = false}) {
    if (!isInteractiveOpen || _owner != null) return false;
    final ray = _viewportRay(point, size, mono: mono);
    if (ray == null) return false;
    final hit = hitTest(ray);
    if (hit == null || !hit.handle) return false;
    _startGrab(3, hit, direct: false, anchor: hit.world);
    if (mono) {
      final forwardDepth = (hit.world - rig.eyeCenter).dot(rig.forward);
      _monoDragDepth = forwardDepth.isFinite
          ? forwardDepth.clamp(.55, 3.0)
          : _grabDistance.clamp(.55, 3.0);
    } else {
      _monoDragDepth = null;
    }
    return true;
  }

  void updateViewportHandleDrag(Offset point, Size size, {bool mono = false}) {
    if (!_grabbing || _owner != 3) return;
    final ray = _viewportRay(point, size, mono: mono);
    if (ray == null) return;
    if (mono && _monoDragDepth != null) {
      final denom = ray.direction.dot(rig.forward);
      if (denom > .25) {
        final t = (_monoDragDepth! / denom).clamp(.55, 3.2);
        _drag(ray.origin + ray.direction * t);
        return;
      }
    }
    _drag(ray.origin + ray.direction * _grabDistance);
  }

  void endViewportHandleDrag() {
    if (_owner == 3) _releaseGrab();
  }

  VrWorldPanelHit? _controllerHit(vm.Ray ray) {
    final uv = _stickUv;
    if (uv == null) return _visibleHit(ray);
    final target = _local.transformed3(
      vm.Vector3((uv.dx - .5) * _activeWidth, (.5 - uv.dy) * _activeHeight, 0),
    );
    final direction = target - rig.eyeCenter;
    if (direction.normalize() < .001) return null;
    return _visibleHit(vm.Ray.originDirection(rig.eyeCenter, direction));
  }

  void activateRay(vm.Ray ray, {bool pointing = true}) {
    if (!isOpen || _owner != null && _owner != 2) return;
    if (_grabbing) {
      if (!_gripHeld) {
        _releaseGrab();
        if (_stickUv != null) _mark(_controllerHit(ray));
      }
      return;
    }
    final hit = _controllerHit(ray);
    if (hit == null) return;
    _mark(hit);
    if (hit.handle) {
      _followingPointer = pointing && _stickUv == null;
      _startGrab(2, hit, direct: false, anchor: hit.world);
    } else {
      _surface!.tap(hit.uv);
    }
  }

  void controllerPointerLost() {
    if (_owner == 2 && _followingPointer) _releaseGrab();
  }

  /// A neutral stick parks its cursor. A controller disconnect must also
  /// release a latched A grab, without disturbing a hand holding the rail.
  void cancelController() {
    _sticks.reset();
    _stickUv = null;
    if (_owner == 2) _releaseGrab();
    if (_owner == null) _mark(null);
  }

  /// Keep the two stick channels independent. A phone sends both axes in
  /// one packet, whereas a gamepad reports only the stick that changed.
  void controllerNavigate(vm.Ray ray, VrInputEvent event) {
    if (!isOpen ||
        (_owner != null && _owner != 2) ||
        event.source == VrInputSource.cameraHand)
      return;
    if (event.data?['cancelGrab'] == true) {
      cancelController();
      return;
    }
    _sticks.handleEvent(event);
    final stick = event.data?['stick'];
    if (!_grabbing && stick != VrGamepadStick.right && stick != 'right') {
      navigate(ray, _sticks.moveY);
    }
  }

  /// Move a reticle over the actual panel when no laser is available. Once
  /// grabbed, right-stick X/Y move the window and left Y adjusts its depth.
  void tickDepth(vm.Ray ray, double dt, {bool pointing = true}) {
    if (!isOpen || !dt.isFinite || dt <= 0 || (_owner != null && _owner != 2))
      return;
    _sticks.update(dt);
    final step = dt.clamp(0.0, .1);
    double axis(double v) => v.abs() > .12 ? v : 0;
    final x = axis(_sticks.lookX), y = axis(_sticks.lookY);
    if (!_grabbing) {
      if (!isModal || pointing || (x == 0 && y == 0)) return;
      final uv = _stickUv ?? const Offset(.5, .5);
      _stickUv = Offset(
        (uv.dx + x * step * .8).clamp(.01, .99),
        (uv.dy - y * step * .8 * _activeWidth / _activeHeight).clamp(
          -handleHeight * .5 / _activeHeight,
          .99,
        ),
      );
      _mark(_controllerHit(ray));
      return;
    }
    if (_followingPointer && !pointing) {
      _releaseGrab();
      return;
    }
    final depth = _depthAxis != 0 ? _depthAxis : axis(_sticks.moveY);
    if (_followingPointer) {
      if (depth == 0) return;
      _grabDistance = (_grabDistance + depth * step * .8).clamp(.22, 4.0);
      _drag(ray.origin + ray.direction * _grabDistance);
    } else if (x != 0 || y != 0 || depth != 0) {
      final target = center!;
      final away = (target - rig.eyeCenter)..normalize();
      target
        ..addScaled(rig.screenRight, x * step * .55)
        ..addScaled(rig.up, y * step * .55)
        ..addScaled(away, depth * step * .8);
      _place(target);
    }
  }

  void remoteGrip(vm.Ray ray, bool down, {bool pointing = true}) {
    if (!down && _owner == 2 && _gripHeld) {
      _releaseGrab();
      if (_stickUv != null) _mark(_controllerHit(ray));
    } else if (down && _owner == null) {
      final hit = _controllerHit(ray);
      if (hit != null && hit.handle) {
        _gripHeld = true;
        _followingPointer = pointing && _stickUv == null;
        _startGrab(2, hit, direct: false, anchor: hit.world);
      }
    }
  }

  void remoteTrigger(vm.Ray ray, bool down, {bool pointing = true}) {
    final pressed = down && !_remoteTrigger;
    _remoteTrigger = down;
    if (pressed) activateRay(ray, pointing: pointing);
  }

  void remoteBack(bool down) {
    // Closing resets the latches. A press-only B must also close the next
    // surface, even when its release went to the underlying scene.
    final pressed = down && !_remoteBack;
    _remoteBack = down;
    if (pressed) close();
  }

  void navigate(vm.Ray ray, double vertical) {
    if (_owner == 2 && _grabbing) {
      _depthAxis = vertical.abs() > .2 ? vertical.clamp(-1.0, 1.0) : 0;
      return;
    }
    _depthAxis = 0;
    if (!vertical.isFinite || vertical.abs() <= .2) return;
    final hit = _controllerHit(ray);
    if (hit != null && !hit.handle) {
      _surface!.scroll(
        hit.uv,
        Offset(0, -math.min(1.0, vertical.abs()) * vertical.sign * 25.0),
      );
    }
  }
}

class _PanelHand {
  int? stamp;
  VrWorldPanelHit? hover;
  bool directPinch = false;
  bool armed = false, down = false, touching = false, touchReady = false;
  void reset() {
    stamp = null;
    hover = null;
    armed = false;
    down = false;
    touching = false;
    directPinch = false;
    touchReady = false;
  }
}
