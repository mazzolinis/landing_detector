// Test del log su file (con un file temporaneo al posto della cartella del telefono).

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:landing_detector/logging/log_file.dart';

void main() {
  test('log su file: tutte le righe arrivano, debugPrint non lancia mai eccezioni', () async {
    final dir = await Directory.systemTemp.createTemp('log_file_test');
    addTearDown(() => dir.delete(recursive: true));
    final file = File('${dir.path}/session.txt');

    LogFile.openFile(file);
    // Molte righe di fila, come il log completo a ~25 frame/s (prima un flush() senza await
    // nel mezzo faceva fallire con "StreamSink is bound to a stream" la riga successiva).
    for (var i = 0; i < 500; i++) {
      debugPrint('riga $i');
    }
    await LogFile.close();
    debugPrint('dopo la chiusura'); // file chiuso: solo console, nessun errore

    final lines = await file.readAsLines();
    expect(lines.length, 500);
    expect(lines.first, endsWith(' riga 0'));
    expect(lines.last, endsWith(' riga 499'));
    expect(LogFile.path, isNull);
  });
}
