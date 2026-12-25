// "Lucchetto multicast" del Wi-Fi di Android, chiesto al codice Kotlin dell'app (MainActivity.kt).
//
// Un MethodChannel è un canale con nome tra Dart e il codice nativo: Dart chiama un metodo per
// nome, Kotlin lo esegue e risponde (come una chiamata a un servizio ROS). Qui serve perché
// l'oggetto Android (WifiManager.MulticastLock) non esiste in Dart.

import 'package:flutter/foundation.dart'; // debugPrint
import 'package:flutter/services.dart'; // MethodChannel

class MulticastLock {
  static const _channel = MethodChannel('landing_detector/wifi');

  /// Fa arrivare all'app anche i pacchetti broadcast (gli annunci dei PC). Se non riesce (test sul
  /// PC, telefono senza Wi-Fi) la ricerca prova lo stesso: su molti telefoni arrivano comunque.
  static Future<void> acquire() => _call('acquireMulticastLock');

  /// Da chiamare a fine ricerca: tenere il lucchetto consuma batteria.
  static Future<void> release() => _call('releaseMulticastLock');

  static Future<void> _call(String method) async {
    try {
      await _channel.invokeMethod<void>(method);
    } on MissingPluginException {
      // test sul PC: il codice nativo non c'è
    } on PlatformException catch (e) {
      debugPrint('Lucchetto multicast: ${e.message}');
    }
  }
}
