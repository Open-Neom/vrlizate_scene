import 'package:flutter/widgets.dart';
import 'package:sint/sint.dart';

import 'vr_scene_sint_scope.dart';

/// Supplies renderer-independent system navigation to nested VR scenes.
///
/// [StereoSceneView] turns this intent into one real 3D HOME control. The
/// control is placed once when the scene starts and is rendered by both eyes;
/// it is never attached to the viewport or moved with the head afterward.
class VrWorldNavigationScope extends InheritedWidget {
  const VrWorldNavigationScope({
    super.key,
    required this.onHome,
    this.homeLabel = '↖  HOME',
    required super.child,
  });

  final VoidCallback onHome;
  final String homeLabel;

  /// Resolves from an ancestor [VrWorldNavigationScope], falling back to SINT
  /// DI ([VrSceneSintScope] / `Sint.find<VrWorldNavigationIntent>()`).
  static VrWorldNavigationScope? maybeOf(BuildContext context) {
    final inherited = context
        .dependOnInheritedWidgetOfExactType<VrWorldNavigationScope>();
    if (inherited != null) return inherited;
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
  bool updateShouldNotify(VrWorldNavigationScope oldWidget) =>
      onHome != oldWidget.onHome || homeLabel != oldWidget.homeLabel;
}
