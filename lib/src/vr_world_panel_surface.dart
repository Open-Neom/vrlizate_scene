import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:flutter_scene/scene.dart' as fs;
import 'package:vector_math/vector_math.dart' as vm;
import 'package:vrlizate_widgets/vrlizate_widgets.dart' show VrWidgetConstants;

import 'vr_sculpted_geometry.dart';

/// One live control surface in the scene, shared by the stereo cameras.
/// The node origin is the center of the interactive face. Negative local X
/// is the left edge of Flutter Scene's texture, positive local X is the right
/// edge, and positive Y is up.
class VrWorldPanelSurface {
  VrWorldPanelSurface({
    required String id,
    required Widget child,
    required this.widthMeters,
    required this.heightMeters,
    double? initialRatio,
  }) : node = fs.Node(name: 'world_panel_$id') {
    if (!widthMeters.isFinite ||
        widthMeters <= 0 ||
        !heightMeters.isFinite ||
        heightMeters <= 0) {
      throw ArgumentError('The panel dimensions must be finite and positive.');
    }
    const defaultHeightMeters = 0.70 / 1.6;
    final rawLogicalHeight = (heightMeters / defaultHeightMeters * 460.0)
        .clamp(150.0, 560.0);
    final rawLogicalWidth = rawLogicalHeight * widthMeters / heightMeters;
    final scaleCap = rawLogicalWidth > 840.0 ? 840.0 / rawLogicalWidth : 1.0;
    final size = Size(
      rawLogicalWidth * scaleCap,
      rawLogicalHeight * scaleCap,
    );
    final ratio = math.min(
      initialRatio ?? VrWidgetConstants.surfaceMaxPixelRatio,
      VrWidgetConstants.surfaceMaxTextureDimension / size.longestSide,
    );
    _ratio = ValueNotifier(ratio);
    component = _PanelComponent(
      ratio: _ratio,
      child: ValueListenableBuilder<double>(
        valueListenable: _ratio,
        builder: (context, ratio, _) {
          final data = MediaQuery.of(context).copyWith(
            size: size,
            devicePixelRatio: ratio,
            padding: EdgeInsets.zero,
            viewPadding: EdgeInsets.zero,
            viewInsets: EdgeInsets.zero,
            systemGestureInsets: EdgeInsets.zero,
          );
          return MediaQuery(data: data, child: child);
        },
      ),
      size: size,
      worldHeight: heightMeters,
      // The cameras, cursor and grab pose still update on every scene frame.
      update: const fs.WidgetUpdatePolicy.interval(Duration(milliseconds: 100)),
      // Only the face and cursor use display-referred color. That pass
      // depth-tests but never writes depth, even with an opaque alpha mode.
      material: fs.UnlitMaterial()
        ..displayReferred = true
        ..vertexColorWeight = 0
        ..doubleSided = true
        ..alphaMode = fs.AlphaMode.opaque,
      input: fs.WidgetInput.manual,
      occlusionHiding: true,
    );
    node
      ..shadowCastingMode = fs.ShadowCastingMode.off
      ..addComponent(component);

    // The backplate and grab rail have physical thickness at grazing angles.
    // Leave a small gap behind the lit face to avoid depth flicker.
    node.add(
      _solid(
          'world_panel_back',
          vm.Vector3(widthMeters + .018, heightMeters + gripHeight, .022),
          .021,
          const Color(0xff23313d),
        )
        ..localTransform = vm.Matrix4.translationValues(
          0,
          gripHeight / 2,
          -.014,
        ),
    );
    node.add(
      _handle =
          _solid(
              'world_panel_handle',
              vm.Vector3(widthMeters * .44, gripHeight * .28, .019),
              .012,
              const Color(0xff87dace),
            )
            ..localTransform = vm.Matrix4.translationValues(
              0,
              (heightMeters + gripHeight) / 2,
              .003,
            ),
    );
    _cursor =
        fs.Node(
            name: 'world_panel_contact',
            mesh: fs.Mesh(
              fs.SphereGeometry(radius: .008, segments: 12, rings: 6),
              _ink(const Color(0xffa5fff3)),
            ),
          )
          ..visible = false
          ..raycastable = false
          ..shadowCastingMode = fs.ShadowCastingMode.off;
    node.add(_cursor);
  }

  static const double gripHeight = .095;
  final double widthMeters;
  final double heightMeters;
  final fs.Node node;
  late final fs.WidgetComponent component;
  late final fs.Node _cursor;
  late final fs.Node _handle;
  Offset? _point;
  late final ValueNotifier<double> _ratio;

  /// Change density without replacing the component, Navigator or pointers.
  void setDensity(double ratio) {
    _ratio.value = math.min(
      ratio,
      VrWidgetConstants.surfaceMaxTextureDimension / component.size.longestSide,
    );
  }

  void dispose() => _ratio.dispose();

  static fs.UnlitMaterial _ink(Color color) => fs.UnlitMaterial()
    ..displayReferred = true
    ..vertexColorWeight = 0
    ..baseColorFactor.setValues(color.r, color.g, color.b, 1);

  static fs.Node _solid(
    String name,
    vm.Vector3 size,
    double radius,
    Color color,
  ) =>
      fs.Node(
          name: name,
          mesh: fs.Mesh(
            VrSculptedGeometry.beveledBox(
              size,
              cornerRadius: radius,
              bevelZ: .003,
            ),
            // The backplate is taller than the face, with its center above
            // the face. Sorting both by center depth would hide the entire
            // texture when looking down. Put the housing in the opaque pass.
            _ink(color)
              ..displayReferred = false
              ..alphaMode = fs.AlphaMode.opaque,
          ),
        )
        ..raycastable = false
        ..shadowCastingMode = fs.ShadowCastingMode.off;

  /// Feedback belongs to the same depth-tested rail in both eyes.
  void setGrabbed(bool grabbed) {
    final material =
        _handle.mesh!.primitives.single.material as fs.UnlitMaterial;
    final color = grabbed ? const Color(0xffffcb64) : const Color(0xff87dace);
    material.baseColorFactor.setValues(color.r, color.g, color.b, 1);
  }

  void point(Offset? uv) {
    if (_point == uv) return;
    _point = uv;
    _cursor.visible = uv != null;
    if (uv != null) {
      _cursor.localTransform = vm.Matrix4.translationValues(
        (uv.dx - .5) * widthMeters,
        (.5 - uv.dy) * heightMeters,
        uv.dy < 0 ? .021 : .007,
      );
    }
  }

  void tap(Offset uv, {int pointer = 0}) =>
      component.controller.tapAt(uv, pointer: pointer);
  void down(Offset uv, {int pointer = 0}) =>
      component.controller.pointerDown(uv, pointer: pointer);
  void move(Offset uv, {int pointer = 0}) =>
      component.controller.pointerMove(uv, pointer: pointer);
  void up(Offset uv, {int pointer = 0}) =>
      component.controller.pointerUp(uv, pointer: pointer);
  void cancel({int pointer = 0}) =>
      component.controller.pointerCancel(pointer: pointer);
  void scroll(Offset uv, Offset delta) =>
      component.controller.pointerScroll(uv, delta);
}

// SceneView keys its WidgetTexture by component identity. Rebuilding the view
// with a different density keeps the same render object and overlay entries.
class _PanelComponent extends fs.WidgetComponent {
  _PanelComponent({
    required this.ratio,
    required super.child,
    required super.size,
    required super.worldHeight,
    required super.input,
    required super.update,
    required super.material,
    required super.occlusionHiding,
  });
  final ValueNotifier<double> ratio;

  @override
  double get pixelRatio => ratio.value;
}
