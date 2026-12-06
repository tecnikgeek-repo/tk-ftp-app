// tk-ftp per Android e iPhone — TecnikGeek (pietrodefilippis.it)
// Copyright (C) 2026 Pietro De Filippis (TecnikGeek) — AGPL-3.0-or-later, vedi COPYING
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:package_info_plus/package_info_plus.dart';

import 'siti.dart';
import 'tema.dart';
import 'tk_licenza.dart';
import 'tk_pro.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  configTk = configFtp;
  registraLicenzaAgpl();
  await _avviaLicenza();
  runApp(const AppTkFtp());
}

/// Benvenuto, statistiche (solo col consenso) e invito al caffè: tutte le funzioni sono per tutti.
Future<void> _avviaLicenza() async {
  try {
    final info = await PackageInfo.fromPlatform();
    final lic = Licenza(slug: 'tk-ftp-app', versione: info.version);
    await lic.carica();
    proTk = ProTk(lic);
    lic.avvia(); // segnale del giorno in sottofondo, SOLO se l'utente ha detto sì alle statistiche
  } catch (_) {
    proTk = null; // senza memoria niente benvenuto né statistiche: l'app funziona lo stesso
  }
}

class AppTkFtp extends StatelessWidget {
  const AppTkFtp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
        // iPhone: la tastiera non ha un tasto per chiuderla, si chiude toccando fuori dal campo
        builder: (_, figlio) => GestureDetector(
          behavior: HitTestBehavior.translucent,
          onTap: () => FocusManager.instance.primaryFocus?.unfocus(),
          child: ColonnaTablet(child: figlio),
        ),
        title: 'tk-ftp',
        debugShowCheckedModeBanner: false,
        theme: temaKit(),
        // menu del testo («Incolla», «Copia»), calendari e messaggi di sistema in italiano
        locale: const Locale('it'),
        supportedLocales: const [Locale('it')],
        localizationsDelegates: const [
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        home: const ConAvvio(child: SchermataSiti()),
      );
}
