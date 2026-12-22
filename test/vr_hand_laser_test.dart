import 'dart:ui' as ui;
import 'dart:typed_data';

import 'package:flutter/material.dart' show Size, Offset;
import 'package:flutter_scene/scene.dart'
    show Geometry, Mesh, Node, UnlitMaterial, VertexSpace, raycastNode;
// ignore: depend_on_referenced_packages, implementation_imports
import 'package:scene_core/src/gpu/gpu.dart'
    as gpu
    show IndexType, PrimitiveType;
import 'package:flutter_test/flutter_test.dart';
import 'package:vector_math/vector_math.dart' as vm;
import 'package:vrlizate/vrlizate.dart'
    show
        ControllerHand,
        VrHandPosture,
        VrInputArbiter,
        VrInputSource,
        VrInputType,
        VrPinchFinger,
        VrPinchGestureKind,
        VrPinchTapAndTypeDetector;
import 'package:vrlizate_scene/src/vr_hand_laser.dart';
import 'package:vrlizate_scene/src/vr_lens_warp_post_process.dart';
import 'package:vrlizate_scene/src/vr_viewer_profile.dart';
import 'package:vrlizate_scene/src/vr_scene_input_controller.dart';
import 'package:vrlizate_scene/vrlizate_scene.dart'
    show StereoHeadRig, StereoEye, VrHandCameraProjection, VrTrackedHandSample;

/// CPU triangle data avoids uploading a vertex buffer in the desktop test runner.
/// World transforms, intersection and hit selection use flutter_scene.raycastNode.
class _CpuTriangle extends Fake implements Geometry {
  final _positions = Float32List.fromList([
    -.16,
    -.16,
    0,
    .16,
    -.16,
    0,
    0,
    .16,
    0,
  ]);
  @override
  get localBounds => null;
  @override
  VertexSpace get vertexSpace => VertexSpace.model;
  @override
  get primitiveType => gpu.PrimitiveType.triangle;
  @override
  get cpuMeshData => (
    vertices: null,
    positions: _positions,
    texCoords: null,
    indices: null,
    indexType: gpu.IndexType.int16,
    vertexCount: 3,
    indexCount: 0,
  );
}

