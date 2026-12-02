// Log su file della modalità Test.

import 'dart:io'; // File, Directory, IOSink: scrivere il log su file

import 'package:flutter/foundation.dart'; // debugPrint
import 'package:path_provider/path_provider.dart'; // cartelle dell'app sul telefono

import 'package:landing_detector/config/constants.dart';
import 'package:landing_detector/settings/app_settings.dart';

/// Log su file (modalità Test): una sessione = un file, con l'ora su ogni riga.
/// Cartella: /sdcard/Android/data/com.example.landing_detector/files/logs/ (dal PC:
/// `adb pull /sdcard/Android/data/com.example.landing_detector/files/logs data_logs/phone`).
/// Ci finisce tutto ciò che l'app scrive con debugPrint, senza i messaggi di Android.
class LogFile {
  static IOSink? _sink;
  static String? path;
  static bool _hooked = false;

  static String _two(int v) => v.toString().padLeft(2, '0');

  /// "Aggancia" debugPrint una volta sola: ogni riga va anche nel file, se ce n'è uno aperto.
  /// debugPrint è una variabile che contiene una funzione: si può sostituire, come un
  /// puntatore a funzione in C++.
  static void _hook() {
    if (_hooked) return;
    _hooked = true;
    final original = debugPrint;
    debugPrint = (String? message, {int? wrapWidth}) {
      original(message, wrapWidth: wrapWidth);
      final t = DateTime.now();
      _sink?.writeln('${_two(t.hour)}:${_two(t.minute)}:${_two(t.second)} ${message ?? ''}');
    };
  }

  /// Apre il file di una nuova sessione. Se non ci riesce (es. nei test, dove le cartelle del
  /// telefono non esistono) lo scrive nel log e prosegue senza file.
  static Future<void> open(AppSettings settings) async {
    try {
      final base = await getExternalStorageDirectory() ?? await getApplicationDocumentsDirectory();
      final dir = Directory('${base.path}/logs');
      await dir.create(recursive: true);
      final now = DateTime.now();
      final name =
          'session_${now.year}${_two(now.month)}${_two(now.day)}_'
          '${_two(now.hour)}${_two(now.minute)}${_two(now.second)}.txt';
      final file = File('${dir.path}/$name');
      _hook();
      _sink = file.openWrite();
      path = file.path;
      debugPrint('SESSIONE $name | modello ${modelNameFor(settings.orientation)} | ${settings.describe()}');
    } catch (e) {
      debugPrint('Log su file non disponibile: $e');
    }
  }

  /// Svuota il buffer sul disco (ogni riepilogo e quando l'app va in background).
  static Future<void> flush() async => _sink?.flush();

  /// Chiude il file della sessione (ritorno alla schermata iniziale).
  static Future<void> close() async {
    final sink = _sink;
    _sink = null;
    path = null;
    await sink?.flush();
    await sink?.close();
  }
}
