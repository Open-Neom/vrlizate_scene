import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_scene/scene.dart' show FlutterScene, Scene;
import 'package:flutter_test/flutter_test.dart';

// On the Mac the Flutter tester runs Impeller/Vulkan. The engine package
// chooses Metal by host OS. Redirect only the in-memory test index, leaving
// all bundles and the production apps unchanged.
Future<void> initializeTestScene(WidgetTester tester) async {
  FlutterScene.ensureInitialized();
  if (!const bool.fromEnvironment('VRLIZATE_TEST_VULKAN_ON_MAC')) {
    await tester.runAsync(Scene.initializeStaticResources);
    return;
  }
  final messenger = tester.binding.defaultBinaryMessenger;
  messenger.setMockMessageHandler('flutter/assets', (data) async {
    final bytes = await messenger.delegate.send('flutter/assets', data);
    if (data == null || bytes == null) return bytes;
    final key = utf8.decode(Uint8List.sublistView(data));
    if (!key.endsWith('flutter_scene_generated/manifest.json')) return bytes;
    final manifest = jsonDecode(utf8.decode(Uint8List.sublistView(bytes)));
    for (final item in manifest['entries']) {
      if (item['target'] == 'metalDesktop') {
        item['target'] = 'unused';
      } else if (item['target'] == 'openglEs,vulkan') {
        item['target'] = 'metalDesktop';
      }
    }
    return ByteData.sublistView(utf8.encode(jsonEncode(manifest)));
  });
  try {
    await tester.runAsync(Scene.initializeStaticResources);
    expect(Scene.isReadyToRender, isTrue);
  } finally {
    messenger.setMockMessageHandler('flutter/assets', null);
  }
}
