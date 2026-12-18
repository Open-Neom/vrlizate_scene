import 'package:flutter_test/flutter_test.dart';
import 'package:vector_math/vector_math.dart' as vm;
import 'package:vrlizate/vrlizate.dart';
import 'package:vrlizate_mudras/vrlizate_mudras.dart';
import 'package:vrlizate_scene/src/vr_spatial_tracking.dart';
import 'package:vrlizate_scene/ui/vr_hand_hold_visual_state.dart';
import 'package:vrlizate_scene/ui/vr_mudra_cue.dart';

VrTrackedHandsSnapshot hands(int now, {int? rightTime, bool both = true}) {
  VrTrackedHandSample hand(int stamp) => VrTrackedHandSample(
    headRelativeMeters: vm.Vector3(0, 0, -.4),
    confidence: .96,
    captureTimestampMicros: stamp,
  );
  return VrTrackedHandsSnapshot(
    timestampMicros: now,
    left: both ? hand(now) : null,
    right: hand(rightTime ?? now),
  );
}

VrMudraFrameState frame({
  bool armed = true,
  double gate = 0,
  bool walking = false,
}) => VrMudraFrameState(
  gate: VrMudraGateState(
    armed: armed,
    requireGate: true,
    stackedDetected: gate > 0,
    holdProgress: gate,
    justToggled: gate == 1,
  ),
  left: VrMudraFrameState.idle.left,
  right: VrMudraFrameState.idle.right,
  walk: walking
      ? const VrMudraWalkUpdate(
          mode: VrMudraWalkMode.fingerWalk,
          stanceReady: true,
          intensity: 0,
          steerX: 0,
          forwardY: 0,
          stepCount: 0,
          hasCompassSteering: false,
          compassAngleRadians: 0,
        )
      : VrMudraWalkUpdate.idle,
);

VrHandHoldVisualState menu(double progress, {bool left = false}) =>
    VrHandHoldVisualState(
      active: true,
      progress: progress,
      isBackHold: false,
      hand: left ? ControllerHand.left : ControllerHand.right,
      label: left ? 'Configuración' : 'Apps',
    );

void main() {
  late VrMudraGuide guide;
  setUp(() => guide = VrMudraGuide());
  VrMudraCue? hint(
    VrMudraFrameState state, {
    VrHandHoldVisualState hold = VrHandHoldVisualState.idle,
    bool busy = false,
    int? rightTime,
    int now = 500000,
    bool both = true,
  }) => guide.update(
    hands: hands(now, rightTime: rightTime, both: both),
    state: state,
    hold: hold,
    busy: busy,
  );

  test(
    'sighting one or two hands, a brief pinch or an armed gate is silent',
    () {
      for (final armed in [true, false]) {
        expect(hint(frame(armed: armed)), isNull);
        expect(hint(frame(armed: armed), both: false), isNull);
        expect(hint(frame(armed: armed), hold: menu(.16)), isNull);
      }
    },
  );
  test('a stack gives a single next step, then clears at commit', () {
    expect(hint(frame(gate: .05)), isNull);
    expect(
      hint(frame(gate: .5, armed: false), hold: menu(.4))?.label,
      'Mantén para activar vMudras',
    );
    expect(hint(frame(gate: .4))?.label, 'Mantén para pausar vMudras');
    expect(hint(frame(gate: .5), both: false), isNull);
    expect(hint(frame(gate: 1)), isNull);
  });
  test(
    'use the dispatcher hand and progress and hide stale or occupied cues',
    () {
      final right = hint(frame(), hold: menu(.5));
      expect(right, (
        label: 'Mantén para abrir Apps',
        hand: ControllerHand.right,
        progress: .5,
      ));
      expect(
        hint(frame(), hold: menu(.75, left: true))?.label,
        'Mantén para abrir Configuración',
      );
      expect(hint(frame(), hold: menu(.5), rightTime: 250000), isNull);
      expect(hint(frame(), hold: menu(.5), rightTime: 500001), isNull);
      expect(hint(frame(), hold: menu(.5), busy: true), isNull);
      expect(hint(frame(), hold: menu(1)), isNull);
    },
  );
  test('a stance uses capture time, expires and re-arms after neutral', () {
    final stance = frame(walking: true);
    for (var i = 0; i < 20; i++) {
      expect(hint(stance, now: 1000, both: false, rightTime: 500), isNull);
    }
    expect(
      hint(stance, now: 190000, both: false)?.label,
      'Alterna índice y medio para caminar',
    );
    for (var t = 200000; t <= 2200000; t += 100000) {
      hint(stance, now: t, both: false);
    }
    expect(hint(stance, now: 2300000, both: false), isNull);
    expect(hint(frame(), now: 2400000), isNull);
    expect(hint(stance, now: 2500000), isNull);
    expect(hint(stance, now: 2690000), isNotNull);
  });
  test('the real command engine confirms once and gives no repeat hints', () {
    final engine = VrMudraCommandEngine()..setArmed(true);
    addTearDown(engine.dispose);
    const pinch = VrCompactMudraSample(
      hand: ControllerHand.right,
      cameraRole: VrVMudraCameraRole.joystickUpward,
      confidence: .90,
      thumbCurl: .44,
      indexCurl: .50,
      middleCurl: .08,
      ringCurl: .08,
      pinkyCurl: .1,
      thumbContact: VrThumbContactChannel.indexTip,
    );
    var prompts = 0, commits = 0;
    for (var i = 1; i <= 90; i++) {
      final now = i * 40000;
      final state = engine.update(
        timeSeconds: now / 1e6,
        rightInput: VrMudraHandInput(
          tracked: false,
          confidence: .9,
          remoteObservations: const [pinch],
          captureTimestampMicros: now,
        ),
      );
      if (state.triggeredEvent != null) commits++;
      final cue = hint(state, now: now, both: false);
      if (cue == null) continue;
      expect(commits, 0);
      expect(cue.label, 'Mantén para seleccionar');
      expect(cue.hand, ControllerHand.right);
      expect(cue.progress, state.chargingProgress);
      prompts++;
    }
    expect(prompts, greaterThan(0));
    expect(commits, 1);
  });
}
