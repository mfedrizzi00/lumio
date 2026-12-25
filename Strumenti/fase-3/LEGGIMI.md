# Fase 3: materiale di prova

Apri `LUMIO-materiale-di-prova.html` con un doppio clic. Non serve installare niente e non serve internet: la pagina blocca ogni connessione.

1. **Apri la cartella** con le foto (JPEG o PNG) e i video.
2. **Annota.** Trascina un riquadro attorno a ogni soggetto e di' che cos'è: basta questo. Se non c'è niente, premi «Nessun soggetto qui». Luogo, luce, distanza e difficoltà sono facoltativi. Frecce ← → per cambiare foto, Canc per togliere un riquadro. I video e i filmati delle Live Photo vengono messi da parte da soli.
3. **Salva il lavoro** spesso. Il file `lumio-annotazioni.json` contiene riquadri e parole: nessuna immagine, nessuna posizione GPS.
4. **Gruppi.** Quando tutto è completo la pagina divide in sviluppo (metà), verifica (un quarto) e sigillato (un quarto). Le foto dello stesso giorno restano insieme; quelle senza data vanno nello sviluppo. Se non si può, si ferma e lo dice.
5. **Chiudi i gruppi.** Le foto sigillate non si possono più cambiare. «Controlla il sigillo» confronta le impronte dei file.
6. **Risultati.** Si usa nella fase 4, con i file scritti da LUMIO sull'iPhone.

**Non mettere le foto né `lumio-annotazioni.json` in questo repository: è pubblico.** Il `.gitignore` di questa cartella li esclude, ma controlla lo stesso.

## File
- `LUMIO-materiale-di-prova.html`: la pagina da usare.
- `pagina.html` e `logica.js`: i sorgenti. `node costruisci.js` li unisce.
- `prova.js`: 29 prove della logica (`node prova.js`).
- `controlla.js`: controlla il file delle annotazioni (`node controlla.js file.json [cartella]`).

## Formato dei risultati
LUMIO scrive `lumio-gara.json` (Misure → Gara), con più prove in un solo file:
```json
{ "lumioRisultati": 1, "prove": [ { "modello": "Nome", "foto": { … } }, … ] }
```
`scala` accanto a `ms` indica una foto rimpicciolita per simulare la distanza: la misura del soggetto si riduce allo stesso modo. Va bene anche un file con un solo modello:
```json
{ "lumioRisultati": 1, "modello": "Nome", "foto": { "IMG_001.jpg": { "ms": 120, "indicazioni": [["car", 0.87, 0.10, 0.20, 0.30, 0.15]] } } }
```
Ogni indicazione è: nome, punteggio, poi x, y, larghezza e altezza del riquadro, tra 0 e 1. Valgono i nomi COCO e quelli dell'elenco in `logica.js`.
