import 'package:flutter/material.dart';
import 'package:flutter_scene/scene.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vector_math/vector_math.dart' as vm;
import 'package:vrlizate_scene/vrlizate_scene.dart';

void main() {
  group('VrHandPinchGrabController 3D grab, depth move, and release', () {
    test('grabs touched node and moves it in X, Y, and metric depth Z', () {
      final rig = StereoHeadRig(eyeCenter: vm.Vector3(0, 1.6, 0));
      final node = Node(
        name: 'interactive_cube',
        localTransform: vm.Matrix4.translationValues(0, 1.6, -2.0),
      );
      final grabber = VrHandPinchGrabController();

      // 1. Engage Index Pinch at depth 0.50 m -> grabs node.
      final start = grabber.update(
        rig: rig,
        trackedHands: VrTrackedHandsSnapshot(
          timestampMicros: 1000,
          right: VrTrackedHandSample(
            headRelativeMeters: vm.Vector3(0.10, 0.0, -0.50),
            pinchTipHeadRelativeMeters: vm.Vector3(0.10, 0.0, -0.50),
            palmDepthMeters: 0.50,
            confidence: 0.92,
            raised: true,
            pinchStrength: 0.90,
            activePinchFinger: VrPinchFinger.indexFinger,
            fingerPinchStrengths: const {VrPinchFinger.indexFinger: 0.90},
          ),
        ),
        pickTarget: () => node,
      );
      expect(start, isNotNull);
      expect(start!.phase, VrPinchGrabPhase.start);
      expect(start.nodeName, 'interactive_cube');
      expect(grabber.isGrabbing, isTrue);

      // 2. Move hand right (+0.10 m), up (+0.08 m), and push farther forward
      //    in depth (0.50 m -> 0.70 m, +0.20 m depth).
      final moved = grabber.update(
        rig: rig,
        trackedHands: VrTrackedHandsSnapshot(
          timestampMicros: 33000,
          right: VrTrackedHandSample(
            headRelativeMeters: vm.Vector3(0.20, 0.08, -0.70),
            pinchTipHeadRelativeMeters: vm.Vector3(0.20, 0.08, -0.70),
            palmDepthMeters: 0.70,
            confidence: 0.92,
            raised: true,
            pinchStrength: 0.88,
            activePinchFinger: VrPinchFinger.indexFinger,
            fingerPinchStrengths: const {VrPinchFinger.indexFinger: 0.88},
          ),
        ),
        pickTarget: () => null,
      );
      expect(moved, isNotNull);
      expect(moved!.phase, VrPinchGrabPhase.move);
      final newPos = node.localTransform.getTranslation();
      // Lateral movement along screenRight, upward along +Y, pushed deeper along forward (-Z).
      expect(newPos.y, greaterThan(1.75));
      expect(newPos.z, lessThan(-2.30));
      expect(moved.depthDeltaMeters, closeTo(0.20, 1e-4));

      // 3. Release pinch -> leaves node at new 3D position and emits end.
      final released = grabber.update(
        rig: rig,
        trackedHands: VrTrackedHandsSnapshot(
          timestampMicros: 66000,
          right: VrTrackedHandSample(
            headRelativeMeters: vm.Vector3(0.20, 0.08, -0.70),
            palmDepthMeters: 0.70,
            confidence: 0.92,
            raised: true,
            pinchStrength: 0.10,
          ),
        ),
        pickTarget: () => node,
      );
      expect(released, isNotNull);
      expect(released!.phase, VrPinchGrabPhase.end);
      expect(grabber.isGrabbing, isFalse);
      expect(node.localTransform.getTranslation().z, closeTo(newPos.z, 1e-5));
    });

    test('blocks grabbing static structural scenery nodes by default', () {
      final rig = StereoHeadRig();
      final floor = Node(name: 'plaza_ground_floor');
      final grabber = VrHandPinchGrabController();
      final res = grabber.update(
        rig: rig,
        trackedHands: VrTrackedHandsSnapshot(
          timestampMicros: 1000,
          right: VrTrackedHandSample(
            headRelativeMeters: vm.Vector3(0, 0, -0.5),
            confidence: 0.9,
            pinchStrength: 0.95,
          ),
        ),
        pickTarget: () => floor,
      );
      expect(res, isNull);
      expect(grabber.isGrabbing, isFalse);
    });

    test(
      'resolveGrabTarget maps a child grab handle to its giant 3D panel root while preserving scale',
      () {
        final rig = StereoHeadRig(eyeCenter: vm.Vector3(0, 1.6, 0));
        final panelRoot = Node(
          name: 'vr_library_root',
          localTransform: vm.Matrix4.translationValues(0, 1.67, -2.9)
            ..scaleByVector3(vm.Vector3.all(0.88)),
        );
        final grabHandle = Node(name: 'library_move_handle');
        panelRoot.add(grabHandle);
        final grabber = VrHandPinchGrabController();

        final start = grabber.update(
          rig: rig,
          trackedHands: VrTrackedHandsSnapshot(
            timestampMicros: 1000,
            right: VrTrackedHandSample(
              headRelativeMeters: vm.Vector3(0.0, 0.0, -0.50),
              pinchTipHeadRelativeMeters: vm.Vector3(0.0, 0.0, -0.50),
              palmDepthMeters: 0.50,
              confidence: 0.94,
              raised: false, // resting-hand pinch also works!
              pinchStrength: 0.92,
              activePinchFinger: VrPinchFinger.indexFinger,
              fingerPinchStrengths: const {VrPinchFinger.indexFinger: 0.92},
            ),
          ),
          pickTarget: () => grabHandle,
          canGrabNode: (n) => n.name == 'library_move_handle',
          resolveGrabTarget: (n) =>
              n.name == 'library_move_handle' ? panelRoot : n,
        );
        expect(start, isNotNull);
        expect(start!.phase, VrPinchGrabPhase.start);
        expect(start.nodeName, 'vr_library_root');

        final move = grabber.update(
          rig: rig,
          trackedHands: VrTrackedHandsSnapshot(
            timestampMicros: 33000,
            right: VrTrackedHandSample(
              headRelativeMeters: vm.Vector3(0.12, 0.06, -0.60),
              pinchTipHeadRelativeMeters: vm.Vector3(0.12, 0.06, -0.60),
              palmDepthMeters: 0.60,
              confidence: 0.94,
              raised: false,
              pinchStrength: 0.90,
              activePinchFinger: VrPinchFinger.indexFinger,
              fingerPinchStrengths: const {VrPinchFinger.indexFinger: 0.90},
            ),
          ),
          pickTarget: () => null,
        );
        expect(move, isNotNull);
        expect(move!.phase, VrPinchGrabPhase.move);
        // Handle itself stayed anchored at local origin; root moved and kept 0.88 scale!
        expect(grabHandle.localTransform.getTranslation().length, closeTo(0, 1e-6));
        expect(panelRoot.localTransform.getTranslation().y, greaterThan(1.80));
        expect(panelRoot.localTransform.getMaxScaleOnAxis(), closeTo(0.88, 1e-4));
      },
    );
  });

  testWidgets(
    'VrMixedRealityHandsAndPaintOverlay repaints on paintRevision with 1-pt & multi-pt Air Paint strokes',
    (tester) async {
      final strokes = <VrAirPaintStroke>[
        VrAirPaintStroke(
          color: const Color(0xFF00E5FF),
          points: [vm.Vector3(0.0, 0.0, -0.50)],
        ),
      ];
      final hands = VrTrackedHandsSnapshot(
        timestampMicros: 5000,
        airPaintActive: true,
        right: VrTrackedHandSample(
          headRelativeMeters: vm.Vector3(0.05, 0.0, -0.45),
          pinchTipHeadRelativeMeters: vm.Vector3(0.04, 0.02, -0.45),
          palmDepthMeters: 0.45,
          confidence: 0.95,
          raised: true,
          pinchStrength: 0.92,
          activePinchFinger: VrPinchFinger.indexFinger,
          fingerPinchStrengths: const {VrPinchFinger.indexFinger: 0.92},
        ),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: VrMixedRealityHandsAndPaintOverlay(
              stereoSplit: true,
              trackedHands: hands,
              airPaintStrokes: strokes,
              paintRevision: 1,
              airPaintActive: true,
              activePaintColor: const Color(0xFF00E5FF),
            ),
          ),
        ),
      );
      expect(
        find.byKey(const ValueKey('vr_mr_hands_paint_stereo')),
        findsOneWidget,
      );

      // Mutate strokes in-place and bump paintRevision (mirrors VrSpatialTrackingService).
      strokes.first.points.add(vm.Vector3(0.08, 0.04, -0.44));
      strokes.first.points.add(vm.Vector3(0.14, 0.09, -0.43));
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: VrMixedRealityHandsAndPaintOverlay(
              stereoSplit: true,
              trackedHands: hands,
              airPaintStrokes: strokes,
              paintRevision: 2,
              airPaintActive: true,
              activePaintColor: const Color(0xFF00E5FF),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(
        find.byKey(const ValueKey('vr_mr_hands_paint_stereo')),
        findsOneWidget,
      );
    },
  );
}
