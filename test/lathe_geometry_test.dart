import 'package:flutter_test/flutter_test.dart';
import 'package:vector_math/vector_math.dart' as vm;
import 'package:vrlizate_scene/vrlizate_scene.dart';

void main() {
  test('a capped lathe has outward faces and usable pole tangents', () {
    const segments = 8;
    final mesh = LatheGeometry.revolveArrays([
      vm.Vector2(0, 0),
      vm.Vector2(1, 0),
      vm.Vector2(1, 2),
      vm.Vector2(0, 2),
    ], segments: segments);

    var bottomFaces = 0;
    var sideFaces = 0;
    var topFaces = 0;
    for (var i = 0; i < mesh.indices.length; i += 3) {
      final a = vm.Vector3.array(mesh.positions, 3 * mesh.indices[i]);
      final b = vm.Vector3.array(mesh.positions, 3 * mesh.indices[i + 1]);
      final c = vm.Vector3.array(mesh.positions, 3 * mesh.indices[i + 2]);
      final faceNormal = (b - a).cross(c - a);
      expect(faceNormal.length2, greaterThan(0), reason: 'Triangle ${i ~/ 3}');
      if (a.y == 0 && b.y == 0 && c.y == 0) {
        bottomFaces++;
        expect(faceNormal.y, lessThan(0));
      } else if (a.y == 2 && b.y == 2 && c.y == 2) {
        topFaces++;
        expect(faceNormal.y, greaterThan(0));
      } else {
        sideFaces++;
        final radial = vm.Vector3(a.x + b.x + c.x, 0, a.z + b.z + c.z);
        expect(faceNormal.dot(radial), greaterThan(0));
      }
    }
    expect(bottomFaces, segments);
    expect(sideFaces, 2 * segments);
    expect(topFaces, segments);

    final vertices = mesh.positions.length ~/ 3;
    expect(mesh.tangents, hasLength(vertices * 4));
    for (var i = 0; i < vertices; i++) {
      final tangent = vm.Vector3.array(mesh.tangents, 4 * i);
      final normal = vm.Vector3.array(mesh.normals, 3 * i);
      expect(tangent.length, closeTo(1, 1e-5));
      expect(tangent.dot(normal), closeTo(0, 1e-5));
      expect(mesh.tangents[4 * i + 3].abs(), 1);
    }
  });

  test('tiny rings keep both faces alongside an ordinary ring', () {
    const segments = 3;
    final mesh = LatheGeometry.revolveArrays([
      vm.Vector2(1e-10, 0),
      vm.Vector2(1, 1),
      vm.Vector2(1e-10, 2),
      vm.Vector2(1e-10, 3),
    ], segments: segments);
    expect(mesh.indices, hasLength(2 * 2 * segments * 3));
    const ring = segments + 1;
    expect(mesh.indices.every((index) => index < 3 * ring), isTrue);
  });
}
