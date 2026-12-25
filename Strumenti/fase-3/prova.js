// node prova.js  → prove della logica, con dati inventati apposta e risposte note
const L = require('./logica.js'), assert = require('assert');
let n = 0; const prova = (nome, f) => { f(); n++; console.log('ok', nome); };
const F = (nome, luogo, giorno, soggetti = [], extra = {}) => ({ nome, genere: 'foto', larghezza: 8064, altezza: 6048, luogo, giorno, luce: 'sole', vuota: !soggetti.length, soggetti, zone: [], ...extra });
const S = (tipo, r, e = {}) => ({ tipo, riquadro: r, distanza: 'medio', visibilita: 'intero', difficolta: 'media', ...e });
const vic = (a, b, e = 1e-9) => assert(Math.abs(a - b) < e, `${a} ≠ ${b}`);

prova('somiglianza tra riquadri', () => { vic(L.somiglianza([0, 0, 1, 1], [0, 0, 1, 1]), 1); vic(L.somiglianza([0, 0, .5, 1], [.5, 0, .5, 1]), 0); vic(L.somiglianza([0, 0, .2, .2], [.1, 0, .2, .2]), 1 / 3); });
prova('misura riportata a 12 MP', () => vic(L.lato([0, 0, .01, .02], F('a', 'x', '2026-12-24')), Math.max(80.64, 120.96) / 2));
prova('stesso giorno, stessa scena, anche con luoghi diversi', () => { assert.equal(L.scena(F('a', 'x', '2026-12-24')), L.scena(F('b', 'y', '2026-12-24'))); assert.notEqual(L.scena(F('a', 'x', '2026-12-24')), L.scena(F('a', 'x', '2026-12-25'))); });
function raccolta(scene, r) {           // 200 foto e 20 video sparsi in N scene
  const f = [], t = L.TIPI.map(x => x[0]);
  for (let i = 0; i < 220; i++) { const s = Math.floor(r() * scene), k = 1 + Math.floor(r() * 3); f.push(F('f' + i, 'luogo ' + s, '2026-12-' + String(1 + s % 28).padStart(2, '0'), i % 10 === 3 ? [] : Array.from({ length: k }, () => S(t[Math.floor(r() * t.length)], [r() * .5, r() * .5, .1, .1], { distanza: r() < .3 ? 'lontano' : 'medio', visibilita: r() < .2 ? 'parte' : 'intero' })), i >= 200 ? { genere: 'video' } : {})); }
  return f;
}
let seme = 7; const caso = () => (seme = (seme * 16807) % 2147483647) / 2147483647;
prova('incompleta: solo senza tipo o senza risposta', () => { const f = F('a', '', '', [{ tipo: '', riquadro: [0, 0, 1, 1] }, { tipo: 'auto', riquadro: [0, 0, 1, 1] }]); assert.equal(L.mancanze([f])[0][1].length, 1); assert.equal(L.mancanze([F('b', '', '')]).length, 0); assert.equal(L.mancanze([F('c', '', '', [], { vuota: false })]).length, 1); });
prova('Live Photo, video e tocchi per sbaglio messi da parte', () => { const D = { foto: { 'a/1.JPEG': F('a/1.JPEG', '', '', [S('auto', [0, 0, 1, 1]), S('', [.05, .7, .016, .015])]), 'a/1.MOV': F('a/1.MOV', '', '', [], { genere: 'video' }), 'b/1.MOV': F('b/1.MOV', '', '', [], { genere: 'video' }) } }; assert.deepEqual(L.sistema(D), { vive: 1, video: 1, segni: 1 }); assert.equal(D.foto['a/1.JPEG'].daparte, undefined); assert.equal(D.foto['a/1.MOV'].daparte, 'filmato di una Live Photo'); });
prova('gruppi: le foto senza data vanno tutte nello sviluppo', () => { const f = raccolta(40, caso).map((x, i) => i % 20 ? x : { ...x, giorno: '' }), d = L.dividi(f, 2, 20); assert.equal(d.gruppi['senza data'], 'sviluppo'); assert.deepEqual(d.errori, []); });
prova('punteggio: il paesaggio non entra nel totale', () => { const p = L.punteggio([F('a', 'x', '2026-12-24', [S('auto', [.1, .1, .2, .2]), S('paesaggio', [0, 0, 1, .5])])], { foto: { a: { indicazioni: [['car', .9, .1, .1, .2, .2]] } } }, { veicolo: .5 }); assert.deepEqual(p.righe.tutti, { trovati: 1, totale: 1, nomi: 0 + 1 }); assert.equal(p.vuote, 0); });

