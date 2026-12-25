// Test della ricerca dei PC: lettura degli annunci, indirizzi a mano, elenco con scadenza.

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:landing_detector/remote/pc_discovery.dart';

/// Un annuncio come lo manda server/landing_server.py.
List<int> announcement({
  String name = 'pc-casa',
  int port = 5005,
  bool busy = false,
  String model = 'landing_s_1280_v8',
}) => utf8.encode(
  'LDA1${jsonEncode({'v': 1, 'name': name, 'port': port, 'model': model, 'prec': 'FP16', 'busy': busy})}',
);

void main() {
  // Serve al canale verso Kotlin (lucchetto multicast): nei test risponde "nessun plugin".
  TestWidgetsFlutterBinding.ensureInitialized();
  final t0 = DateTime(2026, 12, 21, 10);

  test('annuncio valido: nome, indirizzo dal mittente, porta, modello, occupato', () {
    final pc = parseAnnouncement(announcement(busy: true), '10.87.173.120', t0)!;
    expect(pc.name, 'pc-casa');
    expect(pc.address, '10.87.173.120:5005');
    expect(pc.model, 'landing_s_1280_v8');
    expect(pc.precision, 'FP16');
    expect(pc.busy, isTrue);
  });

  test('pacchetti estranei o rovinati: ignorati', () {
    expect(parseAnnouncement(utf8.encode('ciao a tutti'), '1.2.3.4', t0), isNull); // altro programma
    expect(parseAnnouncement(utf8.encode('LDA1{non json'), '1.2.3.4', t0), isNull);
    expect(parseAnnouncement(utf8.encode('LDA1[1,2]'), '1.2.3.4', t0), isNull); // non un oggetto
    expect(parseAnnouncement(utf8.encode('LDA1{"port":"5005"}'), '1.2.3.4', t0), isNull); // porta stringa
    expect(parseAnnouncement(utf8.encode('LDA1{"port":70000}'), '1.2.3.4', t0), isNull);
    expect(parseAnnouncement([0x4C, 0x44, 0x41, 0x31, 0xFF, 0xFE], '1.2.3.4', t0), isNull); // UTF-8 rotto
    // Nome mancante: si mostra l'indirizzo.
    expect(parseAnnouncement(utf8.encode('LDA1{"port":5005}'), '1.2.3.4', t0)!.name, '1.2.3.4');
  });

  test('indirizzo a mano: porta di default, spazi, errori', () {
    expect(normalizePcAddress('192.168.1.5'), '192.168.1.5:5005');
    expect(normalizePcAddress(' 127.0.0.1:5005 '), '127.0.0.1:5005');
    expect(normalizePcAddress('mio-pc.local:6000'), 'mio-pc.local:6000');
    for (final bad in [
      '',
      '   ',
      '1.2.3.4:',
      '1.2.3.4:abc',
      '1.2.3.4:0',
      '1.2.3.4:99999',
      ':5005',
      '1.2.3.4 5005',
      'a/b',
    ]) {
      expect(normalizePcAddress(bad), isNull, reason: bad);
    }
  });

  test('elenco: un PC per indirizzo, aggiornato, dimenticato se tace', () {
    var now = t0;
    final d = PcDiscovery(listen: false, now: () => now);
    var changes = 0;
    d.addListener(() => changes++);

    d.handleDatagram(announcement(name: 'b-pc'), '10.0.0.2');
    d.handleDatagram(announcement(name: 'a-pc'), '10.0.0.3');
    expect(d.pcs.map((p) => p.name), ['a-pc', 'b-pc']); // in ordine di nome
    expect(changes, 2);

    d.handleDatagram(announcement(name: 'b-pc'), '10.0.0.2'); // stesso annuncio: nessun ridisegno
    expect(changes, 2);
    d.handleDatagram(announcement(name: 'b-pc', busy: true), '10.0.0.2'); // ora è occupato
    expect(changes, 3);
    expect(d.pcs.last.busy, isTrue);

    now = t0.add(const Duration(seconds: 3)); // a-pc tace, b-pc parla ancora
    d.handleDatagram(announcement(name: 'b-pc', busy: true), '10.0.0.2');
    now = t0.add(const Duration(seconds: 4));
    d.forgetSilent();
    expect(d.pcs.map((p) => p.name), ['b-pc']);
    expect(changes, 4);
    d.dispose();
  });

  test('ascolto vero su una porta UDP: arriva un annuncio da 127.0.0.1', () async {
    final d = PcDiscovery(port: 0); // 0 = una porta libera qualsiasi
    await d.start();
    final sender = await RawDatagramSocket.bind(InternetAddress.loopbackIPv4, 0);
    sender.send(announcement(port: 5199), InternetAddress.loopbackIPv4, d.boundPort!);
    for (var i = 0; i < 50 && d.pcs.isEmpty; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    expect(d.pcs.single.address, '127.0.0.1:5199');
    sender.close();
    d.dispose();
  });
}
