// Siti sincronizzati con l'account Google, uguali a tk-ftp per computer (tkftp/gdrive.py: lo schema è scritto lì).
// Spazio riservato all'app (appDataFolder) del Google Drive dell'utente, progetto Google «tk-ftp»: tk-ftp non vede gli
// altri file. Ogni dispositivo scrive il SUO file «siti-<dispositivo>.json» e legge quelli degli altri; di ogni sito
// vale l'ultimo cambiamento. Le password viaggiano cifrate con la parola di sincronizzazione (cifratura.dart):
// senza parola partono solo i siti. Lo stesso sito importato su due dispositivi diventa uno: vince l'uid più piccolo.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:google_sign_in/google_sign_in.dart';
import 'package:http/http.dart' as http;

import 'archivio.dart';
import 'cifratura.dart';
import 'modelli.dart';

const _permesso = ['https://www.googleapis.com/auth/drive.appdata'];
const _web = '672821368531-rvqlj3ctp2keikvc72160d9bmd269p94.apps.googleusercontent.com';
const _iphone = '672821368531-ghus98h6qpdssmbttsneutadm0caevha.apps.googleusercontent.com';
const formatoSincro = 1;
const _chiaveParola = 'parola-sincronizzazione';

// ───────────────────────── accesso a Google ─────────────────────────

class AccessoGoogle {
  static Future<void>? _pronto;

  static Future<void> _avvia() => _pronto ??= GoogleSignIn.instance
      .initialize(clientId: Platform.isIOS ? _iphone : null, serverClientId: Platform.isAndroid ? _web : null);

  /// Chiede l'accesso a Drive. Ritorna l'email, o null se l'utente annulla.
  static Future<String?> collega() async {
    await _avvia();
    try {
      final utente = await GoogleSignIn.instance.authenticate(scopeHint: _permesso);
      await utente.authorizationClient.authorizeScopes(_permesso);
      return utente.email;
    } on GoogleSignInException catch (e) {
      if (e.code == GoogleSignInExceptionCode.canceled) return null;
      rethrow;
    }
  }

  static Future<void> scollega() async {
    await _avvia();
    await GoogleSignIn.instance.disconnect();
  }

  /// Chiave del momento, senza finestre. Lancia una frase se bisogna ricollegarsi.
  static Future<String> chiave({String? scaduta}) async {
    await _avvia();
    final c = GoogleSignIn.instance.authorizationClient;
    if (scaduta != null) await c.clearAuthorizationToken(accessToken: scaduta);
    if (Platform.isIOS) await GoogleSignIn.instance.attemptLightweightAuthentication();
    var a = await c.authorizationForScopes(_permesso);
    if (a == null && !Platform.isIOS) {
      // all'apertura l'account può non essere ancora pronto: lo si richiama senza finestre e si riprova
      try {
        await GoogleSignIn.instance.attemptLightweightAuthentication();
      } catch (_) {}
      a = await c.authorizationForScopes(_permesso);
    }
    if (a == null) throw 'Ricollega l\'account Google dalle Impostazioni.';
    return a.accessToken;
  }
}

// ───────────────────────── Google Drive ─────────────────────────

class FileNuvola {
  FileNuvola(this.id, this.nome);
  final String id, nome;
}

/// Quello che serve al sincronizzatore (nei test c'è un Drive finto in memoria).
abstract class Nuvola {
  Future<List<FileNuvola>> elenco();
  Future<String> leggi(FileNuvola f);
  Future<void> scrivi(String nome, String testo, {FileNuvola? esistente});
  Future<void> elimina(FileNuvola f);
}

class Drive implements Nuvola {
  final _c = http.Client();
  String? _chiave;
  static const _api = 'https://www.googleapis.com/drive/v3/files';
  static const _invio = 'https://www.googleapis.com/upload/drive/v3/files';

  Future<http.Response> _manda(http.BaseRequest Function() crea) async {
    for (var volta = 0;; volta++) {
      _chiave ??= await AccessoGoogle.chiave();
      final r = crea()..headers['Authorization'] = 'Bearer $_chiave';
      final s = await http.Response.fromStream(await _c.send(r).timeout(const Duration(minutes: 2)));
      if (s.statusCode < 300) return s;
      if (s.statusCode == 401 && volta == 0) {
        _chiave = await AccessoGoogle.chiave(scaduta: _chiave);
        continue;
      }
      if (s.body.contains('storageQuotaExceeded')) throw 'Lo spazio su Google Drive è finito.';
      throw HttpException('Drive ${s.statusCode}');
    }
  }

