import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:vector_math/vector_math.dart' as vm;
import 'package:vrlizate/vrlizate.dart'
    show
        ControllerHand,
        VrHandPosture,
        VrPinchFinger,
        VrSwimLocomotionUpdate,
        VrSwimPhase;
import 'package:vrlizate_avatar/vrlizate_avatar.dart'
    show VrAvatarAppearance, VrAvatarSpecies;
import 'package:vrlizate_mudras/vrlizate_mudras.dart'
    show VrMudraFrameState, VrMudraWalkMode;

import '../domain/services/vr_room_boundary_guardian.dart';
import '../domain/services/vr_spatial_surface_snap.dart';
import '../src/vr_spatial_tracking.dart';
import '../utils/constants/vr_scene_constants.dart';
import 'vr_hand_hold_visual_state.dart';
import 'vr_hand_widget_pinch_dispatcher.dart';

/// A 3D air-paint ribbon stroke anchored in head-local or room space,
/// projected stereoscopically over both the virtual scene and live camera
/// passthrough.
final class VrAirPaintStroke {
  VrAirPaintStroke({
    required this.color,
    List<vm.Vector3>? points,
  }) : points = points ?? <vm.Vector3>[];

  final Color color;
  final List<vm.Vector3> points;
}

/// Visual styling for volumetric avatar-personalized tracked hands.
///
/// Replaces thin wireframe skeletons with sculpted palms, sleeve cuffs,
/// individually articulated tapered fingers, and distinct fingertips derived
/// directly from the user's active [VrAvatarAppearance].
@immutable
class VrHandVisualStyle {
  const VrHandVisualStyle({
    required this.baseFill,
    required this.shadowFill,
    required this.highlightFill,
    required this.cuffColor,
    required this.accentColor,
    required this.nailTipColor,
    this.roboticJoints = false,
    this.translucentEnergy = false,
    this.opacity = 0.90,
  });

  /// Natural warm human hand default when no avatar profile is loaded yet.
  static const VrHandVisualStyle defaultHuman = VrHandVisualStyle(
    baseFill: Color(0xFFDFA984),
    shadowFill: Color(0xFF7B4D34),
    highlightFill: Color(0xFFF9D9BF),
    cuffColor: Color(0xFF3978C6),
    accentColor: Color(0xFF7EF0DD),
    nailTipColor: Color(0xFFFCE7D6),
  );

  static const List<Color> _humanSkinTones = <Color>[
    Color(0xFFF3CEB2),
    Color(0xFFE7B691),
    Color(0xFFD49D76),
    Color(0xFFBD8058),
    Color(0xFF965E3D),
    Color(0xFF6B412A),
  ];

  final Color baseFill;
  final Color shadowFill;
  final Color highlightFill;
  final Color cuffColor;
  final Color accentColor;
  final Color nailTipColor;
  final bool roboticJoints;
  final bool translucentEnergy;
  final double opacity;

  /// Builds a cohesive volumetric hand palette matching [appearance].
  factory VrHandVisualStyle.fromAvatar(VrAvatarAppearance? appearance) {
    if (appearance == null) return defaultHuman;
    final body = Color(appearance.bodyColorArgb);
    final accent = Color(appearance.accentColorArgb);
    switch (appearance.species) {
      case VrAvatarSpecies.human:
        final seed =
            (appearance.bodyColorArgb ^ (appearance.accentColorArgb >> 3)) &
            0x7FFFFFFF;
        final skin = _humanSkinTones[seed % _humanSkinTones.length];
        return VrHandVisualStyle(
          baseFill: skin,
          shadowFill: Color.lerp(skin, const Color(0xFF2B180F), 0.44)!,
          highlightFill: Color.lerp(skin, const Color(0xFFFFF4E8), 0.40)!,
          cuffColor: body,
          accentColor: accent,
          nailTipColor: Color.lerp(skin, const Color(0xFFFFF1E6), 0.52)!,
        );
      case VrAvatarSpecies.robot:
        final armor = Color.lerp(body, const Color(0xFFD4DEE8), 0.34)!;
        return VrHandVisualStyle(
          baseFill: armor,
          shadowFill: Color.lerp(body, const Color(0xFF0E1726), 0.62)!,
          highlightFill: Color.lerp(armor, Colors.white, 0.50)!,
          cuffColor: Color.lerp(body, const Color(0xFF162234), 0.42)!,
          accentColor: accent,
          nailTipColor: Color.lerp(accent, Colors.white, 0.45)!,
          roboticJoints: true,
          opacity: 0.93,
        );
      case VrAvatarSpecies.orb:
        final plasma = Color.lerp(body, accent, 0.42)!;
        return VrHandVisualStyle(
          baseFill: plasma,
          shadowFill: Color.lerp(body, const Color(0xFF091326), 0.55)!,
          highlightFill: Color.lerp(accent, Colors.white, 0.65)!,
          cuffColor: body,
          accentColor: accent,
          nailTipColor: Color.lerp(accent, Colors.white, 0.72)!,
          translucentEnergy: true,
          opacity: 0.78,
        );
      case VrAvatarSpecies.fox:
        final fur = Color.lerp(body, const Color(0xFFD87E45), 0.48)!;
        return VrHandVisualStyle(
          baseFill: fur,
          shadowFill: Color.lerp(fur, const Color(0xFF3A1C0E), 0.48)!,
          highlightFill: Color.lerp(fur, const Color(0xFFFFEFE0), 0.45)!,
          cuffColor: body,
          accentColor: accent,
          nailTipColor: const Color(0xFF2E2220),
        );
      case VrAvatarSpecies.axolotl:
        final pastel = Color.lerp(body, const Color(0xFFF4B6C9), 0.45)!;
        return VrHandVisualStyle(
          baseFill: pastel,
          shadowFill: Color.lerp(pastel, const Color(0xFF4A253A), 0.42)!,
          highlightFill: Color.lerp(pastel, Colors.white, 0.48)!,
          cuffColor: body,
          accentColor: accent,
          nailTipColor: Color.lerp(accent, Colors.white, 0.45)!,
        );
      case VrAvatarSpecies.sprout:
        final leaf = Color.lerp(body, const Color(0xFF56B870), 0.46)!;
        return VrHandVisualStyle(
          baseFill: leaf,
          shadowFill: Color.lerp(leaf, const Color(0xFF14351E), 0.50)!,
          highlightFill: Color.lerp(leaf, const Color(0xFFE7FBE0), 0.45)!,
          cuffColor: Color.lerp(body, const Color(0xFF5C4028), 0.45)!,
          accentColor: accent,
          nailTipColor: Color.lerp(accent, const Color(0xFFECFFD8), 0.50)!,
        );
    }
  }

  @override
  bool operator ==(Object other) =>
      other is VrHandVisualStyle &&
      other.baseFill == baseFill &&
      other.shadowFill == shadowFill &&
      other.highlightFill == highlightFill &&
      other.cuffColor == cuffColor &&
      other.accentColor == accentColor &&
      other.nailTipColor == nailTipColor &&
      other.roboticJoints == roboticJoints &&
      other.translucentEnergy == translucentEnergy &&
      other.opacity == opacity;

  @override
  int get hashCode => Object.hash(
    baseFill,
    shadowFill,
    highlightFill,
    cuffColor,
    accentColor,
    nailTipColor,
    roboticJoints,
    translucentEnergy,
    opacity,
  );
}

/// Stereoscopic & monoscopic Mixed-Reality overlay rendered **above** both
/// virtual scenes and live camera passthrough so the user sees:
/// 1. Their live tracked **Left & Right volumetric avatar-personalized hands**
///    (`VrTrackedHandsSnapshot` + [VrHandVisualStyle]) with sculpted palms,
///    wrist sleeves, 5 sharply distinguishable tapered fingers, and stereo
///    depth parallax (`±IPD/2`).
/// 2. **Universal Pinch Widget/Menu Selection**: when the user pinches with
///    their index finger over any Flutter UI widget, HUD button, toggle, or
///    menu option, [VrHandWidgetPinchDispatcher] converts it into a clean
///    Flutter click without double-firing on bare 3D background space.
/// 3. **Air Paint 3D ribbons** drawn in real space via hand pinch or `A`.
/// 4. **ARCore Room Boundary Guardian** soft translucent safety grid when
///    approaching a real wall or table.
/// 5. Optional **Floating Mixed-Reality Menu** right over the real-world camera
///    view.
class VrMixedRealityHandsAndPaintOverlay extends StatefulWidget {
  const VrMixedRealityHandsAndPaintOverlay({
    super.key,
    required this.stereoSplit,
    required this.trackedHands,
    this.handStyle,
    this.enableWidgetPinchSelection = true,
    this.onWidgetPinchTap,
    this.airPaintStrokes = const <VrAirPaintStroke>[],
    this.paintRevision = 0,
    this.airPaintActive = false,
    this.activePaintColor = const Color(0xFF00E5FF),
    this.grabbedObjectLabel,
    this.handHoldState,
    this.swimState,
    this.mudraState,
    this.boundaryState,
    this.depthGrid,
    this.ipdMeters = VrSceneConstants.defaultIpdMeters,
    this.passthroughMix = 0.0,
    this.visorFovBadge,
    this.dualCameraSummary,
    this.showFloatingMrBar = false,
    this.onToggleAirPaint,
    this.onCyclePaintColor,
    this.onClearPaint,
    this.onCyclePassthrough,
  });

  final bool stereoSplit;
  final VrTrackedHandsSnapshot? trackedHands;

  /// Avatar-personalized visual style for rendered hands. Defaults to
  /// [VrHandVisualStyle.defaultHuman].
  final VrHandVisualStyle? handStyle;

  /// When `true` (default), index-finger pinch over interactive Flutter
  /// widgets, HUD buttons, and menu items dispatches a real Flutter tap.
  final bool enableWidgetPinchSelection;

  /// Optional callback invoked with global coordinates whenever a hand pinch
  /// selects a Flutter widget or menu option.
  final ValueChanged<Offset>? onWidgetPinchTap;

  final List<VrAirPaintStroke> airPaintStrokes;

