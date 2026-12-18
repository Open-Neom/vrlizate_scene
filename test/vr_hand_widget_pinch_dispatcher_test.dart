import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vrlizate_scene/src/vr_hand_laser.dart';
import 'package:vrlizate_scene/ui/vr_hand_hold_visual_state.dart';
import 'package:vrlizate_scene/ui/vr_hand_widget_pinch_dispatcher.dart';

void main() {
  late VrHandWidgetPinchDispatcher hand;
  late int first;
  late int second;
  late Offset left;
  late Offset right;
  late Offset space;
  setUp(() {
    hand = VrHandWidgetPinchDispatcher();
    first = second = 0;
  });
  Future<void> showControls(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Row(
            children: [
              ElevatedButton(
                onPressed: () => first++,
                child: const Text('Apps'),
              ),
              ElevatedButton(
                onPressed: () => second++,
                child: const Text('Ajustes'),
              ),
              Expanded(
                child: MetaData(
                  metaData: vrSceneBackgroundSurfaceMarker,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => fail('A widget event reached the world'),
                    child: const SizedBox.expand(),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    left = tester.getCenter(find.text('Apps'));
    right = tester.getCenter(find.text('Ajustes'));
    space = tester.getCenter(find.byType(MetaData).last);
  }

  bool frame(
    int ms,
    double strength,
    Offset? position, {
    bool occupied = false,
  }) {
    return hand.updatePinch(
      isPinching: hand.indexDown(strength),
      globalPosition: position,
      suppressed: occupied,
      now: DateTime.fromMillisecondsSinceEpoch(ms),
      captureTimestampMicros: ms * 1000,
      enableHaptics: false,
    );
  }

  testWidgets(
    'a stationary short pinch clicks once on release at the shared threshold',
    (tester) async {
      await showControls(tester);
      const close = VrHandLaserAim.closeStrength,
          open = VrHandLaserAim.openStrength;
      frame(0, 0, left);
      frame(10, close - .001, left);
      frame(25, 0, left);
      expect(first, 0);
      frame(40, close, left);
      frame(200, open + .001, left);
      frame(380, open + .001, left);
      expect(first, 0);
      expect(frame(450, open - .001, left), isTrue);
      frame(460, 0, left);
      await tester.pump();
      expect((first, second), (1, 0));
    },
  );

  testWidgets(
    'opening a launcher over a control never clicks when the hold opens',
    (tester) async {
      await showControls(tester);
      frame(0, 0, left);
      frame(10, 1, left);
      for (
        int t = 110;
        t < 10 + vrHandIndexHoldDuration.inMilliseconds;
        t += 100
      ) {
        frame(t, 1, left);
      }
      expect(
        frame(10 + vrHandIndexHoldDuration.inMilliseconds, 0, left),
        isFalse,
      );
      expect(first, 0);
      hand.reset();
      frame(
        900,
        1,
        right,
      ); // A newly displayed panel sees the hand still closed.
      frame(950, 0, right);
      expect(second, 0);
      frame(1000, 1, right);
      frame(1040, 0, right);
      await tester.pump();
      expect((first, second), (0, 1));
    },
  );

  testWidgets(
    'motion, world drags, occupied hands and missing captures cannot click on release',
    (tester) async {
      await showControls(tester);
      frame(0, 0, left);
      frame(10, 1, space);
      frame(20, 0, left); // A 3D drag ended on the toolbar.
      frame(30, 1, left);
      frame(40, 1, right);
      frame(50, 0, left); // Returned after crossing into another target.
      frame(60, 1, left);
      frame(70, 1, left, occupied: true);
      frame(80, 0, left);
      frame(90, 1, left);
      frame(390, 0, left); // No live captures for the whole transition.
      frame(410, 1, left);
      frame(410, 0, left); // Replaying the same capture cannot click.
      frame(425, 1, null);
      frame(440, 0, left);
      await tester.pump();
      expect((first, second), (0, 0));
      await tester.tap(find.text('Ajustes'));
      await tester.pump();
      expect(second, 1);
    },
  );
}
