// Impostazioni → Account Google: collega l'account, parola di sincronizzazione, stato.
import 'dart:async';

import 'package:flutter/material.dart';

import 'archivio.dart';
import 'google.dart';
import 'tema.dart';

const parolaMinima = 12; // come la frase segreta nuova di tk-ftp per computer

class SchermataGoogle extends StatefulWidget {
  const SchermataGoogle({super.key, required this.arch});
  final Archivio arch;

  @override
  State<SchermataGoogle> createState() => _SchermataGoogleState();
}

class _SchermataGoogleState extends State<SchermataGoogle> {
  final _g = SincroGoogle.istanza;
  final _parola = TextEditingController();
  StreamSubscription<EsitoSincro?>? _ascolto;
  String _parolaSalvata = '';
  bool _vedi = false;
  bool _lavoro = false;
  String? _esito;

  @override
  void initState() {
    super.initState();
    Sincronizzatore.parola().then((p) {
      if (!mounted) return;
      setState(() {
        _parolaSalvata = p;
        _parola.text = p;
      });
    });
    _ascolto = _g.aggiornato.stream.listen((e) {
      if (!mounted) return;
      setState(() {
        if (e != null) _esito = e.frase;
        if (e == null && !_g.inCorso && _g.ultimoErrore != null) _esito = _g.ultimoErrore;
      });
    });
  }

  @override
  void dispose() {
    _ascolto?.cancel();
    _parola.dispose();
    super.dispose();
  }

  Future<void> _collega() async {
    setState(() => _lavoro = true);
    try {
      final email = await AccessoGoogle.collega();
      if (email == null) return;
      await _g.segnaCollegato(email);
      await _sincronizza();
    } catch (e) {
      if (mounted) avviso(context, fraseErrore('Collegamento con Google non riuscito.', e));
    } finally {
      if (mounted) setState(() => _lavoro = false);
    }
  }

  Future<void> _scollega() async {
    if (!await conferma(context, 'Scollega l\'account Google',
        'I siti restano su questo telefono ma non si sincronizzano più con gli altri dispositivi.',
        si: 'Scollega', pericolo: false)) {
      return;
    }
    await _g.scollega();
    if (mounted) setState(() => _esito = null);
  }

  Future<void> _sincronizza() async {
    setState(() => _lavoro = true);
    final e = await _g.sincronizza();
    if (!mounted) return;
    setState(() {
      _lavoro = false;
      _esito = e?.frase ?? _g.ultimoErrore;
    });
    final a = e == null ? null : _g.avvisoParola(e);
    if (a != null && mounted) avviso(context, a);
  }

  Future<void> _salvaParola() async {
    final p = _parola.text;
    if (p.isNotEmpty && p.length < parolaMinima) {
      avviso(context, 'La parola deve avere almeno $parolaMinima caratteri: meglio qualche parola che non c\'entra niente, es. «gatto lampada nuvola 7».');
      return;
    }
    await Sincronizzatore.impostaParola(p);
    setState(() => _parolaSalvata = p);
    if (!mounted) return;
    avviso(context, p.isEmpty ? 'Parola tolta: le password non si sincronizzano' : 'Parola salvata su questo telefono');
    if (_g.collegato) await _sincronizza();
  }

  String _quando(int ms) => ms == 0 ? 'mai' : dataBreve(DateTime.fromMillisecondsSinceEpoch(ms));

