import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:vector_math/vector_math.dart' as vm;
import 'package:vrlizate/vrlizate.dart';
import 'package:vrlizate_scene/src/vr_hand_laser.dart';
import 'package:vrlizate_scene/vrlizate_scene.dart'
    show VrHandCameraProjection, VrTrackedHandSample;

const index = VrPinchFinger.indexFinger;
const middle = VrPinchFinger.middleFinger;
const ring = VrPinchFinger.ringFinger;
const pinky = VrPinchFinger.pinkyFinger;

VrTrackedHandSample sample(
  Map<VrPinchFinger, double> contacts, {
  VrHandPosture posture = VrHandPosture.pinch,
  double scalar = 0,
  VrPinchFinger? active,
  bool? indexExtended,
  bool requireIndexEvidence = false,
}) => VrTrackedHandSample(
  confidence: .98,
  headRelativeMeters: vm.Vector3(.12, 0, -.4),
  pinchTipHeadRelativeMeters: vm.Vector3(.11, .08, -.42),
  primaryPinchTipHeadRelativeMeters: vm.Vector3(.16, .05, -.41),
  velocityMetersPerSec: vm.Vector3(.1, 0, 0),
  posture: posture,
  activePinchFinger: active,
  indexExtended: indexExtended,
  requireIndexEvidence: requireIndexEvidence,
  pinchStrength: scalar,
  fingerPinchStrengths: contacts,
);

