// node controlla.js lumio-annotazioni.json [cartella delle foto]  → dati mancanti, riquadri sbagliati, percorsi che non esistono
const L = require('./logica.js'), fs = require('fs'), path = require('path');
const D = JSON.parse(fs.readFileSync(process.argv[2], 'utf8')), cartella = process.argv[3], note = [];
const tutte = Object.values(D.foto), foto = tutte.filter(f => f.genere === 'foto' && !f.daparte), nota = (f, t) => note.push(`${f.nome}: ${t}`);
for (const [k, f] of Object.entries(D.foto)) if (k !== f.nome) nota(f, 'il nome non corrisponde alla chiave');
const basi = {};
for (const f of foto) {
  (basi[f.nome.split('/').pop().toLowerCase()] ||= []).push(f.nome);
  if (!(f.larghezza > 0 && f.altezza > 0)) nota(f, f.soggetti.length || f.vuota ? 'misura della foto mancante' : 'mai aperta: il file potrebbe essere rovinato');
  if (f.giorno && !/^20\d\d-\d\d-\d\d$/.test(f.giorno)) nota(f, 'data non valida: ' + f.giorno);
  if (cartella && !fs.existsSync(path.join(cartella, f.nome))) nota(f, 'il file non c’è nella cartella');
  f.soggetti.forEach((s, i) => {
    const r = s.riquadro, n = `soggetto ${i + 1}`;
    if (!Array.isArray(r) || r.length !== 4 || !r.every(Number.isFinite)) return nota(f, n + ': riquadro non valido');
    if (r[0] < -1e-3 || r[1] < -1e-3 || r[0] + r[2] > 1.001 || r[1] + r[3] > 1.001) nota(f, n + ': riquadro fuori dalla foto');
    if (r[2] * f.larghezza < 8 || r[3] * f.altezza < 8) nota(f, n + ': riquadro troppo piccolo, forse un tocco per sbaglio');
    if (s.tipo && !L.famiglia(s.tipo)) nota(f, n + ': tipo sconosciuto ' + s.tipo);
    if (f.soggetti.some((t, j) => j < i && L.somiglianza(t.riquadro, r) > 0.85)) nota(f, n + ': quasi uguale a un altro riquadro');
  });
}
for (const [f, m] of L.mancanze(foto)) note.push(`${f}: ${m.join('; ')}`);
const doppi = Object.values(basi).filter(x => x.length > 1), senza = foto.filter(f => !f.giorno).length, conta = {};
foto.forEach(f => f.soggetti.forEach(s => conta[s.tipo || '(senza tipo)'] = (conta[s.tipo || '(senza tipo)'] || 0) + 1));
const px = foto.flatMap(f => f.soggetti.filter(s => f.larghezza && L.famiglia(s.tipo) !== 'altro').map(s => L.lato(s.riquadro, f))).sort((a, b) => a - b), copie = foto.filter(f => Math.max(f.larghezza, f.altezza) === 2048).length;
console.log(`${foto.length} foto da usare, ${tutte.length - foto.length} file messi da parte o video, ${foto.filter(f => f.vuota).length} senza soggetti`);
console.log(`${new Set(foto.map(L.scena)).size} giorni diversi, ${senza} foto senza data, ${copie} copie ridotte a 2048 pixel, ${doppi.length} nomi ripetuti in cartelle diverse`);
console.log('soggetti:', Object.entries(conta).sort((a, b) => b[1] - a[1]).map(x => x.join(' ')).join(', '));
console.log(`dimensione dei soggetti a 12 MP: più piccolo ${Math.round(px[0])} px, metà sopra ${Math.round(px[px.length >> 1])} px, sotto 300 px ${px.filter(x => x < 300).length}`);
console.log(note.length ? `\n${note.length} cose da guardare:\n- ` + note.join('\n- ') : '\nNessun problema'); if (doppi.length) console.log('\nNomi ripetuti: ' + doppi.map(x => x.join(' = ')).join('; '));
