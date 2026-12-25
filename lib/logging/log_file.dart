// Log su file della modalità Test.

import 'dart:io'; // File, Directory, IOSink: scrivere il log su file

import 'package:flutter/foundation.dart'; // debugPrint, visibleForTesting
import 'package:path_provider/path_provider.dart'; // cartelle dell'app sul telefono

import 'package:landing_detector/config/constants.dart';
import 'package:landing_detector/settings/app_settings.dart';

/// Log su file (modalità Test): una sessione = un file, con l'ora su ogni riga.
/// Cartella: /sdcard/Android/data/com.example.landing_detector/files/logs/ (dal PC:
/// `adb pull /sdcard/Android/data/com.example.landing_detector/files/logs/. data_logs/scaricati/`).
/// Ci finisce tutto ciò che l'app scrive con debugPrint, senza i messaggi di Android.
///
/// Niente flush() durante la sessione: l'IOSink passa le righe al file in continuazione, in
/// background; flush() serve solo ad ASPETTARE che abbiano finito e, finché aspetta, rifiuta
/// le righe nuove ("Bad state: StreamSink is bound to a stream"). Chiamato senza await ogni
/// 10 s, faceva fallire la debugPrint del frame successivo e con lei il resto di onResult
/// (anche l'allarme). close() aspetta comunque che tutto sia scritto.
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
      final sink = _sink;
      if (sink == null) return;
      final t = DateTime.now();
      // Il log non deve MAI fermare chi lo chiama (es. onResult prima dell'allarme): se il file
      // non accetta la riga, lo si dice sulla console e si continua senza file.
      try {
        sink.writeln('${_two(t.hour)}:${_two(t.minute)}:${_two(t.second)} ${message ?? ''}');
      } catch (e) {
        _sink = null;
        original('Log su file interrotto: $e');
      }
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
      openFile(File('${dir.path}/$name'));
      debugPrint(
        'SESSIONE $name | modello ${settings.usePc ? 'sul PC ${settings.pcAddress}' : modelNameFor(settings.orientation)} | ${settings.describe()}',
      );
    } catch (e) {
      debugPrint('Log su file non disponibile: $e');
    }
  }

  /// Inizia a scrivere su [file]. La usa open(); nei test si passa un file temporaneo.
  @visibleForTesting
  static void openFile(File file) {
    _hook();
    _sink?.close(); // non dovrebbe succedere, ma un file rimasto aperto va chiuso
    _sink = file.openWrite();
    path = file.path;
  }

  /// Chiude il file della sessione (ritorno alla schermata iniziale): close() aspetta che
  /// tutte le righe siano scritte.
  static Future<void> close() async {
    final sink = _sink;
    _sink = null;
    path = null;
    await sink?.close();
  }
}
