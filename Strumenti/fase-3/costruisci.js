// node costruisci.js  → unisce pagina.html e logica.js in un solo file da aprire con un doppio clic
const fs = require('fs'), p = __dirname + '/', testo = fs.readFileSync(p + 'pagina.html', 'utf8').replace('/*LOGICA*/', () => fs.readFileSync(p + 'logica.js', 'utf8'));
fs.writeFileSync(p + 'LUMIO-materiale-di-prova.html', testo); console.log('LUMIO-materiale-di-prova.html', Math.round(testo.length / 1024), 'KB');