  /// Monotonically incremented whenever any stroke point, color, or clear
  /// changes so the underlying [CustomPainter] repaints immediately even when
  /// [airPaintStrokes] reuses the same list backing store.
  final int paintRevision;
  final bool airPaintActive;
  final Color activePaintColor;
  final String? grabbedObjectLabel;
  final VrHandHoldVisualState? handHoldState;
  final VrSwimLocomotionUpdate? swimState;
  final VrMudraFrameState? mudraState;
  final VrRoomBoundaryState? boundaryState;
  final VrRoomDepthGrid? depthGrid;
  final double ipdMeters;
  final double passthroughMix;
  final String? visorFovBadge;
  final String? dualCameraSummary;
  final bool showFloatingMrBar;
  final VoidCallback? onToggleAirPaint;
  final VoidCallback? onCyclePaintColor;
  final VoidCallback? onClearPaint;
  final VoidCallback? onCyclePassthrough;

  /// Shared perspective projection from head-relative meters to an eye canvas.
  static Offset? projectHeadRelativeToEye(
    vm.Vector3 headRel,
    Size size, {
    double eyeOffsetMeters = 0.0,
  }) {
    final depth = -headRel.z;
    if (!depth.isFinite || depth < 0.12 || depth > 4.5) return null;
    // Perspective projection assuming ~76° effective display HFOV.
    final focal = size.width * 0.68;
    final x =
        size.width * 0.5 + ((headRel.x - eyeOffsetMeters) / depth) * focal;
    final y = size.height * 0.5 - (headRel.y / depth) * focal;
    if (!x.isFinite || !y.isFinite) return null;
    return Offset(x, y);
  }

  @override
  State<VrMixedRealityHandsAndPaintOverlay> createState() =>
      _VrMixedRealityHandsAndPaintOverlayState();
}

