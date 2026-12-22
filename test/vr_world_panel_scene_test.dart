import 'package:flutter/material.dart';
import 'package:flutter_scene/scene.dart' hide Material;
import 'package:flutter_test/flutter_test.dart';
import 'package:vector_math/vector_math.dart' as vm;
import 'package:vrlizate_scene/vrlizate_scene.dart';

import 'support/initialize_test_scene.dart';

class _Source implements VrSpatialPoseSource, VrSceneHandPoseBridge {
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
    'world panel stays anchored, occludes, receives one touch and can be grabbed',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1000, 600));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await initializeTestScene(tester);
      final scene = Scene()..environment = EnvironmentMap.empty();
      final rig = StereoHeadRig()..eyeCenter.setValues(0, 1.62, 0);
      var eventTimeUs = 1000000;
      final arbiter = VrInputArbiter(clock: () => eventTimeUs),
          source = _Source();
      var taps = 0, closed = 0, underlyingTaps = 0;
      final visibility = <bool>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: VrSpatialTrackingScope(
              source: source,
              enabled: false,
              child: StereoSceneView(
                scene: scene,
                rig: rig,
                arbiter: arbiter,
                enableHaptics: false,
                showHomeControl: false,
                gazeEnabled: false,
                onGazeSelect: (_) => underlyingTaps++,
                onWorldPanelVisibilityChanged: visibility.add,
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      final sceneFinder = find.byType(SceneView);
      final ctx = tester.element(sceneFinder);
      final panel = VrWorldPanelHost.maybeOf(ctx)!;
      panel.open(
        id: 'settings',
        child: Material(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: TextButton(
                  onPressed: () => taps++,
                  child: const Text('Configuración'),
                ),
              ),
              Expanded(
                child: TextButton(
                  onPressed: () => taps += 10,
                  child: const Text('Apps'),
                ),
              ),
            ],
          ),
        ),
        onClosed: () => closed++,
      );
      for (var i = 0; i < 4; i++)
        await tester.pump(const Duration(milliseconds: 60));
      final node = panel.node!;
      final initial = panel.center!;
      vm.Vector3 local(double x, double y, [double z = 0]) =>
          node.globalTransform.transformed3(vm.Vector3(x, y, z));
      vm.Ray ray(vm.Vector3 target) => vm.Ray.originDirection(
        rig.eyeCenter.clone(),
        (target - rig.eyeCenter).normalized(),
      );
      // Usable stereo viewport in the S25 capture after the optical margins.
      const s25Eye = Size(1029, 974);
      final margin = (Offset.zero & s25Eye).deflate(s25Eye.shortestSide * .045);
      for (final eye in StereoEye.values) {
        for (final x in [-1.0, 1.0]) {
          for (final y in [
            -VrWorldPanelHost.height / 2,
            VrWorldPanelHost.height / 2 + VrWorldPanelHost.handleHeight,
          ]) {
            final corner = local(x * (VrWorldPanelHost.width + .018) / 2, y);
            expect(
              margin.contains(
                rig
                    .eyeCamera(eye)
                    .worldToScreen(corner, s25Eye.toSize2D())!
                    .toOffset(),
              ),
              isTrue,
              reason:
                  'All four corners including the grip need margin in ${eye.name}',
            );
          }
        }
      }
      final target = local(VrWorldPanelHost.width * .25, 0);
      expect(panel.hitTest(ray(target))!.uv.dx, closeTo(.75, .001));
      expect(panel.hitTest(ray(target))!.uv.dy, closeTo(.5, .001));
      final behind = vm.Ray.originDirection(
        local(.2, 0, -.10),
        vm.Vector3(0, 0, 1),
      );
      expect(panel.hitTest(behind), isNull);
      const eyeSize = Size2D(500, 600);
      final left = rig
          .eyeCamera(StereoEye.left)
          .worldToScreen(target, eyeSize)!;
      final right = rig
          .eyeCamera(StereoEye.right)
          .worldToScreen(target, eyeSize)!;
      expect((left.x - right.x).abs(), greaterThan(1));
      expect((left.y - right.y).abs(), lessThan(.1));
      final originPose = node.globalTransform.clone();
      rig.bodyYaw = .13;
      rig.eyeCenter.x += .07;
      final shifted = rig
          .eyeCamera(StereoEye.right)
          .worldToScreen(target, eyeSize)!;
      expect((shifted - right).length, greaterThan(12));
      expect(node.globalTransform, originPose);
      rig.eyeCenter.x -= .07;
      rig.bodyYaw = 0;
      // Forward an actual controller ray through the active scene's arbiter.
      void pointAt(vm.Vector3 at) => arbiter.emit(
        type: VrInputType.pointerMove,
        source: VrInputSource.remotePhone,
        data: {'forward': ray(at).direction},
      );
      pointAt(target);
      arbiter.emit(
        type: VrInputType.buttonA,
        source: VrInputSource.remotePhone,
      );
      arbiter.emit(
        type: VrInputType.trigger,
        source: VrInputSource.remotePhone,
        data: {'button': 'x'},
      );
      expect(taps, 0);
      arbiter.emit(type: VrInputType.select, source: VrInputSource.remotePhone);
      await tester.pump();
      expect(taps, 1);
      final blocker = Node(
        name: 'wall',
        mesh: Mesh(CuboidGeometry(vm.Vector3(.45, .45, .05)), UnlitMaterial()),
      )..position = rig.eyeCenter + (target - rig.eyeCenter) * .5;
      scene.root.add(blocker);
      expect(panel.hitTest(ray(target)), isNull);
      arbiter.emit(type: VrInputType.select, source: VrInputSource.remotePhone);
      expect(taps, 1);
      scene.root.remove(blocker);
      arbiter.emit(
        type: VrInputType.pointerMove,
        source: VrInputSource.remotePhone,
        active: false,
      );
      // Replay controlled fingertip positions through the production hand bridge.
      final tick = tester.widget<SceneView>(sceneFinder).onTick!;
      var ms = 1000;
      void hand(
        vm.Vector3 world,
        double strength, {
        int? frozen,
        bool rightHand = true,
        VrPinchFinger digit = VrPinchFinger.indexFinger,
      }) {
        ms += 35;
        final rel = world - rig.eyeCenter;
        final tip = vm.Vector3(
          rel.dot(rig.screenRight),
          rel.dot(rig.up),
          -rel.dot(rig.forward),
        );
        final sample = VrTrackedHandSample(
          headRelativeMeters: tip,
          pinchTipHeadRelativeMeters: tip,
          confidence: .99,
          captureTimestampMicros: (frozen ?? ms) * 1000,
          posture: VrHandPosture.pointing,
          fingerPinchStrengths: {digit: strength},
        );
        source.current = VrTrackedHandsSnapshot(
          timestampMicros: ms * 1000,
          left: rightHand ? null : sample,
          right: rightHand ? sample : null,
        );
        tick(Duration(milliseconds: ms), .035);
      }

      hand(local(-.2, 0, -.08), 0);
      hand(local(-.2, 0, -.002), 0);
      hand(local(-.2, 0, .002), 0);
      expect(
        taps,
        1,
        reason: 'emerging through the back cannot press a button',
      );
      hand(local(-.2, 0, .05), 0);
      hand(local(-.2, 0, .002), 0);
      hand(local(-.2, 0, .001), 0);
      hand(local(-.2, 0, .04), 0);
      await tester.pump();
      expect(
        taps,
        11,
        reason: 'one physical push on the right half, shared by both eyes',
      );
      final railY =
          VrWorldPanelHost.height * .5 + VrWorldPanelHost.handleHeight * .5;
      hand(local(0, railY, .03), 0);
      hand(local(0, railY, .008), .62);
      expect(panel.isGrabbed, isTrue);
      final anchor = local(0, railY, .008), delta = vm.Vector3(.10, .04, -.06);
      hand(anchor + delta, .62);
      hand(anchor + delta, 0);
      expect(panel.isGrabbed, isFalse);
      final moved = panel.center!;
      expect((moved - initial - delta).length, lessThan(.002));
      hand(local(0, railY, .02), 0);
      hand(local(0, railY, .01), .62);
      final stamp = ms;
      for (var i = 0; i < 9; i++) hand(anchor + delta * 3, .62, frozen: stamp);
      expect(panel.isGrabbed, isFalse);
      expect((moved - panel.center!).length, lessThan(.002));
      expect(taps, 11);
      final beamTip = local(.035, -.03, .36);
      hand(beamTip, 0);
      final hit = panel.lastHit;
      expect(
        hit,
        isNotNull,
        reason: 'the optical beam reaches the displaced panel from a distance',
      );
      expect(hit!.handle, isFalse);
      hand(beamTip, .62, digit: VrPinchFinger.ringFinger);
      hand(beamTip, .55, digit: VrPinchFinger.pinkyFinger);
      await tester.pump();
      expect(taps, 11, reason: 'switching fingertips cannot release the panel');
      hand(beamTip, 0);
      await tester.pump();
      expect(
        taps,
        11 + (hit.uv.dx < .5 ? 1 : 10),
        reason: 'the ray clicks once from outside direct-touch range',
      );
      // The other hand can grab the same handle. Changing fingers must not
      // end its ownership, and a controller may not steal an active pinch.
      final beforeLeft = panel.center!, beforeTaps = taps;
      final leftAnchor = local(0, railY, .012);
      final dragLeft = vm.Vector3(-.08, .03, .04);
      hand(leftAnchor, 0, rightHand: false);
      hand(leftAnchor, .64, rightHand: false, digit: VrPinchFinger.ringFinger);
      expect(panel.isGrabbed, isTrue);
      arbiter.emit(type: VrInputType.select, source: VrInputSource.remotePhone);
      hand(
        leftAnchor + dragLeft,
        .58,
        rightHand: false,
        digit: VrPinchFinger.pinkyFinger,
      );
      expect(panel.isGrabbed, isTrue);
      hand(leftAnchor + dragLeft, 0, rightHand: false);
      expect(panel.isGrabbed, isFalse);
      expect((panel.center! - beforeLeft - dragLeft).length, lessThan(.002));
      expect(taps, beforeTaps);
      source.current = null;
      eventTimeUs += 500000;
      // B closes the surface, restores the same scene and dispatches no gameplay selection.
      arbiter.emit(type: VrInputType.back, source: VrInputSource.gamepad);
      expect(panel.isOpen, isFalse);
      expect(node.parent, isNull);
      expect(underlyingTaps, 0);
      expect(closed, 1);
      rig.eyeCenter.y = 20;
      panel.open(
        id: 'high-altitude',
        child: const ColoredBox(color: Colors.blue),
      );
      expect(panel.center!.y, closeTo(19.88, .001));
      final highNode = panel.node!, start = panel.center!;
      final highRail = highNode.globalTransform.transformed3(
        vm.Vector3(0, railY, 0),
      );
      pointAt(highRail);
      arbiter.emit(type: VrInputType.grip, source: VrInputSource.remotePhone);
      expect(panel.isGrabbed, isTrue);
      void depth(double y) => arbiter.emit(
        type: VrInputType.navigate,
        source: VrInputSource.remotePhone,
        data: {'y': y},
        active: y != 0,
      );
      depth(1);
      for (var i = 0; i < 5; i++) {
        ms += 40;
        tick(Duration(milliseconds: ms), .04);
      }
      final far = panel.center!;
      expect(
        (far - rig.eyeCenter).length,
        greaterThan((start - rig.eyeCenter).length + .10),
      );
      // Refresh the laser while moving, as the physical joystick does.
      pointAt(highRail);
      depth(-1);
      for (var i = 0; i < 10; i++) {
        ms += 40;
        tick(Duration(milliseconds: ms), .04);
      }
      expect(
        (panel.center! - rig.eyeCenter).length,
        lessThan((start - rig.eyeCenter).length - .06),
      );
      depth(0);
      arbiter.emit(
        type: VrInputType.grip,
        source: VrInputSource.remotePhone,
        active: false,
      );
      expect(panel.isGrabbed, isFalse);
      panel.close();

      // No laser or simulated hands. The right stick must reach the handle,
      // then translate the window while the left stick adjusts depth.
      rig.eyeCenter.y = 1.62;
      panel.open(
        id: 'apps',
        child: const ColoredBox(color: Colors.teal),
      );
      final beforeStick = panel.center!, eye = rig.eyeCenter.clone();
      void frames(int n) {
        for (var i = 0; i < n; i++) {
          ms += 40;
          eventTimeUs += 40000;
          tick(Duration(milliseconds: ms), .04);
        }
      }

      void phone({
        double x = 0,
        double y = 0,
        double away = 0,
        bool cancel = false,
      }) => arbiter.emit(
        source: VrInputSource.remotePhone,
        type: VrInputType.navigate,
        active: x != 0 || y != 0 || away != 0,
        data: {'lookX': x, 'lookY': y, 'stickY': away, 'cancelGrab': cancel},
      );
      void select() => arbiter.emit(
        type: VrInputType.select,
        source: VrInputSource.remotePhone,
      );
      arbiter.emit(
        type: VrInputType.pointerMove,
        source: VrInputSource.remotePhone,
        active: false,
      );
      phone(y: 1);
      frames(12);
      phone();
      expect(panel.lastHit?.handle, isTrue);
      select();
      expect(panel.isGrabbed, isTrue);
      phone(x: 1, y: -.5, away: 1);
      frames(5);
      phone();
      final placed = panel.center!;
      expect((placed - beforeStick).dot(rig.screenRight), greaterThan(.07));
      expect(placed.y, lessThan(beforeStick.y - .03));
      expect(
        (placed - eye).length,
        greaterThan((beforeStick - eye).length + .10),
      );
      expect((rig.eyeCenter - eye).length, lessThan(.001));
      select();
      expect(panel.isGrabbed, isFalse);
      frames(3);
      expect(panel.center!, placed);
      select();
      expect(panel.isGrabbed, isTrue);
      phone(cancel: true);
      expect(panel.isGrabbed, isFalse);
      expect(panel.center!, placed);
      expect(underlyingTaps, 0);
      panel.close();
      expect(visibility, [true, false, true, false, true, false]);

      // Physical gamepads send each stick separately. Releasing one must
      // not cancel the other, or start walking in the active world.
      eventTimeUs += 500000;
      panel.open(
        id: 'gamepad',
        child: const ColoredBox(color: Colors.teal),
      );
      void stick(VrGamepadStick side, double x, double y) => arbiter.emit(
        source: VrInputSource.gamepad,
        type: VrInputType.navigate,
        data: {'stick': side, 'x': x, 'y': y},
        active: x != 0 || y != 0,
      );
      stick(VrGamepadStick.right, 0, 1);
      frames(13);
      stick(VrGamepadStick.right, 0, 0);
      expect(panel.lastHit?.handle, isTrue);
      arbiter.emit(type: VrInputType.select, source: VrInputSource.gamepad);
      expect(panel.isGrabbed, isTrue);
      stick(VrGamepadStick.left, 0, 1);
      stick(VrGamepadStick.right, -1, 0);
      frames(4);
      stick(VrGamepadStick.right, 0, 0);
      final afterRight = panel.center!;
      frames(4);
      stick(VrGamepadStick.left, 0, 0);
      expect(
        (panel.center! - eye).length,
        greaterThan((afterRight - eye).length + .09),
      );
      expect((panel.center! - eye).dot(rig.screenRight), lessThan(-.05));
      arbiter.emit(type: VrInputType.select, source: VrInputSource.gamepad);
      expect(panel.isGrabbed, isFalse);
      expect((rig.eyeCenter - eye).length, lessThan(.001));
      expect(underlyingTaps, 0);
      arbiter.emit(type: VrInputType.back, source: VrInputSource.gamepad);
      expect(panel.isOpen, isFalse);
      panel.open(
        id: 'again',
        child: const ColoredBox(color: Colors.green),
      );
      arbiter.emit(type: VrInputType.back, source: VrInputSource.gamepad);
      expect(
        panel.isOpen,
        isFalse,
        reason: 'B may arrive as a press-only action',
      );
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 15));
    },
    skip: !const bool.fromEnvironment('VRLIZATE_SCENE_GPU_TEST'),
  );
}
