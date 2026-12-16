// Statistiche del collegamento con il PC (rete sul PC, pipeline P), da scrivere nel log della
// sessione accanto alla riga RIEPILOGO. Dart puro: si prova con flutter test.
//
// I numeri li misura il plugin (RemotePredictor.kt) e li restituisce
// YOLOViewController.getRemoteStats(): medie dall'ultima lettura, poi si azzerano.

/// Testo per il log a partire dalla mappa del plugin; [info] null = nessun dato (il collegamento
/// non è ancora partito).
String describeRemote(Map<dynamic, dynamic>? info) {
  if (info == null) return 'PC: nessun dato';
  // "num" è il tipo comune di int e double; "?? 0" se la chiave manca.
  double d(String key) => (info[key] as num?)?.toDouble() ?? 0;
  int i(String key) => (info[key] as num?)?.toInt() ?? 0;
  String f(String key) => d(key).toStringAsFixed(1);

  final state = info['connected'] == true ? 'collegato' : 'NON COLLEGATO';
  final problems = [
    if (i('skipped') > 0) '${i('skipped')} saltati',
    if (i('disconnections') > 0) '${i('disconnections')} disconnessioni',
  ];
  return 'PC ${info['address'] ?? '?'} $state | ${f('answersPerS')} risposte/s'
      '${problems.isEmpty ? '' : ' (${problems.join(', ')})'} | '
      'JPEG ${f('jpegMs')} ms ${d('jpegKB').round()} KB, invio ${f('sendMs')} ms, ${f('mbitPerS')} Mbit/s | '
      'andata-ritorno ${f('rttMs')} ms (max ${d('rttMaxMs').round()}) | '
      'latenza ${f('latencyMs')} ms (max ${d('latencyMaxMs').round()}) | '
      'sul PC: decod ${f('pcDecodeMs')} rete ${f('pcNetMs')} post ${f('pcPostMs')} ms';
}