  Future<String> account() async {
    final j = jsonDecode((await _manda(() => http.Request(
            'GET', Uri.parse('https://www.googleapis.com/drive/v3/about?fields=user(emailAddress)'))))
        .body) as Map;
    return '${(j['user'] as Map?)?['emailAddress'] ?? ''}';
  }

  @override
  Future<List<FileNuvola>> elenco() async {
    final out = <FileNuvola>[];
    String? pagina;
    do {
      final u = Uri.parse(_api).replace(queryParameters: {
        'spaces': 'appDataFolder',
        'pageSize': '1000',
        'fields': 'nextPageToken,files(id,name)',
        'pageToken': ?pagina,
      });
      final j = jsonDecode((await _manda(() => http.Request('GET', u))).body) as Map;
      for (final f in j['files'] as List) {
        out.add(FileNuvola(f['id'] as String, f['name'] as String));
      }
      pagina = j['nextPageToken'] as String?;
    } while (pagina != null);
    return out;
  }

  @override
  Future<String> leggi(FileNuvola f) async =>
      utf8.decode((await _manda(() => http.Request('GET', Uri.parse('$_api/${f.id}?alt=media')))).bodyBytes);

  @override
  Future<void> scrivi(String nome, String testo, {FileNuvola? esistente}) async {
    final dati = utf8.encode(testo);
    final u = Uri.parse(
        esistente == null ? '$_invio?uploadType=resumable' : '$_invio/${esistente.id}?uploadType=resumable');
    final inizio = await _manda(() => http.Request(esistente == null ? 'POST' : 'PATCH', u)
      ..headers['Content-Type'] = 'application/json; charset=UTF-8'
      ..headers['X-Upload-Content-Length'] = '${dati.length}'
      ..body = jsonEncode({
        'name': nome,
        if (esistente == null) 'parents': ['appDataFolder'],
      }));
    final dove = inizio.headers['location'];
    if (dove == null) throw const HttpException('Drive: invio non iniziato');
    await _manda(() => http.Request('PUT', Uri.parse(dove))
      ..headers['Content-Type'] = 'application/json'
      ..bodyBytes = dati);
  }

  @override
  Future<void> elimina(FileNuvola f) async =>
      _manda(() => http.Request('DELETE', Uri.parse('$_api/${f.id}')));
}

// ───────────────────────── conversione dei siti ─────────────────────────

String protocolloComune(Sito s) => switch (s.protocollo) {
      Protocollo.sftp => 'sftp',
      Protocollo.ftps => s.tlsImplicito ? 'ftps-implicit' : 'ftps',
      Protocollo.ftp => s.codiceFz == '6' ? 'ftp-plain' : 'ftp',
    };

const _accessi = {
  Accesso.normale: 'normal',
  Accesso.chiedi: 'ask',
  Accesso.chiave: 'key',
  Accesso.anonimo: 'anonymous',
};

String _nomeCorto(String p) => p == 'sftp' ? 'SFTP' : (p.startsWith('ftps') ? 'FTPS' : 'FTP');

/// Come chiaveSito() ma da una riga arrivata.
String chiaveRiga(Map r) =>
    '${'${r['host'] ?? ''}'.trim().toLowerCase()}|${(r['porta'] as num?)?.toInt() ?? 0}|${'${r['utente'] ?? ''}'.trim()}|${_nomeCorto('${r['protocollo'] ?? 'ftp'}')}';

Map<String, Object?> rigaDaSito(Sito s, String pwCifrata) => {
      'uid': s.id,
      'agg': s.agg,
      'nome': s.nome,
      'host': s.host,
      'porta': s.porta,
      'protocollo': protocolloComune(s),
      'accesso': _accessi[s.accesso],
      'utente': s.utente,
      'cartella_remota': s.cartellaRemota,
      'cartella_locale': s.cartellaLocale,
      'passivo': s.passivo,
      'note': s.note,
      'gruppo': s.gruppo,
      'sito_web': s.sitoWeb,
      'file_chiave': s.fileChiave,
      'pw': pwCifrata,
    };

