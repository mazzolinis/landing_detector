// Pannello ⚙ della schermata dal vivo: impostazioni durante la sessione e "Termina sessione".

import 'package:material_ui/material_ui.dart';

import 'package:landing_detector/logging/log_config.dart';
import 'package:landing_detector/logging/log_file.dart';
import 'package:landing_detector/ui/detection/detection_controller.dart';

/// ⚙: impostazioni durante la sessione. In Test si può passare al log completo (es. si è visto
/// un bug) e tornare al ridotto; nel file resta la riga del cambio.
/// [pageContext] è il contesto della schermata dal vivo: serve a chiuderla con "Termina sessione".
void showSettingsSheet(BuildContext pageContext, DetectionController controller) {
  final settings = controller.settings;
  // showModalBottomSheet: un pannello che sale dal basso. StatefulBuilder gli dà un suo
  // setState, perché il pannello non fa parte della schermata.
  showModalBottomSheet<void>(
    context: pageContext,
    builder: (context) => StatefulBuilder(
      builder: (context, setSheetState) => SafeArea(
        // Scorrevole: in orizzontale il pannello ha poco spazio in altezza (~200 pixel) e una riga
        // che va a capo non deve far sbordare il contenuto.
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(settings.describe()),
              if (LogFile.path != null) Text('file: ${LogFile.path!.split('/').last}'),
              const SizedBox(height: 8),
              if (settings.isTest)
                SwitchListTile(
                  title: const Text('Log completo'),
                  subtitle: const Text('Una riga per ogni frame, da qui in avanti'),
                  value: LogConfig.full,
                  onChanged: (v) {
                    setSheetState(() => controller.setFullLog(v));
                  },
                )
              else
                const Text('In modalità Partita il log non viene salvato.'),
              const SizedBox(height: 12),
              // Senza barra in alto non c'è la freccia "indietro" (resta il gesto di Android).
              OutlinedButton.icon(
                onPressed: () {
                  Navigator.of(context).pop(); // chiude il pannello
                  Navigator.of(pageContext).pop(); // chiude la camera → schermata iniziale
                },
                icon: const Icon(Icons.stop),
                label: const Text('Termina sessione'),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}
