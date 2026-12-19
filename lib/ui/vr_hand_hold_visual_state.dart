import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show BuildContext;
import 'package:vrlizate/vrlizate.dart'
    show ControllerHand, VrSwimLocomotionUpdate;
import 'package:vrlizate_mudras/vrlizate_mudras.dart'
    show VrMudraCommandEngine, VrMudraFrameState, VrMudraSamplingPolicy;

/// Live visual charging state painted directly over the user's tracked hand
/// during a stationary **Pinch on Hold** (holographic Mini-Menu charging until
/// it summons the Giant 3D Menu in front) or **Double Pinch on Hold**
/// (Back / Exit experience charging ring).
@immutable
class VrHandHoldVisualState {
  const VrHandHoldVisualState({
    required this.active,
    required this.progress,
    required this.isBackHold,
    required this.hand,
    required this.label,
  });

  static const VrHandHoldVisualState idle = VrHandHoldVisualState(
    active: false,
    progress: 0.0,
    isBackHold: false,
    hand: ControllerHand.right,
    label: '',
  );

  final bool active;
  final double progress;
  final bool isBackHold;
  final ControllerHand hand;
  final String label;

  @override
  bool operator ==(Object other) =>
      other is VrHandHoldVisualState &&
      other.active == active &&
      (other.progress - progress).abs() < 0.01 &&
      other.isBackHold == isBackHold &&
      other.hand == hand &&
      other.label == label;

  @override
  int get hashCode =>
      Object.hash(active, (progress * 100).round(), isBackHold, hand, label);
}

/// Shared reactive HUD state for the in-hand charging ring (`Pinch on Hold`
/// Menu vs `Double Pinch on Hold` Back/Exit).
final ValueNotifier<VrHandHoldVisualState> vrActiveHandHoldHud =
    ValueNotifier<VrHandHoldVisualState>(VrHandHoldVisualState.idle);

/// Live label of the 3D object or NPC part currently grabbed via Pinch
/// (e.g. `'Maceta Terracota'`, `'Orbe Lumínico'`, `'👂 Oreja de Valeria'`).
final ValueNotifier<String?> vrActiveGrabbedObjectLabel = ValueNotifier<String?>(
  null,
);

/// Global hook registered by the host app's menu controller so a stationary
/// **Pinch on Hold** from any scene brings the Giant 3D Menu right to the front.
VoidCallback? vrOnHandMenuHoldCommit;

/// Short optical click and stationary launcher hold use disjoint durations.
const Duration vrHandIndexHoldDuration = Duration(milliseconds: 720);
const Duration vrHandIndexTapMaxDuration = vrHandIndexHoldDuration;

/// Anatomical hand which held a thumb pinch without pointing the index.
/// A host may map the right hand to Apps and the left hand to Settings.
void Function(ControllerHand hand, BuildContext sceneContext)?
    vrOnHandIndexHoldCommit;

/// Global hook registered by the host app's navigation/menu controller so a
/// **Double Pinch on Hold** performs Back / exits the current experience.
VoidCallback? vrOnHandBackHoldCommit;

/// Live two-hand depth breaststroke ("Nado Espacial 3D") locomotion state
/// updated per frame by `StereoSceneView` and painted by
/// `VrMixedRealityHandsAndPaintOverlay`.
final ValueNotifier<VrSwimLocomotionUpdate> vrActiveSwimState =
    ValueNotifier<VrSwimLocomotionUpdate>(VrSwimLocomotionUpdate.idle);

/// Shared live **vrlizate_mudras** orchestrator fed by `StereoSceneView` and
/// inspectable/recordable from `VrMudraCatalogPanel`.
///
/// Uses [VrMudraSamplingPolicy.settledWindow] so visual hand tracking stays
/// continuous while vMudra detection only evaluates on spaced windows once the
/// hand has positioned/settled and differs from the previously classified pose.
final VrMudraCommandEngine vrSharedMudraEngine = VrMudraCommandEngine(
  samplingPolicy: VrMudraSamplingPolicy.settledWindow,
);

/// Reactive latest [VrMudraFrameState] exposed directly from
/// [vrSharedMudraEngine] for HUD overlays and settings panels.
ValueNotifier<VrMudraFrameState> get vrActiveMudraState =>
    vrSharedMudraEngine.stateNotifier;

/// Global hook registered by the host app so holding the **Abhaya Open Palm**
/// vMudra toggles/cycles real-world camera Passthrough from any scene.
VoidCallback? vrOnMudraPassthroughToggle;

/// Global hook registered by the host app so holding **Anjali (Namaste)**
/// invokes a warm greeting or sanctuary aura feedback.
VoidCallback? vrOnMudraAnjaliGreet;

/// Global hook registered by the host app so holding **Hakini (Fingertip Sphere)**
/// wakes Itzli / SAIA voice assistance from any experience.
VoidCallback? vrOnMudraHakiniItzli;

/// Global query registered by the host app reporting whether a blocking system
/// confirmation modal (such as «¿Regresar al Home de VRlizate?») is open.
bool Function()? vrIsSystemModalOpen;

/// Global hook invoked on hand Pinch Tap or `👌 Gyan Confirm` when a system
/// modal is open; returns `true` if the modal consumed the confirmation.
bool Function()? vrOnSystemModalConfirm;

/// Global hook invoked on hand Double Pinch or `✊✊ Vajra Back` when a system
/// modal is open; returns `true` if the modal consumed the cancel/dismiss.
bool Function()? vrOnSystemModalCancel;