VrTrackedHandSample hand({
  double pinch = 0,
  double confidence = 1,
  VrHandPosture posture = VrHandPosture.pointing,
  int capture = 10,
}) {
  final joints = List.generate(21, (_) => vm.Vector3.zero());
  joints[5] = vm.Vector3(0, 0, -.03);
  joints[8] = vm.Vector3(.02, 0, .04);
  joints[4] = joints[8].clone();
  return VrTrackedHandSample(
    headRelativeMeters: vm.Vector3(.15, -.10, -.45),
    worldLandmarks21: joints,
    posture: posture,
    captureTimestampMicros: capture,
    pinchStrength: pinch,
    confidence: confidence,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('one optical fingertip ray hits the side target when gaze misses', () {
    final rig = StereoHeadRig();
    final sample = hand();
    final aim = VrHandLaserAim.fromHand(sample, right: true)!;
    final target = Node(
      name: 'portal',
      mesh: Mesh(_CpuTriangle(), UnlitMaterial()),
    );
    final activated = <Node>[];
    final center =
        rig.eyeCenter +
        rig.screenRight * .59 +
        rig.forward * 2.0 +
        rig.up * -.10;
    target.position = center;
    final root = Node()..add(target);
    Node? pick(vm.Ray ray) => raycastNode(root, ray)?.node;
    final input = VrSceneInputController(
      rig: rig,
      recenter: () {},
      pick: pick,
      activate: activated.add,
    );
    expect(pick(input.ray), isNull);
    final data = <String, dynamic>{
      'relativeToHead': true,
      'handOrigin': aim.origin,
      'laserX': aim.x,
      'laserY': aim.y,
    };
    final arbiter = VrInputArbiter();
    arbiter.addListener(input.handleSystemEvent, first: true);
    arbiter.addListener(input.handleEvent);
    arbiter.emit(
      type: VrInputType.pointerMove,
      source: VrInputSource.cameraHand,
      data: data,
    );
    aim.origin.setZero(); // The borrowed event was already copied.
    expect(input.ray.origin.distanceTo(rig.eyeCenter), greaterThan(.4));
    expect(pick(input.ray), same(target));
    final detector = VrPinchTapAndTypeDetector();
    for (final (time, pinch) in [
      (0.0, 0.0),
      (.03, .95),
      (.10, .95),
      (.14, 0.0),
    ]) {
      final events = detector.updateFromStrengths(
        hand: ControllerHand.right,
        fingerStrengths: {VrPinchFinger.indexFinger: pinch},
        timeSeconds: time,
        aimX: aim.x,
        aimY: aim.y,
      );
      for (final event in events) {
        if (event.kind == VrPinchGestureKind.tap) {
          arbiter.emit(
            type: VrInputType.select,
            source: VrInputSource.cameraHand,
          );
        }
      }
    }
    expect(activated, [target]);
    arbiter.emit(
      type: VrInputType.pointerMove,
      source: VrInputSource.remotePhone,
      data: {'relativeToHead': true},
    );
    arbiter.emit(
      type: VrInputType.pointerMove,
      source: VrInputSource.cameraHand,
      active: false,
    );
    expect(input.state.pointerSource, VrInputSource.remotePhone);
    expect(input.ray.origin, rig.eyeCenter);
    arbiter.dispose();
  });

  test('tracking expiry, explicit point, closed fist and HUD ownership', () {
    final fresh = VrHandLaserFreshness();
    expect(fresh.accepts(hand(), 20, 5), isTrue);
    expect(fresh.accepts(hand(), 100, 5.251), isFalse);
    expect(fresh.accepts(hand(capture: 200), 220, 5.26), isTrue);
    expect(fresh.accepts(hand(capture: 100), 300000, 5.28), isFalse);
    expect(VrHandLaserAim.canPoint(hand(), continuing: false), isTrue);
    expect(
      VrHandLaserAim.canPoint(
        hand(posture: VrHandPosture.fist),
        continuing: false,
      ),
      isFalse,
    );
    expect(
      VrHandLaserAim.canPoint(hand(confidence: .1), continuing: true),
      isFalse,
    );
    final host = VrHandLaserController();
    addTearDown(host.dispose);
    var modalVisible = true;
    host.hitWidget = (_, _) => modalVisible;
    host.observePinch(true, hand(pinch: .95));
    modalVisible =
        false; // Closing the HUD on down must not click the world on up.
    host.observePinch(true, hand());
    expect(host.ownsWidgetPinch(true), isTrue);
    host.observePinch(true, hand(pinch: .95));
    expect(host.ownsWidgetPinch(true), isFalse);
    host.observePinch(true, null);
    expect(host.ownsWidgetPinch(false), isFalse);
  });

  test(
    'stereo uses distinct scene hit positions with a shared camera fingerprint',
    () {
      final host = VrHandLaserController();
      addTearDown(host.dispose);
      final owner = Object();
      final rig = StereoHeadRig(convergenceDistance: null, stereoImageInset: 0);
      final uv = List.filled(21, const Offset(.2, .7));
      const size = Size(320, 320);
      host.cameraProjection = VrHandCameraProjection(
        imageSize: size,
        right: uv,
      );
      final point = rig.eyeCenter + rig.forward * 1.2;
      host.publish(owner, rig, true, point);
      final left = host.projectTarget(true, StereoEye.left, size)!;
      final right = host.projectTarget(true, StereoEye.right, size)!;
      expect((left.dx - right.dx).abs(), greaterThan(1));
      expect(left.dy, closeTo(right.dy, .01));
      expect(host.projectTarget(false, StereoEye.left, size), isNull);
      expect(
        host.cameraProjection!.projectHand(isRight: true, viewport: size)![8],
        const Offset(64, 224),
      );
      host.clear(
        Object(),
      ); // A departing different scene cannot clear the active one.
      expect(host.projectTarget(true, StereoEye.left, size), left);
      host.cameraProjection = const VrHandCameraProjection.empty();
      expect(host.projectTarget(true, StereoEye.left, size), isNull);
      host.clear(owner);
      host.cameraProjection = null;
      expect(host.projectTarget(true, StereoEye.left, size), isNull);
    },
  );

  test('displayed beam impact round-trips through the stereo lens shader', () {
    final optics = VrViewerProfile(
      lensDistortionK1: .45,
      lensDistortionK2: .25,
      stereoImageInset: .14,
    );
    for (final isLeft in [true, false]) {
      const eyeSize = Size(360, 420);
      const original = Offset(73.5, 130.0);
      final px = VrLensWarpMath.displayEyePoint(
        original,
        eyeSize,
        left: isLeft,
        profile: optics,
        inset: .14,
      )!;
      final sample = VrLensWarpMath.evaluate(
        screenUv: Offset((isLeft ? 0 : .5) + px.dx / 720, px.dy / 420),
        viewportSize: const Size(720, 420),
        profile: optics,
      );
      expect(sample.greenEyeUv.dx * 360, closeTo(original.dx, .002));
      expect(sample.greenEyeUv.dy * 420, closeTo(original.dy, .002));
    }
  });

  test(
    'the beam begins at the observed tip and cannot bleed into the next eye',
    () async {
      final recorder = ui.PictureRecorder();
      final canvas = ui.Canvas(recorder);
      paintVrHandLaser(
        canvas,
        const Size(100, 100),
        const Offset(10, 50),
        const Offset(160, 50),
      );
      final picture = recorder.endRecording();
      final image = await picture.toImage(200, 100);
      final pixels = (await image.toByteData(
        format: ui.ImageByteFormat.rawRgba,
      ))!;
      int alpha(int x, int y) => pixels.getUint8(4 * (y * 200 + x) + 3);
      expect(alpha(5, 50), 0);
      expect(alpha(12, 50), greaterThan(0));
      expect(alpha(95, 50), greaterThan(0));
      expect(alpha(101, 50), 0);
      image.dispose();
      picture.dispose();
    },
  );
}
