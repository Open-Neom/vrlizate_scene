import 'package:flutter/widgets.dart';
import 'package:sint/sint.dart';
import 'package:vrlizate/vrlizate.dart' show VrInputArbiter;
import 'package:vrlizate_commons/vrlizate_commons.dart';

import 'vr_device_performance.dart';
import 'vr_spatial_tracking.dart';
import 'vr_viewer_profile.dart';

/// Immutable navigation intent bound inside [VrSceneSintScope] via SINT DI.
class VrWorldNavigationIntent {
  const VrWorldNavigationIntent({
    required this.onHome,
    this.homeLabel = '↖  HOME',
  });

  final VoidCallback onHome;
  final String homeLabel;
}

/// Unified single-element SINT dependency scope for stereoscopic VR scenes.
///
/// Replaces stacks of nested `InheritedWidget`s (`VrWorldNavigationScope`,
/// `VrInputSessionScope`, `VrDevicePerformanceScope`, `VrViewerProfileScope`,
/// `VrSpatialTrackingScope`) with a single $O(1)$ [VrScope] backed by
/// SINT's `SintScope`, preventing redundant subtree invalidations across both
/// stereo eyes and guaranteeing deterministic `onClose()` disposal.
class VrSceneSintScope extends StatelessWidget {
  const VrSceneSintScope({
    super.key,
    required this.child,
    this.navigation,
    this.inputArbiter,
    this.performanceProfile,
    this.viewerProfile,
    this.spatialTracking,
    this.extraOverrides = const <SintOverride<dynamic>>[],
  });

  final Widget child;
  final VrWorldNavigationIntent? navigation;
  final VrInputArbiter? inputArbiter;
  final VrDevicePerformanceProfile? performanceProfile;
  final VrViewerProfile? viewerProfile;
  final VrSpatialPoseSource? spatialTracking;
  final List<SintOverride<dynamic>> extraOverrides;

  @override
  Widget build(BuildContext context) {
    final overrides = <SintOverride<dynamic>>[
      if (navigation != null)
        SintOverride.value<VrWorldNavigationIntent>(navigation!),
      if (inputArbiter != null)
        SintOverride.value<VrInputArbiter>(inputArbiter!),
      if (performanceProfile != null)
        SintOverride.value<VrDevicePerformanceProfile>(performanceProfile!),
      if (viewerProfile != null)
        SintOverride.value<VrViewerProfile>(viewerProfile!),
      if (spatialTracking != null)
        SintOverride.value<VrSpatialPoseSource>(spatialTracking!),
      ...extraOverrides,
    ];
    return VrScope(overrides: overrides, child: child);
  }
}