void main() {
  for (final side in [ControllerHand.left, ControllerHand.right]) {
    final right = side == ControllerHand.right;

    test('${side.name} aiming pauses the launcher, never the short click', () {
      final detector = VrPinchTapAndTypeDetector();
      final events = <VrPinchGestureKind>[];
      void capture(double t, {bool pointing = true, double pressure = .76}) {
        final hand = sample({
          middle: pressure,
        }, posture: pointing ? VrHandPosture.pointing : VrHandPosture.pinch);
        events.addAll(
          detector
              .updateFromStrengths(
                hand: side,
                fingerStrengths: VrHandLaserAim.clickStrengths(hand),
                indexClick: true,
                stationaryIndexShortcut: true,
                allowHold: hand.canHoldPinch,
                timeSeconds: t,
                aimX: 0,
                aimY: 0,
              )
              .map((e) => e.kind),
        );
      }

      for (var i = 0; i < 24; i++) {
        capture(i * .05, pointing: i != 16);
      }
      capture(1.2, pressure: 0);
      expect(
        events,
        isEmpty,
        reason: 'a momentary pose change cannot inherit a hold',
      );
      capture(1.3);
      capture(1.4, pressure: 0);
      expect(events, [VrPinchGestureKind.tap]);
      events.clear();
      capture(2, pointing: false);
      capture(2.5, pointing: false);
      capture(2.6);
      capture(2.7, pointing: false);
      capture(3.3, pointing: false);
      expect(events, isNot(contains(VrPinchGestureKind.holdCommit)));
      capture(3.45, pointing: false);
      capture(3.6, pointing: false, pressure: 0);
      expect(events.where((e) => e != VrPinchGestureKind.holdProgress), [
        VrPinchGestureKind.holdCommit,
      ]);
    });
    test('${side.name} Faro needs a relaxed index for menus only', () {
      final detector = VrPinchTapAndTypeDetector();
      final events = <VrPinchGestureKind>[];
      void capture(int frame, {bool? extended, bool open = false}) {
        final hand = sample(
          open ? {} : {middle: .76, if (frame.isEven) ring: .91},
          indexExtended: extended,
          requireIndexEvidence: true,
        ).projectMotion(.01, moveTip: true);
        expect(hand.canHoldPinch, extended == false);
        expect(hand.isIndexAiming, extended == true);
        events.addAll(
          detector
              .updateFromStrengths(
                hand: side,
                fingerStrengths: VrHandLaserAim.clickStrengths(hand),
                indexClick: true,
                stationaryIndexShortcut: true,
                allowHold: hand.canHoldPinch,
                timeSeconds: frame * .05,
                aimX: 0,
                aimY: 0,
              )
              .map((e) => e.kind)
              .where((kind) => kind != VrPinchGestureKind.holdProgress),
        );
      }

      for (var i = 0; i < 24; i++) {
        capture(i, extended: i.isEven ? true : null);
      }
      capture(24, open: true);
      expect(events, isEmpty);
      capture(26);
      capture(27);
      capture(28, open: true);
      expect(events, [VrPinchGestureKind.tap]);
      events.clear();
      for (var i = 30; i < 56; i++) {
        capture(i, extended: i == 42 ? null : false);
      }
      expect(events, isEmpty, reason: 'lost evidence resets the hold clock');
      for (var i = 56; i < 66; i++) {
        capture(i, extended: false);
      }
      capture(66, open: true);
      expect(events, [VrPinchGestureKind.holdCommit]);
    });

    for (final digit in VrPinchFinger.values) {
      test(
        '${side.name} clicks once with ${digit.name} and overlapping tips',
        () {
          final detector = VrPinchTapAndTypeDetector();
          final host = VrHandLaserController();
          addTearDown(host.dispose);
          var hits = 0;
          host.hitWidget = (_, _) {
            hits++;
            return true;
          };
          var time = 0.0;
          final events = <VrPinchGestureKind>[];
          void frame(Map<VrPinchFinger, double> contacts) {
            time += .033;
            final hand = sample(contacts);
            host.observePinch(right, hand);
            events.addAll(
              detector
                  .updateFromStrengths(
                    hand: side,
                    fingerStrengths: VrHandLaserAim.clickStrengths(hand),
                    indexClick: true,
                    stationaryIndexShortcut: true,
                    timeSeconds: time,
                    aimX: 0,
                    aimY: 0,
                  )
                  .map((e) => e.kind),
            );
          }

          frame({});
          frame({digit: .39});
          expect(host.widgetPinchDown(right), isTrue);
          expect(host.widgetPinchDown(!right), isFalse);
          frame({index: .7, middle: .98, ring: .76, pinky: .4});
          frame({ring: .92, pinky: .97});
          frame({pinky: .34}); // hysteresis
          expect(events, isEmpty);
          expect(host.widgetPinchDown(right), isTrue);
          frame({pinky: .31});
          frame({});
          expect(host.widgetPinchDown(right), isFalse);
          expect(hits, 1);
          expect(events, [VrPinchGestureKind.tap]);
        },
      );
    }

    test(
      '${side.name} keeps the hold clock when the closest finger changes',
      () {
        final detector = VrPinchTapAndTypeDetector();
        final events = <VrPinchEvent>[];
        for (var i = 0; i <= 33; i++) {
          final hand = sample(
            i == 33 ? {} : {VrPinchFinger.values[i % 4]: .44},
          );
          events.addAll(
            detector.updateFromStrengths(
              hand: side,
              fingerStrengths: VrHandLaserAim.clickStrengths(hand),
              indexClick: true,
              stationaryIndexShortcut: true,
              timeSeconds: .032 * i,
              aimX: 0,
              aimY: 0,
            ),
          );
        }
        expect(
          events
              .where((e) => e.kind != VrPinchGestureKind.holdProgress)
              .map((e) => e.kind),
          [VrPinchGestureKind.holdCommit],
        );
        expect(events.every((e) => e.hand == side), isTrue);
      },
    );
  }

  test(
    'fist, weak contacts, invalid numbers and an open hand do not click',
    () {
      for (final hand in [
        sample({index: 1, ring: .99}, posture: VrHandPosture.fist),
        sample({index: .25, middle: .25, ring: .25, pinky: .25}),
        sample({middle: double.nan, ring: double.infinity}),
        sample({}, scalar: double.nan),
        sample({}),
      ]) {
        expect(hand.isPrimaryPinching, isFalse);
      }
    },
  );

  test('optical slop tolerates a small pull and permits a real drag', () {
    final detector = VrPinchTapAndTypeDetector();
    List<VrPinchGestureKind> move(double time, double aimX, double strength) =>
        detector
            .updateFromStrengths(
              hand: ControllerHand.right,
              fingerStrengths: VrHandLaserAim.clickStrengths(
                sample({ring: strength}),
              ),
              indexClick: true,
              stationaryIndexShortcut: true,
              timeSeconds: time,
              aimX: aimX,
              aimY: 0,
            )
            .map((e) => e.kind)
            .toList();
    expect(move(0, 0, .65), isEmpty);
    expect(move(.06, .06, .75), isEmpty);
    expect(move(.12, .12, .75), contains(VrPinchGestureKind.dragStart));
    expect(move(.19, .12, 0), [VrPinchGestureKind.dragEnd]);
  });

  test('an extended index outranks a fused pinch even when mirrored', () {
    for (final sign in [-1.0, 1.0]) {
      final points = List.generate(21, (_) => vm.Vector3.zero());
      points[9] = vm.Vector3(.09 * sign, 0, 0);
      points[5] = vm.Vector3(.08 * sign, .02, 0);
      points[6] = vm.Vector3(.11 * sign, .02, 0);
      points[8] = vm.Vector3(.17 * sign, .02, 0);
      VrTrackedHandSample fused({bool? faroIndex}) => VrTrackedHandSample(
        confidence: .94,
        indexExtended: faroIndex,
        requireIndexEvidence: true,
        headRelativeMeters: vm.Vector3(0, 0, -.4),
        posture: VrHandPosture.pinch,
        worldLandmarks21: points,
        fingerPinchStrengths: const {ring: .96},
      );
      expect(fused().isIndexAiming, isTrue);
      expect(fused().isPrimaryPinching, isTrue);
      expect(fused(faroIndex: false).canHoldPinch, isFalse);
      points[8] = vm.Vector3(.08 * sign, .01, .02);
      expect(fused().isIndexAiming, isFalse);
      expect(fused().canHoldPinch, isTrue);
      expect(fused(faroIndex: true).canHoldPinch, isFalse);
      points[8] = points[6];
      expect(fused().canHoldPinch, isFalse);
      points[8] = points[0];
      expect(fused().canHoldPinch, isFalse);
      points[8] = vm.Vector3(double.nan, 0, 0);
      expect(fused().canHoldPinch, isFalse);
    }
  });

  test('scalar compatibility and typing retain independent finger codes', () {
    expect(sample({}, scalar: .8).primaryPinchFinger, index);
    expect(sample({}, scalar: .8, active: ring).primaryPinchFinger, ring);
    final sparse = sample({ring: .91}, scalar: .91);
    expect(sparse.primaryPinchFinger, ring);
    expect(sparse.isIndexPinching, isFalse);
    final hand = sample({pinky: .88, middle: .88, index: .1});
    expect(hand.primaryPinchFinger, middle);
    expect(hand.resolvedFingerStrengths, {
      index: .1,
      middle: .88,
      ring: 0,
      pinky: .88,
    });
    expect(hand.isIndexPinching, isFalse);
  });

  test(
    'the cursor tracks the active tip, the pointing ray keeps its index',
    () {
      final hand = sample({ring: .9});
      final tip = hand.primaryPinchTipHeadRelativeMeters;
      expect(tip.x, closeTo(.16, .0001));
      expect(
        VrHandLaserAim.fromHand(hand, right: true)!.origin.x,
        closeTo(.11, .0001),
      );
      tip.x = 1;
      expect(
        hand
            .projectMotion(.1, moveTip: false)
            .primaryPinchTipHeadRelativeMeters
            .x,
        closeTo(.16, .0001),
      );
      final moved = hand.projectMotion(.1, moveTip: true);
      expect(moved.primaryPinchTipHeadRelativeMeters.x, closeTo(.17, .0001));
      expect(moved.hasMeasuredTip, isFalse);
      final points = List.filled(21, const Offset(.1, .5));
      points[16] = const Offset(.7, .5);
      final camera = VrHandCameraProjection(
        imageSize: const Size.square(100),
        left: points,
      );
      expect(
        camera
            .projectPinch(
              isRight: false,
              viewport: const Size.square(100),
              finger: hand.primaryPinchFinger,
            )!
            .dx,
        closeTo(40, .001),
      );
      expect(
        camera
            .projectIndex(isRight: false, viewport: const Size.square(100))!
            .dx,
        closeTo(10, .001),
      );
    },
  );
}
