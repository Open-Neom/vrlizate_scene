import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vrlizate_scene/vrlizate_scene.dart';

void main() {
  test('a monocular texture has the same crop and zoom in either eye', () {
    final points = List.filled(21, const Offset(.5, .5));
    points[8] = const Offset(.6, .4);
    points[9] = const Offset(.55, .6);
    final optical = VrHandCameraProjection(
      imageSize: const Size(1600, 900),
      right: points,
      zoom: 1.25,
    );
    points[8] = Offset.zero;
    const eye = Size(500, 500);
    final hand = optical.projectHand(isRight: true, viewport: eye)!;
    expect(hand[8].dx, closeTo(250 + 1600 * .1 * 1.25 * 500 / 900, .00001));
    expect(hand[8].dy, closeTo(187.5, .00001));
    expect(
      optical.projectPinch(isRight: true, viewport: eye),
      (hand[4] + hand[8]) / 2,
    );
    expect(
      optical.projectPalm(isRight: true, viewport: eye),
      (hand[0] + hand[9]) / 2,
    );
    expect(optical.projectHand(isRight: false, viewport: eye), isNull);
    expect(optical.projectHand(isRight: true, viewport: Size.zero), isNull);
  });

  test('invalid and absent registrations yield no measured cursor or skin', () {
    final optical = VrHandCameraProjection(
      imageSize: const Size(1600, 900),
      left: List.filled(21, const Offset(double.nan, 0)),
    );
    for (final model in [optical, const VrHandCameraProjection.empty()]) {
      expect(
        model.projectHand(isRight: false, viewport: const Size(400, 300)),
        isNull,
      );
      expect(
        model.projectPinch(isRight: false, viewport: const Size(400, 300)),
        isNull,
      );
    }
  });
}
