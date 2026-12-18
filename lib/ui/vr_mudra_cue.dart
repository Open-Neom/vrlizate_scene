import 'package:vrlizate/vrlizate.dart' show ControllerHand;
import 'package:vrlizate_mudras/vrlizate_mudras.dart';

import '../src/vr_spatial_tracking.dart';
import 'vr_hand_hold_visual_state.dart';

/// One instruction per observation, shared by the two eyes. A null hand
/// means the gesture involves both palms.
typedef VrMudraCue = ({String label, ControllerHand? hand, double? progress});

/// Read-only feedback. Only the gesture engine and the pinch dispatcher
/// can advance or commit actions. Rendering a repeated capture does neither.
final class VrMudraGuide {
  String? _stance;
  int _since = 0;
  int _last = 0;

  VrMudraCue? update({
    required VrTrackedHandsSnapshot? hands,
    required VrMudraFrameState state,
    required VrHandHoldVisualState hold,
    bool busy = false,
    bool swapped = false,
  }) {
    final gate = state.gate;
    if (busy ||
        hands == null ||
        !hands.hasTrackedHand ||
        gate.justToggled ||
        state.triggeredEvent != null) {
      _stance = null;
      return null;
    }

    int? fresh(VrTrackedHandSample? hand) {
      if (hand == null || !hand.isTracked) return null;
      final stamp =
          hand.holdCaptureTimestampMicros ??
          hand.captureTimestampMicros ??
          hands.timestampMicros;
      final age = hands.timestampMicros - stamp;
      return stamp >= 0 && age >= 0 && age < 250000 ? stamp : null;
    }

    final left = fresh(hands.left);
    final right = fresh(hands.right);
    final both = left != null && right != null;
    final rule = state.chargingRule;
    final stacked = gate.requireGate && gate.stackedDetected;
    if (stacked ||
        hold.active ||
        rule != null ||
        !state.isArmed ||
        state.walk.isMoving ||
        state.isLooking ||
        (left == null && right == null)) {
      _stance = null;
    }

    if (stacked) {
      final p = gate.holdProgress;
      if (!both || !(p >= .20 && p < 1)) return null;
      return (
        label: gate.armed
            ? 'Mantén para pausar vMudras'
            : 'Mantén para activar vMudras',
        hand: null,
        progress: p,
      );
    }

    // A stationary launcher pinch takes precedence over a simultaneous
    // generic recognition. A brief click never needs a second confirmation.
    if (hold.active) {
      final stamp = hold.hand == ControllerHand.left ? left : right;
      final p = hold.progress;
      if (stamp == null || !(p >= .21 && p < 1)) return null;
      return (
        label: hold.isBackHold
            ? 'Mantén para volver'
            : 'Mantén para abrir ${hold.label}',
        hand: hold.hand,
        progress: p,
      );
    }

    if (!state.isArmed ||
        state.walk.isMoving ||
        state.isLooking ||
        (left == null && right == null))
      return null;
    if (rule != null) {
      final p = state.chargingProgress;
      if (!(p > 0 && p < 1) || p * rule.holdDuration.inMilliseconds < 120) {
        return null;
      }
      ControllerHand? side;
      // The engine retains a charge over short dropouts. Don't instruct
      // the user to continue a pose we cannot currently see.
      if (rule.isBimanual) {
        if (!both ||
            !rule.matches(
              left: state.left,
              right: state.right,
              handednessSwapped: swapped,
            ))
          return null;
      } else if (left != null &&
          rule.matches(
            left: state.left,
            right: null,
            handednessSwapped: swapped,
          )) {
        side = ControllerHand.left;
      } else if (right != null &&
          rule.matches(
            left: null,
            right: state.right,
            handednessSwapped: swapped,
          )) {
        side = ControllerHand.right;
      } else {
        return null;
      }
      final action = switch (rule.action) {
        VrMudraSemanticAction.jump => 'saltar',
        VrMudraSemanticAction.confirmSelect => 'seleccionar',
        VrMudraSemanticAction.togglePassthrough => 'cambiar la vista real',
        VrMudraSemanticAction.recenterView => 'centrar la vista',
        VrMudraSemanticAction.toggleMenu => 'alternar el menú',
        VrMudraSemanticAction.backExit => 'volver',
        VrMudraSemanticAction.anjaliGreet => 'saludar',
        VrMudraSemanticAction.hakiniInvokeItzli => 'invocar a Itzli',
        VrMudraSemanticAction.customCommand => 'activar ${rule.shortLabelEs}',
      };
      return (label: 'Mantén para $action', hand: side, progress: p);
    }

    // Continuous gestures have no hold timer. Show the next step briefly
    // using source time, even on headsets rendering faster than the camera.
    final turn = state.worldTurn.active && both;
    final walk =
        state.walk.stanceReady &&
        (state.walk.mode == VrMudraWalkMode.idle ||
            state.walk.mode == VrMudraWalkMode.fingerWalk);
    if (!turn && !walk) {
      _stance = null;
      return null;
    }
    final label = turn
        ? 'Mueve la otra mano para girar'
        : 'Alterna índice y medio para caminar';
    final stamp = turn
        ? (left < right ? left : right)
        : ((left ?? -1) > (right ?? -1) ? left! : right!);
    if (_stance != label || stamp < _last || stamp - _last >= 250000) {
      _stance = label;
      _since = stamp;
    }
    _last = stamp;
    final elapsed = stamp - _since;
    if (elapsed < 180000 || elapsed > 2000000) return null;
    return (
      label: label,
      hand: both
          ? null
          : (left == null ? ControllerHand.right : ControllerHand.left),
      progress: null,
    );
  }
}
