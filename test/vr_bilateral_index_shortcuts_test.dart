import 'package:flutter/material.dart';
import 'package:flutter_scene/scene.dart' hide Material;
import 'package:flutter_test/flutter_test.dart';
import 'package:vector_math/vector_math.dart' as vm;
import 'package:vrlizate_scene/vrlizate_scene.dart';

class _OpticalSource implements VrSpatialPoseSource, VrSceneHandPoseBridge {
  VrTrackedHandsSnapshot? current;
  @override
  VrTrackedHandsSnapshot? sampleTrackedHands() => current;
  @override
  Stream<VrSpatialPose> get poses => const Stream.empty();
  @override
  Future<void> start() async {}
  @override
  Future<void> stop() async {}
}

void main() {
  testWidgets(
    'anatomical index holds, clicks and drags share the live scene input path',
    (tester) async {
      await tester.runAsync(Scene.initializeStaticResources);
      expect(Scene.isReadyToRender, isTrue);
      final source = _OpticalSource();
      final laser = VrHandLaserController();
      final arbiter = VrInputArbiter();
      final events = <VrPinchGestureKind>[];
      final holds = <ControllerHand>[];
      final backHolds = <bool>[];
      final selections = <VrInputSource>[];
      BuildContext? shortcutContext;
      vrOnHandIndexHoldCommit = (hand, context) {
        holds.add(hand);
        shortcutContext = context;
      };
      vrOnHandBackHoldCommit = () => backHolds.add(true);
      addTearDown(() {
        vrOnHandIndexHoldCommit = null;
        vrOnHandBackHoldCommit = null;
        vrIsSystemModalOpen = null;
        vrSharedMudraEngine.reset();
        laser.dispose();
      });
      arbiter.addListener((e) {
        if (e.type == VrInputType.select && e.active) selections.add(e.source);
      }, first: true);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: VrSpatialTrackingScope(
              source: source,
              enabled: false,
              child: VrHandLaserScope(
                controller: laser,
                child: StereoSceneView(
                  scene: Scene()..environment = EnvironmentMap.empty(),
                  arbiter: arbiter,
                  gazeEnabled: false,
                  enableHaptics: false,
                  showHomeControl: false,
                  onHandPinchEvent: (e, _, _) => events.add(e.kind),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      final tick = tester.widget<SceneView>(find.byType(SceneView)).onTick!;
      var now = 0;
      void frame({
        double? left,
        double? right,
        int? stamp,
        double x = 0,
        double z = -.42,
        bool stampMissing = false,
        VrHandPosture posture = VrHandPosture.pinch,
      }) {
        now += 40;
        VrTrackedHandSample? hand(double? strength) => strength == null
            ? null
            : VrTrackedHandSample(
                headRelativeMeters: vm.Vector3(x, -.06, z),
                confidence: .98,
                captureTimestampMicros: stampMissing
                    ? null
                    : (stamp ?? now) * 1000,
                posture: posture,
                fingerPinchStrengths: {VrPinchFinger.indexFinger: strength},
              );
        source.current = VrTrackedHandsSnapshot(
          timestampMicros: now * 1000,
          left: hand(left),
          right: hand(right),
          sourceLabel: 'Visor',
        );
        tick(Duration(milliseconds: now), .040);
      }

      // Empty space: neither hand needs to point, see a mesh or share an eye.
      frame(right: 0);
      for (var i = 0; i < 12; i++) frame(right: .39);
      expect(vrActiveHandHoldHud.value.label, 'Apps');
      for (var i = 0; i < 30; i++) frame(right: .39);
      expect(holds, [ControllerHand.right]);
      expect(
        ModalRoute.of(shortcutContext!),
        same(ModalRoute.of(tester.element(find.byType(StereoSceneView)))),
      );
      frame(right: .15);
      expect(events.where((e) => e == VrPinchGestureKind.tap), isEmpty);
      // Widget-owned press may still charge a shortcut; its release does not pick a mesh.
      laser.hitWidget = (_, _) => true;
      frame(left: 0);
      for (var i = 0; i < 12; i++) frame(left: .39);
      expect(vrActiveHandHoldHud.value.label, 'Configuración');
      for (var i = 0; i < 15; i++) frame(left: .39);
      frame(left: .15);
      expect(holds, [ControllerHand.right, ControllerHand.left]);
      expect(selections, isEmpty);
      laser.hitWidget = null;
      frame(right: 0);
      for (var i = 0; i < 9; i++) frame(right: .39);
      frame(right: .15);
      expect(events.where((e) => e == VrPinchGestureKind.tap), hasLength(1));
      for (var i = 0; i < 15; i++) frame(right: 0);
      // Frozen capture with decaying strength and then reopen after dropout.
      frame(right: .39);
      final frozen = now;
      for (var i = 0; i < 26; i++)
        frame(right: i.isEven ? .39 : 0, stamp: frozen);
      for (var i = 0; i < 24; i++) frame(right: .39);
      frame(right: 0);
      expect(holds, hasLength(2));
      expect(events.where((e) => e == VrPinchGestureKind.tap), hasLength(1));
      for (var i = 0; i < 8; i++) frame(left: .39);
      frame();
      for (var i = 0; i < 22; i++) frame(left: .39);
      frame(left: 0);
      expect(holds, hasLength(2));
      for (var i = 0; i < 24; i++) frame(left: .39, stampMissing: true);
      frame(left: 0);
      expect(holds, hasLength(2));
      // The fist, two-finger locomotion and blocked system modal reserve their inputs.
      for (final otherPose in [VrHandPosture.fist, VrHandPosture.peace]) {
        for (var i = 0; i < 25; i++) frame(right: .9, posture: otherPose);
        frame(right: 0);
      }
      vrIsSystemModalOpen = () => true;
      for (var i = 0; i < 25; i++) frame(left: .39);
      frame(left: 0);
      vrIsSystemModalOpen = null;
      expect(holds, hasLength(2));
      // A depth-only deliberate drag should remain a drag even when held >720 ms.
      frame(right: 0);
      frame(right: .8);
      for (var i = 0; i < 25; i++) frame(right: .8, z: -.52);
      frame(right: 0);
      expect(events, contains(VrPinchGestureKind.dragStart));
      expect(events, contains(VrPinchGestureKind.dragEnd));
      expect(holds, hasLength(2));
      expect(backHolds, isEmpty);
      frame(left: 0);
      frame(left: .39);
      frame(left: 0);
      for (var i = 0; i < 23; i++) frame(left: .39);
      frame(left: 0);
      expect(holds, [
        ControllerHand.right,
        ControllerHand.left,
        ControllerHand.left,
      ]);
      expect(backHolds, isEmpty);
      // Older hosts still map tap followed by hold to their Back hook.
      vrOnHandIndexHoldCommit = null;
      frame(right: 0);
      frame(right: .9);
      frame(right: 0);
      for (var i = 0; i < 23; i++) frame(right: .9);
      frame(right: 0);
      expect(backHolds, [true]);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 15));
    },
    skip: !const bool.fromEnvironment('VRLIZATE_SCENE_GPU_TEST'),
  );
}
