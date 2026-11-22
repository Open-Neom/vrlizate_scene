import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:vector_math/vector_math.dart' as vm;
import 'package:vrlizate/vrlizate.dart' show VrPinchFinger;

import '../domain/services/vr_room_boundary_guardian.dart';
import '../domain/services/vr_spatial_surface_snap.dart';
import '../src/vr_spatial_tracking.dart';
import '../utils/constants/vr_scene_constants.dart';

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

/// Stereoscopic & monoscopic Mixed-Reality overlay rendered **above** both
/// virtual scenes and live camera passthrough so the user sees:
/// 1. Their live tracked **Left & Right 3D hands** (`VrTrackedHandsSnapshot`)
///    with real stereo depth parallax (`±IPD/2`), finger silhouettes, pinch
///    reticle, depth readout (`cm`), and active camera source badge.
/// 2. **Air Paint 3D ribbons** drawn in real space via hand pinch or `A`.
/// 3. **ARCore Room Boundary Guardian** soft translucent safety grid when
///    approaching a real wall or table.
/// 4. Optional **Floating Mixed-Reality Menu** right over the real-world camera
///    view (matching spatial computing passthrough UX).
class VrMixedRealityHandsAndPaintOverlay extends StatelessWidget {
  const VrMixedRealityHandsAndPaintOverlay({
    super.key,
    required this.stereoSplit,
    required this.trackedHands,
    this.airPaintStrokes = const <VrAirPaintStroke>[],
    this.paintRevision = 0,
    this.airPaintActive = false,
    this.activePaintColor = const Color(0xFF00E5FF),
    this.grabbedObjectLabel,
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
  final List<VrAirPaintStroke> airPaintStrokes;

  /// Monotonically incremented whenever any stroke point, color, or clear
  /// changes so the underlying [CustomPainter] repaints immediately even when
  /// [airPaintStrokes] reuses the same list backing store.
  final int paintRevision;
  final bool airPaintActive;
  final Color activePaintColor;
  final String? grabbedObjectLabel;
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

  @override
  Widget build(BuildContext context) {
    final hasHands = trackedHands != null && trackedHands!.hasTrackedHand;
    final hasStrokes = airPaintStrokes.any((s) => s.points.isNotEmpty);
    final hasBoundary = boundaryState?.hasWarning ?? false;
    final showAny =
        hasHands ||
        hasStrokes ||
        hasBoundary ||
        airPaintActive ||
        showFloatingMrBar;
    if (!showAny) return const SizedBox.shrink();

    Widget buildEye(double eyeOffsetMeters, {required bool interactive}) {
      return Stack(
        fit: StackFit.expand,
        children: [
          IgnorePointer(
            child: CustomPaint(
              painter: _VrMixedRealityHandsPainter(
                trackedHands: trackedHands,
                strokes: airPaintStrokes,
                paintRevision: paintRevision,
                boundaryState: boundaryState,
                depthGrid: depthGrid,
                eyeOffsetMeters: eyeOffsetMeters,
                activePaintColor: activePaintColor,
                airPaintActive: airPaintActive,
                grabbedObjectLabel: grabbedObjectLabel,
              ),
            ),
          ),
          if (showFloatingMrBar)
            Positioned(
              left: 8,
              right: 8,
              bottom: stereoSplit ? 14 : 64,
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

    if (stereoSplit) {
      return Row(
        key: const ValueKey('vr_mr_hands_paint_stereo'),
        children: [
          Expanded(
            child: buildEye(-ipdMeters * 0.5, interactive: false),
          ),
          Expanded(
            child: buildEye(ipdMeters * 0.5, interactive: false),
          ),
        ],
      );
    }

    return KeyedSubtree(
      key: const ValueKey('vr_mr_hands_paint_mono'),
      child: buildEye(0.0, interactive: true),
    );
  }

  Widget _buildFloatingMrMenuBar() {
    final pct = (passthroughMix * 100).round();
    final sourceText = trackedHands?.sourceLabel;
    return Container(
      key: const ValueKey('vr_mr_floating_menu_bar'),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: const Color(0xCC071122),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: (airPaintActive ? activePaintColor : const Color(0xFF00E5FF))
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
              label: airPaintActive ? 'Air Paint ON' : 'Air Paint',
              accent: airPaintActive ? activePaintColor : Colors.white70,
              highlighted: airPaintActive,
              onTap: onToggleAirPaint,
            ),
            if (airPaintActive) ...[
              _pillButton(
                key: const ValueKey('vr_mr_cycle_paint_color'),
                icon: Icons.palette_rounded,
                label: 'Color',
                accent: activePaintColor,
                highlighted: true,
                onTap: onCyclePaintColor,
              ),
              _pillButton(
                key: const ValueKey('vr_mr_clear_paint'),
                icon: Icons.delete_outline_rounded,
                label: 'Limpiar',
                accent: const Color(0xFFF87171),
                highlighted: false,
                onTap: onClearPaint,
              ),
            ],
            _pillButton(
              key: const ValueKey('vr_mr_cycle_passthrough'),
              icon: Icons.visibility_rounded,
              label: 'Real $pct%',
              accent: const Color(0xFF38BDF8),
              highlighted: passthroughMix > 0.05,
              onTap: onCyclePassthrough,
            ),
            if (visorFovBadge != null && visorFovBadge!.isNotEmpty)
              Text(
                visorFovBadge!,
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
            if (dualCameraSummary != null && dualCameraSummary!.isNotEmpty)
              Text(
                '· $dualCameraSummary',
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
            color: highlighted
                ? accent.withValues(alpha: 0.9)
                : Colors.white24,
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
    required this.strokes,
    required this.paintRevision,
    required this.boundaryState,
    required this.depthGrid,
    required this.eyeOffsetMeters,
    required this.activePaintColor,
    required this.airPaintActive,
    required this.grabbedObjectLabel,
  });

  final VrTrackedHandsSnapshot? trackedHands;
  final List<VrAirPaintStroke> strokes;
  final int paintRevision;
  final VrRoomBoundaryState? boundaryState;
  final VrRoomDepthGrid? depthGrid;
  final double eyeOffsetMeters;
  final Color activePaintColor;
  final bool airPaintActive;
  final String? grabbedObjectLabel;

  Offset? _project(vm.Vector3 headRel, Size size) {
    final depth = -headRel.z;
    if (!depth.isFinite || depth < 0.12 || depth > 4.5) return null;
    // Perspective projection assuming ~76° effective display HFOV.
    final focal = size.width * 0.68;
    final x = size.width * 0.5 + ((headRel.x - eyeOffsetMeters) / depth) * focal;
    final y = size.height * 0.5 - (headRel.y / depth) * focal;
    if (!x.isFinite || !y.isFinite) return null;
    return Offset(x, y);
  }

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

    // 2. Stereoscopic Air Paint 3D ribbons (supports 1-pt tap dots, smooth
    //    curves, and ARCore real-room Depth API occlusion behind furniture).
    final grid = depthGrid;
    for (final stroke in strokes) {
      if (stroke.points.isEmpty) continue;
      if (stroke.points.length == 1) {
        final pt = stroke.points.first;
        final p = _project(pt, size);
        if (p == null) continue;
        final occluded =
            grid != null &&
            size.width > 1 &&
            size.height > 1 &&
            grid.isVirtualPointOccluded(
              u: p.dx / size.width,
              v: p.dy / size.height,
              virtualDistanceMeters: -pt.z,
            );
        final alphaScale = occluded ? 0.16 : 1.0;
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
          if (grid != null &&
              size.width > 1 &&
              size.height > 1 &&
              grid.isVirtualPointOccluded(
                u: p2.dx / size.width,
                v: p2.dy / size.height,
                virtualDistanceMeters: -pt.z,
              )) {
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

    // 3. Stereoscopic Left & Right tracked 3D hands.
    final hands = trackedHands;
    if (hands == null || !hands.hasTrackedHand) return;
    if (hands.left != null && hands.left!.isTracked) {
      _paintHand(canvas, size, hands.left!, isRight: false);
    }
    if (hands.right != null && hands.right!.isTracked) {
      _paintHand(canvas, size, hands.right!, isRight: true);
    }
  }

  void _paintHand(
    Canvas canvas,
    Size size,
    VrTrackedHandSample hand, {
    required bool isRight,
  }) {
    final rel = hand.headRelativeMeters;
    final palm = _project(rel, size);
    if (palm == null) return;
    final depth = (-rel.z).clamp(0.20, 1.8);
    final scale = (0.55 / depth).clamp(0.45, 1.65);
    final palmRadius = 15.0 * scale;
    final baseColor = hand.isPinching
        ? (airPaintActive ? activePaintColor : const Color(0xFF34D399))
        : (isRight ? const Color(0xFF00E5FF) : const Color(0xFFA78BFA));

    // Soft halo around palm.
    canvas.drawCircle(
      palm,
      palmRadius * 1.45,
      Paint()
        ..color = baseColor.withValues(alpha: hand.isPinching ? 0.34 : 0.18)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 7.0),
    );

    // Palm ring.
    canvas.drawCircle(
      palm,
      palmRadius,
      Paint()
        ..color = baseColor.withValues(alpha: 0.24)
        ..style = PaintingStyle.fill,
    );
    canvas.drawCircle(
      palm,
      palmRadius,
      Paint()
        ..color = baseColor.withValues(alpha: 0.92)
        ..style = PaintingStyle.stroke
        ..strokeWidth = hand.isPinching ? 2.4 : 1.6,
    );

    // If MediaPipe 21-point landmarks are available, render the true articulated
    // finger skeleton around the stereo-projected palm anchor.
    final lm21 = hand.landmarks21Normalized;
    if (lm21 != null && lm21.length == 21) {
      final anchor = (lm21[0] + lm21[9]) * 0.5;
      final skeletonScale = palmRadius * 14.0;
      Offset ptFor(int idx) {
        final p = lm21[idx];
        return Offset(
          palm.dx + (p.x - anchor.x) * skeletonScale,
          palm.dy + (p.y - anchor.y) * skeletonScale,
        );
      }

      const chains = <List<int>>[
        [0, 1, 2, 3, 4], // Thumb
        [0, 5, 6, 7, 8], // Index
        [0, 9, 10, 11, 12], // Middle
        [0, 13, 14, 15, 16], // Ring
        [0, 17, 18, 19, 20], // Pinky
      ];
      final activeTip = hand.isPinching
          ? (hand.activePinchFinger ?? VrPinchFinger.indexFinger)
                .tipLandmarkIndex
          : -1;
      final bonePaint = Paint()
        ..color = baseColor.withValues(alpha: 0.78)
        ..strokeWidth = 2.0 * scale
        ..strokeCap = StrokeCap.round;
      for (final chain in chains) {
        for (var k = 0; k < chain.length - 1; k++) {
          canvas.drawLine(ptFor(chain[k]), ptFor(chain[k + 1]), bonePaint);
        }
      }
      for (var i = 0; i < 21; i++) {
        final isPinchTip = hand.isPinching && (i == 4 || i == activeTip);
        final isTip = i == 4 || i == 8 || i == 12 || i == 16 || i == 20;
        canvas.drawCircle(
          ptFor(i),
          (isPinchTip ? 4.8 : (isTip ? 3.5 : 2.1)) * scale,
          Paint()..color = isPinchTip ? Colors.white : baseColor,
        );
      }
      _paintBrushAndDepthReticle(canvas, size, hand, palm, scale, baseColor);
      return;
    }

    // Five articulated fingertip rays radiating naturally from the palm.
    final mirror = isRight ? 1.0 : -1.0;
    const angles = <double>[-0.82, -0.36, 0.0, 0.34, 0.68];
    const lengths = <double>[0.85, 1.25, 1.38, 1.22, 0.96];
    final activeFinger = hand.activePinchFinger ?? VrPinchFinger.indexFinger;
    final activeFingerIdx = switch (activeFinger) {
      VrPinchFinger.indexFinger => 1,
      VrPinchFinger.middleFinger => 2,
      VrPinchFinger.ringFinger => 3,
      VrPinchFinger.pinkyFinger => 4,
    };
    final pinchClosure = hand.maxPinchStrength;
    for (var i = 0; i < 5; i++) {
      var angle = angles[i] * mirror - math.pi / 2;
      if (i == 0 || i == activeFingerIdx) {
        // Pull thumb and active pinching finger together smoothly.
        final targetAngle =
            ((angles[0] + angles[activeFingerIdx]) * 0.5) * mirror -
            math.pi / 2;
        angle = angle + (targetAngle - angle) * pinchClosure * 0.72;
      }
      final len = palmRadius * 1.65 * lengths[i];
      final tip = Offset(
        palm.dx + math.cos(angle) * len,
        palm.dy + math.sin(angle) * len,
      );
      canvas.drawLine(
        palm,
        tip,
        Paint()
          ..color = baseColor.withValues(alpha: 0.65)
          ..strokeWidth = 2.0 * scale
          ..strokeCap = StrokeCap.round,
      );
      canvas.drawCircle(
        tip,
        (i == 0 || i == activeFingerIdx ? 4.2 : 3.2) * scale,
        Paint()
          ..color = (hand.isPinching && (i == 0 || i == activeFingerIdx))
              ? Colors.white
              : baseColor,
      );
    }
    _paintBrushAndDepthReticle(canvas, size, hand, palm, scale, baseColor);
  }

  void _paintBrushAndDepthReticle(
    Canvas canvas,
    Size size,
    VrTrackedHandSample hand,
    Offset palm,
    double scale,
    Color baseColor,
  ) {
    final tipScreen = _project(hand.pinchTipHeadRelativeMeters, size) ?? palm;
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
    }

    final depthCm = (hand.palmDepthMeters * 100).round();
    final label = grabbedObjectLabel != null && hand.isIndexPinching
        ? '🤏 $grabbedObjectLabel · ${depthCm}cm'
        : (airPaintActive
              ? (hand.isIndexPinching
                    ? '🖌️ Pintando · ${depthCm}cm'
                    : '🖌️ ${depthCm}cm')
              : '${depthCm}cm');
    final tp = TextPainter(
      text: TextSpan(
        text: label,
        style: TextStyle(
          color: Colors.white.withValues(alpha: 0.92),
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
      Offset(palm.dx - tp.width * 0.5, palm.dy + 19.0 * scale),
    );
  }

  @override
  bool shouldRepaint(covariant _VrMixedRealityHandsPainter oldDelegate) =>
      oldDelegate.trackedHands != trackedHands ||
      oldDelegate.strokes != strokes ||
      oldDelegate.paintRevision != paintRevision ||
      oldDelegate.boundaryState != boundaryState ||
      oldDelegate.depthGrid != depthGrid ||
      oldDelegate.eyeOffsetMeters != eyeOffsetMeters ||
      oldDelegate.activePaintColor != activePaintColor ||
      oldDelegate.airPaintActive != airPaintActive ||
      oldDelegate.grabbedObjectLabel != grabbedObjectLabel;
}