void applicaRiga(Sito s, Map r) {
  s.nome = '${r['nome'] ?? ''}';
  s.host = '${r['host'] ?? ''}';
  switch ('${r['protocollo'] ?? 'ftp'}') {
    case 'sftp':
      s.protocollo = Protocollo.sftp;
      s.codiceFz = '1';
    case 'ftps':
      s.protocollo = Protocollo.ftps;
      s.codiceFz = '4';
    case 'ftps-implicit':
      s.protocollo = Protocollo.ftps;
      s.codiceFz = '3';
    case 'ftp-plain':
      s.protocollo = Protocollo.ftp;
      s.codiceFz = '6';
    default:
      s.protocollo = Protocollo.ftp;
      s.codiceFz = '0';
  }
  s.porta = (r['porta'] as num?)?.toInt() ?? s.portaPredefinita();
  if (s.porta <= 0) s.porta = s.portaPredefinita();
  final acc = '${r['accesso'] ?? 'normal'}';
  s.accesso = _accessi.entries.firstWhere((e) => e.value == acc, orElse: () => const MapEntry(Accesso.normale, '')).key;
  s.utente = '${r['utente'] ?? ''}';
  final rd = '${r['cartella_remota'] ?? ''}';
  s.cartellaRemota = rd.isEmpty ? '/' : rd;
  // la cartella del telefono vale solo per il telefono che l'ha scelta: quella del computer qui non serve
  if (r['_dispositivo'] == 'telefono') s.cartellaLocale = '${r['cartella_locale'] ?? ''}';
  s.passivo = r['passivo'] as bool? ?? true;
  s.note = '${r['note'] ?? ''}';
  s.gruppo = '${r['gruppo'] ?? ''}';
  s.sitoWeb = '${r['sito_web'] ?? ''}';
  if ('${r['file_chiave'] ?? ''}'.isNotEmpty) s.fileChiave = '${r['file_chiave']}';
  s.agg = (r['agg'] as num?)?.toInt() ?? 0;
}

// ───────────────────────── cifratura ─────────────────────────

/// Chiave dalla parola (lenta apposta: si calcola fuori dal thread dello schermo e si ricorda per sale).
final _chiaviFatte = <String, Uint8List>{};

Future<Uint8List> chiaveDa(String parola, Uint8List sale, int iterazioni) async {
  final k = '${base64.encode(sale)}|$iterazioni|${parola.hashCode}';
  final fatta = _chiaviFatte[k];
  if (fatta != null) return fatta;
  final c = await Isolate.run(() => derivaChiave(parola, sale, iterazioni));
  _chiaviFatte[k] = c;
  return c;
}

// ───────────────────────── sincronizzatore ─────────────────────────

class EsitoSincro {
  EsitoSincro(this.aggiunti, this.aggiornati, this.tolti, this.avviso);
  final int aggiunti, aggiornati, tolti;

  /// '' · 'PAROLA' (parola diversa dagli altri) · 'SENZA_PAROLA' (gli altri mandano password, qui manca la parola)
  final String avviso;

  bool get qualcosa => aggiunti + aggiornati + tolti > 0;

  String get frase {
    final p = [
      if (aggiunti > 0) '$aggiunti ${aggiunti == 1 ? 'sito nuovo' : 'siti nuovi'}',
      if (aggiornati > 0) '$aggiornati ${aggiornati == 1 ? 'aggiornato' : 'aggiornati'}',
      if (tolti > 0) '$tolti ${tolti == 1 ? 'eliminato' : 'eliminati'}',
    ];
    return p.isEmpty ? 'Siti già allineati' : 'Account Google: ${p.join(', ')}';
  }
}

class Sincronizzatore {
  Sincronizzatore(this.arch, this.nuvola);
  final Archivio arch;
  final Nuvola nuvola;
  int altri = 0;

  String get dispositivo {
    var d = arch.preferenze.getString('drive_dispositivo') ?? '';
    if (d.isEmpty) {
      final r = Random.secure();
      d = List.generate(16, (_) => r.nextInt(16).toRadixString(16)).join();
      arch.preferenze.setString('drive_dispositivo', d);
    }
    return d;
  }

  String get mioFile => 'siti-$dispositivo.json';

  static Future<String> parola() async {
    try {
      return await cassaforte.read(key: _chiaveParola) ?? '';
    } catch (_) {
      return '';
    }
  }

  static Future<void> impostaParola(String p) =>
      p.isEmpty ? cassaforte.delete(key: _chiaveParola) : cassaforte.write(key: _chiaveParola, value: p);

