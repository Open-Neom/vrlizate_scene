import 'package:flutter_test/flutter_test.dart';
import 'package:vrlizate_avatar/vrlizate_avatar.dart';
import 'package:vrlizate_scene/src/avatar/vr_avatar_geometry.dart'
    show VrAvatarShape;
import 'package:vrlizate_scene/vrlizate_scene.dart';

void main() {
  for (final detail in VrAvatarDetail.values) {
    test(
      'local body switches batches at $detail without retargeting the peer',
      () {
        final stage = VrPeerAvatarStage(meshDetail: detail);
        addTearDown(stage.dispose);
        final authored = VrAvatarAppearance(species: VrAvatarSpecies.human);
        VrPeerAvatarSnapshot snapshot(String id, {int sequence = 100}) =>
            VrPeerAvatarSnapshot(
              peerId: id,
              appearance: authored,
              x: id == 'npc' ? -1 : 1,
              z: -3,
              yaw: 0,
              vx: .5,
              sequence: sequence,
            );
        stage.upsertPeer(snapshot('remote'));
        stage.upsertPeer(snapshot('npc'));
        stage.tick(.05);
        final before = stage.interpolatedPosition('npc')!;
        final phase = stage.peerWalkPhase('npc');
        final skin = stage.debugPart('npc', 'head')!;
        final torso = stage.debugPart('npc', 'torso')!;
        expect(torso.shape, VrAvatarShape.round);
        stage.setLocalLook('npc', (
          appearance: authored.copyWith(bodyColorArgb: 0xfffe5b00),
          blockBody: true,
        ));
        expect(stage.debugPart('npc', 'torso')!.shape, VrAvatarShape.softBox);
        expect(
          stage.debugPart('npc', 'left_leg')!.shape,
          VrAvatarShape.softBox,
        );
        expect(stage.debugPart('npc', 'torso')!.color, isNot(torso.color));
        expect(stage.debugPart('npc', 'head'), skin);
        expect(stage.debugPart('remote', 'torso'), torso);
        expect(stage.localLookFor('remote'), isNull);
        expect(stage.peerWalkPhase('npc'), phase);
        expect(stage.interpolatedPosition('npc'), before);
        expect(
          stage.upsertPeer(snapshot('npc', sequence: 99)),
          isFalse,
          reason: 'An older snapshot cannot undo the local style',
        );
        expect(stage.localLookFor('npc')!.blockBody, isTrue);
        stage.setLocalLook('npc', null);
        expect(stage.debugPart('npc', 'torso'), torso);
        expect(
          stage.upsertPeer(snapshot('npc')),
          isTrue,
          reason: 'Repeats of the current sequence remain accepted',
        );
        expect(stage.peerCount, 2);
      },
    );
  }
}
