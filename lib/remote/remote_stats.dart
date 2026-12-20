// Statistiche del collegamento con il PC (rete sul PC, pipeline P), da scrivere nel log della
// sessione accanto alla riga RIEPILOGO. Dart puro: si prova con flutter test.
//
// I numeri li misura il plugin (RemotePredictor.kt) e li restituisce
// YOLOViewController.getRemoteStats(): medie dall'ultima lettura, poi si azzerano.
// Wi-Fi (segnale, velocità, banda) e frame lenti servono a capire gli intoppi brevi (P, punto 1 bis).

/// Testo per il log a partire dalla mappa del plugin; [info] null = nessun dato (il collegamento
/// non è ancora partito).
String describeRemote(Map<dynamic, dynamic>? info) {
  if (info == null) return 'PC: nessun dato';
  // "num" è il tipo comune di int e double; "?? 0" se la chiave manca.
  double d(String key) => (info[key] as num?)?.toDouble() ?? 0;
  int i(String key) => (info[key] as num?)?.toInt() ?? 0;
  String f(String key) => d(key).toStringAsFixed(1);
  String r(String key) => d(key).round().toString();

  final state = info['connected'] == true ? 'collegato' : 'NON COLLEGATO';
  final problems = [
    if (i('skipped') > 0) '${i('skipped')} saltati',
    if (i('disconnections') > 0) '${i('disconnections')} disconnessioni',
  ];
  // Andata (telefono → frame intero sul PC) e ritorno (risposta → telefono): solo se il server
  // manda i suoi tempi.
  final split = info.containsKey('outMs')
      ? ' | andata ${f('outMs')} ms (max ${r('outMaxMs')}), ritorno ${f('backMs')} ms (max ${r('backMaxMs')})'
      : '';
  return 'PC ${info['address'] ?? '?'} $state | ${f('answersPerS')} risposte/s'
      '${problems.isEmpty ? '' : ' (${problems.join(', ')})'} | '
      'JPEG ${f('jpegMs')} ms ${d('jpegKB').round()} KB, invio ${f('sendMs')} ms, ${f('mbitPerS')} Mbit/s | '
      'andata-ritorno ${f('rttMs')} ms (max ${r('rttMaxMs')})$split | '
      'latenza ${f('latencyMs')} ms (max ${r('latencyMaxMs')}) | '
      'sul PC: decod ${f('pcDecodeMs')} rete ${f('pcNetMs')} post ${f('pcPostMs')} ms | '
      '${describeWifi(info)}${describeSlow(info)}';
}

/// Il collegamento Wi-Fi: segnale (dBm: -50 ottimo, -70 debole), velocità negoziate dalla radio (non
/// la banda reale), banda di frequenza, e se la modalità a bassa latenza è richiesta.
String describeWifi(Map<dynamic, dynamic> info) {
  final lock = info['wifiLock'] == true ? 'bassa latenza' : 'senza bassa latenza';
  final mhz = info['wifiMhz'] as num?;
  if (mhz == null) return 'Wi-Fi non collegato a un router ($lock)';
  final band = mhz < 3000 ? '2.4' : (mhz < 5925 ? '5' : '6');
  final speeds = info.containsKey('wifiTxMbps')
      ? 'invio ${info['wifiTxMbps']} / ricezione ${info['wifiRxMbps']}'
      : '${info['wifiLinkMbps']}';
  return 'Wi-Fi ${info['wifiRssi']} dBm, $band GHz, $speeds Mbit/s, $lock';
}

/// I frame con la risposta arrivata dopo più di 300 ms dall'invio, e dove è andato il tempo del
/// peggiore; vuoto se non ce ne sono.
String describeSlow(Map<dynamic, dynamic> info) {
  final slow = (info['slow'] as num?)?.toInt() ?? 0;
  if (slow == 0) return '';
  String r(String key) => ((info[key] as num?) ?? 0).round().toString();
  final where = info.containsKey('slowOutMs')
      ? ' = andata ${r('slowOutMs')} + PC ${r('slowPcMs')} + ritorno ${r('slowBackMs')} ms'
      : '';
  return ' | $slow LENTI (> 300 ms), il peggiore ${r('slowWorstMs')} ms$where';
}