  Future<EsitoSincro> esegui() async {
    final p = await parola();
    final files = await nuvola.elenco();
    final miei = files.where((f) => f.nome == mioFile).toList();
    final degliAltri =
        files.where((f) => f.nome.startsWith('siti-') && f.nome.endsWith('.json') && f.nome != mioFile).toList();
    altri = degliAltri.length;
    final stati = <Map<String, Object?>>[];
    var avviso = '';
    for (final f in degliAltri) {
      Map<String, Object?> m;
      try {
        m = Map<String, Object?>.from(jsonDecode(await nuvola.leggi(f)) as Map);
      } catch (_) {
        continue;
      }
      if (m['app'] != 'tk-ftp') continue;
      if (((m['formato'] as num?)?.toInt() ?? 0) > formatoSincro) {
        throw 'Aggiorna tk-ftp: un altro dispositivo ha una versione più nuova.';
      }
      final a = await _decifra(m, p);
      if (a.isNotEmpty) avviso = a;
      stati.add(m);
    }
    final conti = await _unisci(stati);
    final stato = await _componi(p);
    await nuvola.scrivi(mioFile, jsonEncode(stato), esistente: miei.isEmpty ? null : miei.first);
    for (final f in miei.skip(1)) {
      await nuvola.elimina(f); // doppioni lasciati da un invio interrotto
    }
    return EsitoSincro(conti.$1, conti.$2, conti.$3, avviso);
  }

  /// Toglie da Drive il file di questo telefono (scollegando).
  Future<void> svuota() async {
    for (final f in await nuvola.elenco()) {
      if (f.nome == mioFile) await nuvola.elimina(f);
    }
  }

  Future<String> _decifra(Map<String, Object?> m, String parola) async {
    final c = m['cifratura'] as Map?;
    Uint8List? chiave;
    var avviso = '';
    if (c != null && parola.isNotEmpty) {
      try {
        final k = await chiaveDa(parola, base64.decode('${c['sale']}'), (c['iterazioni'] as num?)?.toInt() ?? iterazioniTk);
        final ok = apriSigillo(k, '${c['controllo']}');
        if (ok != null && utf8.decode(ok) == parolaControllo) {
          chiave = k;
        } else {
          avviso = 'PAROLA';
        }
      } catch (_) {
        avviso = 'PAROLA';
      }
    } else if (c != null) {
      avviso = 'SENZA_PAROLA';
    }
    for (final r in (m['siti'] as List? ?? const [])) {
      final riga = r as Map;
      riga['password'] = null;
      riga['_dispositivo'] = m['dispositivo'] ?? 'computer';
      final pw = '${riga['pw'] ?? ''}';
      if (chiave != null && pw.isNotEmpty) {
        final aperta = apriSigillo(chiave, pw);
        if (aperta != null) riga['password'] = utf8.decode(aperta);
      }
    }
    return avviso;
  }

  Future<Map<String, Object?>> _componi(String parola) async {
    Uint8List? chiave;
    Map<String, Object?>? intestazione;
    if (parola.isNotEmpty) {
      var sale = arch.preferenze.getString('drive_sale') ?? '';
      if (sale.isEmpty) {
        sale = base64.encode(byteCasuali(16));
        await arch.preferenze.setString('drive_sale', sale);
      }
      chiave = await chiaveDa(parola, base64.decode(sale), iterazioniTk);
      intestazione = {'iterazioni': iterazioniTk, 'sale': sale, 'controllo': sigilla(chiave, utf8.encode(parolaControllo))};
    }
    final gruppi = arch.gruppi;
    return {
      'app': 'tk-ftp',
      'formato': formatoSincro,
      'dispositivo': 'telefono',
      'cifratura': intestazione,
      'siti': [
        for (final s in arch.siti)
          rigaDaSito(s, chiave != null && s.password.isNotEmpty ? sigilla(chiave, utf8.encode(s.password)) : ''),
      ],
      'gruppi': gruppi,
      'eliminati': arch.eliminati,
    };
  }

