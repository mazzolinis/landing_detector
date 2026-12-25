package com.example.landing_detector

import android.content.Context
import android.net.wifi.WifiManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    // Ricerca dei PC (pipeline P, passo 6): il "lucchetto multicast" fa arrivare all'app i
    // pacchetti broadcast del Wi-Fi (gli annunci del server), che Android altrimenti può scartare
    // per risparmiare batteria. Dart lo chiede e lo rilascia con il canale "landing_detector/wifi"
    // (lib/remote/multicast_lock.dart).
    private var multicastLock: WifiManager.MulticastLock? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "landing_detector/wifi")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "acquireMulticastLock" -> {
                        if (multicastLock == null) {
                            val wifi = applicationContext.getSystemService(Context.WIFI_SERVICE) as WifiManager
                            multicastLock = wifi.createMulticastLock("landing_detector_discovery").apply {
                                setReferenceCounted(false) // una sola acquisizione, un solo rilascio
                                acquire()
                            }
                        }
                        result.success(null)
                    }
                    "releaseMulticastLock" -> {
                        multicastLock?.release()
                        multicastLock = null
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    override fun onDestroy() {
        multicastLock?.release() // l'app si chiude durante una ricerca
        multicastLock = null
        super.onDestroy()
    }
}
