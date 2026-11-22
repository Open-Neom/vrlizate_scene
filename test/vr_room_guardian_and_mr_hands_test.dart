import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vector_math/vector_math.dart' as vm;
import 'package:vrlizate_scene/vrlizate_scene.dart';

void main() {
  group('VrRoomBoundaryGuardian', () {
    test('detects real floor Y and raises smooth proximity warning near vertical walls', () {
      final guardian = VrRoomBoundaryGuardian(
        warningRadiusMeters: 0.70,
        criticalRadiusMeters: 0.30,
      );
      guardian.updatePlanes([
        VrRoomPlane(
          id: 'floor',
          isVertical: false,
          center: vm.Vector3(0, -1.55, 0),
          extentX: 3.0,
          extentZ: 3.0,
          normal: vm.Vector3(0, 1, 0),
        ),
        VrRoomPlane(
          id: 'north_wall',
          isVertical: true,
          center: vm.Vector3(0, 0.5, -1.2),
          extentX: 2.0,
          extentZ: 0.1,
          normal: vm.Vector3(0, 0, 1),
        ),
      ]);

      final safe = guardian.evaluate(vm.Vector3(0, 0, 1.0));
      expect(safe.floorY, closeTo(-1.55, 1e-6));
      expect(safe.hasWarning, isFalse);

      // Move close to north wall (center at z = -1.2, halfSpan = 0.9 -> edge ~ -0.3)
      final warn = guardian.evaluate(vm.Vector3(0, 0, 0.20));
      expect(warn.hasWarning, isTrue);
      expect(warn.isCritical, isFalse);

      final critical = guardian.evaluate(vm.Vector3(0, 0, -0.15));
      expect(critical.isCritical, isTrue);
      expect(critical.warningOpacity, closeTo(1.0, 1e-6));
    });
  });

  group('VrMixedRealityHandsAndPaintOverlay', () {
    testWidgets('renders stereo hands, air paint strokes, boundary grid and floating MR bar', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(920, 420));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      var toggled = false;
      final snapshot = VrTrackedHandsSnapshot(
        left: VrTrackedHandSample(
          headRelativeMeters: vm.Vector3(-0.22, -0.05, -0.52),
          confidence: 0.85,
          raised: true,
        ),
        right: VrTrackedHandSample(
          headRelativeMeters: vm.Vector3(0.20, 0.04, -0.48),
          confidence: 0.90,
          raised: true,
          pinchStrength: 0.92,
        ),
        timestampMicros: 1000,
        sourceLabel: 'Fusión Visor Fisheye + Joystick 2D',
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: VrMixedRealityHandsAndPaintOverlay(
              stereoSplit: true,
              trackedHands: snapshot,
              airPaintActive: true,
              airPaintStrokes: [
                VrAirPaintStroke(
                  color: const Color(0xFF00E5FF),
                  points: [
                    vm.Vector3(0.0, 0.0, -0.55),
                    vm.Vector3(0.12, 0.08, -0.52),
                  ],
                ),
              ],
              passthroughMix: 1.0,
              visorFovBadge: 'Fisheye 120° (0.6x)',
              dualCameraSummary: 'Coincidencia 92%',
              showFloatingMrBar: true,
              onToggleAirPaint: () => toggled = true,
            ),
          ),
        ),
      );
      await tester.pump();

      expect(
        find.byKey(const ValueKey('vr_mr_hands_paint_stereo')),
        findsOneWidget,
      );
      // Stereo bar renders in both left & right eyes.
      expect(
        find.byKey(const ValueKey('vr_mr_floating_menu_bar')),
        findsNWidgets(2),
      );
      expect(find.textContaining('Fisheye 120°'), findsNWidgets(2));

      // Verify mono 1D mode exposes tappable MR controls.
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: VrMixedRealityHandsAndPaintOverlay(
              stereoSplit: false,
              trackedHands: snapshot,
              airPaintActive: false,
              passthroughMix: 0.5,
              showFloatingMrBar: true,
              onToggleAirPaint: () => toggled = true,
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('vr_mr_toggle_air_paint')));
      expect(toggled, isTrue);
    });
  });
}
