// Ricerca dei PC con il server della rete (pipeline P, passo 6).
//
// Il server (server/landing_server.py) manda ogni secondo, in broadcast UDP sulla porta
// kDiscoveryPort, un annuncio "LDA1" + JSON {v, name, port, model, prec, busy}. Qui si ascolta
// quella porta: ogni annuncio aggiunge o rinfresca un PC nell'elenco, un PC che tace da più di
// kPcForgetAfter sparisce. L'indirizzo del PC è il mittente del pacchetto (non un campo del JSON):
// è quello che il telefono sa raggiungere davvero.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart'; // ChangeNotifier

import 'package:landing_detector/config/constants.dart';
import 'package:landing_detector/remote/multicast_lock.dart';

/// Un PC trovato sulla rete.
class PcInfo {
  final String name; // nome del PC (o quello scelto con --name sul server)
  final String host; // indirizzo IP, preso dal mittente dell'annuncio
  final int port; // porta TCP del server
  final String model; // rete caricata sul server, es. landing_s_1280_v8
  final String precision; // FP16 / FP32
  final bool busy; // un altro telefono è già collegato (il server ne serve uno alla volta)
  final DateTime lastSeen;

  const PcInfo({
    required this.name,
    required this.host,
    required this.port,
    required this.model,
    required this.precision,
    required this.busy,
    required this.lastSeen,
  });

  /// "host:porta", come lo vuole il plugin.
  String get address => '$host:$port';
}

const List<int> _magic = [0x4C, 0x44, 0x41, 0x31]; // "LDA1"

/// Legge un annuncio; null se il pacchetto non è un annuncio valido (altri programmi possono
/// usare la stessa porta: i pacchetti estranei si ignorano).
PcInfo? parseAnnouncement(List<int> data, String host, DateTime now) {
  if (data.length < _magic.length + 2) return null;
  for (var i = 0; i < _magic.length; i++) {
    if (data[i] != _magic[i]) return null;
  }
  try {
    final j = jsonDecode(utf8.decode(data.sublist(_magic.length)));
    if (j is! Map<String, dynamic>) return null;
    final port = j['port'];
    if (port is! int || port <= 0 || port > 65535) return null;
    return PcInfo(
      name: (j['name'] as String?)?.trim().isNotEmpty == true ? j['name'] as String : host,
      host: host,
      port: port,
      model: j['model'] as String? ?? '?',
      precision: j['prec'] as String? ?? '?',
      busy: j['busy'] == true,
      lastSeen: now,
    );
  } on FormatException {
    return null; // JSON o UTF-8 rovinati
  } on TypeError {
    return null; // un campo del tipo sbagliato
  }
}

/// Controlla un indirizzo scritto a mano e lo porta alla forma "host:porta" (porta
/// [kDefaultPcPort] se manca). null se non va bene.
String? normalizePcAddress(String text) {
  final t = text.trim();
  if (t.isEmpty || t.contains(' ')) return null;
  final colon = t.lastIndexOf(':');
  final host = colon < 0 ? t : t.substring(0, colon);
  final port = colon < 0 ? kDefaultPcPort : int.tryParse(t.substring(colon + 1));
  if (host.isEmpty || port == null || port <= 0 || port > 65535) return null;
  if (!RegExp(r'^[A-Za-z0-9.\-]+$').hasMatch(host)) return null; // IPv4 o nome, niente IPv6 per ora
  return '$host:$port';
}

/// Ascolta gli annunci e tiene l'elenco dei PC trovati. È un ChangeNotifier: la schermata di
/// ricerca si ridisegna a ogni cambiamento (come un topic ROS a cui la grafica è iscritta).
class PcDiscovery extends ChangeNotifier {
  final int port;
  final bool listen; // false nei test: nessun socket, gli annunci si passano a handleDatagram
  final DateTime Function() _now;

  PcDiscovery({this.port = kDiscoveryPort, this.listen = true, DateTime Function()? now}) : _now = now ?? DateTime.now;

  final Map<String, PcInfo> _found = {}; // per indirizzo "host:porta"
  RawDatagramSocket? _socket;
  Timer? _expiry;
  bool _disposed = false;

  /// Errore all'apertura della porta (es. già usata da un'altra app), per mostrarlo a schermo.
  String? error;

  /// PC sentiti di recente, in ordine di nome.
  List<PcInfo> get pcs => _found.values.toList()..sort((a, b) => a.name.compareTo(b.name));

  /// Porta realmente aperta (serve ai test, che usano la porta 0 = "una libera qualsiasi").
  int? get boundPort => _socket?.port;

  /// Apre la porta e comincia ad ascoltare. "async": aprire un socket richiede un attimo, e
  /// intanto la schermata resta viva.
  Future<void> start() async {
    if (!listen || _socket != null) return;
    // Android scarta i pacchetti broadcast quando non servono a nessuno (risparmio di batteria):
    // il "lucchetto multicast" li fa arrivare all'app finché la ricerca è aperta.
    await MulticastLock.acquire();
    try {
      final socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, port, reuseAddress: true);
      if (_disposed) {
        socket.close();
        return;
      }
      _socket = socket;
      socket.listen((event) {
        if (event != RawSocketEvent.read) return;
        final d = socket.receive(); // null se nel frattempo il pacchetto non c'è più
        if (d != null) handleDatagram(d.data, d.address.address);
      });
    } on SocketException catch (e) {
      error = 'Porta $port non disponibile: ${e.message}';
      notifyListeners();
    }
    _expiry = Timer.periodic(const Duration(milliseconds: 500), (_) => forgetSilent());
  }

  /// Un pacchetto arrivato da [host]: se è un annuncio aggiorna l'elenco.
  void handleDatagram(List<int> data, String host) {
    final pc = parseAnnouncement(data, host, _now());
    if (pc == null || _disposed) return;
    final old = _found[pc.address];
    _found[pc.address] = pc;
    // Si ridisegna solo se cambia qualcosa di visibile, non a ogni annuncio.
    if (old == null || old.busy != pc.busy || old.model != pc.model || old.name != pc.name) notifyListeners();
  }

  /// Toglie i PC che non si sentono da più di [kPcForgetAfter] (spenti o su un'altra rete).
  void forgetSilent() {
    final limit = _now().subtract(kPcForgetAfter);
    final before = _found.length;
    _found.removeWhere((_, pc) => pc.lastSeen.isBefore(limit));
    if (_found.length != before && !_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _expiry?.cancel();
    _socket?.close();
    if (listen) unawaited(MulticastLock.release());
    super.dispose();
  }
}
