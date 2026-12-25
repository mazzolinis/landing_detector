// Configurazione dello streaming del plugin (quali dati invia a Dart e con che frequenza).

import 'package:ultralytics_yolo/ultralytics_yolo.dart';

import 'package:landing_detector/config/constants.dart';
import 'package:landing_detector/logging/log_config.dart';

/// [active] = modalità azione (nessun limite di frequenza), altrimenti riposo (kIdleHz);
/// [calibrating] = servono anche le maschere della zona; [pcAddress] = "host:porta" del server
/// se la rete gira sul PC, null se gira sul telefono.
YOLOStreamingConfig streamingConfigFor({required bool active, required bool calibrating, String? pcAddress}) =>
    YOLOStreamingConfig.custom(
      includeMasks: true, // servono le maschere in Dart per la logica
      inferenceFrequency: active ? null : kIdleHz, // null = nessun limite
      analysisResolution: analysisResolutionFor(usePc: pcAddress != null), // 1280x960 se la rete è sul PC
      remoteAddress: pcAddress, // rete sul PC: il plugin manda i frame qui invece di usare LiteRT
      maskClasses: calibrating ? kCalibMaskClasses : kCarrierClasses,
      timingLogs: LogConfig.full, // le righe "LandingTiming" del plugin solo nel log completo
    );
