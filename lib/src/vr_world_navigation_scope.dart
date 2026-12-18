import 'package:flutter/widgets.dart';
import 'package:sint/sint.dart';
import 'package:vrlizate_commons/vrlizate_commons.dart' show VrScopedProvider;

import 'vr_scene_sint_scope.dart';

/// Supplies renderer-independent system navigation to nested VR scenes via
/// SINT's [VrScopedProvider] (`MultiBinder` $O(1)$ granular scoping).
///
/// [StereoSceneView] turns this intent into one real 3D HOME control. The
/// control is placed once when the scene starts and is rendered by both eyes;
/// it is never attached to the viewport or moved with the head afterward.
class VrWorldNavigationScope extends StatelessWidget {
  const VrWorldNavigationScope({
    super.key,
    required this.onHome,
    this.homeLabel = '↖  HOME',
    required this.child,
  });

  final VoidCallback onHome;
  final String homeLabel;
  final Widget child;

  /// Resolves from an ancestor [VrWorldNavigationScope] (`VrScopedProvider`)
  /// or SINT DI ([VrSceneSintScope] / `Sint.find<VrWorldNavigationIntent>()`).
  static VrWorldNavigationScope? maybeOf(BuildContext context) {
    final scoped = VrScopedProvider.maybeOf<VrWorldNavigationScope>(context);
    if (scoped != null) return scoped;
    try {
      final intent = SintScope.find<VrWorldNavigationIntent>(context);
      return VrWorldNavigationScope(
        onHome: intent.onHome,
        homeLabel: intent.homeLabel,
        child: const SizedBox.shrink(),
      );
    } catch (_) {
      return null;
    }
  }

  @override
  Widget build(BuildContext context) =>
      VrScopedProvider<VrWorldNavigationScope>(
        value: this,
        equals: (a, b) => a.onHome == b.onHome && a.homeLabel == b.homeLabel,
        child: child,
      );
}
