import 'package:flutter/widgets.dart';
import 'package:sint/sint.dart';
import 'package:vrlizate/vrlizate.dart' show VrInputArbiter;
import 'package:vrlizate_commons/vrlizate_commons.dart' show VrScopedProvider;

/// Supplies a shared [VrInputArbiter] session to nested VR scenes and widgets
/// via SINT's [VrScopedProvider].
///
/// When present, [StereoSceneView] attaches its instant trigger/select activations
/// and respects gaze suppression from this arbiter. Demos can also query it to
/// subscribe to physical buttons (A, B, Trigger) and navigation events (Stick/D-pad).
class VrInputSessionScope extends StatelessWidget {
  const VrInputSessionScope({
    super.key,
    required this.arbiter,
    required this.child,
  });

  final VrInputArbiter arbiter;
  final Widget child;

  static VrInputSessionScope? maybeOf(BuildContext context) =>
      VrScopedProvider.maybeOf<VrInputSessionScope>(context);

  /// Resolves from an ancestor [VrInputSessionScope] or SINT DI
  /// (`VrSceneSintScope` / `Sint.find<VrInputArbiter>()`).
  static VrInputArbiter? arbiterOf(BuildContext context) {
    final scoped = maybeOf(context)?.arbiter;
    if (scoped != null) return scoped;
    try {
      return SintScope.find<VrInputArbiter>(context);
    } catch (_) {
      return null;
    }
  }

  @override
  Widget build(BuildContext context) => VrScopedProvider<VrInputSessionScope>(
    value: this,
    equals: (a, b) => a.arbiter == b.arbiter,
    child: child,
  );
}
