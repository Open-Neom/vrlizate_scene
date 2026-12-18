import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vrlizate_scene/ui/vr_hand_menu_cursor_overlay.dart';
import 'package:vrlizate_scene/src/vr_hand_laser.dart';

void main() {
  for (final stereo in [false, true]) {
    testWidgets(
      'settings paints a cursor above its content for each active eye (stereo=$stereo)',
      (tester) async {
        final source = MaterialPageRoute<void>(
          builder: (_) => const SizedBox(),
        );
        await tester.pumpWidget(
          MaterialApp(
            home: VrHandMenuCursorOverlay(
              sourceRoute: source,
              child: const ColoredBox(color: Colors.black),
            ),
          ),
        );
        final host = VrHandMenuCursors.forView(tester.view.viewId)!;
        expect(host.accepts(source), isTrue);
        expect(host.accepts(null), isFalse);
        const left = Offset(80, 150), right = Offset(470, 150);
        bool update(int stamp, double value) =>
            host.update(true, stamp, left, stereo ? right : null, value);
        const close = VrHandLaserAim.closeStrength;
        const open = VrHandLaserAim.openStrength;
        expect(update(1000, close - .001), isFalse);
        expect(update(2000, close), isTrue);
        expect(update(3000, open + .001), isTrue);
        expect(update(4000, open - .001), isFalse);
        await tester.pump();
        final box = tester.renderObject<RenderRepaintBoundary>(
          find.byKey(const ValueKey('vrl_hand_menu_cursor_canvas')),
        );
        final alpha = await tester.runAsync(() async {
          final image = await box.toImage(pixelRatio: 1);
          try {
            final bytes = await image.toByteData(
              format: ui.ImageByteFormat.rawRgba,
            );
            int at(Offset p) => bytes!.getUint8(
              4 * (p.dy.floor() * image.width + p.dx.floor()) + 3,
            );
            return [at(left), at(right), at(const Offset(300, 150))];
          } finally {
            image.dispose();
          }
        });
        expect(alpha, [
          greaterThan(220),
          stereo ? greaterThan(220) : equals(0),
          equals(0),
        ]);
        await tester.pump(const Duration(milliseconds: 251));
        expect(host.positions(true), [null, null]);
        expect(
          update(4000, .85),
          isFalse,
        ); // Replaying a frozen hand cannot click.
        expect(host.positions(true), [null, null]);
        await tester.pumpWidget(const SizedBox());
        expect(VrHandMenuCursors.forView(tester.view.viewId), isNull);
      },
    );
  }
}
