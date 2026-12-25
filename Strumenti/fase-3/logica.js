// LUMIO, fase 3: tutta la logica della pagina «Materiale di prova», senza schermo e senza rete.
// La pagina la include così com'è; i test (prova.js) la eseguono da soli.
(function (g) {
  'use strict';
  const LATO = 4032;                    // le misure in pixel si riportano sempre a una foto da 12 MP
  const TIPI = [
    ['auto', 'Automobile', 'veicolo'], ['camion', 'Camion o furgone', 'veicolo'], ['autobus', 'Autobus', 'veicolo'],
    ['due-ruote', 'Moto o bici', 'veicolo'], ['trattore', 'Trattore', 'veicolo'], ['agricola', 'Macchina agricola', 'veicolo'],
    ['altro-veicolo', 'Altro veicolo', 'veicolo'], ['persona', 'Persona', 'persona'],
    ['cane', 'Cane', 'animale'], ['gatto', 'Gatto', 'animale'], ['bovino', 'Mucca o bovino', 'animale'],
    ['cavallo', 'Cavallo', 'animale'], ['pecora-capra', 'Pecora o capra', 'animale'], ['uccello', 'Uccello', 'animale'],
    ['altro-animale', 'Altro animale', 'animale'], ['edificio', 'Edificio', 'architettura'], ['torre', 'Torre o campanile', 'architettura'],
    ['statua', 'Statua', 'architettura'], ['dettaglio', 'Dettaglio architettonico', 'architettura'],
    ['paesaggio', 'Elemento del paesaggio', 'altro'], ['altro', 'Altro', 'altro'],
  ];
  const FAMIGLIE = ['veicolo', 'persona', 'animale', 'architettura', 'altro'];
  const DISTANZE = [['vicino', 'Vicino, meno di 10 m'], ['medio', 'Medio, 10–50 m'], ['lontano', 'Lontano, 50–200 m'], ['lontanissimo', 'Lontanissimo, oltre 200 m'], ['non-so', 'Non so']];
  const VISIBILITA = [['intero', 'Intero'], ['parte', 'In parte nascosto'], ['quasi', 'Quasi tutto nascosto'], ['bordo', 'Tagliato dal bordo']];
  const DIFFICOLTA = [['facile', 'Facile'], ['media', 'Media'], ['difficile', 'Difficile']];
  const LUCI = [['sole', 'Sole'], ['nuvole', 'Nuvole o ombra'], ['tramonto', 'Alba o tramonto'], ['interno', 'Interno'], ['poca', 'Poca luce o notte'], ['nebbia', 'Nebbia']];
  // nomi usati dai modelli addestrati su COCO → tipi di LUMIO
  const COCO = { person: 'persona', bicycle: 'due-ruote', car: 'auto', motorcycle: 'due-ruote', airplane: 'altro-veicolo', bus: 'autobus', train: 'altro-veicolo', truck: 'camion', boat: 'altro-veicolo', bird: 'uccello', cat: 'gatto', dog: 'cane', horse: 'cavallo', sheep: 'pecora-capra', cow: 'bovino', elephant: 'altro-animale', bear: 'altro-animale', zebra: 'altro-animale', giraffe: 'altro-animale' };
  const famiglia = t => { t = COCO[t] || t; const r = TIPI.find(x => x[0] === t); return r ? r[2] : FAMIGLIE.includes(t) ? t : null; };
  const tipo = t => COCO[t] || t;

  // MARK: riquadri [x, y, larghezza, altezza], tutto tra 0 e 1
  function comune(a, b) {
    const w = Math.min(a[0] + a[2], b[0] + b[2]) - Math.max(a[0], b[0]), h = Math.min(a[1] + a[3], b[1] + b[3]) - Math.max(a[1], b[1]);
    return w > 0 && h > 0 ? w * h : 0;
  }
  const somiglianza = (a, b) => { const c = comune(a, b); return c / (a[2] * a[3] + b[2] * b[3] - c || 1); };
  const lato = (r, f) => { const k = LATO / Math.max(f.larghezza, f.altezza); return Math.max(r[2] * f.larghezza, r[3] * f.altezza) * k; };

  // MARK: scene e gruppi
  const pulito = s => String(s || '').trim().toLowerCase().normalize('NFD').replace(/[\u0300-\u036f]/g, '').replace(/\s+/g, ' ');
  // Lo stesso giorno sta sempre nello stesso gruppo, qualunque sia il luogo: è più severo e non chiede niente a chi annota.
  // Le foto senza data non si possono confrontare con le altre: vanno tutte nello sviluppo.
  const SENZA = 'senza data', scena = f => f.giorno || SENZA;
  // L'aspetto di una foto in 256 bit: ogni bit dice se un punto è più chiaro di quello accanto. `grigi`: 17 × 16 valori
  function aspetto(grigi) {
    let s = '';
    for (let r = 0; r < 16; r++) for (let c = 0; c < 16; c += 4) { let n = 0; for (let k = 0; k < 4; k++) n = n * 2 + (grigi[r * 17 + c + k] > grigi[r * 17 + c + k + 1] ? 1 : 0); s += n.toString(16); }
    return s;
  }
  const UNI = [0, 1, 1, 2, 1, 2, 2, 3, 1, 2, 2, 3, 2, 3, 3, 4], GEMELLE = 40;   // su 256: due foto qualsiasi ne hanno di solito più di 80 diversi
  function diversi(a, b) { if (!a || !b || a.length !== b.length) return Infinity; let n = 0; for (let i = 0; i < a.length; i++) n += UNI[parseInt(a[i], 16) ^ parseInt(b[i], 16)]; return n; }
  // La scena di ogni foto. Oltre al giorno conta l'aspetto: due foto quasi uguali non finiscono mai in gruppi diversi, nemmeno se una copia ha perso la data
  function scene(foto) {
    const su = new Map(), cima = k => { while (su.get(k) !== k) k = su.get(k); return k; }, chiave = new Map(), coppie = [];
    for (const f of foto) { const k = scena(f); chiave.set(f.nome, k); if (!su.has(k)) su.set(k, k); }
    const A = foto.filter(f => f.aspetto && f.aspetto.length === 64);
    for (let i = 0; i < A.length; i++) for (let j = i + 1; j < A.length; j++) if (diversi(A[i].aspetto, A[j].aspetto) <= GEMELLE) coppie.push([A[i], A[j]]);
    for (const [a, b] of coppie) {
      const x = scena(a), y = scena(b); if (x === y) continue;
      if (x === SENZA) chiave.set(a.nome, y); else if (y === SENZA) chiave.set(b.nome, x);      // la copia senza data segue l'originale
      else { const p = cima(x), q = cima(y); if (p !== q) su.set(p > q ? p : q, p > q ? q : p); }
    }
    const out = new Map(); for (const f of foto) out.set(f.nome, cima(chiave.get(f.nome)));
    return { di: out, coppie: coppie.map(([a, b]) => [a.nome, b.nome]) };
  }
  // Mette da parte, senza cancellare niente, ciò che la gara non usa. Restituisce quante cose ha sistemato
  function sistema(D) {
    const base = n => n.replace(/\.[^.\/]+$/, ''), foto = new Set(Object.values(D.foto).filter(f => f.genere === 'foto').map(f => base(f.nome)));
    const n = { vive: 0, video: 0, segni: 0 };
    for (const f of Object.values(D.foto)) {
      if (D.gruppi && D.gruppi.foto[f.nome]) continue;
      if (f.genere === 'video') { const v = foto.has(base(f.nome)); f.daparte = v ? 'filmato di una Live Photo' : 'video'; n[v ? 'vive' : 'video']++; }
      const prima = f.soggetti.length; f.soggetti = f.soggetti.filter(s => s.tipo || s.riquadro[2] > 0.02 || s.riquadro[3] > 0.02); n.segni += prima - f.soggetti.length;   // tocchi per sbaglio
    }
    return n;
  }
  const GRUPPI = ['sviluppo', 'verifica', 'sigillato'], QUOTE = [0.5, 0.25, 0.25];
  function mancanze(foto) {
    const m = [];
    for (const f of foto) {
      const e = [];
      if (!f.soggetti.length && !f.vuota) e.push('disegna un riquadro, oppure premi «Nessun soggetto qui»');
      if (f.soggetti.length && f.vuota) e.push('è indicata come vuota ma ha dei soggetti');
      f.soggetti.forEach((s, i) => { if (!s.tipo) e.push(`soggetto ${i + 1}: manca che cos’è`); });
      if (e.length) m.push([f.nome, e]);
    }
    return m;
  }
  function voci(f) {                      // che cosa «vale» una foto, per bilanciare i gruppi
    const v = { [f.genere === 'video' ? 'video' : 'foto']: 1 };
    if (f.genere === 'video') return v;
    const fam = new Set(f.soggetti.map(s => s.tipo === 'trattore' || s.tipo === 'agricola' ? 'agricoli' : famiglia(s.tipo)));
    fam.forEach(x => v[x] = 1);
    if (f.soggetti.some(s => s.distanza === 'lontano' || s.distanza === 'lontanissimo' || (f.larghezza > 0 && famiglia(s.tipo) !== 'altro' && lato(s.riquadro, f) < 300))) v.lontani = 1;   // sotto 300 pixel è piccolo, qualunque sia la distanza
    if (f.soggetti.some(s => s.visibilita === 'parte' || s.visibilita === 'quasi')) v.nascosti = 1;
    if (f.soggetti.length > 1) v['più soggetti'] = 1;
    if (f.vuota) v.vuote = 1;
    if (f.luce === 'poca') v['poca luce'] = 1;
    return v;
  }
  function caso(seme) { let a = seme >>> 0; return () => { a = a + 0x6D2B79F5 | 0; let t = Math.imul(a ^ a >>> 15, 1 | a); t = t + Math.imul(t ^ t >>> 7, 61 | t) ^ t; return ((t ^ t >>> 14) >>> 0) / 4294967296; }; }
  function dividi(foto, seme = 18, tentativi = 300, chiusi = null) {    // `chiusi`: nome → gruppo già deciso, che non cambia più
    const mappa = new Map(), sc = scene(foto);
    for (const f of foto) { const k = sc.di.get(f.nome); if (!mappa.has(k)) mappa.set(k, { k, n: 0, v: {}, g: -1 }); const s = mappa.get(k); if (chiusi && chiusi[f.nome]) s.g = Math.max(s.g, GRUPPI.indexOf(chiusi[f.nome])); s.n++; const v = voci(f); for (const x in v) s.v[x] = (s.v[x] || 0) + v[x]; }
    const S = [...mappa.values()], tot = {}; S.forEach(s => { for (const x in s.v) tot[x] = (tot[x] || 0) + s.v[x]; });
    const errori = [], avvisi = [];
    if (S.length < 6) errori.push(`Ci sono solo ${S.length} giorni diversi. Ne servono almeno 6, meglio 20 o più.`);
    const nomi = Object.keys(tot), meta = nomi.map(x => QUOTE.map(q => tot[x] * q)), peso = nomi.map(x => x === 'foto' || x === 'video' ? 4 : 1);
    const V = S.map(s => nomi.map(x => s.v[x] || 0));
    const costo = C => { let c = 0; for (let i = 0; i < nomi.length; i++) for (let j = 0; j < 3; j++) { const d = C[j][i] - meta[i][j]; c += peso[i] * d * d / (meta[i][j] + 0.5); } return c; };
    let meglio = null;
    const r = caso(seme), fermo = S.map(s => s.g >= 0 || s.k === SENZA), posto = S.map(s => Math.max(0, s.g));
    for (let t = 0; t < tentativi && S.length; t++) {
      const ord = S.map((s, i) => [s.n + r() * 3, i]).sort((a, b) => b[0] - a[0]).map(x => x[1]), C = [0, 1, 2].map(() => nomi.map(() => 0)), dove = Array(S.length).fill(0);
      const metti = (i, j, k) => { for (let q = 0; q < nomi.length; q++) C[j][q] += k * V[i][q]; };
      for (const i of ord) { let b = posto[i], bc = Infinity; for (let j = fermo[i] ? posto[i] : 0; j < (fermo[i] ? posto[i] + 1 : 3); j++) { metti(i, j, 1); const c = costo(C) + r() * 1e-6; metti(i, j, -1); if (c < bc) { bc = c; b = j; } } dove[i] = b; metti(i, b, 1); }
      let c = costo(C);
      for (let giro = 0, mosso = true; mosso && giro < 20; giro++) {
        mosso = false;
        for (let i = 0; i < S.length; i++) {
          if (fermo[i]) continue;
          for (let j = 0; j < 3; j++) if (j !== dove[i]) { const da = dove[i]; metti(i, da, -1); metti(i, j, 1); const n = costo(C); if (n < c - 1e-9) { c = n; dove[i] = j; mosso = true; } else { metti(i, j, -1); metti(i, da, 1); } }
          for (let k = i + 1; k < S.length; k++) if (!fermo[k] && dove[k] !== dove[i]) { const a = dove[i], b = dove[k]; metti(i, a, -1); metti(k, b, -1); metti(i, b, 1); metti(k, a, 1); const n = costo(C); if (n < c - 1e-9) { c = n; dove[i] = b; dove[k] = a; mosso = true; } else { metti(i, b, -1); metti(k, a, -1); metti(i, a, 1); metti(k, b, 1); } }
        }
      }
      if (!meglio || c < meglio.c - 1e-9) meglio = { c, dove: dove.slice(), C: C.map(x => x.slice()) };
    }
    const gruppi = {}, conti = {};
    if (meglio) {
      S.forEach((s, i) => gruppi[s.k] = GRUPPI[meglio.dove[i]]);
      GRUPPI.forEach((n, j) => conti[n] = Object.fromEntries(nomi.map((x, i) => [x, meglio.C[j][i]])));
      GRUPPI.forEach((n, j) => { for (const x of ['foto', 'video']) if (tot[x]) { const a = tot[x] * QUOTE[j], b = conti[n][x] || 0; if (Math.abs(a - b) > Math.max(2, a * 0.2)) errori.push(`${n}: ${b} ${x} invece di circa ${Math.round(a)}. Una scena è troppo grande, oppure le scene sono poche: servono foto di altri giorni.`); } });
      nomi.forEach((x, i) => { if (x !== 'foto' && x !== 'video') GRUPPI.forEach((n, j) => { if (!meglio.C[j][i]) avvisi.push(`Nel gruppo ${n} non c'è nessuna foto con «${x}».`); }); });
    }
    return { gruppi, conti, errori, avvisi, scene: S.length, di: sc.di, coppie: sc.coppie };
  }

  // MARK: punteggi
  // Una foto conta un'indicazione come giusta se la famiglia è giusta e i riquadri si somigliano almeno a metà
  const SOGLIA = 0.5;
  function abbina(f, indicazioni, fam) {
    const veri = f.soggetti.map((s, i) => ({ s, i })).filter(x => famiglia(x.s.tipo) === fam), zone = f.zone || [];
    const ind = indicazioni.filter(d => famiglia(d[0]) === fam).sort((a, b) => b[1] - a[1]), presi = new Set(), esiti = [], trovati = new Map();
    for (const d of ind) {
      const r = d.slice(2, 6); let b = null, bs = SOGLIA;
      for (const v of veri) { if (presi.has(v.i)) continue; const s = somiglianza(r, v.s.riquadro); if (s >= bs) { bs = s; b = v; } }
      if (b) { presi.add(b.i); trovati.set(b.i, [d[1], tipo(d[0]) === b.s.tipo, bs]); esiti.push([d[1], true]); }
      else if (!zone.some(z => comune(r, z) > 0.5 * r[2] * r[3])) esiti.push([d[1], false]);
    }
    return { esiti, veri, trovati };
  }
  function intervallo(k, n, z = 1.96) { if (!n) return [0, 1]; const p = k / n, d = 1 + z * z / n, m = (p + z * z / (2 * n)) / d, e = z / d * Math.sqrt(p * (1 - p) / n + z * z / (4 * n * n)); return [Math.max(0, m - e), Math.min(1, m + e)]; }
  // Il file di LUMIO contiene più prove: una per ogni modo di guardare, più quelle a distanza simulata
  function prove(j) {
    if (!j || j.lumioRisultati !== 1) return null;
    const p = Array.isArray(j.prove) ? j.prove : [j];
    if (!p.length || p.some(x => !x || !x.modello || !x.foto)) return null;
    return p.map(x => ({ ...x, lumioRisultati: 1, dispositivo: j.dispositivo, sistema: j.sistema }));
  }
  // Con la distanza simulata contano solo le foto rimpicciolite davvero: vuote e già piccole restano fuori
  const guardate = (foto, ris) => Object.values(ris.foto).some(r => r.scala) ? foto.filter(f => ris.foto[f.nome]) : foto;
  function tara(foto, ris, minima = 0.9) {   // la soglia più bassa che dà almeno 9 indicazioni giuste su 10
    foto = guardate(foto, ris);
    const out = {};
    for (const fam of FAMIGLIE) {
      const e = foto.flatMap(f => abbina(f, (ris.foto[f.nome] || { indicazioni: [] }).indicazioni, fam).esiti).sort((a, b) => b[0] - a[0]);
      let ok = 0, best = null;
      for (let i = 0; i < e.length; i++) { if (e[i][1]) ok++; if (i + 1 < e.length && e[i + 1][0] === e[i][0]) continue; if (ok / (i + 1) >= minima) best = e[i][0]; }
      out[fam] = best;                      // nessuna soglia raggiunge la precisione: il modello lì non si usa
    }
    return out;
  }
  const MISURE = [['sotto 40 px', 0, 40], ['40–100 px', 40, 100], ['100–300 px', 100, 300], ['oltre 300 px', 300, Infinity]];
  function punteggio(foto, ris, soglie) {
    foto = guardate(foto, ris);
    const mancano = foto.filter(f => !ris.foto[f.nome]).map(f => f.nome), righe = {}, chi = {}, strette = [];
    const segna = (k, preso, nome) => { const r = righe[k] = righe[k] || { trovati: 0, totale: 0, nomi: 0 }; r.totale++; if (preso) r.trovati++; if (nome) r.nomi++; };
    const giuste = {}, false_ = {}; let falseVuote = 0, vuote = 0;
    for (const f of foto) {
      const libera = !f.soggetti.some(s => famiglia(s.tipo) !== 'altro');   // niente da riconoscere: ogni indicazione è falsa
      if (libera) vuote++;
      const ind = (ris.foto[f.nome] || { indicazioni: [] }).indicazioni;
      for (const fam of FAMIGLIE) {
        const t = soglie[fam], a = abbina(f, t == null ? [] : ind.filter(d => d[1] >= t), fam);
        a.esiti.forEach(e => { const m = e[1] ? giuste : false_; m[fam] = (m[fam] || 0) + 1; if (!e[1] && libera) falseVuote++; });
        for (const v of a.veri) {
          const h = a.trovati.get(v.i), ok = !!h, n = ok && h[1], molti = f.soggetti.filter(s => famiglia(s.tipo) !== 'altro').length > 2, L = lato(v.s.riquadro, f) * ((ris.foto[f.nome] || {}).scala || 1);
          chi[f.nome + '#' + v.i] = ok; if (ok && fam !== 'altro') strette.push(h[2]);
          if (molti && fam !== 'altro') segna('scena con più di 2 soggetti', ok, n);
          if (fam !== 'altro') segna('tutti', ok, n); segna('famiglia: ' + fam, ok, n); segna('tipo: ' + v.s.tipo, ok, n); segna('misura: ' + MISURE.find(m => L >= m[1] && L < m[2])[0], ok, n);
          for (const [k, x] of [['distanza', v.s.distanza], ['visibilità', v.s.visibilita], ['difficoltà', v.s.difficolta]]) if (x) segna(k + ': ' + x, ok, n);
        }
      }
    }
    const precisione = {}; for (const fam of FAMIGLIE) { const a = giuste[fam] || 0, b = false_[fam] || 0; if (a + b) precisione[fam] = [a, a + b]; }
    const ms = foto.map(f => (ris.foto[f.nome] || {}).ms).filter(x => x > 0).sort((a, b) => a - b);
    strette.sort((a, b) => a - b);
    return { righe, precisione, riquadri: strette.length ? strette[strette.length >> 1] : null, falseVuote, vuote, mancano, chi, ms: ms.length ? ms[ms.length >> 1] : null };
  }
  // Due modelli sugli stessi soggetti: contano solo quelli su cui non sono d'accordo (prova di McNemar, esatta)
  function confronto(a, b) {
    let soloA = 0, soloB = 0, n = 0; for (const k in a.chi) if (k in b.chi) { n++; if (a.chi[k] && !b.chi[k]) soloA++; if (!a.chi[k] && b.chi[k]) soloB++; }
    const m = soloA + soloB, k = Math.min(soloA, soloB); let p = 0, c = Math.pow(0.5, m); for (let i = 0; i <= k; i++) { p += c; c = c * (m - i) / (i + 1); }
    return { n, soloA, soloB, p: m ? Math.min(1, 2 * p) : 1 };
  }
  // Giorno dello scatto dall'EXIF. Si legge solo la data: la posizione GPS non viene nemmeno cercata
  function giornoExif(buffer) {
    try {
      const d = new DataView(buffer); if (d.getUint16(0) !== 0xFFD8) return null;
      for (let o = 2; o + 4 < d.byteLength;) {
        const m = d.getUint16(o), len = d.getUint16(o + 2); if ((m & 0xFF00) !== 0xFF00) return null;
        if (m === 0xFFE1 && d.getUint32(o + 4) === 0x45786966) {
          const b = o + 10, le = d.getUint16(b) === 0x4949, u16 = p => d.getUint16(p, le), u32 = p => d.getUint32(p, le);
          const cerca = (dir, tag) => { const n = u16(dir); for (let i = 0; i < n; i++) if (u16(dir + 2 + i * 12) === tag) return dir + 2 + i * 12; return null; };
          const e = cerca(b + u32(b + 4), 0x8769); if (e == null) return null;
          const t = cerca(b + u32(e + 8), 0x9003); if (t == null) return null;
          let s = ''; for (let i = 0, p = b + u32(t + 8); i < 10; i++) s += String.fromCharCode(d.getUint8(p + i));
          s = s.replace(/:/g, '-'); return /^\d{4}-\d\d-\d\d$/.test(s) ? s : null;
        }
        o += 2 + len;
      }
    } catch (_) {}
    return null;
  }
  g.Logica = { LATO, TIPI, FAMIGLIE, DISTANZE, VISIBILITA, DIFFICOLTA, LUCI, COCO, GRUPPI, QUOTE, MISURE, famiglia, tipo, aspetto, diversi, scene, somiglianza, lato, scena, pulito, sistema, mancanze, voci, dividi, abbina, prove, tara, punteggio, intervallo, confronto, giornoExif };
  if (typeof module !== 'undefined') module.exports = g.Logica;
})(typeof window === 'undefined' ? globalThis : window);
