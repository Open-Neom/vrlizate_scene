# Materiales compartidos entre Scene y mundos portátiles

Una receta `PbrTextureRequest` describe una superficie. El motor puede generarla una vez al entrar a la escena o prepararla durante la exportación de un mundo. En ambos casos se conservan los canales, la semilla y el significado de las coordenadas UV. La iluminación y el filtrado del visor pueden cambiar el resultado visible.

## Geometría y materiales

- Usa color base sRGB, normal en espacio tangente y un mapa lineal ORM. El canal rojo contiene oclusión, el verde rugosidad y el azul metalicidad. Reutiliza el identificador ORM en los dos campos de material.
- Cada GLB debe tener UV0, normales y tangentes coherentes con las UV. Para `PbrTextureRequest.cactus()`, U da una vuelta a cada tallo y V recorre la longitud del arco. Separa las UV en la costura y en el polo de cada cuña. Para `PbrTextureRequest.sandstone()`, dos repeticiones horizontales y una vertical conservan la dirección de los estratos.
- Ambas recetas usan 256 × 256 por defecto. La semilla varía el detalle sin cambiar las coordenadas. Evita crear una textura distinta por instancia. Varía proporciones y orientación con datos estables de posición y conserva esa transformación al cambiar de nivel.
- El cactus y la arenisca son dieléctricos. Usa metalicidad cero también en las representaciones lejanas sin textura. Elige una silueta simplificada que conserve los brazos y el borde de la roca. En estéreo decide el nivel desde el centro de ambos ojos y usa histéresis.

## Corteza y hojas de bosque

Usa `const PbrTextureRequest.treeBark()` tanto al vestir una escena como al exportar con `PbrWorldTextures.bake`. El tronco y las ramas comparten un juego de mapas de 256 × 256 y la semilla 54. U recorre la circunferencia una vez y V sigue el eje de cada rama. Configura dos repeticiones en U y cuatro en V en el material o incorpóralas en las UV del GLB una sola vez. Para Bosque Vivo usamos `VrTextureRole.prop`, escala de normales 0,8 y metalicidad cero.

Viste una copa de árbol o un seto con `const PbrTextureRequest.broadleaf()`. Combina hojas de tamaños y ángulos distintos, genera las normales a partir de sus pliegues y conserva la opacidad. En Bosque Vivo las UV de cada volumen se repiten cuatro veces en U y tres en V. La escala de normales es 0,75 y la metalicidad es cero. El follaje usa otro juego de mapas de 256 × 256, compartido por todas las copas. Para un mundo portátil reserva tres recursos por receta y exporta por separado las partes de madera y follaje.

Para la silueta lejana, usa color lineal aproximado (0,175, 0,110, 0,056) en los vértices del tronco y (0,091, 0,174, 0,040) en la copa. Estos valores corresponden a la receta predeterminada con oclusión aproximada. Si cambias la paleta, comprueba de nuevo su media en los niveles de mip. El material lejano puede compartir un solo lote con color por vértice. Un mundo que ya lleva recursos horneados conserva sus mapas hasta la siguiente exportación.

## Aplicación en vivo

```dart
import 'package:flutter_scene/scene.dart' show PhysicallyBasedMaterial;
import 'package:vrlizate_scene/vrlizate_scene.dart';

Future<bool> dressStem(PhysicallyBasedMaterial material, bool Function() current) {
  return PbrTextureLibrary.apply(
    material,
    const PbrTextureRequest.cactus(),
    isCurrent: current,
    role: VrTextureRole.prop,
    metallicFactor: 0,
    normalScale: .85,
  );
}
```

Llama a la función al cargar la escena. La comprobación de vigencia debe rechazar una ruta que ya se abandonó. Guarda el color de la malla lejana antes de asignar el albedo. Comparte el mismo material y la misma malla entre instancias y ojos.

## Exportación de VRLW v1

```dart
import 'package:vrlizate_scene/vrlizate_scene.dart';

final skin = PbrWorldTextures.bake(
  'oasis.stem',
  const PbrTextureRequest.cactus(),
);

final resourceEntries = skin.resources;
final stemBinding = skin.bind({
  'prototypeId': 'oasis.cactus',
  'model': 'oasis.cactus.mesh',
});
```

Agrega `resourceEntries` una sola vez a `resources` y `stemBinding` a `prototypeBindings` en la fuente del mundo. Declara el modelo y el prototipo por separado. Usa un prefijo único por material. Si varios prototipos comparten la textura, llama a `bind` para cada uno. La operación conserva los campos existentes, rechaza colisiones con los cuatro campos de textura y no inspecciona el contenido del GLB. Comprueba las imágenes de autor antes de enlazar. Un enlace afecta a **todas** las partes del modelo. Separa un cactus de una palmera que comparta modelo o material antes de exportar. El color base blanco del GLB conserva el color original de la receta. Un factor distinto lo tiñe.

El perfil de mundos admite PNG de color incrustado en GLB. Los mapas adicionales del ejemplo se enlazan como recursos de mundo. Para el perfil local, dos modelos y dos juegos de tres mapas RGBA8 consumen los ocho recursos no sonoros disponibles. La opción `ktx2: true` genera los mapas comprimidos con sus niveles de mip y requiere un visor que admita `worlds.ktx2`. Declara el perfil extendido en el manifiesto cuando corresponda. Mantén una exportación compatible para consumidores base. Comprueba los límites totales de recursos y memoria con los validadores del SDK.

Codifica con `VrlwBundleCodec.encode`, vuelve a abrir con `VrlzWorldBundle.fromRawVrlw` y verifica que el paquete `vrlizate.worlds.v1` tenga las huellas correctas de archivo e índice. Prueba la decodificación y la carga de materiales con el reproductor. Los paquetes integrados usan las recetas en la ruta del anfitrión. Los formatos de escena simple, NES y retro 2D tienen contratos propios.

## Criterios de revisión

Compara ambos ojos desde la misma pose entrando y saliendo del umbral. Revisa silueta, color, repetición, brillo y que la textura no se aplique tras cerrar la ruta. Mide presentaciones reales en el dispositivo con un recorrido de control, propuesta y control. Registra también las colas de tiempo, temperatura y memoria. Un menor número de triángulos o un archivo más pequeño por sí solos no demuestran una ganancia de FPS.
