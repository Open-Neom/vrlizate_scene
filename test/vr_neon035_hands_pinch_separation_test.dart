import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vector_math/vector_math.dart' as vm;
import 'package:vrlizate_avatar/vrlizate_avatar.dart';
import 'package:vrlizate_scene/vrlizate_scene.dart';

void main() {
  group('NEON-035 VrPeerAvatarStage anti-overlap separation', () {
    test(
      'separates NPCs and remote user avatars spawned on identical or colliding coordinates',
      () {
        final stage = VrPeerAvatarStage(
          maxPeers: 16,
          minPeerSeparationMeters: 0.96,
          minViewerSeparationMeters: 0.85,
        );
        final appearance = VrAvatarAppearance(species: VrAvatarSpecies.human);

        // Spawn 4 peers (mix of NPCs and remote users) on the EXACT same spot.
        for (final id in ['npc_1', 'npc_2', 'remote_user_a', 'remote_user_b']) {
          stage.upsertPeer(
            VrPeerAvatarSnapshot(
              peerId: id,
              appearance: appearance,
              x: 2.0,
              y: 0.0,
              z: -4.0,
              yaw: 0.0,
            ),
          );
        }

        // Also spawn a balcony avatar directly above at y = 3.0 m (different floor).
        stage.upsertPeer(
          VrPeerAvatarSnapshot(
            peerId: 'balcony_npc',
            appearance: appearance,
            x: 2.0,
            y: 3.0,
            z: -4.0,
            yaw: 0.0,
          ),
        );

        for (var i = 0; i < 6; i++) {
          stage.tick(1 / 60, eyePosition: vm.Vector3(0.0, 1.6, 0.0));
        }

        final groundIds = ['npc_1', 'npc_2', 'remote_user_a', 'remote_user_b'];
        for (var i = 0; i < groundIds.length; i++) {
          final a = stage.interpolatedPosition(groundIds[i])!;
          for (var j = i + 1; j < groundIds.length; j++) {
            final b = stage.interpolatedPosition(groundIds[j])!;
            final dist = math.sqrt(
              (a.x - b.x) * (a.x - b.x) + (a.z - b.z) * (a.z - b.z),
            );
            expect(
              dist,
              greaterThanOrEqualTo(0.95),
              reason:
                  '${groundIds[i]} and ${groundIds[j]} must never overlap (got $dist m)',
            );
          }
        }

        // Balcony peer on another floor stays right at (2.0, 3.0, -4.0).
        final balcony = stage.interpolatedPosition('balcony_npc')!;
        expect((balcony.x - 2.0).abs(), lessThan(0.01));
        expect((balcony.z - (-4.0)).abs(), lessThan(0.01));

        stage.dispose();
      },
    );

    test('keeps peers outside local viewer personal space', () {
      final stage = VrPeerAvatarStage(
        maxPeers: 8,
        minViewerSeparationMeters: 0.85,
      );
      stage.upsertPeer(
        VrPeerAvatarSnapshot(
          peerId: 'too_close_npc',
          appearance: VrAvatarAppearance(species: VrAvatarSpecies.robot),
          x: 0.1,
          y: 0.0,
          z: -0.1,
          yaw: 0.0,
        ),
      );

      stage.tick(1 / 60, eyePosition: vm.Vector3(0.0, 1.6, 0.0));
      final p = stage.interpolatedPosition('too_close_npc')!;
      final viewerDist = math.sqrt(p.x * p.x + p.z * p.z);
      expect(viewerDist, greaterThanOrEqualTo(0.84));
      stage.dispose();
    });
  });

  group('NEON-035 VrHandVisualStyle avatar personalization', () {
    test('adapts material, sleeve cuff, and joints to each avatar species', () {
      final human = VrHandVisualStyle.fromAvatar(
        VrAvatarAppearance(
          species: VrAvatarSpecies.human,
          bodyColorArgb: 0xFF3978C6,
          accentColorArgb: 0xFF7EF0DD,
        ),
      );
      expect(human.cuffColor, const Color(0xFF3978C6));
      expect(human.accentColor, const Color(0xFF7EF0DD));
      expect(human.roboticJoints, isFalse);
      expect(human.translucentEnergy, isFalse);

      final robot = VrHandVisualStyle.fromAvatar(
        VrAvatarAppearance(
          species: VrAvatarSpecies.robot,
          bodyColorArgb: 0xFF289B85,
          accentColorArgb: 0xFFFFD166,
        ),
      );
      expect(robot.roboticJoints, isTrue);
      expect(robot.accentColor, const Color(0xFFFFD166));

      final orb = VrHandVisualStyle.fromAvatar(
        VrAvatarAppearance(
          species: VrAvatarSpecies.orb,
          bodyColorArgb: 0xFF8258C9,
          accentColorArgb: 0xFF00E5FF,
        ),
      );
      expect(orb.translucentEnergy, isTrue);
      expect(orb.opacity, lessThan(human.opacity));
    });
  });

  group('NEON-035 Pinch widget/menu selection & volumetric hands overlay', () {
    VrTrackedHandsSnapshot makeHands({
      required bool pinching,
      vm.Vector3? tipHeadRel,
      List<vm.Vector3>? landmarks21,
      int? timestampMicros,
    }) {
      final rel = tipHeadRel ?? vm.Vector3(0.0, 0.0, -0.50);
      return VrTrackedHandsSnapshot(
        timestampMicros:
            timestampMicros ?? DateTime.now().microsecondsSinceEpoch,
        right: VrTrackedHandSample(
          confidence: 0.94,
          headRelativeMeters: rel,
          pinchTipHeadRelativeMeters: rel,
          palmDepthMeters: -rel.z,
          pinchStrength: pinching ? 0.96 : 0.12,
          activePinchFinger: pinching ? VrPinchFinger.indexFinger : null,
          fingerPinchStrengths: pinching
              ? const {VrPinchFinger.indexFinger: 0.96}
              : const {VrPinchFinger.indexFinger: 0.12},
          landmarks21Normalized: landmarks21,
        ),
        sourceLabel: 'Test Hand',
      );
    }

    for (final stereo in [false, true]) {
      testWidgets(
        'Index pinch selects one Flutter action on release (stereo=$stereo)',
        (tester) async {
          var buttonTaps = 0;
          var bgTaps = 0;
          Offset? lastPinchTap;

          var stamp = 1000000;
          final center = vm.Vector3(0, 0, -.5);
          final edge = vm.Vector3(-.32, .14, -.5);
          final handsNotifier = ValueNotifier<VrTrackedHandsSnapshot>(
            makeHands(
              pinching: false,
              tipHeadRel: center,
              timestampMicros: stamp,
            ),
          );

          await tester.pumpWidget(
            MaterialApp(
              home: Scaffold(
                body: SizedBox(
                  width: 800,
                  height: 400,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      // Marked bare 3D scene viewport background
                      GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () => bgTaps++,
                        child: const MetaData(
                          metaData: vrSceneBackgroundSurfaceMarker,
                          behavior: HitTestBehavior.translucent,
                          child: SizedBox.expand(),
                        ),
                      ),
                      Row(
                        children: [
                          for (var eye = 0; eye < (stereo ? 2 : 1); eye++)
                            Expanded(
                              child: Center(
                                child: ElevatedButton(
                                  onPressed: () => buttonTaps++,
                                  child: const Text('Seleccionar'),
                                ),
                              ),
                            ),
                        ],
                      ),
                      // Volumetric hands + universal pinch dispatcher overlay
                      ValueListenableBuilder<VrTrackedHandsSnapshot>(
                        valueListenable: handsNotifier,
                        builder: (context, hands, _) =>
                            VrMixedRealityHandsAndPaintOverlay(
                              stereoSplit: stereo,
                              trackedHands: hands,
                              handStyle: VrHandVisualStyle.fromAvatar(
                                VrAvatarAppearance(
                                  species: VrAvatarSpecies.robot,
                                ),
                              ),
                              enableWidgetPinchSelection: true,
                              onWidgetPinchTap: (pos) => lastPinchTap = pos,
                            ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
          await tester.pump();

          Future<void> frame(bool closed, vm.Vector3 tip) async {
            stamp += 100000;
            handsNotifier.value = makeHands(
              pinching: closed,
              tipHeadRel: tip,
              timestampMicros: stamp,
            );
            await tester.pump();
            await tester.pump();
          }

          await frame(true, center);
          expect(buttonTaps, 0);
          expect(lastPinchTap, isNull);
          await frame(false, center);
          expect(buttonTaps, 1);
          expect(lastPinchTap, isNotNull);

          await frame(false, edge);
          await frame(true, edge);
          await frame(false, edge);
          expect(buttonTaps, 1);
          expect(bgTaps, 0);
          await tester.pumpWidget(const SizedBox());
          handsNotifier.dispose();
        },
      );
    }

    testWidgets(
      'NEON-036: renders in-hand holographic Menu charging card and Double-Pinch Back ring cleanly',
      (tester) async {
        final hands = makeHands(pinching: true);

        // 1. Single Pinch on Hold -> Menu charging hologram above hand
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SizedBox(
                width: 800,
                height: 400,
                child: VrMixedRealityHandsAndPaintOverlay(
                  stereoSplit: false,
                  trackedHands: hands,
                  handHoldState: const VrHandHoldVisualState(
                    active: true,
                    progress: 0.65,
                    isBackHold: false,
                    hand: ControllerHand.right,
                    label: 'Menú VRlizate',
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        expect(tester.takeException(), isNull);

        // 2. Double Pinch on Hold -> Back/Exit ring in stereo split
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SizedBox(
                width: 800,
                height: 400,
                child: VrMixedRealityHandsAndPaintOverlay(
                  stereoSplit: true,
                  trackedHands: hands,
                  handHoldState: const VrHandHoldVisualState(
                    active: true,
                    progress: 0.80,
                    isBackHold: true,
                    hand: ControllerHand.right,
                    label: 'Volver a VRlizate',
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        expect(tester.takeException(), isNull);
      },
    );
  });
}
