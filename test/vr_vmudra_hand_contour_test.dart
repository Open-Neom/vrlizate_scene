import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vector_math/vector_math.dart' as vm;
import 'package:vrlizate_scene/vrlizate_scene.dart';

const _eyeSize = 320.0;
const _openHand = <(double, double)>[
  (.50, .78),
  (.38, .65),
  (.28, .56),
  (.21, .50),
  (.16, .44),
  (.36, .48),
  (.33, .35),
  (.31, .27),
  (.29, .19),
  (.50, .48),
  (.50, .33),
  (.50, .24),
  (.50, .16),
  (.62, .50),
  (.64, .37),
  (.66, .30),
  (.68, .22),
  (.71, .55),
  (.76, .45),
  (.79, .39),
  (.82, .33),
];

List<Offset> _cameraPoints(bool left, bool pinch) {
  final points = [for (final (x, y) in _openHand) Offset(x, y)];
  if (pinch) {
    points.replaceRange(2, 5, const [
      Offset(.31, .57),
      Offset(.39, .49),
      Offset(.45, .55),
    ]);
    points.replaceRange(6, 9, const [
      Offset(.34, .40),
      Offset(.41, .43),
      Offset(.45, .55),
    ]);
    // Fold the middle finger over the palm, away from the contact cue.
    points.replaceRange(10, 13, const [
      Offset(.50, .55),
      Offset(.57, .62),
      Offset(.51, .68),
    ]);
  }
  return left ? [for (final p in points) Offset(1 - p.dx, p.dy)] : points;
}

final _armed = VrMudraFrameState(
  gate: const VrMudraGateState(
    armed: true,
    requireGate: true,
    stackedDetected: false,
    holdProgress: 0,
    justToggled: false,
  ),
  left: VrMudraFrameState.idle.left,
  right: VrMudraFrameState.idle.right,
  walk: VrMudraFrameState.idle.walk,
);

Future<(Uint8List, int)> _render(
  WidgetTester tester, {
  required bool stereo,
  required bool left,
  double mix = 1,
  bool hasCameraHand = true,
  bool armed = true,
  bool pinch = false,
  VrHandHoldVisualState hold = VrHandHoldVisualState.idle,
  Offset? thumbBase,
}) async {
  final width = _eyeSize * (stereo ? 2 : 1);
  final size = Size(width, _eyeSize);
  await tester.binding.setSurfaceSize(size);
  addTearDown(() => tester.binding.setSurfaceSize(null));
  final key = GlobalKey();
  const depth = .368;
  final points = _cameraPoints(left, pinch);
  if (thumbBase != null) points[1] = thumbBase;
  final hand = VrTrackedHandSample(
    headRelativeMeters: vm.Vector3(0, -.13 * depth / .68, -depth),
    confidence: .98,
    pinchStrength: pinch ? .98 : 0,
    landmarks21Normalized: [for (final p in points) vm.Vector3(p.dx, p.dy, 0)],
  );
  await tester.pumpWidget(
    Directionality(
      textDirection: TextDirection.ltr,
      child: RepaintBoundary(
        key: key,
        child: VrMixedRealityHandsAndPaintOverlay(
          trackedHands: VrTrackedHandsSnapshot(
            timestampMicros: 1,
            left: left ? hand : null,
            right: left ? null : hand,
          ),
          stereoSplit: stereo,
          enableWidgetPinchSelection: false,
          passthroughMix: mix,
          cameraProjection: mix == 0
              ? null
              : hasCameraHand
              ? VrHandCameraProjection(
                  imageSize: const Size.square(_eyeSize),
                  left: left ? points : const [],
                  right: left ? const [] : points,
                )
              : const VrHandCameraProjection.empty(),
          mudraState: armed ? _armed : VrMudraFrameState.idle,
          handHoldState: hold,
        ),
      ),
    ),
  );
  await tester.pump();
  final boundary =
      key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  return (await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 1);
    try {
      final bytes = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      return (bytes!.buffer.asUint8List(), image.width);
    } finally {
      image.dispose();
    }
  }))!;
}

int _alpha(Uint8List pixels, int width, int x, int y) =>
    pixels[(y * width + x) * 4 + 3];