  /// Stesse regole di tk-ftp per computer (gdrive.unisci), nello stesso ordine.
  Future<(int, int, int)> _unisci(List<Map<String, Object?>> stati) async {
    var aggiunti = 0, aggiornati = 0, tolti = 0;
    var cambiato = false;
    Sito? cerca(String id) {
      for (final s in arch.siti) {
        if (s.id == id) return s;
      }
      return null;
    }

    for (final m in stati) {
      // 1. eliminazioni: vincono se più recenti dell'ultimo cambiamento del sito
      final el = (m['eliminati'] as Map?) ?? const {};
      for (final e in el.entries) {
        final uid = '${e.key}';
        final quando = (e.value as num?)?.toInt() ?? 0;
        if (quando > (arch.eliminati[uid] ?? -1)) {
          arch.eliminati[uid] = quando;
          cambiato = true;
        }
        final s = cerca(uid);
        if (s != null && s.agg <= quando) {
          await arch.togliDaSincro(s);
          tolti++;
          cambiato = true;
        }
      }
      // 2. siti
      for (final r0 in (m['siti'] as List? ?? const [])) {
        final r = r0 as Map;
        final uid = '${r['uid'] ?? ''}';
        final agg = (r['agg'] as num?)?.toInt() ?? 0;
        if (uid.isEmpty || (arch.eliminati[uid] ?? -1) >= agg) continue;
        final pw = r['password'] as String?;
        var s = cerca(uid);
        if (s == null) {
          final k = chiaveRiga(r);
          for (final x in arch.siti) {
            if (chiaveSito(x) == k) {
              s = x;
              break;
            }
          }
          if (s != null && uid.compareTo(s.id) < 0) {
            await arch.rinominaId(s, uid);
            cambiato = true;
          }
        }
        if (s == null) {
          final n = Sito(id: uid);
          applicaRiga(n, r);
          if (pw != null && pw.isNotEmpty) n.password = pw;
          arch.siti.add(n);
          aggiunti++;
          cambiato = true;
        } else if (agg > s.agg) {
          applicaRiga(s, r);
          if (pw != null && pw.isNotEmpty) s.password = pw;
          aggiornati++;
          cambiato = true;
        } else if (s.id == uid && pw != null && pw.isNotEmpty && s.password.isEmpty) {
          s.password = pw; // qui mancava: si prende anche se il sito non è cambiato
          cambiato = true;
        }
      }
    }
    if (cambiato) await arch.salvaDaSincro();
    return (aggiunti, aggiornati, tolti);
  }
}

// ───────────────────────── regista ─────────────────────────

/// Fa partire la sincronizzazione da sola: all'apertura, dopo ogni modifica (con un attimo di attesa), al ritorno
/// nell'app. Una alla volta; le richieste arrivate intanto si fanno subito dopo.
class SincroGoogle {
  SincroGoogle._();
  static final istanza = SincroGoogle._();

  Archivio? arch;
  bool _corre = false, _ancora = false;
  Timer? _attesa;

  /// Avvisa le schermate (elenco dei siti, Account Google) quando qualcosa è cambiato.
  final aggiornato = StreamController<EsitoSincro?>.broadcast();
  String? ultimoErrore;
  bool _avvisato = false;

  bool get collegato => (arch?.preferenze.getString('drive_email') ?? '').isNotEmpty;
  String get email => arch?.preferenze.getString('drive_email') ?? '';
  int get ultima => arch?.preferenze.getInt('drive_ultima') ?? 0;
  bool get inCorso => _corre;

  void collega(Archivio a) {
    arch = a;
    a.cambiato = () {
      _attesa?.cancel();
      _attesa = Timer(const Duration(seconds: 3), () => sincronizza());
    };
  }

  Future<void> segnaCollegato(String email) async {
    await arch!.preferenze.setString('drive_email', email);
  }

  Future<void> scollega() async {
    final a = arch;
    if (a == null) return;
    try {
      await AccessoGoogle.scollega();
    } catch (_) {}
    await a.preferenze.remove('drive_email');
    await a.preferenze.remove('drive_ultima');
    aggiornato.add(null);
  }

  /// Ritorna l'esito (null se non collegato, già in corso o non riuscita: l'errore in [ultimoErrore]).
  /// Il primo avviso sulla parola esce una volta sola per apertura dell'app.
  Future<EsitoSincro?> sincronizza() async {
    final a = arch;
    if (a == null || !collegato) return null;
    if (_corre) {
      _ancora = true;
      return null;
    }
    _corre = true;
    aggiornato.add(null);
    EsitoSincro? esito;
    try {
      esito = await Sincronizzatore(a, Drive()).esegui();
      ultimoErrore = null;
      await a.preferenze.setInt('drive_ultima', adesso());
    } catch (e) {
      ultimoErrore = e is String ? e : 'Sincronizzazione non riuscita: controlla internet, riprovo più tardi.';
    } finally {
      _corre = false;
    }
    aggiornato.add(esito);
    if (_ancora) {
      _ancora = false;
      unawaited(sincronizza());
    }
    return esito;
  }

  /// L'avviso sulla parola da mostrare (una volta per apertura), o null.
  String? avvisoParola(EsitoSincro e) {
    if (e.avviso.isEmpty || _avvisato) return null;
    _avvisato = true;
    return e.avviso == 'PAROLA'
        ? 'Le password degli altri dispositivi sono cifrate con un\'altra parola di sincronizzazione: scrivi la stessa in Impostazioni → Account Google.'
        : 'Gli altri dispositivi mandano le password cifrate: scrivi la parola di sincronizzazione in Impostazioni → Account Google.';
  }
}