prova('gruppi: 40 raccolte diverse, nessuna scena divisa, quote rispettate', () => {
  for (let i = 0; i < 40; i++) {
    const f = raccolta(25 + i, caso), d = L.dividi(f, i, 20), g = x => d.gruppi[L.scena(x)];
    assert.deepEqual(d.errori, []);
    const per = {}; f.forEach(x => { const k = L.scena(x); per[k] = per[k] || new Set(); per[k].add(g(x)); }); assert(Object.values(per).every(x => x.size === 1));
    const c = L.GRUPPI.map(q => f.filter(x => x.genere === 'foto' && g(x) === q).length); assert.equal(c[0] + c[1] + c[2], 200); assert(Math.abs(c[0] - 100) <= 20 && Math.abs(c[1] - 50) <= 10 && Math.abs(c[2] - 50) <= 10, c.join());
  }
});
prova('gruppi: stesso seme, stesso risultato', () => { const f = raccolta(30, caso); assert.deepEqual(L.dividi(f, 5, 20).gruppi, L.dividi(f, 5, 20).gruppi); });
prova('gruppi: una scena enorme viene rifiutata, non spezzata', () => { const f = raccolta(20, caso).map((x, i) => i < 170 ? { ...x, luogo: 'casa', giorno: '2026-12-24' } : x); assert(L.dividi(f, 1, 20).errori.length > 0); });
prova('gruppi: poche scene, errore', () => assert(L.dividi([F('a', 'x', '2026-12-24'), F('b', 'y', '2026-12-24')], 1, 5).errori.length > 0));