void main() {
  testWidgets('only a sustained launcher pinch draws a guide in both eyes', (tester) async {
    Future<(Uint8List, int)> hold(double progress) => _render(
      tester,
      stereo: true,
      left: false,
      pinch: true,
      hold: VrHandHoldVisualState(
        active: true,
        progress: progress,
        isBackHold: false,
        hand: ControllerHand.right,
        label: 'Apps',
      ),
    );
    final (tap, width) = await hold(.1);
    final (charging, _) = await hold(.65);
    final (done, _) = await hold(1);
    expect(done, orderedEquals(tap));
    for (final x0 in [0, width ~/ 2]) {
      var changed = 0;
      for (var y = 0; y < _eyeSize; y++) {
        for (var x = x0; x < x0 + width ~/ 2; x++) {
          if (_alpha(charging, width, x, y) > 200 &&
              _alpha(tap, width, x, y) < 100) {
            changed++;
          }
        }
      }
      expect(changed, greaterThan(1200));
      expect(changed, lessThan(_eyeSize * _eyeSize * .16));
    }
  });

  for (final stereo in [false, true]) {
    testWidgets(
      'armed vMudras keep the palm translucent and fingers distinct in ${stereo ? "stereo" : "mono"}',
      (tester) async {
        final (pixels, width) = await _render(
          tester,
          stereo: stereo,
          left: stereo,
          mix: 1,
        );
        final eyes = stereo ? 2 : 1;
        for (var eye = 0; eye < eyes; eye++) {
          final leftEdge = eye * _eyeSize.toInt();
          int alpha(int x, int y) => _alpha(pixels, width, leftEdge + x, y);
          // No persistent vMudras badge above an idle hand in either eye.
          for (final y in [15, 20, 25, 30]) {
            expect(alpha(160, y), 0);
          }
          // At this row the synthetic hand has four separated fingertips.
          // Check each digit draws its contour while the gaps show the camera.
          final line = [for (var x = 0; x < _eyeSize; x++) alpha(x, 118)];
          int screenX(double x) => ((stereo ? 1 - x : x) * _eyeSize).round();
          for (final x in [.335, .50, .64, .80]) {
            final center = screenX(x);
            final finger = line.sublist(center - 12, center + 13);
            expect(
              finger.any((a) => a > 36),
              isTrue,
              reason: 'eye $eye, finger $x',
            );
          }
          for (final gap in [.415, .57, .72]) {
            expect(
              line[screenX(gap)],
              lessThanOrEqualTo(24),
              reason: 'eye $eye, gap $gap',
            );
          }
          expect(
            alpha(160, 199),
            lessThanOrEqualTo(50),
            reason: 'eye $eye must leave the real palm visible',
          );
          final maxFingerAlpha = line.reduce((a, b) => a > b ? a : b);
          expect(
            maxFingerAlpha,
            lessThan(180),
            reason: 'eye $eye must avoid opaque joint or bone marks',
          );
        }
      },
    );
  }

  testWidgets('vMudras in virtual view replace avatar shading with a contour', (
    tester,
  ) async {
    final (avatar, width) = await _render(
      tester,
      stereo: false,
      left: false,
      mix: 0,
      armed: false,
    );
    final (contour, _) = await _render(
      tester,
      stereo: false,
      left: false,
      mix: 0,
    );
    expect(_alpha(avatar, width, 160, 199), greaterThan(180));
    expect(_alpha(contour, width, 160, 199), inInclusiveRange(1, 50));
  });

  for (final left in [true, false]) {
    testWidgets('stereo thumb starts at the palm and ignores CMC jitter (left=$left)', (tester) async {
      Future<Uint8List> render({Offset? thumbBase, bool armed = false}) async {
        final (pixels, _) = await _render(
          tester,
          stereo: true,
          left: left,
          mix: 0,
          armed: armed,
          thumbBase: thumbBase,
        );
        return pixels;
      }
      final open = await render();
      // No switch to the segmented avatar when the vMudra gate is paused.
      expect(open, orderedEquals(await render(armed: true)));
      final moved = await render(thumbBase: Offset(left ? .73 : .27, .77));
      expect(moved, orderedEquals(open));
      for (final edge in [0, 320]) {
        var ink = 0;
        for (var y = 0; y < 320; y++) {
          for (var x = edge; x < edge + 320; x++) {
            if (_alpha(open, 640, x, y) > 0) ink++;
          }
        }
        expect(ink, greaterThan(500));
      }
    });
  }

  testWidgets('a folded finger leaves no seam across the inside of the palm', (
    tester,
  ) async {
    final (pixels, width) = await _render(
      tester,
      stereo: false,
      left: false,
      pinch: true,
    );
    // Around middle-finger PIP and DIP, the finger overlaps the palm. Only
    // the fill of the silhouette should show there, well away from the pinch ring.
    final interior = [
      for (var y = 185; y <= 196; y++)
        for (var x = 170; x <= 180; x++) _alpha(pixels, width, x, y),
    ];
    expect(interior, everyElement(inInclusiveRange(1, 50)));
    // The pinching thumb and index retain their contact indicator.
    expect([
      for (var y = 170; y <= 182; y++)
        for (var x = 138; x <= 150; x++) _alpha(pixels, width, x, y),
    ], contains(greaterThan(120)));
  });

  testWidgets(
    'camera samples disappear while the tracked hand loses its camera landmarks',
    (tester) async {
      final (pixels, width) = await _render(
        tester,
        stereo: false,
        left: false,
        hasCameraHand: false,
      );
      final hasHandPixels = Iterable<int>.generate(220 - 96, (i) => i + 96).any(
        (y) => pixels
            .sublist(4 * (y * width + 50), 4 * (y * width + 270))
            .any((channel) => channel != 0),
      );
      expect(
        hasHandPixels,
        isFalse,
        reason: 'missing camera landmarks must not synthesize a hand',
      );
    },
  );
  testWidgets(
    'a pinch selects the projected camera point in the right eye only',
    (tester) async {
      const size = Size(640, 320);
      await tester.binding.setSurfaceSize(size);
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final points = _cameraPoints(false, true);
      final camera = VrHandCameraProjection(
        imageSize: const Size.square(320),
        right: points,
      );
      // Thumb and index meet at (0.45, 0.55), or (464, 176) in the right eye.
      // A second button covers the same tracked pose's mono fallback at (320,160).
      const cameraTarget = Offset(464, 176);
      const fallbackTarget = Offset(320, 160);
      final clicks = <Offset>[];
      Widget button(Offset center) => Positioned.fromRect(
        rect: Rect.fromCenter(center: center, width: 36, height: 36),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => clicks.add(center),
        ),
      );
      var captureMicros = 0;
      Future<void> frame({
        required VrHandCameraProjection projection,
        required bool pinch,
      }) async {
        captureMicros += const Duration(milliseconds: 40).inMicroseconds;
        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: Stack(
              fit: StackFit.expand,
              children: [
                button(cameraTarget),
                button(fallbackTarget),
                VrMixedRealityHandsAndPaintOverlay(
                  stereoSplit: true,
                  passthroughMix: 1,
                  mudraState: _armed,
                  cameraProjection: projection,
                  trackedHands: VrTrackedHandsSnapshot(
                    timestampMicros: captureMicros,
                    right: VrTrackedHandSample(
                      headRelativeMeters: vm.Vector3(0, 0, -.5),
                      confidence: .98,
                      pinchStrength: pinch ? .98 : 0,
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
        await tester.pump();
      }

      await frame(
        projection: const VrHandCameraProjection.empty(),
        pinch: false,
      );
      await frame(
        projection: const VrHandCameraProjection.empty(),
        pinch: true,
      );
      await frame(
        projection: const VrHandCameraProjection.empty(),
        pinch: false,
      );
      expect(
        clicks,
        isEmpty,
        reason: 'camera loss must not click a fallback UI coordinate',
      );
      await frame(projection: camera, pinch: false);
      await frame(projection: camera, pinch: true);
      await frame(projection: camera, pinch: true);
      expect(clicks, isEmpty, reason: 'holding a pinch has not clicked yet');
      await frame(projection: camera, pinch: false);
      await frame(projection: camera, pinch: false);
      expect(clicks, [
        cameraTarget,
      ], reason: 'releasing the pinch selects the right-eye button once');
    },
  );
}
