import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:vrlizate/vrlizate.dart' show VrPinchFinger;

/// Measured hands expressed in the upright, displayed visor camera image.
/// The same monocular texture is fitted independently inside each stereo eye.
@immutable
final class VrHandCameraProjection {
  VrHandCameraProjection({
    required this.imageSize,
    List<Offset> left = const [],
    List<Offset> right = const [],
    this.zoom = 1,
    this.fit = BoxFit.cover,
  }) : left = List.unmodifiable(left),
       right = List.unmodifiable(right);

  const VrHandCameraProjection.empty()
    : imageSize = Size.zero,
      left = const [],
      right = const [],
      zoom = 1,
      fit = BoxFit.cover;

  final Size imageSize;
  final List<Offset> left, right;
  final double zoom;
  final BoxFit fit;

  ({Rect source, Rect destination})? _rects(Size viewport) {
    if (imageSize.isEmpty ||
        !imageSize.isFinite ||
        viewport.isEmpty ||
        !viewport.isFinite ||
        !zoom.isFinite ||
        zoom <= 0) {
      return null;
    }
    final sizes = applyBoxFit(fit, imageSize, viewport);
    return (
      source: Alignment.center.inscribe(sizes.source, Offset.zero & imageSize),
      destination: Alignment.center.inscribe(
        sizes.destination,
        Offset.zero & viewport,
      ),
    );
  }

  Offset _map(Offset uv, Rect source, Rect destination) {
    final x = ((uv.dx - .5) * zoom + .5) * imageSize.width;
    final y = ((uv.dy - .5) * zoom + .5) * imageSize.height;
    return Offset(
      destination.left + (x - source.left) * destination.width / source.width,
      destination.top + (y - source.top) * destination.height / source.height,
    );
  }

  List<Offset>? projectHand({required bool isRight, required Size viewport}) {
    final points = isRight ? right : left;
    if (points.length != 21 || points.any((p) => !p.isFinite)) return null;
    final rects = _rects(viewport);
    if (rects == null) return null;
    return List.generate(
      21,
      (i) => _map(points[i], rects.source, rects.destination),
      growable: false,
    );
  }

  Offset? projectIndex({required bool isRight, required Size viewport}) =>
      _projectMidpoint(isRight, viewport, 8, 8);

  Offset? projectPinch({
    required bool isRight,
    required Size viewport,
    VrPinchFinger finger = VrPinchFinger.indexFinger,
  }) => _projectMidpoint(isRight, viewport, 4, finger.tipLandmarkIndex);

  Offset? projectPalm({required bool isRight, required Size viewport}) =>
      _projectMidpoint(isRight, viewport, 0, 9);

  Offset? _projectMidpoint(bool isRight, Size viewport, int a, int b) {
    final points = isRight ? right : left;
    if (points.length != 21 || points.any((p) => !p.isFinite)) return null;
    final rects = _rects(viewport);
    if (rects == null) return null;
    return _map((points[a] + points[b]) * .5, rects.source, rects.destination);
  }

  @override
  bool operator ==(Object other) =>
      other is VrHandCameraProjection &&
      imageSize == other.imageSize &&
      zoom == other.zoom &&
      fit == other.fit &&
      listEquals(left, other.left) &&
      listEquals(right, other.right);

  @override
  int get hashCode => Object.hash(
    imageSize,
    zoom,
    fit,
    Object.hashAll(left),
    Object.hashAll(right),
  );
}
