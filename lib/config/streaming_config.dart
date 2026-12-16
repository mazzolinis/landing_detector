// Configurazione dello streaming del plugin (quali dati invia a Dart e con che frequenza).

import 'package:ultralytics_yolo/ultralytics_yolo.dart';

import 'package:landing_detector/config/constants.dart';
import 'package:landing_detector/logging/log_config.dart';

/// [active] = modalità azione (nessun limite di frequenza), altrimenti riposo (kIdleHz);
/// [calibrating] = servono anche le maschere della zona.
YOLOStreamingConfig streamingConfigFor({required bool active, required bool calibrating}) => YOLOStreamingConfig.custom(
  includeMasks: true, // servono le maschere in Dart per la logica
  inferenceFrequency: active ? null : kIdleHz, // null = nessun limite
  analysisResolution: kSessionAnalysisResolution, // 1280x960 se la rete è sul PC
  remoteAddress: kUsePc ? kPcAddress : null, // rete sul PC (P1): vedi kPcAddress
  maskClasses: calibrating ? kCalibMaskClasses : kCarrierClasses,
  timingLogs: LogConfig.full, // le righe "LandingTiming" del plugin solo nel log completo
);
