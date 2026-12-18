import 'package:sint/sint.dart';
import 'package:vrlizate_commons/vrlizate_commons.dart';

/// Shared localized UI and status strings for `vrlizate_scene`.
abstract final class VrSceneTranslationConstants {
  static const String guardianStatusClear =
      'Espacio físico despejado — inmersión virtual segura.';
  static const String guardianStatusApproaching =
      'Precaución: obstáculo físico cercano. Activando contorno y passthrough gradual.';
  static const String guardianStatusCriticalBreach =
      'Alerta de límite físico: obstáculo muy próximo. Passthrough completo activado.';

  static const String sonarPulseActiveLabel = 'Pulso de ecolocalización 3D activo';
  static const String passthroughCurtainLabel = 'Cortina de realidad mixta';

  static const Map<String, String> esTranslations = <String, String>{
    guardianStatusClear: guardianStatusClear,
    guardianStatusApproaching: guardianStatusApproaching,
    guardianStatusCriticalBreach: guardianStatusCriticalBreach,
    sonarPulseActiveLabel: sonarPulseActiveLabel,
    passthroughCurtainLabel: passthroughCurtainLabel,
  };

  static const Map<String, String> enTranslations = <String, String>{
    guardianStatusClear: 'Physical space clear — safe virtual immersion.',
    guardianStatusApproaching:
        'Caution: physical obstacle nearby. Enabling boundary and gradual passthrough.',
    guardianStatusCriticalBreach:
        'Physical boundary alert: obstacle very close. Full passthrough enabled.',
    sonarPulseActiveLabel: '3D echolocation pulse active',
    passthroughCurtainLabel: 'Mixed-reality passthrough curtain',
  };

  static void registerTranslations() {
    VrTranslationRegistry.registerModule(
      moduleId: 'vrlizate_scene',
      es: esTranslations,
      en: enTranslations,
    );
  }

  static String localized(String key) {
    registerTranslations();
    return key.tr;
  }
}