const A = [.1, .1, .2, .2], B = [.6, .6, .2, .2], ris = o => ({ foto: Object.fromEntries(Object.entries(o).map(([k, v]) => [k, { indicazioni: v, ms: 50 }])) });
prova('punteggio: trovato, nome giusto, falso, mancato', () => {
  const f = [F('a', 'x', '2026-12-24', [S('trattore', A), S('cane', B)]), F('b', 'x', '2026-12-24')];
  const p = L.punteggio(f, ris({ a: [['truck', .9, ...A], ['car', .8, .4, .4, .1, .1]], b: [['dog', .7, .1, .1, .2, .2]] }), { veicolo: .5, animale: .5 });
  assert.deepEqual(p.righe.tutti, { trovati: 1, totale: 2, nomi: 0 }); assert.deepEqual(p.precisione.veicolo, [1, 2]); assert.equal(p.falseVuote, 1); assert.deepEqual(p.righe['tipo: trattore'], { trovati: 1, totale: 1, nomi: 0 }); assert.equal(p.righe['famiglia: animale'].trovati, 0);
});
prova('punteggio: due indicazioni sullo stesso soggetto, una è falsa', () => { const p = L.punteggio([F('a', 'x', '2026-12-24', [S('auto', A)])], ris({ a: [['car', .9, ...A], ['car', .8, ...A]] }), { veicolo: 0 }); assert.deepEqual(p.precisione.veicolo, [1, 2]); });
prova('punteggio: un riquadro che copre tutta la foto non vale', () => { const p = L.punteggio([F('a', 'x', '2026-12-24', [S('auto', A)])], ris({ a: [['car', .9, 0, 0, 1, 1]] }), { veicolo: 0 }); assert.equal(p.righe.tutti.trovati, 0); });
prova('punteggio: le zone da ignorare non contano', () => { const p = L.punteggio([F('a', 'x', '2026-12-24', [], { zone: [[0, 0, .5, .5]] })], ris({ a: [['car', .9, .1, .1, .1, .1]] }), { veicolo: 0 }); assert.equal(p.falseVuote, 0); });
prova('punteggio: una foto senza risultati viene dichiarata', () => assert.deepEqual(L.punteggio([F('a', 'x', '2026-12-24')], ris({}), {}).mancano, ['a']));
prova('punteggio: famiglia senza soglia, il modello lì tace', () => { const p = L.punteggio([F('a', 'x', '2026-12-24', [S('auto', A)])], ris({ a: [['car', .9, ...A]] }), { veicolo: null }); assert.equal(p.righe.tutti.trovati, 0); assert.equal(p.precisione.veicolo, undefined); });
prova('soglia: la più bassa con 9 giuste su 10', () => {
  const f = [], o = {}; for (let i = 0; i < 20; i++) { f.push(F('p' + i, 'x', '2026-12-24', [S('auto', A)])); o['p' + i] = [['car', 1 - i * .01, ...(i === 5 || i === 15 || i === 16 || i === 17 ? B : A)]]; }
  // a mano: con 15 indicazioni 14 giuste (93%), con 16 14 su 16 (87,5%), poi mai più sopra 90%
  vic(L.tara(f, ris(o)).veicolo, 1 - 14 * .01); assert.equal(L.tara(f, ris(o)).persona, null);
});
prova('soglia: punteggi uguali si accettano o si scartano insieme', () => { const f = [F('a', 'x', '2026-12-24', [S('auto', A)])]; assert.equal(L.tara(f, ris({ a: [['car', .5, ...A], ['car', .5, ...B]] })).veicolo, null); });
prova('intervallo di incertezza (valori noti)', () => { const [a, b] = L.intervallo(70, 100); vic(a, .604, 1e-3); vic(b, .781, 1e-3); });
prova('confronto tra due modelli (valori noti)', () => { const c = (a, b) => L.confronto({ chi: a }, { chi: b }), x = {}, y = {}; for (let i = 0; i < 10; i++) { x[i] = true; y[i] = i >= 8; } const r = c(x, y); assert.equal(r.soloA, 8); vic(r.p, 2 / 256); assert.equal(c(x, x).p, 1); });
prova('nomi COCO', () => { assert.equal(L.famiglia('cow'), 'animale'); assert.equal(L.tipo('truck'), 'camion'); assert.equal(L.famiglia('pizza'), null); });
prova('risultati di LUMIO: un file, più prove', () => { const p = L.prove({ lumioRisultati: 1, dispositivo: 'x', prove: [{ modello: 'A', foto: {} }, { modello: 'B', foto: {} }] }); assert.deepEqual(p.map(x => x.modello), ['A', 'B']); assert.equal(L.prove({ lumioRisultati: 1, modello: 'C', foto: {} }).length, 1); assert.equal(L.prove({ lumioRisultati: 1 }), null); assert.equal(L.prove({ lumioRisultati: 1, prove: [] }), null); assert.equal(L.prove(null), null); });
prova('distanza simulata: misura ridotta, foto non simulate escluse', () => {
  const f = [F('a', 'x', '2026-12-24', [S('auto', A)]), F('b', 'x', '2026-12-24', [S('auto', A)]), F('c', 'x', '2026-12-24')];
  const p = L.punteggio(f, { foto: { a: { ms: 5, scala: .1, indicazioni: [['auto', .9, ...A]] } } }, { veicolo: .5 });
  assert.deepEqual(p.righe.tutti, { trovati: 1, totale: 1, nomi: 1 }); assert.deepEqual(p.mancano, []); assert(p.righe['misura: 40–100 px']);   // 806 px × 0,1
});
prova('aspetto: uguale per foto più chiare, diverso per foto diverse', () => {
  const g = Array.from({ length: 272 }, () => caso() * 200), h = Array.from({ length: 272 }, () => caso() * 200);
  assert.equal(L.aspetto(g).length, 64); assert.equal(L.diversi(L.aspetto(g), L.aspetto(g.map(x => x + 30))), 0); assert(L.diversi(L.aspetto(g), L.aspetto(h)) > 80); assert.equal(L.diversi('', 'ff'), Infinity); assert.equal(L.diversi('f0', '0f'), 8);
});
prova('foto quasi uguali: stessa scena anche in giorni diversi o senza data', () => {
  const a = 'f'.repeat(64), b = 'e' + 'f'.repeat(63), c = '0'.repeat(64), P = (n, g, x) => F(n, '', g, [], { aspetto: x });
  const s = L.scene([P('1', '2026-01-01', a), P('2', '2026-01-02', b), P('3', '', a), P('4', '', c), P('5', '2026-01-03', c.replace('0', '1').replace(/0/g, '5'))]);
  assert.equal(s.di.get('1'), s.di.get('2')); assert.equal(s.di.get('3'), s.di.get('1')); assert.equal(s.di.get('4'), 'senza data'); assert.notEqual(s.di.get('5'), s.di.get('1')); assert.equal(s.coppie.length, 3);
});
prova('foto aggiunte dopo: i gruppi già chiusi non cambiano', () => {
  const f = raccolta(28, caso), d = L.dividi(f), g = Object.fromEntries(f.map(x => [x.nome, d.gruppi[L.scena(x)]]));
  const nuove = Array.from({ length: 40 }, (_, i) => F('n' + i, '', i < 4 ? f[i].giorno : '2027-01-' + String(1 + i % 20).padStart(2, '0'), [S('auto', [.1, .1, .02, .02], { distanza: 'lontano' })]));
  const e = L.dividi([...f, ...nuove], 18, 300, g);
  for (const x of f) assert.equal(e.gruppi[e.di.get(x.nome)], g[x.nome]);
  for (let i = 0; i < 4; i++) assert.equal(e.gruppi[e.di.get('n' + i)], g[f[i].nome]);          // stesso giorno, stesso gruppo
  assert.equal(new Set(nuove.map(x => e.gruppi[e.di.get(x.nome)])).size, 3);
});
prova('punteggio: precisione dei riquadri e scene affollate', () => {
  const p = L.punteggio([F('a', 'x', '2026-12-24', [S('auto', A), S('auto', B), S('cane', [.1, .7, .1, .1])])], ris({ a: [['car', .9, ...A], ['car', .8, .6, .6, .2, .15]] }), { veicolo: .5 });
  assert.deepEqual(p.righe['scena con più di 2 soggetti'], { trovati: 2, totale: 3, nomi: 2 }); vic(p.riquadri, 1);
});
prova('un soggetto piccolo conta come lontano anche senza distanza', () => { const v = r => L.voci(F('a', '', '2026-12-24', [S('auto', r)])).lontani; assert.equal(v([.1, .1, .03, .03]), 1); assert.equal(v([.1, .1, .3, .3]), undefined); });
console.log(n, 'prove superate su', n);
