// Sincronizzazione con l'account Google (lib/google.dart) con un Drive finto in memoria.
//  - test/dati/sincro-desktop.json è scritto dal CODICE DEL COMPUTER (tkftp/gdrive.py): qui si legge e si decifra.
//  - il file scritto qui (build/sincro-app.json) si rilegge col codice del computer (stesso formato, stessa cifratura).
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tkftpmanager/archivio.dart';
import 'package:tkftpmanager/google.dart';
import 'package:tkftpmanager/modelli.dart';

class DriveFinto implements Nuvola {
  final file = <String, String>{};

  @override
  Future<List<FileNuvola>> elenco() async => [for (final n in file.keys) FileNuvola(n, n)];

  @override
  Future<String> leggi(FileNuvola f) async => file[f.id]!;

  @override
  Future<void> scrivi(String nome, String testo, {FileNuvola? esistente}) async => file[nome] = testo;

  @override
  Future<void> elimina(FileNuvola f) async => file.remove(f.id);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // la cartella dei loghi (path_provider) non c'è nei test: basta che risponda
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'), (c) async => Directory.systemTemp.path);

  Future<Archivio> nuovoTelefono() async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    return Archivio.apri();
  }

  test('il file del computer arriva sul telefono, con la password decifrata', () async {
    final a = await nuovoTelefono();
    await Sincronizzatore.impostaParola('gatto lampada nuvola 7');
    final d = DriveFinto()..file['siti-pc.json'] = File('test/dati/sincro-desktop.json').readAsStringSync();
    final e = await Sincronizzatore(a, d).esegui();
    expect(e.aggiunti, 2);
    expect(e.avviso, '');
    final s = a.siti.firstWhere((x) => x.id == '00000000aaaa');
    expect(s.nome, 'Dal computer');
    expect(s.protocollo, Protocollo.sftp);
    expect(s.porta, 65100);
    expect(s.accesso, Accesso.chiave);
    expect(s.password, 'pàssword çifrata');
    expect(s.cartellaRemota, '/');
    expect(s.cartellaLocale, '', reason: 'la cartella del computer non serve al telefono');
    expect(s.fileChiave, 'C:/chiavi/mario');
    expect(s.gruppo, 'Clienti');
    final i = a.siti.firstWhere((x) => x.id == '00000000bbbb');
    expect(i.tlsImplicito, isTrue);
    // il file del telefono: password cifrata, mai in chiaro
    final mio = d.file.keys.firstWhere((n) => n != 'siti-pc.json');
    expect(d.file[mio]!.contains('pàssword'), isFalse);
    Directory('build').createSync(recursive: true);
    File('build/sincro-app.json').writeAsStringSync(d.file[mio]!);
  });

  test('parola diversa: i siti arrivano, le password no, e c\'è l\'avviso', () async {
    final a = await nuovoTelefono();
    await Sincronizzatore.impostaParola('un\'altra parola lunga');
    final d = DriveFinto()..file['siti-pc.json'] = File('test/dati/sincro-desktop.json').readAsStringSync();
    final e = await Sincronizzatore(a, d).esegui();
    expect(e.aggiunti, 2);
    expect(e.avviso, 'PAROLA');
    expect(a.siti.firstWhere((x) => x.id == '00000000aaaa').password, '');
  });

  test('modifica, eliminazione e doppioni fra due telefoni', () async {
    final d = DriveFinto();
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    await Sincronizzatore.impostaParola('');
    // due archivi nello stesso processo: preferenze separate a mano col nome del dispositivo
    final a = await Archivio.apri();
    final sa = Sincronizzatore(a, d);
    await a.preferenze.setString('drive_dispositivo', 'aaa');
    final s = Sito(nome: 'Uno', host: 'ftp.uno.it', utente: 'u');
    await a.salva(s);
    await sa.esegui();
    final testo = d.file['siti-aaa.json']!;
    expect(jsonDecode(testo)['siti'][0]['pw'], '', reason: 'senza parola niente password su Drive');

    // un «altro telefono» simulato: scrive il suo file con una modifica più recente e un sito doppione
    final altro = {
      'app': 'tk-ftp',
      'formato': 1,
      'dispositivo': 'telefono',
      'cifratura': null,
      'siti': [
        {...rigaDaSito(s, ''), 'nome': 'Uno (cambiato)', 'agg': s.agg + 1000},
        {...rigaDaSito(Sito(id: '0000-doppio', host: 'FTP.due.it', utente: 'x'), ''), 'agg': 5},
      ],
      'eliminati': <String, int>{},
    };
    final dop = Sito(host: 'ftp.due.it', utente: 'x');
    await a.salva(dop);
    d.file['siti-bbb.json'] = jsonEncode(altro);
    final e = await sa.esegui();
    expect(a.siti.firstWhere((x) => x.id == s.id).nome, 'Uno (cambiato)');
    expect(a.siti.where((x) => x.host.toLowerCase() == 'ftp.due.it').length, 1, reason: 'nessun doppione');
    expect(a.siti.any((x) => x.id == '0000-doppio'), isTrue, reason: 'vince l\'uid più piccolo');
    expect(e.aggiornati, 1);

    // eliminazione arrivata dall'altro telefono
    d.file['siti-bbb.json'] = jsonEncode({...altro, 'siti': [], 'eliminati': {s.id: s.agg + 5000}});
    final e2 = await sa.esegui();
    expect(e2.tolti, 1);
    expect(a.siti.any((x) => x.id == s.id), isFalse);
  });
}