class _VrMixedRealityHandsAndPaintOverlayState
    extends State<VrMixedRealityHandsAndPaintOverlay> {
  final GlobalKey _monoOverlayKey = GlobalKey();
  final GlobalKey _leftEyeKey = GlobalKey();
  final GlobalKey _stereoRowKey = GlobalKey();

  final VrHandWidgetPinchDispatcher _leftPinchDispatcher =
      VrHandWidgetPinchDispatcher(pointerDeviceId: 0x56520041);
  final VrHandWidgetPinchDispatcher _rightPinchDispatcher =
      VrHandWidgetPinchDispatcher(pointerDeviceId: 0x56520042);

  bool _pinchEvalScheduled = false;
  bool _leftHoveringWidget = false;
  bool _rightHoveringWidget = false;
  DateTime? _lastWidgetPinchTapAt;

  @override
  void initState() {
    super.initState();
    _schedulePinchEvaluation();
  }

  @override
  void didUpdateWidget(covariant VrMixedRealityHandsAndPaintOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.trackedHands != widget.trackedHands ||
        oldWidget.enableWidgetPinchSelection !=
            widget.enableWidgetPinchSelection ||
        oldWidget.airPaintActive != widget.airPaintActive ||
        oldWidget.grabbedObjectLabel != widget.grabbedObjectLabel) {
      _schedulePinchEvaluation();
    }
  }

  void _schedulePinchEvaluation() {
    if (_pinchEvalScheduled) return;
    if (!widget.enableWidgetPinchSelection) {
      _leftPinchDispatcher.reset();
      _rightPinchDispatcher.reset();
      return;
    }
    final hands = widget.trackedHands;
    if (hands == null || !hands.hasTrackedHand) {
      _leftPinchDispatcher.reset();
      _rightPinchDispatcher.reset();
      if (_leftHoveringWidget || _rightHoveringWidget) {
        _leftHoveringWidget = false;
        _rightHoveringWidget = false;
      }
      return;
    }
    _pinchEvalScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _pinchEvalScheduled = false;
      if (!mounted) return;
      _evaluateHandWidgetPinch();
    });
  }

  Offset? _resolveGlobalPinchTip(VrTrackedHandSample hand) {
    final tipRel = hand.pinchTipHeadRelativeMeters;
    if (!widget.stereoSplit) {
      final box =
          _monoOverlayKey.currentContext?.findRenderObject() as RenderBox?;
      if (box == null || !box.hasSize || box.size.isEmpty) return null;
      final local = VrMixedRealityHandsAndPaintOverlay.projectHeadRelativeToEye(
        tipRel,
        box.size,
      );
      return local == null ? null : box.localToGlobal(local);
    }

    // In stereo split, check left-eye overlay hit first; if no widget sits in
    // the left half, also support centered full-screen modals/menus via mono
    // projection across the whole stereo row.
    final leftBox =
        _leftEyeKey.currentContext?.findRenderObject() as RenderBox?;
    if (leftBox != null && leftBox.hasSize && !leftBox.size.isEmpty) {
      final leftLocal =
          VrMixedRealityHandsAndPaintOverlay.projectHeadRelativeToEye(
            tipRel,
            leftBox.size,
            eyeOffsetMeters: -widget.ipdMeters * 0.5,
          );
      if (leftLocal != null) {
        final leftGlobal = leftBox.localToGlobal(leftLocal);
        if (_rightPinchDispatcher.hasInteractiveWidgetAt(leftGlobal)) {
          return leftGlobal;
        }
      }
    }
    final rowBox =
        _stereoRowKey.currentContext?.findRenderObject() as RenderBox?;
    if (rowBox != null && rowBox.hasSize && !rowBox.size.isEmpty) {
      final monoLocal =
          VrMixedRealityHandsAndPaintOverlay.projectHeadRelativeToEye(
            tipRel,
            rowBox.size,
          );
      return monoLocal == null ? null : rowBox.localToGlobal(monoLocal);
    }
    return null;
  }

  void _evaluateHandWidgetPinch() {
    if (!widget.enableWidgetPinchSelection) return;
    final hands = widget.trackedHands;
    if (hands == null || !hands.hasTrackedHand) return;

    final suppressed =
        widget.airPaintActive || widget.grabbedObjectLabel != null;

    var nextLeftHover = false;
    var nextRightHover = false;
    var tappedAny = false;

    final left = hands.left;
    if (left != null && left.isTracked) {
      final globalTip = _resolveGlobalPinchTip(left);
      if (globalTip != null && !suppressed) {
        nextLeftHover = _leftPinchDispatcher.hasInteractiveWidgetAt(globalTip);
      }
      if (_leftPinchDispatcher.updatePinch(
        isPinching: left.isIndexPinching,
        globalPosition: globalTip,
        suppressed: suppressed,
      )) {
        tappedAny = true;
        _lastWidgetPinchTapAt = DateTime.now();
        if (globalTip != null) widget.onWidgetPinchTap?.call(globalTip);
      }
    } else {
      _leftPinchDispatcher.reset();
    }

    final right = hands.right;
    if (right != null && right.isTracked) {
      final globalTip = _resolveGlobalPinchTip(right);
      if (globalTip != null && !suppressed) {
        nextRightHover = _rightPinchDispatcher.hasInteractiveWidgetAt(
          globalTip,
        );
      }
      if (_rightPinchDispatcher.updatePinch(
        isPinching: right.isIndexPinching,
        globalPosition: globalTip,
        suppressed: suppressed,
      )) {
        tappedAny = true;
        _lastWidgetPinchTapAt = DateTime.now();
        if (globalTip != null) widget.onWidgetPinchTap?.call(globalTip);
      }
    } else {
      _rightPinchDispatcher.reset();
    }

    if (tappedAny ||
        nextLeftHover != _leftHoveringWidget ||
        nextRightHover != _rightHoveringWidget) {
      setState(() {
        _leftHoveringWidget = nextLeftHover;
        _rightHoveringWidget = nextRightHover;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final hasHands =
        widget.trackedHands != null && widget.trackedHands!.hasTrackedHand;
    final hasStrokes = widget.airPaintStrokes.any((s) => s.points.isNotEmpty);
    final hasBoundary = widget.boundaryState?.hasWarning ?? false;
    final showAny =
        hasHands ||
        hasStrokes ||
        hasBoundary ||
        widget.airPaintActive ||
        widget.showFloatingMrBar;
    if (!showAny) return const SizedBox.shrink();

    final baseHandStyle =
        widget.handStyle ?? VrHandVisualStyle.defaultHuman;
    // In live AR camera passthrough (passthroughMix >= 0.35), transition the
    // virtual hand overlay into a translucent AR rim/contour silhouette so the
    // user's real physical hands remain natural while keeping pinch/mudra cues.
    final arBlend = ((widget.passthroughMix - 0.35) / 0.45).clamp(0.0, 1.0);
    final effectiveHandStyle = arBlend > 0.01
        ? VrHandVisualStyle(
            baseFill: baseHandStyle.baseFill,
            shadowFill: baseHandStyle.shadowFill,
            highlightFill: baseHandStyle.highlightFill,
            cuffColor: baseHandStyle.cuffColor,
            accentColor: baseHandStyle.accentColor,
            nailTipColor: baseHandStyle.nailTipColor,
            roboticJoints: baseHandStyle.roboticJoints,
            translucentEnergy: true,
            opacity:
                baseHandStyle.opacity * (1.0 - arBlend) + 0.22 * arBlend,
          )
        : baseHandStyle;
    final recentTapActive =
        _lastWidgetPinchTapAt != null &&
        DateTime.now().difference(_lastWidgetPinchTapAt!) <
            const Duration(milliseconds: 280);

    Widget buildEye(
      double eyeOffsetMeters, {
      required bool interactive,
      Key? eyeKey,
    }) {
      return Stack(
        key: eyeKey,
        fit: StackFit.expand,
        children: [
          IgnorePointer(
            child: CustomPaint(
              painter: _VrMixedRealityHandsPainter(
                trackedHands: widget.trackedHands,
                handStyle: effectiveHandStyle,
                strokes: widget.airPaintStrokes,
                paintRevision: widget.paintRevision,
                boundaryState: widget.boundaryState,
                depthGrid: widget.depthGrid,
                eyeOffsetMeters: eyeOffsetMeters,
                activePaintColor: widget.activePaintColor,
                airPaintActive: widget.airPaintActive,
                grabbedObjectLabel:
                    widget.grabbedObjectLabel ??
                    vrActiveGrabbedObjectLabel.value,
                handHoldState: widget.handHoldState ?? vrActiveHandHoldHud.value,
                swimState: widget.swimState ?? vrActiveSwimState.value,
                mudraState: widget.mudraState ?? vrActiveMudraState.value,
                dualCameraSummary: widget.dualCameraSummary,
                leftHoveringWidget: _leftHoveringWidget,
                rightHoveringWidget: _rightHoveringWidget,
                widgetTapFlash: recentTapActive,
              ),
            ),
          ),
          if (widget.showFloatingMrBar)
            Positioned(
              left: 8,
              right: 8,
              bottom: widget.stereoSplit ? 14 : 64,
              child: Center(
                child: IgnorePointer(
                  ignoring: !interactive,
                  child: _buildFloatingMrMenuBar(),
                ),
              ),
            ),
        ],
      );
    }

    if (widget.stereoSplit) {
      return Row(
        key: _stereoRowKey,
        children: [
          Expanded(
            key: const ValueKey('vr_mr_hands_paint_stereo'),
            child: buildEye(
              -widget.ipdMeters * 0.5,
              interactive: false,
              eyeKey: _leftEyeKey,
            ),
          ),
          Expanded(
            child: buildEye(widget.ipdMeters * 0.5, interactive: false),
          ),
        ],
      );
    }

    return KeyedSubtree(
      key: const ValueKey('vr_mr_hands_paint_mono'),
      child: buildEye(0.0, interactive: true, eyeKey: _monoOverlayKey),
    );
  }

  Widget _buildFloatingMrMenuBar() {
    final pct = (widget.passthroughMix * 100).round();
    final sourceText = widget.trackedHands?.sourceLabel;
    return Container(
      key: const ValueKey('vr_mr_floating_menu_bar'),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: const Color(0xCC071122),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color:
              (widget.airPaintActive
                      ? widget.activePaintColor
                      : const Color(0xFF00E5FF))
                  .withValues(alpha: 0.65),
          width: 1.1,
        ),
      ),
      child: DefaultTextStyle(
        style: const TextStyle(
          color: Colors.white,
          fontSize: 9.5,
          fontWeight: FontWeight.w700,
          decoration: TextDecoration.none,
        ),
        child: Wrap(
          spacing: 6,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          alignment: WrapAlignment.center,
          children: [
            _pillButton(
              key: const ValueKey('vr_mr_toggle_air_paint'),
              icon: Icons.brush_rounded,
              label: widget.airPaintActive ? 'Air Paint ON' : 'Air Paint',
              accent: widget.airPaintActive
                  ? widget.activePaintColor
                  : Colors.white70,
              highlighted: widget.airPaintActive,
              onTap: widget.onToggleAirPaint,
            ),
            if (widget.airPaintActive) ...[
              _pillButton(
                key: const ValueKey('vr_mr_cycle_paint_color'),
                icon: Icons.palette_rounded,
                label: 'Color',
                accent: widget.activePaintColor,
                highlighted: true,
                onTap: widget.onCyclePaintColor,
              ),
              _pillButton(
                key: const ValueKey('vr_mr_clear_paint'),
                icon: Icons.delete_outline_rounded,
                label: 'Limpiar',
                accent: const Color(0xFFF87171),
                highlighted: false,
                onTap: widget.onClearPaint,
              ),
            ],
            _pillButton(
              key: const ValueKey('vr_mr_cycle_passthrough'),
              icon: Icons.visibility_rounded,
              label: 'Real $pct%',
              accent: const Color(0xFF38BDF8),
              highlighted: widget.passthroughMix > 0.05,
              onTap: widget.onCyclePassthrough,
            ),
            if (widget.visorFovBadge != null &&
                widget.visorFovBadge!.isNotEmpty)
              Text(
                widget.visorFovBadge!,
                style: const TextStyle(
                  color: Color(0xFF7DD3FC),
                  fontSize: 8.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
            if (sourceText != null && sourceText.isNotEmpty)
              Text(
                '· $sourceText',
                style: const TextStyle(
                  color: Color(0xFF34D399),
                  fontSize: 8.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
            if (widget.dualCameraSummary != null &&
                widget.dualCameraSummary!.isNotEmpty)
              Text(
                '· ${widget.dualCameraSummary}',
                style: const TextStyle(
                  color: Color(0xFFFDE68A),
                  fontSize: 8.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _pillButton({
    required Key key,
    required IconData icon,
    required String label,
    required Color accent,
    required bool highlighted,
    VoidCallback? onTap,
  }) {
    return GestureDetector(
      key: key,
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          color: highlighted
              ? accent.withValues(alpha: 0.24)
              : const Color(0x5512203A),
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: highlighted ? accent.withValues(alpha: 0.9) : Colors.white24,
            width: 1.0,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 12, color: accent),
            const SizedBox(width: 4),
            Text(label, style: TextStyle(color: accent, fontSize: 9.2)),
          ],
        ),
      ),
    );
  }
}

class _VrMixedRealityHandsPainter extends CustomPainter {
  const _VrMixedRealityHandsPainter({
    required this.trackedHands,
    required this.handStyle,
    required this.strokes,
    required this.paintRevision,
    required this.boundaryState,
    required this.depthGrid,
    required this.eyeOffsetMeters,
    required this.activePaintColor,
    required this.airPaintActive,
    required this.grabbedObjectLabel,
    required this.handHoldState,
    required this.swimState,
    required this.mudraState,
    required this.dualCameraSummary,
    required this.leftHoveringWidget,
    required this.rightHoveringWidget,
    required this.widgetTapFlash,
  });

  final VrTrackedHandsSnapshot? trackedHands;
  final VrHandVisualStyle handStyle;
  final List<VrAirPaintStroke> strokes;
  final int paintRevision;
  final VrRoomBoundaryState? boundaryState;
  final VrRoomDepthGrid? depthGrid;
  final double eyeOffsetMeters;
  final Color activePaintColor;
  final bool airPaintActive;
  final String? grabbedObjectLabel;
  final VrHandHoldVisualState handHoldState;
  final VrSwimLocomotionUpdate swimState;
  final VrMudraFrameState mudraState;
  final String? dualCameraSummary;
  final bool leftHoveringWidget;
  final bool rightHoveringWidget;
  final bool widgetTapFlash;

  static const List<List<int>> _fingerChains = <List<int>>[
    [1, 2, 3, 4], // Thumb
    [5, 6, 7, 8], // Index
    [9, 10, 11, 12], // Middle
    [13, 14, 15, 16], // Ring
    [17, 18, 19, 20], // Pinky
  ];

  // Anatomically distinct base widths per finger so every digit stands out.
  static const List<double> _fingerBaseWidthFactor = <double>[
    1.18, // Thumb
    0.96, // Index
    1.02, // Middle
    0.92, // Ring
    0.78, // Pinky
  ];

  // Draw outer fingers first and index/thumb on top for natural depth overlap.
  static const List<int> _fingerDrawOrder = <int>[4, 3, 2, 1, 0];

  Offset? _project(vm.Vector3 headRel, Size size) =>
      VrMixedRealityHandsAndPaintOverlay.projectHeadRelativeToEye(
        headRel,
        size,
        eyeOffsetMeters: eyeOffsetMeters,
      );

  @override
  void paint(Canvas canvas, Size size) {
    // 1. Room Boundary Guardian translucent warning grid.
    final boundary = boundaryState;
    if (boundary != null && boundary.hasWarning) {
      final alpha = boundary.warningOpacity;
      final gridColor = boundary.isCritical
          ? const Color(0xFFF43F5E)
          : const Color(0xFF38BDF8);
      final paint = Paint()
        ..color = gridColor.withValues(alpha: alpha * 0.48)
        ..strokeWidth = boundary.isCritical ? 1.8 : 1.1
        ..style = PaintingStyle.stroke;
      const step = 36.0;
      for (var x = step * 0.5; x < size.width; x += step) {
        canvas.drawLine(Offset(x, 0), Offset(x, size.height), paint);
      }
      for (var y = step * 0.5; y < size.height; y += step) {
        canvas.drawLine(Offset(0, y), Offset(size.width, y), paint);
      }
      final borderPaint = Paint()
        ..color = gridColor.withValues(alpha: alpha * 0.72)
        ..strokeWidth = 3.0
        ..style = PaintingStyle.stroke;
      canvas.drawRect(
        Rect.fromLTWH(2, 2, size.width - 4, size.height - 4),
        borderPaint,
      );
    }

    // 2. Pre-project active tracked hands into 2D AR occlusion silhouettes so
    //    virtual 3D Air Paint ribbons occlude cleanly behind real physical hands
    //    (using ARCore-fused palmDepthMeters) as well as behind room furniture.
    final hands = trackedHands;
    final handOccluders = <VrProjectedHandOccluder>[];
    if (hands != null && hands.hasTrackedHand) {
      void addOccluder(VrTrackedHandSample? sample, {required bool isRight}) {
        if (sample == null || !sample.isTracked) return;
        final palm = _project(sample.headRelativeMeters, size);
        if (palm == null) return;
        final depth = sample.palmDepthMeters.clamp(0.20, 1.80);
        final palmRadius = (24.0 / depth).clamp(16.0, 44.0);
        final pts21 = _resolveLandmarks21(
          sample,
          palm,
          palmRadius,
          isRight: isRight,
        );
        handOccluders.add(
          VrProjectedHandOccluder(
            joints21: pts21
                .map((o) => vm.Vector2(o.dx, o.dy))
                .toList(growable: false),
            palmDepthMeters: depth,
          ),
        );
      }

      addOccluder(hands.left, isRight: false);
      addOccluder(hands.right, isRight: true);
    }

    // 2b. Stereoscopic Air Paint 3D ribbons (supports 1-pt tap dots, smooth
    //     curves, ARCore room Depth occlusion & real AR hand occlusion).
    final grid = depthGrid;
    bool isVirtualOccluded(Offset screenPt, double virtualDistMeters) {
      if (grid != null &&
          size.width > 1 &&
          size.height > 1 &&
          grid.isVirtualPointOccluded(
            u: screenPt.dx / size.width,
            v: screenPt.dy / size.height,
            virtualDistanceMeters: virtualDistMeters,
          )) {
        return true;
      }
      if (handOccluders.isNotEmpty &&
          VrArHandOcclusionMask.isPointOccludedByHands(
            px: screenPt.dx,
            py: screenPt.dy,
            virtualDistanceMeters: virtualDistMeters,
            hands: handOccluders,
          )) {
        return true;
      }
      return false;
    }

    for (final stroke in strokes) {
      if (stroke.points.isEmpty) continue;
      if (stroke.points.length == 1) {
        final pt = stroke.points.first;
        final p = _project(pt, size);
        if (p == null) continue;
        final occluded = isVirtualOccluded(p, -pt.z);
        final alphaScale = occluded ? 0.14 : 1.0;
        canvas.drawCircle(
          p,
          7.5,
          Paint()
            ..color = stroke.color.withValues(alpha: 0.36 * alphaScale)
            ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4.5),
        );
        canvas.drawCircle(
          p,
          3.6,
          Paint()..color = stroke.color.withValues(alpha: alphaScale),
        );
        continue;
      }
      final projected = <Offset>[];
      var occludedCount = 0;
      for (final pt in stroke.points) {
        final p2 = _project(pt, size);
        if (p2 != null) {
          projected.add(p2);
          if (isVirtualOccluded(p2, -pt.z)) {
            occludedCount++;
          }
        }
      }
      if (projected.isEmpty) continue;
      final occludedRatio = occludedCount / projected.length;
      final strokeVisibility = (1.0 - occludedRatio * 0.78).clamp(0.18, 1.0);
      if (projected.length == 1) {
        canvas.drawCircle(
          projected.first,
          3.6,
          Paint()..color = stroke.color.withValues(alpha: strokeVisibility),
        );
        continue;
      }
      final path = Path()..moveTo(projected.first.dx, projected.first.dy);
      for (var i = 1; i < projected.length - 1; i++) {
        final cur = projected[i];
        final next = projected[i + 1];
        final mid = Offset((cur.dx + next.dx) * 0.5, (cur.dy + next.dy) * 0.5);
        path.quadraticBezierTo(cur.dx, cur.dy, mid.dx, mid.dy);
      }
      path.lineTo(projected.last.dx, projected.last.dy);
      canvas.drawPath(
        path,
        Paint()
          ..color = stroke.color.withValues(alpha: 0.34 * strokeVisibility)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 10.5
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4.5),
      );
      canvas.drawPath(
        path,
        Paint()
          ..color = stroke.color.withValues(alpha: 0.98 * strokeVisibility)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3.8
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round,
      );
    }

    // 3. Stereoscopic Left & Right volumetric avatar-personalized 3D hands.
    if (hands != null && hands.hasTrackedHand) {
      if (hands.left != null && hands.left!.isTracked) {
        _paintVolumetricHand(
          canvas,
          size,
          hands.left!,
          isRight: false,
          hoveringWidget: leftHoveringWidget,
        );
      }
      if (hands.right != null && hands.right!.isTracked) {
        _paintVolumetricHand(
          canvas,
          size,
          hands.right!,
          isRight: true,
          hoveringWidget: rightHoveringWidget,
        );
      }
    }

    // 4. Two-hand depth breaststroke ("Nado Espacial 3D") aquatic wake HUD.
    if (swimState.isActive) {
      _paintSwimFeedback(canvas, size, hands);
    }

    // 4b. Combinatorial eMudra HUD: Dhyana stacked-hand gate ring, discrete
    //     eMudra hold ring, Padacara Finger-Walk speed/compass bar & status pill.
    if (hands != null && hands.hasTrackedHand) {
      _paintMudraFeedback(canvas, size, hands);
    }

    // 5. Subtle dual-camera fusion pill whenever Joystick 2D is actively
    //    contributing hand/gesture calculations alongside the Visor.
    final summary = dualCameraSummary;
    if (summary != null &&
        summary.isNotEmpty &&
        summary.contains('Joystick') &&
        hands != null &&
        hands.hasTrackedHand) {
      _paintDualCameraMicroBadge(canvas, size, summary);
    }
  }

  void _paintSwimFeedback(
    Canvas canvas,
    Size size,
    VrTrackedHandsSnapshot? hands,
  ) {
    final isPullingOrGliding =
        swimState.phase == VrSwimPhase.pulling ||
        swimState.phase == VrSwimPhase.gliding;
    final accent = isPullingOrGliding
        ? const Color(0xFF00E5FF)
        : const Color(0xFF38BDF8);
    Offset anchor = Offset(size.width * 0.5, size.height * 0.68);
    if (hands?.left != null &&
        hands?.right != null &&
        hands!.left!.isTracked &&
        hands.right!.isTracked) {
      final lp = _project(hands.left!.headRelativeMeters, size);
      final rp = _project(hands.right!.headRelativeMeters, size);
      if (lp != null && rp != null) {
        anchor = Offset((lp.dx + rp.dx) * 0.5, (lp.dy + rp.dy) * 0.5);
        // Glowing aquatic wake arc connecting both swimming hands.
        final wavePaint = Paint()
          ..color = accent.withValues(alpha: isPullingOrGliding ? 0.58 : 0.34)
          ..style = PaintingStyle.stroke
          ..strokeWidth = isPullingOrGliding ? 3.2 : 1.8
          ..strokeCap = StrokeCap.round;
        final ctrl = Offset(
          anchor.dx,
          anchor.dy + (isPullingOrGliding ? 28.0 : 12.0),
        );
        final arc = Path()
          ..moveTo(lp.dx, lp.dy)
          ..quadraticBezierTo(ctrl.dx, ctrl.dy, rp.dx, rp.dy);
        canvas.drawPath(arc, wavePaint);
      }
    }

    if (isPullingOrGliding) {
      final baseR = 24.0 + swimState.strokeProgress * 34.0;
      for (var i = 0; i < 2; i++) {
        final r = baseR + i * 16.0;
        final a = ((1.0 - i * 0.45) * 0.36 * swimState.forwardThrottle.clamp(0.25, 1.0));
        canvas.drawCircle(
          anchor,
          r,
          Paint()
            ..color = accent.withValues(alpha: a)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2.0,
        );
      }
    }

    final text = swimState.statusLabelEs;
    if (text.isEmpty) return;
    final tp = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          color: Colors.white,
          fontSize: 10.5,
          fontWeight: FontWeight.w800,
          shadows: const [Shadow(color: Colors.black87, blurRadius: 4)],
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    final pillRect = Rect.fromCenter(
      center: Offset(
        size.width * 0.5,
        (anchor.dy - 36.0).clamp(28.0, size.height - 34.0),
      ),
      width: tp.width + 20.0,
      height: tp.height + 10.0,
    );
    final rr = RRect.fromRectAndRadius(pillRect, const Radius.circular(14));
    canvas.drawRRect(rr, Paint()..color = const Color(0xCC061626));
    canvas.drawRRect(
      rr,
      Paint()
        ..color = accent.withValues(alpha: 0.82)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.4,
    );
    tp.paint(
      canvas,
      Offset(
        pillRect.center.dx - tp.width * 0.5,
        pillRect.center.dy - tp.height * 0.5,
      ),
    );
  }

  void _paintMudraFeedback(
    Canvas canvas,
    Size size,
    VrTrackedHandsSnapshot hands,
  ) {
    final gate = mudraState.gate;
    final walk = mudraState.walk;

    // A. Dhyana Stacked-Hands activation / deactivation golden charging ring.
    if (gate.holdProgress > 0.03) {
      Offset center = Offset(size.width * 0.5, size.height * 0.50);
      if (hands.left?.isTracked == true && hands.right?.isTracked == true) {
        final lp = _project(hands.left!.headRelativeMeters, size);
        final rp = _project(hands.right!.headRelativeMeters, size);
        if (lp != null && rp != null) {
          center = Offset((lp.dx + rp.dx) * 0.5, (lp.dy + rp.dy) * 0.5);
        }
      }
      _paintRadialHudRing(
        canvas,
        center: center,
        radius: 34.0,
        progress: gate.holdProgress,
        color: const Color(0xFFFBBF24),
        label: gate.armed
            ? '🙌 Pausando eMudras…'
            : '🙌 Activando eMudras…',
      );
    }

    // B. Discrete eMudra hold charging ring (Confirm, Passthrough, Recenter, Jump, Menu, Back).
    final charging = mudraState.chargingRule;
    if (charging != null && mudraState.chargingProgress > 0.05) {
      final anchorHand = hands.right?.isTracked == true
          ? hands.right!
          : (hands.left?.isTracked == true ? hands.left! : null);
      final center = anchorHand != null
          ? (_project(anchorHand.headRelativeMeters, size) ??
                Offset(size.width * 0.5, size.height * 0.48))
          : Offset(size.width * 0.5, size.height * 0.48);
      _paintRadialHudRing(
        canvas,
        center: center,
        radius: 30.0,
        progress: mudraState.chargingProgress,
        color: const Color(0xFF34D399),
        label: '${charging.emoji} ${charging.shortLabelEs}',
      );
    }

    // C. Padacara Finger-Walk / Prana Compass Cruise speed & direction pill.
    if (mudraState.isArmed && (walk.isMoving || walk.stanceReady)) {
      final pct = (walk.intensity * 100).round();
      final text = walk.isMoving
          ? (walk.mode == VrMudraWalkMode.fistCompassCruise
                ? '✊🧭 Crucero Brújula · $pct%'
                : '✌️🚶 Caminata de Dedos · $pct%${walk.hasCompassSteering ? ' · 🧭' : ''}')
          : '✌️ Mueve índice y medio para caminar';
      final accent = walk.isMoving
          ? const Color(0xFF34D399)
          : const Color(0xFF38BDF8);
      final tp = TextPainter(
        text: TextSpan(
          text: text,
          style: TextStyle(
            color: Colors.white.withValues(alpha: 0.96),
            fontSize: 10.2,
            fontWeight: FontWeight.w800,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout(maxWidth: size.width * 0.86);

      final pillWidth = math.max(tp.width + 26.0, walk.isMoving ? 156.0 : 120.0);
      final pillHeight = walk.isMoving ? tp.height + 16.0 : tp.height + 10.0;
      final pillRect = Rect.fromCenter(
        center: Offset(size.width * 0.5, size.height * 0.78),
        width: pillWidth,
        height: pillHeight,
      );
      final rr = RRect.fromRectAndRadius(pillRect, const Radius.circular(14));
      canvas.drawRRect(rr, Paint()..color = const Color(0xD4061524));
      canvas.drawRRect(
        rr,
        Paint()
          ..color = accent.withValues(alpha: 0.82)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.4,
      );
      tp.paint(
        canvas,
        Offset(
          pillRect.center.dx - tp.width * 0.5,
          pillRect.top + 4.5,
        ),
      );

      if (walk.isMoving) {
        final barWidth = pillWidth - 22.0;
        final barRect = Rect.fromLTWH(
          pillRect.left + 11.0,
          pillRect.bottom - 7.5,
          barWidth,
          3.8,
        );
        canvas.drawRRect(
          RRect.fromRectAndRadius(barRect, const Radius.circular(2)),
          Paint()..color = Colors.white12,
        );
        final fillW = barWidth * (walk.intensity / 1.15).clamp(0.0, 1.0);
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(barRect.left, barRect.top, fillW, barRect.height),
            const Radius.circular(2),
          ),
          Paint()..color = accent,
        );

        // Directional compass vector arrow above the pill when compass active.
        if (walk.hasCompassSteering) {
          final compassCenter = Offset(pillRect.center.dx, pillRect.top - 16.0);
          final dirX = math.sin(walk.compassAngleRadians);
          final dirY = -math.cos(walk.compassAngleRadians);
          final tip = compassCenter + Offset(dirX * 12.0, dirY * 12.0);
          canvas.drawCircle(
            compassCenter,
            11.0,
            Paint()..color = const Color(0xBB061524),
          );
          canvas.drawCircle(
            compassCenter,
            11.0,
            Paint()
              ..color = accent.withValues(alpha: 0.75)
              ..style = PaintingStyle.stroke
              ..strokeWidth = 1.2,
          );
          canvas.drawLine(
            compassCenter - Offset(dirX * 4.0, dirY * 4.0),
            tip,
            Paint()
              ..color = accent
              ..strokeWidth = 2.4
              ..strokeCap = StrokeCap.round,
          );
          canvas.drawCircle(tip, 2.5, Paint()..color = Colors.white);
        }
      }
    }

    // C2. Chakra-Turn Golden Astrolabe Halo ("Girar el Mundo" bimanual Look).
    final worldTurn = mudraState.worldTurn;
    if (mudraState.isArmed && worldTurn.active) {
      final anchorPt = Offset(
        worldTurn.anchorNormX.clamp(0.10, 0.90) * size.width,
        worldTurn.anchorNormY.clamp(0.14, 0.86) * size.height,
      );
      final currentPt = Offset(
        worldTurn.currentNormX.clamp(0.06, 0.94) * size.width,
        worldTurn.currentNormY.clamp(0.08, 0.92) * size.height,
      );
      const gold = Color(0xFFFBBF24);
      canvas.drawCircle(
        anchorPt,
        24.0,
        Paint()
          ..color = gold.withValues(alpha: 0.16)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 6.0),
      );
      canvas.drawCircle(
        anchorPt,
        22.0,
        Paint()
          ..color = gold.withValues(alpha: 0.78)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.6,
      );
      canvas.drawLine(
        anchorPt,
        currentPt,
        Paint()
          ..color = gold.withValues(alpha: 0.92)
          ..strokeWidth = 2.6
          ..strokeCap = StrokeCap.round,
      );
      canvas.drawCircle(currentPt, 5.5, Paint()..color = gold);
      final deg = (worldTurn.cumulativeYawRadians * 180.0 / math.pi).round();
      _paintMicroPill(
        canvas,
        center: Offset(size.width * 0.5, size.height * 0.78),
        maxWidth: size.width * 0.86,
        text: worldTurn.isTurning
            ? '🌀 Chakra-Turn · Girando Mundo ($deg°)'
            : '👌🌀 Mueve la otra mano para girar el mundo',
        borderColor: gold,
        textColor: const Color(0xFFFEF3C7),
      );
    }

    // D. Compact top status micro-pill: live 5-finger signature when armed, or
    //    unobtrusive stacked-hands arming hint when both hands are visible.
    final hasDualSummary =
        dualCameraSummary != null &&
        dualCameraSummary!.isNotEmpty &&
        dualCameraSummary!.contains('Joystick');
    final topY = hasDualSummary ? 44.0 : 22.0;

    if (mudraState.isArmed) {
      final topoTag = mudraState.topology.isMultiView
          ? '${mudraState.topology.shortTag} · '
          : '';
      final pillText = '🪷 ${topoTag}eMudras ON';
      _paintMicroPill(
        canvas,
        center: Offset(size.width * 0.5, topY),
        maxWidth: size.width * 0.72,
        text: pillText,
        borderColor: mudraState.topology.isMultiView
            ? const Color(0xFF00E5FF)
            : const Color(0xFF34D399),
        textColor: const Color(0xFFD1FAE5),
      );
    } else if (!swimState.isActive &&
        gate.holdProgress <= 0.03 &&
        hands.left?.isTracked == true &&
        hands.right?.isTracked == true) {
      _paintMicroPill(
        canvas,
        center: Offset(size.width * 0.5, topY),
        maxWidth: size.width * 0.78,
        text: '🪷 Junta ambas manos para activar eMudras',
        borderColor: const Color(0xFF38BDF8),
        textColor: const Color(0xFFE0F2FE),
      );
    }
  }

  void _paintRadialHudRing(
    Canvas canvas, {
    required Offset center,
    required double radius,
    required double progress,
    required Color color,
    required String label,
  }) {
    final compactRadius = (radius * 0.82).clamp(20.0, 28.0);
    canvas.drawCircle(
      center,
      compactRadius,
      Paint()..color = const Color(0x4A061524),
    );
    canvas.drawCircle(
      center,
      compactRadius,
      Paint()
        ..color = Colors.white24
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3.0,
    );
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: compactRadius),
      -math.pi * 0.5,
      math.pi * 2.0 * progress.clamp(0.0, 1.0),
      false,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3.8
        ..strokeCap = StrokeCap.round,
    );
    final tp = TextPainter(
      text: TextSpan(
        text: label,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 9.4,
          fontWeight: FontWeight.w800,
          shadows: <Shadow>[Shadow(color: Colors.black87, blurRadius: 4)],
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(
      canvas,
      Offset(center.dx - tp.width * 0.5, center.dy + compactRadius + 5.0),
    );
  }

  void _paintMicroPill(
    Canvas canvas, {
    required Offset center,
    required double maxWidth,
    required String text,
    required Color borderColor,
    required Color textColor,
  }) {
    final tp = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          color: textColor,
          fontSize: 9.0,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.15,
        ),
      ),
      textDirection: TextDirection.ltr,
      maxLines: 1,
    )..layout(maxWidth: maxWidth);
    final rect = Rect.fromCenter(
      center: center,
      width: tp.width + 16.0,
      height: tp.height + 7.5,
    );
    final rr = RRect.fromRectAndRadius(rect, const Radius.circular(12));
    canvas.drawRRect(rr, Paint()..color = const Color(0xB8071426));
    canvas.drawRRect(
      rr,
      Paint()
        ..color = borderColor.withValues(alpha: 0.68)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.1,
    );
    tp.paint(
      canvas,
      Offset(rect.center.dx - tp.width * 0.5, rect.center.dy - tp.height * 0.5),
    );
  }

  void _paintDualCameraMicroBadge(Canvas canvas, Size size, String summary) {
    final tp = TextPainter(
      text: TextSpan(
        text: '📷 $summary',
        style: const TextStyle(
          color: Color(0xFFE0F2FE),
          fontSize: 9.2,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.15,
        ),
      ),
      textDirection: TextDirection.ltr,
      maxLines: 1,
    )..layout(maxWidth: size.width * 0.78);
    final rect = Rect.fromCenter(
      center: Offset(size.width * 0.5, 22.0),
      width: tp.width + 16.0,
      height: tp.height + 8.0,
    );
    final rr = RRect.fromRectAndRadius(rect, const Radius.circular(12));
    canvas.drawRRect(rr, Paint()..color = const Color(0xAA071426));
    canvas.drawRRect(
      rr,
      Paint()
        ..color = const Color(0xFF38BDF8).withValues(alpha: 0.60)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0,
    );
    tp.paint(
      canvas,
      Offset(rect.center.dx - tp.width * 0.5, rect.center.dy - tp.height * 0.5),
    );
  }

  List<Offset> _resolveLandmarks21(
    VrTrackedHandSample hand,
    Offset palm,
    double palmRadius, {
    required bool isRight,
  }) {
    final lm21 = hand.landmarks21Normalized;
    if (lm21 != null && lm21.length == 21) {
      final anchor = (lm21[0] + lm21[9]) * 0.5;
      final skeletonScale = palmRadius * 13.8;
      return List<Offset>.generate(21, (idx) {
        final p = lm21[idx];
        return Offset(
          palm.dx + (p.x - anchor.x) * skeletonScale,
          palm.dy + (p.y - anchor.y) * skeletonScale,
        );
      }, growable: false);
    }

    // Synthesize a full 21-point anatomical hand when running without dense
    // MediaPipe landmarks so fingers always remain solid & distinguishable.
    final mirror = isRight ? 1.0 : -1.0;
    final pts = List<Offset>.filled(21, palm);
    final wrist = Offset(palm.dx, palm.dy + palmRadius * 1.18);
    pts[0] = wrist;

    final activeFinger = hand.activePinchFinger ?? VrPinchFinger.indexFinger;
    final activeFingerIdx = switch (activeFinger) {
      VrPinchFinger.indexFinger => 1,
      VrPinchFinger.middleFinger => 2,
      VrPinchFinger.ringFinger => 3,
      VrPinchFinger.pinkyFinger => 4,
    };
    final pinchClosure = hand.maxPinchStrength.clamp(0.0, 1.0);

    // Thumb chain (1..4) curving naturally across the side of the palm.
    final thumbBaseAngle = -0.96 * mirror - math.pi / 2;
    final thumbTargetAngle = -0.50 * mirror - math.pi / 2;
    final thumbAngle =
        thumbBaseAngle + (thumbTargetAngle - thumbBaseAngle) * pinchClosure;
    pts[1] = Offset(
      wrist.dx - mirror * palmRadius * 0.58,
      wrist.dy - palmRadius * 0.42,
    );
    pts[2] = Offset(
      pts[1].dx + math.cos(thumbAngle) * palmRadius * 0.62,
      pts[1].dy + math.sin(thumbAngle) * palmRadius * 0.62,
    );
    final thumbDistalAngle = thumbAngle + mirror * (0.24 + 0.34 * pinchClosure);
    pts[3] = Offset(
      pts[2].dx + math.cos(thumbDistalAngle) * palmRadius * 0.54,
      pts[2].dy + math.sin(thumbDistalAngle) * palmRadius * 0.54,
    );
    pts[4] = Offset(
      pts[3].dx + math.cos(thumbDistalAngle + mirror * 0.14) * palmRadius * 0.46,
      pts[3].dy + math.sin(thumbDistalAngle + mirror * 0.14) * palmRadius * 0.46,
    );

    // Four fingers (Index=1, Middle=2, Ring=3, Pinky=4).
    const mcpOffsetsX = <double>[-0.64, -0.20, 0.24, 0.64];
    const mcpOffsetsY = <double>[-0.78, -0.88, -0.78, -0.58];
    const baseAngles = <double>[-0.26, -0.04, 0.18, 0.42];
    const fingerLengths = <double>[1.58, 1.74, 1.56, 1.24];

    for (var f = 0; f < 4; f++) {
      final fingerIdx = f + 1;
      final baseIdx = 5 + f * 4;
      final mcp = Offset(
        palm.dx + mcpOffsetsX[f] * mirror * palmRadius,
        palm.dy + mcpOffsetsY[f] * palmRadius,
      );
      pts[baseIdx] = mcp;
      var angle = baseAngles[f] * mirror - math.pi / 2;
      var lengthScale = 1.0;
      if (fingerIdx == activeFingerIdx) {
        final target = -0.44 * mirror - math.pi / 2;
        angle = angle + (target - angle) * pinchClosure * 0.66;
        lengthScale = 1.0 - pinchClosure * 0.26;
      } else if (hand.isPinching) {
        // Slightly curl non-pinching fingers during pinch for natural posture.
        lengthScale = 0.86;
      }
      final totalLen = palmRadius * fingerLengths[f] * lengthScale;
      final seg1 = totalLen * 0.42;
      final seg2 = totalLen * 0.32;
      final seg3 = totalLen * 0.26;

      pts[baseIdx + 1] = Offset(
        mcp.dx + math.cos(angle) * seg1,
        mcp.dy + math.sin(angle) * seg1,
      );
      final bend = (fingerIdx == activeFingerIdx ? pinchClosure * 0.28 : 0.05) *
          -mirror;
      pts[baseIdx + 2] = Offset(
        pts[baseIdx + 1].dx + math.cos(angle + bend) * seg2,
        pts[baseIdx + 1].dy + math.sin(angle + bend) * seg2,
      );
      pts[baseIdx + 3] = Offset(
        pts[baseIdx + 2].dx + math.cos(angle + bend * 1.4) * seg3,
        pts[baseIdx + 2].dy + math.sin(angle + bend * 1.4) * seg3,
      );
    }
    return pts;
  }

  void _paintVolumetricHand(
    Canvas canvas,
    Size size,
    VrTrackedHandSample hand, {
    required bool isRight,
    required bool hoveringWidget,
  }) {
    final rel = hand.headRelativeMeters;
    final palmAnchor = _project(rel, size);
    if (palmAnchor == null) return;

    final depth = (-rel.z).clamp(0.20, 1.8);
    final scale = (0.55 / depth).clamp(0.45, 1.65);
    final palmRadius = 15.5 * scale;
    final pts = _resolveLandmarks21(hand, palmAnchor, palmRadius, isRight: isRight);

    // Derive proportional finger thickness directly from the hand's real pixel
    // span so distant & close hands alike keep anatomically crisp fingers.
    final palmSpanPx = (pts[9] - pts[0]).distance.clamp(16.0, 220.0);
    final unitFingerRadius = (palmSpanPx * 0.088).clamp(3.0, 15.5);
    final outlinePad = (unitFingerRadius * 0.26).clamp(1.1, 3.0);

    final activeAccent = hand.isPinching
        ? (airPaintActive ? activePaintColor : const Color(0xFF34D399))
        : (hoveringWidget ? const Color(0xFF38BDF8) : handStyle.accentColor);

    // 1. Subtle ambient presence glow behind the avatar hand.
    final handCenter = Offset(
      (pts[0].dx + pts[9].dx) * 0.5,
      (pts[0].dy + pts[9].dy) * 0.5,
    );
    canvas.drawCircle(
      handCenter,
      palmSpanPx * 0.85,
      Paint()
        ..color = activeAccent.withValues(
          alpha: handStyle.translucentEnergy
              ? 0.26
              : (hand.isPinching ? 0.24 : 0.11),
        )
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 11.0),
    );

    // 2. Avatar wrist sleeve / bracer cuff below landmark 0.
    _paintWristCuff(canvas, pts[0], pts[9], palmSpanPx, outlinePad, activeAccent);

    // 3. Volumetric sculpted palm with 3D radial shading & crisp outline.
    _paintVolumetricPalm(canvas, pts, palmSpanPx, outlinePad, activeAccent);

    // 4. Five individually articulated tapered fingers (each outlined so no
    //    two fingers visually merge together when reaching for objects).
    final activePinchTip =
        (hand.activePinchFinger ?? VrPinchFinger.indexFinger).tipLandmarkIndex;
    for (final f in _fingerDrawOrder) {
      final chain = _fingerChains[f];
      final baseR = unitFingerRadius * _fingerBaseWidthFactor[f];
      const segScales = <double>[1.04, 0.88, 0.74, 0.62];

      // Bridge thumb CMC (0 -> 1) cleanly into the palm mound.
      if (f == 0) {
        _drawTaperedCapsule(
          canvas,
          pts[0],
          pts[1],
          baseR * 1.18,
          baseR * 1.06,
          outlinePad: outlinePad,
        );
      }

      for (var k = 0; k < chain.length - 1; k++) {
        final pA = pts[chain[k]];
        final pB = pts[chain[k + 1]];
        final rA = baseR * segScales[k];
        final rB = baseR * segScales[k + 1];
        _drawTaperedCapsule(
          canvas,
          pA,
          pB,
          rA,
          rB,
          outlinePad: outlinePad,
        );

        // Knuckle articulation cue (subtle crease for organic avatars, glowing
        // servo ring for robotic avatars).
        if (k > 0) {
          _drawKnuckleDetail(
            canvas,
            pA,
            pB,
            rA,
            accent: activeAccent,
          );
        }
      }

      // Distinct fingertip pad + nail/sensor highlight so every fingertip is
      // immediately legible for grasping 3D objects & pinching widgets.
      final tipIdx = chain.last;
      final prevIdx = chain[chain.length - 2];
      final isPinchFinger = tipIdx == 4 || tipIdx == activePinchTip;
      final tipR = baseR * 0.66;
      _drawFingertipCap(
        canvas,
        pts[prevIdx],
        pts[tipIdx],
        tipR,
        isPinchHighlight:
            isPinchFinger && (hand.isPinching || hand.maxPinchStrength > 0.42),
        accent: activeAccent,
      );
    }

    // 5. Precision pinch tension arc & contact flash between thumb (4) & active
    //    finger tip.
    if (hand.maxPinchStrength > 0.25) {
      final thumbTip = pts[4];
      final targetTip = pts[activePinchTip];
      final midPinch = Offset(
        (thumbTip.dx + targetTip.dx) * 0.5,
        (thumbTip.dy + targetTip.dy) * 0.5,
      );
      canvas.drawLine(
        thumbTip,
        targetTip,
        Paint()
          ..color = activeAccent.withValues(
            alpha: (0.28 + hand.maxPinchStrength * 0.68).clamp(0.0, 0.96),
          )
          ..strokeWidth = (hand.isPinching ? 3.2 : 1.6) * scale
          ..strokeCap = StrokeCap.round,
      );
      if (hand.isPinching) {
        canvas.drawCircle(
          midPinch,
          8.0 * scale,
          Paint()
            ..color = activeAccent.withValues(alpha: 0.42)
            ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 5.0),
        );
        canvas.drawCircle(
          midPinch,
          3.8 * scale,
          Paint()..color = Colors.white.withValues(alpha: 0.96),
        );
      }
    }

    // 6. Brush reticle, widget-selection hover ring & depth badge.
    _paintBrushAndDepthReticle(
      canvas,
      size,
      hand,
      pts[0],
      handCenter,
      scale,
      activeAccent,
      hoveringWidget: hoveringWidget,
    );

    // 7. In-hand Holographic Menu Charging (Single Pinch on Hold) or Back/Exit
    //    Radial Ring (Double Pinch on Hold) rendered directly above the hand!
    if (handHoldState.active &&
        (isRight == (handHoldState.hand == ControllerHand.right))) {
      final anchorY = math.min(pts[8].dy, pts[12].dy) - 34.0 * scale;
      final anchor = Offset(handCenter.dx, anchorY);
      _paintInHandHoldHud(canvas, anchor, scale, handHoldState);
    }
  }

  void _paintInHandHoldHud(
    Canvas canvas,
    Offset anchor,
    double scale,
    VrHandHoldVisualState state,
  ) {
    final p = state.progress.clamp(0.0, 1.0);
    final pct = (p * 100).round();
    final ringRadius = 22.0 * scale;

    if (!state.isBackHold) {
      // Single Pinch on Hold -> Holographic Mini-Menu materializing above hand!
      final cardScale = 0.42 + 0.58 * p;
      final cardW = 72.0 * scale * cardScale;
      final cardH = 44.0 * scale * cardScale;
      final cardCenter = Offset(anchor.dx, anchor.dy - ringRadius - cardH * 0.48);
      final cardRect = Rect.fromCenter(
        center: cardCenter,
        width: cardW,
        height: cardH,
      );
      final rrect = RRect.fromRectAndRadius(
        cardRect,
        Radius.circular(8.0 * scale),
      );

      // Soft cyan-violet holographic aura projecting up from the hand.
      canvas.drawRRect(
        rrect,
        Paint()
          ..color = const Color(0xFF00E5FF).withValues(alpha: 0.24 + 0.28 * p)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 9.0),
      );
      canvas.drawRRect(
        rrect,
        Paint()
          ..color = const Color(0xD6081226).withValues(alpha: 0.55 + 0.40 * p),
      );
      canvas.drawRRect(
        rrect,
        Paint()
          ..color = const Color(0xFF00E5FF).withValues(alpha: 0.55 + 0.42 * p)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.6 * scale,
      );

      // 6 miniature glowing experience tiles materializing inside the mini menu.
      final pad = 5.5 * scale * cardScale;
      final gap = 3.5 * scale * cardScale;
      final tileW = (cardW - pad * 2 - gap * 2) / 3.0;
      final tileH = (cardH - pad * 2 - gap) / 2.0;
      const tileColors = <Color>[
        Color(0xFF00E5FF),
        Color(0xFFA78BFA),
        Color(0xFF34D399),
        Color(0xFFFBBF24),
        Color(0xFF38BDF8),
        Color(0xFFF472B6),
      ];
      for (var row = 0; row < 2; row++) {
        for (var col = 0; col < 3; col++) {
          final idx = row * 3 + col;
          final tileAppear = ((p * 6.0) - idx * 0.65).clamp(0.0, 1.0);
          if (tileAppear <= 0.02) continue;
          final tx = cardRect.left + pad + col * (tileW + gap);
          final ty = cardRect.top + pad + row * (tileH + gap);
          canvas.drawRRect(
            RRect.fromRectAndRadius(
              Rect.fromLTWH(tx, ty, tileW, tileH),
              Radius.circular(2.8 * scale),
            ),
            Paint()
              ..color = tileColors[idx].withValues(alpha: 0.35 + 0.55 * tileAppear),
          );
        }
      }
    }

    // Radial charging ring directly above the fingertips.
    final ringColor = state.isBackHold
        ? const Color(0xFFF87171)
        : const Color(0xFF00E5FF);
    canvas.drawCircle(
      anchor,
      ringRadius,
      Paint()
        ..color = const Color(0xB8071122)
        ..style = PaintingStyle.fill,
    );
    canvas.drawCircle(
      anchor,
      ringRadius,
      Paint()
        ..color = Colors.white.withValues(alpha: 0.22)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.6 * scale,
    );
    canvas.drawArc(
      Rect.fromCircle(center: anchor, radius: ringRadius),
      -math.pi / 2,
      p * math.pi * 2,
      false,
      Paint()
        ..color = ringColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3.4 * scale
        ..strokeCap = StrokeCap.round,
    );

    final caption = state.isBackHold ? '↩ $pct%' : '✨ $pct%';
    final tp = TextPainter(
      text: TextSpan(
        text: caption,
        style: TextStyle(
          color: Colors.white,
          fontSize: (9.2 * scale).clamp(8.0, 12.0),
          fontWeight: FontWeight.w800,
          shadows: const [Shadow(color: Colors.black87, blurRadius: 4)],
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(
      canvas,
      Offset(anchor.dx - tp.width * 0.5, anchor.dy - tp.height * 0.5),
    );
  }

  void _paintWristCuff(
    Canvas canvas,
    Offset wrist,
    Offset midMcp,
    double palmSpanPx,
    double outlinePad,
    Color accent,
  ) {
    final axis = wrist - midMcp;
    final len = axis.distance;
    if (len < 1e-3) return;
    final dir = axis / len;
    final perp = Offset(-dir.dy, dir.dx);
    final halfTop = palmSpanPx * 0.34;
    final halfBot = palmSpanPx * 0.41;
    final cuffLen = palmSpanPx * 0.44;
    final start = wrist - dir * (palmSpanPx * 0.04);
    final end = wrist + dir * cuffLen;

    final path = Path()
      ..moveTo(start.dx - perp.dx * halfTop, start.dy - perp.dy * halfTop)
      ..lineTo(start.dx + perp.dx * halfTop, start.dy + perp.dy * halfTop)
      ..lineTo(end.dx + perp.dx * halfBot, end.dy + perp.dy * halfBot)
      ..lineTo(end.dx - perp.dx * halfBot, end.dy - perp.dy * halfBot)
      ..close();

    final cuffDark = Color.lerp(handStyle.cuffColor, Colors.black, 0.46)!;
    final cuffLight = Color.lerp(handStyle.cuffColor, Colors.white, 0.26)!;
    final shader = LinearGradient(
      begin: Alignment.centerLeft,
      end: Alignment.centerRight,
      colors: [
        cuffLight.withValues(alpha: handStyle.opacity),
        handStyle.cuffColor.withValues(alpha: handStyle.opacity),
        cuffDark.withValues(alpha: handStyle.opacity),
      ],
    ).createShader(path.getBounds());

    canvas.drawPath(path, Paint()..shader = shader);
    canvas.drawPath(
      path,
      Paint()
        ..color = cuffDark.withValues(alpha: 0.88)
        ..style = PaintingStyle.stroke
        ..strokeWidth = outlinePad,
    );

    // Avatar luminous trim band near wrist edge.
    final bandCenter = start + dir * (cuffLen * 0.22);
    canvas.drawLine(
      bandCenter - perp * (halfTop * 0.94),
      bandCenter + perp * (halfTop * 0.94),
      Paint()
        ..color = accent.withValues(alpha: 0.92)
        ..strokeWidth = (palmSpanPx * 0.055).clamp(1.8, 4.5)
        ..strokeCap = StrokeCap.round,
    );
  }

  void _paintVolumetricPalm(
    Canvas canvas,
    List<Offset> pts,
    double palmSpanPx,
    double outlinePad,
    Color accent,
  ) {
    // Smooth closed silhouette around wrist -> thumb base -> knuckles -> wrist.
    final hull = <Offset>[
      pts[0],
      pts[1],
      pts[2],
      pts[5],
      pts[9],
      pts[13],
      pts[17],
    ];
    final palmPath = _smoothClosedPath(hull);
    final bounds = palmPath.getBounds();

    // Soft outer shadow contour.
    canvas.drawPath(
      palmPath,
      Paint()
        ..color = handStyle.shadowFill.withValues(alpha: handStyle.opacity)
        ..style = PaintingStyle.stroke
        ..strokeWidth = outlinePad * 2.4
        ..strokeJoin = StrokeJoin.round,
    );

    // 3D radial shading across the palm volume.
    final palmGrad = RadialGradient(
      center: const Alignment(-0.22, -0.25),
      radius: 0.95,
      stops: const [0.0, 0.56, 1.0],
      colors: [
        handStyle.highlightFill.withValues(alpha: handStyle.opacity),
        handStyle.baseFill.withValues(alpha: handStyle.opacity),
        handStyle.shadowFill.withValues(alpha: handStyle.opacity * 0.96),
      ],
    ).createShader(bounds);
    canvas.drawPath(palmPath, Paint()..shader = palmGrad);

    // Subtle palm/dorsal shading line or avatar core emblem.
    final palmMid = Offset(
      (pts[0].dx + pts[5].dx + pts[9].dx + pts[17].dx) * 0.25,
      (pts[0].dy + pts[5].dy + pts[9].dy + pts[17].dy) * 0.25,
    );
    if (handStyle.roboticJoints || handStyle.translucentEnergy) {
      canvas.drawCircle(
        palmMid,
        (palmSpanPx * 0.14).clamp(4.0, 14.0),
        Paint()
          ..color = accent.withValues(alpha: 0.32)
          ..style = PaintingStyle.fill,
      );
      canvas.drawCircle(
        palmMid,
        (palmSpanPx * 0.14).clamp(4.0, 14.0),
        Paint()
          ..color = accent.withValues(alpha: 0.88)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.4,
      );
    } else {
      // Subtle anatomical thenar/palmar contour for realistic depth.
      final crease = Path()
        ..moveTo(
          pts[5].dx * 0.65 + pts[1].dx * 0.35,
          pts[5].dy * 0.65 + pts[1].dy * 0.35,
        )
        ..quadraticBezierTo(
          palmMid.dx,
          palmMid.dy,
          pts[17].dx * 0.65 + pts[0].dx * 0.35,
          pts[17].dy * 0.65 + pts[0].dy * 0.35,
        );
      canvas.drawPath(
        crease,
        Paint()
          ..color = handStyle.shadowFill.withValues(alpha: 0.32)
          ..style = PaintingStyle.stroke
          ..strokeWidth = (palmSpanPx * 0.028).clamp(1.0, 2.4)
          ..strokeCap = StrokeCap.round,
      );
    }
  }

  void _drawTaperedCapsule(
    Canvas canvas,
    Offset a,
    Offset b,
    double rA,
    double rB, {
    required double outlinePad,
  }) {
    final diff = b - a;
    final len = diff.distance;
    if (len < 0.5) {
      final r = math.max(rA, rB);
      canvas.drawCircle(
        a,
        r + outlinePad,
        Paint()
          ..color = handStyle.shadowFill.withValues(alpha: handStyle.opacity),
      );
      canvas.drawCircle(
        a,
        r,
        Paint()
          ..color = handStyle.baseFill.withValues(alpha: handStyle.opacity),
      );
      return;
    }
    final dir = diff / len;
    final perp = Offset(-dir.dy, dir.dx);

    // 1. Dark separation outline capsule so every finger reads distinctly.
    final outA = rA + outlinePad;
    final outB = rB + outlinePad;
    final outlinePaint = Paint()
      ..color = handStyle.shadowFill.withValues(alpha: handStyle.opacity * 0.94)
      ..style = PaintingStyle.fill;
    final outlinePath = Path()
      ..moveTo(a.dx - perp.dx * outA, a.dy - perp.dy * outA)
      ..lineTo(b.dx - perp.dx * outB, b.dy - perp.dy * outB)
      ..lineTo(b.dx + perp.dx * outB, b.dy + perp.dy * outB)
      ..lineTo(a.dx + perp.dx * outA, a.dy + perp.dy * outA)
      ..close();
    canvas.drawPath(outlinePath, outlinePaint);
    canvas.drawCircle(a, outA, outlinePaint);
    canvas.drawCircle(b, outB, outlinePaint);

    // 2. Cylindrical 3D shaded tapered finger body.
    final maxR = math.max(rA, rB);
    final mid = Offset((a.dx + b.dx) * 0.5, (a.dy + b.dy) * 0.5);
    final fillShader = LinearGradient(
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
      stops: const [0.0, 0.34, 0.72, 1.0],
      colors: [
        handStyle.highlightFill.withValues(alpha: handStyle.opacity),
        handStyle.baseFill.withValues(alpha: handStyle.opacity),
        handStyle.baseFill.withValues(alpha: handStyle.opacity * 0.96),
        handStyle.shadowFill.withValues(alpha: handStyle.opacity * 0.94),
      ],
    ).createShader(
      Rect.fromPoints(
        mid - perp * maxR,
        mid + perp * maxR,
      ),
    );
    final fillPaint = Paint()
      ..shader = fillShader
      ..style = PaintingStyle.fill;
    final bodyPath = Path()
      ..moveTo(a.dx - perp.dx * rA, a.dy - perp.dy * rA)
      ..lineTo(b.dx - perp.dx * rB, b.dy - perp.dy * rB)
      ..lineTo(b.dx + perp.dx * rB, b.dy + perp.dy * rB)
      ..lineTo(a.dx + perp.dx * rA, a.dy + perp.dy * rA)
      ..close();
    canvas.drawPath(bodyPath, fillPaint);
    canvas.drawCircle(a, rA, fillPaint);
    canvas.drawCircle(b, rB, fillPaint);

    // 3. Soft directional highlight ridge along the lit side of the phalanx.
    final highlightShift = -perp * (maxR * 0.32);
    canvas.drawLine(
      a + highlightShift,
      b + highlightShift,
      Paint()
        ..color = handStyle.highlightFill.withValues(
          alpha: handStyle.translucentEnergy ? 0.52 : 0.34,
        )
        ..strokeWidth = (maxR * 0.28).clamp(0.9, 3.0)
        ..strokeCap = StrokeCap.round,
    );
  }

  void _drawKnuckleDetail(
    Canvas canvas,
    Offset joint,
    Offset nextJoint,
    double radius, {
    required Color accent,
  }) {
    final diff = nextJoint - joint;
    final len = diff.distance;
    if (len < 1e-3) return;
    final dir = diff / len;
    final perp = Offset(-dir.dy, dir.dx);
    if (handStyle.roboticJoints) {
      canvas.drawLine(
        joint - perp * (radius * 0.92),
        joint + perp * (radius * 0.92),
        Paint()
          ..color = accent.withValues(alpha: 0.88)
          ..strokeWidth = (radius * 0.28).clamp(1.2, 2.8)
          ..strokeCap = StrokeCap.round,
      );
    } else {
      canvas.drawLine(
        joint - perp * (radius * 0.62),
        joint + perp * (radius * 0.62),
        Paint()
          ..color = handStyle.shadowFill.withValues(alpha: 0.38)
          ..strokeWidth = (radius * 0.20).clamp(0.9, 2.0)
          ..strokeCap = StrokeCap.round,
      );
    }
  }

  void _drawFingertipCap(
    Canvas canvas,
    Offset dip,
    Offset tip,
    double tipRadius, {
    required bool isPinchHighlight,
    required Color accent,
  }) {
    final diff = tip - dip;
    final len = diff.distance;
    final dir = len > 1e-3 ? diff / len : const Offset(0, -1);

    // Subtle nail / fingertip pad highlight shifted slightly toward the tip end.
    final nailCenter = tip + dir * (tipRadius * 0.16);
    canvas.drawCircle(
      nailCenter,
      tipRadius * 0.56,
      Paint()
        ..color = handStyle.nailTipColor.withValues(
          alpha: handStyle.opacity * 0.86,
        ),
    );
    if (isPinchHighlight) {
      canvas.drawCircle(
        tip,
        tipRadius * 1.35,
        Paint()
          ..color = accent.withValues(alpha: 0.92)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.0,
      );
    }
  }

  static Path _smoothClosedPath(List<Offset> points) {
    final path = Path();
    if (points.length < 3) return path;
    final n = points.length;
    final startMid = Offset(
      (points[n - 1].dx + points[0].dx) * 0.5,
      (points[n - 1].dy + points[0].dy) * 0.5,
    );
    path.moveTo(startMid.dx, startMid.dy);
    for (var i = 0; i < n; i++) {
      final cur = points[i];
      final next = points[(i + 1) % n];
      final mid = Offset((cur.dx + next.dx) * 0.5, (cur.dy + next.dy) * 0.5);
      path.quadraticBezierTo(cur.dx, cur.dy, mid.dx, mid.dy);
    }
    path.close();
    return path;
  }

  void _paintBrushAndDepthReticle(
    Canvas canvas,
    Size size,
    VrTrackedHandSample hand,
    Offset wrist,
    Offset handCenter,
    double scale,
    Color baseColor, {
    required bool hoveringWidget,
  }) {
    final tipScreen =
        _project(hand.pinchTipHeadRelativeMeters, size) ?? handCenter;
    if (airPaintActive) {
      final r = (hand.isIndexPinching ? 9.5 : 6.2) * scale;
      canvas.drawCircle(
        tipScreen,
        r * 1.65,
        Paint()
          ..color = activePaintColor.withValues(
            alpha: hand.isIndexPinching ? 0.45 : 0.22,
          )
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 5.0),
      );
      canvas.drawCircle(
        tipScreen,
        r,
        Paint()
          ..color = activePaintColor
          ..style = hand.isIndexPinching
              ? PaintingStyle.fill
              : PaintingStyle.stroke
          ..strokeWidth = 2.0,
      );
      if (hand.isIndexPinching) {
        canvas.drawCircle(tipScreen, r * 0.42, Paint()..color = Colors.white);
      }
    } else if (hoveringWidget || widgetTapFlash) {
      // Crisp spatial cursor over interactive Flutter UI widgets/menus so the
      // user immediately sees that Index Pinch will click the option under it.
      final ringColor = widgetTapFlash
          ? const Color(0xFF34D399)
          : const Color(0xFF38BDF8);
      final r = (widgetTapFlash ? 13.0 : 9.5) * scale;
      canvas.drawCircle(
        tipScreen,
        r * 1.45,
        Paint()
          ..color = ringColor.withValues(alpha: widgetTapFlash ? 0.42 : 0.24)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 5.5),
      );
      canvas.drawCircle(
        tipScreen,
        r,
        Paint()
          ..color = ringColor.withValues(alpha: 0.96)
          ..style = PaintingStyle.stroke
          ..strokeWidth = widgetTapFlash ? 2.8 : 2.0,
      );
      canvas.drawCircle(
        tipScreen,
        3.0 * scale,
        Paint()..color = Colors.white.withValues(alpha: 0.96),
      );
    }

    // Keep bottom HUD clutter-free while eMudras is armed (unless actively
    // grabbing a 3D prop or Air Painting).
    if (mudraState.isArmed && grabbedObjectLabel == null && !airPaintActive) {
      return;
    }

    final depthCm = (hand.palmDepthMeters * 100).round();
    final postureTag = hand.posture != VrHandPosture.unknown
        ? '${hand.posture.emoji} '
        : '';
    final label = grabbedObjectLabel != null && hand.isIndexPinching
        ? '🤏 $grabbedObjectLabel · ${depthCm}cm'
        : (airPaintActive
              ? (hand.isIndexPinching
                    ? '🖌️ Pintando · ${depthCm}cm'
                    : '🖌️ ${depthCm}cm')
              : (hoveringWidget
                    ? '👆 Pinch · ${depthCm}cm'
                    : '$postureTag${depthCm}cm'));
    final tp = TextPainter(
      text: TextSpan(
        text: label,
        style: TextStyle(
          color: Colors.white.withValues(alpha: 0.94),
          fontSize: (9.0 * scale).clamp(7.5, 11.0),
          fontWeight: FontWeight.w700,
          shadows: const [
            Shadow(color: Colors.black87, blurRadius: 4),
          ],
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(
      canvas,
      Offset(wrist.dx - tp.width * 0.5, wrist.dy + 16.0 * scale),
    );
  }

  @override
  bool shouldRepaint(covariant _VrMixedRealityHandsPainter oldDelegate) =>
      oldDelegate.trackedHands != trackedHands ||
      oldDelegate.handStyle != handStyle ||
      oldDelegate.strokes != strokes ||
      oldDelegate.paintRevision != paintRevision ||
      oldDelegate.boundaryState != boundaryState ||
      oldDelegate.depthGrid != depthGrid ||
      oldDelegate.eyeOffsetMeters != eyeOffsetMeters ||
      oldDelegate.activePaintColor != activePaintColor ||
      oldDelegate.airPaintActive != airPaintActive ||
      oldDelegate.grabbedObjectLabel != grabbedObjectLabel ||
      oldDelegate.handHoldState != handHoldState ||
      oldDelegate.swimState != swimState ||
      oldDelegate.mudraState != mudraState ||
      oldDelegate.dualCameraSummary != dualCameraSummary ||
      oldDelegate.leftHoveringWidget != leftHoveringWidget ||
      oldDelegate.rightHoveringWidget != rightHoveringWidget ||
      oldDelegate.widgetTapFlash != widgetTapFlash;
}
