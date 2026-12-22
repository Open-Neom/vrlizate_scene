import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:flutter_scene/scene.dart' show SizeToSize2D;
import 'package:vector_math/vector_math.dart' as vm;

import 'stereo_head_rig.dart';
import 'vr_lens_warp_post_process.dart';
import 'vr_viewer_profile.dart';
import 'vr_world_panel_host.dart';

/// The phone preview is composited after the scene. Leave its physical panel
/// visible through the preview, including at full passthrough. The controls
/// and the contact cursor are still drawn by the scene and its depth buffer.
class VrWorldPanelPassthrough extends StatelessWidget {
  const VrWorldPanelPassthrough({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final view = View.of(context).viewId;
    return ValueListenableBuilder<int>(
      valueListenable: VrWorldPanelHost.visibilityRevision,
      child: child,
      builder: (context, _, feed) {
        final host = VrWorldPanelHost.forView(view);
        return _CameraCutout(
          host: host?.isOpen == true ? host : null,
          child: feed!,
        );
      },
    );
  }
}

class _CameraCutout extends StatefulWidget {
  const _CameraCutout({required this.host, required this.child});
  final VrWorldPanelHost? host;
  final Widget child;
  @override
  State<_CameraCutout> createState() => _CameraCutoutState();
}

class _CameraCutoutState extends State<_CameraCutout>
    with SingleTickerProviderStateMixin {
  late final _clock = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 1),
  );
  @override
  void initState() {
    super.initState();
    if (widget.host != null) _clock.repeat();
  }

  @override
  void didUpdateWidget(_CameraCutout previous) {
    super.didUpdateWidget(previous);
    if (previous.host == null && widget.host != null) _clock.repeat();
    if (widget.host == null && previous.host != null) _clock.stop();
  }

  @override
  void dispose() {
    _clock.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ClipPath(
    clipBehavior: widget.host == null ? Clip.none : Clip.antiAlias,
    clipper: _PanelClipper(widget.host, _clock),
    child: widget.child,
  );
}

class _PanelClipper extends CustomClipper<Path> {
  _PanelClipper(this.host, Listenable clock) : super(reclip: clock);
  final VrWorldPanelHost? host;
  Record? _pose;
  final _model = vm.Matrix4.zero();
  Path? _cached;

  @override
  Path getClip(Size size) {
    final panel = host;
    final node = panel?.node;
    if (panel == null || node == null) {
      return Path()..addRect(Offset.zero & size);
    }
    final rig = panel.rig;
    final transform = node.globalTransform;
    final orientation = rig.orientation;
    final position = rig.eyeCenter;
    final lens = panel.activeLensProfile;
    final revision = (
      size,
      node,
      position.x,
      position.y,
      position.z,
      orientation.x,
      orientation.y,
      orientation.z,
      orientation.w,
      rig.ipd,
      rig.stereoImageInset,
      rig.convergenceDistance,
      rig.cameraRig.fovY,
      lens,
    );
    if (_pose != revision || _model != transform) {
      _model.setFrom(transform);
      _pose = revision;
      _cached = vrWorldCameraMask(
        size,
        rig,
        transform,
        lens,
        panelWidth: panel.panelWidth,
        panelHeight: panel.panelHeight,
      );
    }
    return _cached!;
  }

  @override
  bool shouldReclip(_PanelClipper previous) => previous.host != host;
}

/// Returns the pixels occupied by the camera outside the panel in both eyes.
/// Clip in homogeneous coordinates before the perspective divide, so turning
/// across an edge or walking behind a panel never masks the opposite eye.
@visibleForTesting
Path vrWorldCameraMask(
  Size size,
  StereoHeadRig rig,
  vm.Matrix4 model,
  VrViewerProfile? lens, {
  double panelWidth = VrWorldPanelHost.width,
  double panelHeight = VrWorldPanelHost.height,
}) {
  final cameraPixels = Path()..addRect(Offset.zero & size);
  if (size.isEmpty || !size.isFinite) return cameraPixels;
  final eyeSize = Size(size.width * .5, size.height);
  final holes = Path();
  final halfW = (panelWidth + .018) * .5;
  final bottom = -panelHeight * .5;
  final top = -bottom + VrWorldPanelHost.handleHeight;
  for (final eye in StereoEye.values) {
    final transform =
        rig.eyeCamera(eye).getViewTransform(eyeSize.toSize2D()) * model;
    var poly = [
      for (final p in [
        (-halfW, bottom),
        (halfW, bottom),
        (halfW, top),
        (-halfW, top),
      ])
        transform.transform(vm.Vector4(p.$1, p.$2, 0, 1)),
    ];
    // The canvas cannot show content beyond an eye's rendered texture.
    for (final plane in _clipPlanes) {
      if (poly.isEmpty) break;
      final clipped = <vm.Vector4>[];
      var a = poly.last;
      var av = plane(a);
      for (final b in poly) {
        final bv = plane(b);
        if ((av >= 0) != (bv >= 0)) clipped.add(a + (b - a) * (av / (av - bv)));
        if (bv >= 0) clipped.add(b);
        a = b;
        av = bv;
      }
      poly = clipped;
    }
    if (poly.length < 3) continue;
    final left = eye == StereoEye.left;
    final offset = Offset(left ? 0 : eyeSize.width, 0);
    final vertices = [
      for (final p in poly)
        Offset(
          (1 + p.x / p.w) * eyeSize.width * .5,
          (1 - p.y / p.w) * eyeSize.height * .5,
        ),
    ];
    final edges = <Offset>[];
    for (var i = 0; i < vertices.length; i++) {
      final a = vertices[i];
      if (lens == null) {
        edges.add(a + offset);
        continue;
      }
      // A straight world edge becomes a curve under optical distortion.
      final b = vertices[(i + 1) % vertices.length];
      for (var j = 0; j < 8; j++) {
        final point = VrLensWarpMath.displayEyePoint(
          Offset.lerp(a, b, j / 8)!,
          eyeSize,
          left: left,
          profile: lens,
          inset: rig.stereoImageInset,
        );
        if (point != null) edges.add(point + offset);
      }
    }
    if (edges.length >= 3) {
      holes.addPath(
        Path.combine(
          ui.PathOperation.intersect,
          Path()..addPolygon(edges, true),
          Path()..addRect(offset & eyeSize),
        ),
        Offset.zero,
      );
    }
  }
  return Path.combine(ui.PathOperation.difference, cameraPixels, holes);
}

final _clipPlanes = <double Function(vm.Vector4)>[
  (p) => p.w - .015,
  (p) => p.w + p.x,
  (p) => p.w - p.x,
  (p) => p.w + p.y,
  (p) => p.w - p.y,
];