  @override
  Widget build(BuildContext context) {
    final collegato = _g.collegato;
    final occupato = _lavoro || _g.inCorso;
    return Scaffold(
      body: Column(children: [
        Testata(
          titolo: 'Account Google',
          sottotitolo: 'Gli stessi siti su telefoni e computer',
          indietro: () => Navigator.of(context).pop(),
          logo: false,
        ),
        Expanded(
          child: ListView(
            padding: EdgeInsets.fromLTRB(16, 14, 16, 24 + MediaQuery.of(context).padding.bottom),
            children: [
              const CardTk(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  TitoloSezione('Come funziona'),
                  SizedBox(height: 8),
                  Text(
                    'Colleghi lo stesso account Google su ogni telefono e computer con tk-ftp e trovi ovunque gli '
                    'stessi siti: un sito nuovo, cambiato o eliminato da una parte arriva anche sugli altri.',
                    style: TextStyle(height: 1.4),
                  ),
                  SizedBox(height: 6),
                  Text(
                    'I siti stanno nello spazio riservato a tk-ftp del tuo Google Drive: tk-ftp non vede gli altri file. '
                    'Le password viaggiano cifrate con la parola di sincronizzazione, che Google non conosce.',
                    style: TextStyle(color: grigio500, height: 1.4, fontSize: 13),
                  ),
                ]),
              ),
              const SizedBox(height: 12),
              CardTk(
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  const TitoloSezione('Account'),
                  const SizedBox(height: 10),
                  Row(children: [
                    Container(
                      width: 46,
                      height: 46,
                      decoration: BoxDecoration(
                          color: collegato ? accentoChiaro : grigio100, borderRadius: BorderRadius.circular(12)),
                      child: Icon(collegato ? Icons.cloud_done_rounded : Icons.cloud_off_rounded,
                          color: collegato ? accentoScuro : grigio500),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(collegato ? _g.email : 'Non collegato',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontWeight: FontWeight.w800, color: navy, fontSize: 15.5)),
                        Text(collegato ? 'Ultima sincronizzazione: ${_quando(_g.ultima)}' : 'Collega il tuo account Google',
                            style: const TextStyle(color: grigio500, fontSize: 12.5)),
                      ]),
                    ),
                    if (collegato) const Pilla('Collegato', verde),
                  ]),
                  const SizedBox(height: 14),
                  if (!collegato)
                    BottoneTk(testo: 'Collega account Google', icona: Icons.login_rounded, onTap: occupato ? null : _collega)
                  else ...[
                    BottoneTk(testo: 'Sincronizza adesso', icona: Icons.sync_rounded, onTap: occupato ? null : _sincronizza),
                    TextButton(
                      onPressed: occupato ? null : _scollega,
                      child: const Text('Scollega l\'account', style: TextStyle(color: rosso, fontWeight: FontWeight.w700)),
                    ),
                  ],
                  if (occupato) ...[
                    const SizedBox(height: 12),
                    const LinearProgressIndicator(color: accento, backgroundColor: accentoChiaro),
                  ],
                  if (_esito != null && !occupato) ...[
                    const SizedBox(height: 10),
                    Text(_esito!, style: const TextStyle(color: grigio500, fontSize: 13)),
                  ],
                ]),
              ),
              const SizedBox(height: 12),
              CardTk(
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  const TitoloSezione('Parola di sincronizzazione'),
                  const SizedBox(height: 8),
                  const Text(
                    'La stessa su ogni telefono e computer. Senza, si sincronizzano i siti ma non le password. '
                    'Se la perdi, i siti restano: le password si riscrivono.',
                    style: TextStyle(color: grigio500, height: 1.4, fontSize: 13),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: _parola,
                    obscureText: !_vedi,
                    autocorrect: false,
                    enableSuggestions: false,
                    onChanged: (_) => setState(() {}),
                    decoration: InputDecoration(
                      hintText: 'Almeno $parolaMinima caratteri',
                      prefixIcon: const Icon(Icons.key_rounded),
                      suffixIcon: IconButton(
                        tooltip: _vedi ? 'Nascondi' : 'Mostra',
                        icon: Icon(_vedi ? Icons.visibility_off_rounded : Icons.visibility_rounded),
                        onPressed: () => setState(() => _vedi = !_vedi),
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  BottoneTk(
                    testo: 'Salva la parola',
                    icona: Icons.check_rounded,
                    chiaro: true,
                    onTap: _parola.text == _parolaSalvata ? null : _salvaParola,
                  ),
                ]),
              ),
            ],
          ),
        ),
      ]),
    );
  }
}
