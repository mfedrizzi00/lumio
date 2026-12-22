# LUMIO

App fotografica personale per iPhone, in SwiftUI e AVFoundation. Si installa con SideStore.

## Struttura

| Cartella | Contenuto |
| --- | --- |
| `Sources/App` | avvio e navigazione |
| `Sources/Core` | logica pura, senza iPhone: è quella coperta dai test |
| `Sources/Camera` | sessione, comandi, scatto, video, profili, scatti multipli, livella |
| `Sources/Screens` | schermata Home e Fotocamera |
| `Sources/Coach` | consigli, guida, voto |
| `Sources/Studio` | editor e cornice |
| `Sources/Gallery` | galleria |
| `Sources/Fusion` | HDR e focus stacking |
| `Sources/Storage` | copia di sicurezza degli scatti |
| `Sources/Design` | colori, marchio, vetro |
| `Tests` | test della logica pura |

## Build e test

- IPA: Codemagic (`codemagic.yaml`) o GitHub Actions (`.github/workflows/build.yml`), senza firma.
- Test: `swift test` (su Mac; li esegue anche la build).

## Come si salvano gli scatti

Ogni foto e video viene prima scritto in `Documenti/da-salvare`, poi passato a Foto.
Il file si cancella solo quando Foto conferma. Gli scatti rimasti vengono ritentati
all'apertura della fotocamera e si vedono anche nell'app File, in LUMIO.

## Cosa è "AI"

I consigli in tempo reale sono regole fisse basate sul riconoscimento di Apple (Vision).
Il modello linguistico sul telefono si usa solo nella guida e nel commento dopo lo scatto,
se Apple Intelligence è disponibile.

## Fase 1 – provata sul telefono

Scatto, video, recupero degli scatti, comandi manuali, HDR, profili, editor e avvisi: confermati.

## Design system (fase 2)

`Sources/Design`: colori e movimento in `Theme.swift`, componenti riutilizzabili in
`Components.swift` (`IconButton`, `Chip`, `GoldButton`, `ScreenHeader`, `EmptyState`),
ghiera in `Dial.swift`.

## Fase 2 – da provare sul telefono

- [ ] Home: la copertina apre la fotocamera; Coach, Studio e Galleria si aprono
- [ ] Toccando ISO, S, EV, WB o MF compare la ghiera e il valore cambia davvero; "Auto" lo rilascia
- [ ] Strumenti: griglia, zebra, peaking, istogramma, consigli, HDR, focus stacking, profili
- [ ] Apertura ƒ tra gli strumenti
- [ ] Foto/Video sotto lo scatto; fps e stabilizzazione tra gli strumenti
- [ ] Coach a destra dello scatto
- [ ] Studio: salva copia, ritaglio, ruota, preset, doppio tocco per azzerare un valore
- [ ] Galleria: apri, elimina, confronta

## Fase 3 – fotocamera Pro (ramo `fase-3`)

Stato: la logica pura è coperta dai test. La parte fotocamera **non è ancora stata compilata
né provata** su iPhone.

- Obiettivi, zoom, formati e comandi: si vedono solo quelli che l'obiettivo dichiara
- RAW (Bayer) e ProRAW separati; dopo lo scatto compaiono ISO, tempo e ƒ letti dal file
- Istogramma RGB con percentuale di ombre chiuse e luci bruciate
- Zebra 100% / 95% / 70% (in blu le ombre chiuse), peaking su tre livelli
- Lente di fuoco: ingrandisce 4× il punto toccato mentre è aperta la ghiera MF
- AEB da 3 o 5 scatti, passo 1 o 2 EV
- Macro con l'ultra-grandangolo (ritaglio 2×, autofocus sulle distanze brevi)
- Notte su cavalletto: 8 pose fino a 1/2 s, allineate e mediate
- Profili C1–C3 con tutte le impostazioni

### Limiti

- La modalità Notte di Apple non è disponibile alle app: "Notte su cavalletto" è un'elaborazione di LUMIO
- Il bracketing non usa il flash, e il numero massimo di scatti lo decide il telefono
- Il RAW Bayer si scatta senza zoom digitale
- Istogramma, zebra e peaking sono calcolati sull'anteprima, non sul file finale
- In video il tempo di scatto non può superare la durata di un fotogramma

### Da provare sul telefono

- [ ] 0.5 / 1 / 2 / 4 / 8 e zoom con le dita
- [ ] ISO, tempo, EV, WB e MF: il valore dopo lo scatto corrisponde a quello scelto
- [ ] Formato in alto: HEIF, JPEG, RAW, ProRAW, poi il file in Foto
- [ ] Istogramma, zebra e peaking (toccando il tasto cambia il livello)
- [ ] MF con "Lente": ingrandisce il punto toccato
- [ ] AEB 3 e 5 scatti; HDR
- [ ] Macro; uscita toccando un altro obiettivo
- [ ] Notte su cavalletto al buio, telefono appoggiato
- [ ] Salva un profilo (tieni premuto), cambia tutto, richiamalo
- [ ] Video 4K e HD ai vari fps; chiamata in arrivo mentre la fotocamera è aperta

## Fase 4 – Video Pro e Cornice (ramo `fase-4`)

**Verificata su iPhone** (21 dicembre 2026). La lista qui sotto resta come promemoria per le prossime versioni.

**Cornice (Studio → Cornice):** bianca, nera o crema; spessore e bordo inferiore; didascalia;
dati letti dall'EXIF del file (quelli mancanti non vengono offerti); carattere, dimensione,
colore, allineamento; preset Minimal, Fine art, Professionale. Salva un nuovo JPEG (95%)
con i dati di scatto ma senza posizione GPS. L'originale non cambia.

**Video:** 4K e HD; 24/25/30/60/120 fps, colore SDR/HDR/Log, HEVC o ProRes, stabilizzazione,
microfono: compaiono solo le scelte dichiarate dal telefono. Livelli audio, pausa, autoscatto,
istogramma, zebra, peaking, video in Galleria.

Limiti:
- ProRes occupa molto spazio; la registrazione si ferma da sola per lasciare posto alla copia in Foto
- Con Log e HDR istogramma e zebra leggono l'anteprima, non il segnale registrato
- Obiettivo, formato e microfono non si cambiano mentre si registra
- Per riprodurre un video dalla Galleria serve l'accesso in lettura a Foto

### Da provare sul telefono

- [ ] Cornice: ogni preset, didascalia, dati di scatto, salvataggio in Foto di una foto verticale e una orizzontale
- [ ] Video HD e 4K a 24, 25, 30, 60 fps; controllare in Foto risoluzione e fps
- [ ] HDR, Log, ProRes (registrazioni brevi)
- [ ] ISO, tempo e WB manuali mentre si registra
- [ ] Stabilizzazione, microfoni (anche esterno), barre dei livelli, audio nel file
- [ ] Pausa e ripresa, autoscatto, blocco schermo e chiamata durante la registrazione
- [ ] Video in Galleria: miniatura e riproduzione
- [ ] Tornando su Foto: scatto, RAW, ProRAW e AEB funzionano come prima

## Fase 5 – AI Coach (ramo `fase-5`)

Si apre dalla casella **AI Coach** in Home. Nella fotocamera normale il tasto del coach non c'è più.

- Scena, esposizione, mosso, fuoco, bianco e composizione, con "Sicuro / Probabile / Non sono sicuro"
- "Applica suggerimenti" mostra prima e dopo, chiede conferma e si può annullare
- Livelli Principiante, Intermedio, Esperto
- Regia ("Guardati intorno" / "Analizza qui") e sei mini-lezioni con prova sulla fotocamera
- Dopo lo scatto: voto, commento e problemi misurati
- Apertura ƒ come ghiera continua, solo se l'obiettivo ha il diaframma variabile

### Cosa è reale e cosa no

- I valori proposti (ISO, tempo, EV, WB, apertura) nascono da regole fisse sulle misure: **non** da un modello di IA
- L'IA di Apple sul telefono serve solo a regia e commento. Per guardare le immagini servono iOS 27,
  Apple Intelligence attiva, un modello con la capacità `vision` e il supporto dell'italiano:
  se manca qualcosa il coach lo scrive e usa Vision e le regole locali
- Dopo lo scatto, "Estetica automatica" è un punteggio di gradimento di Apple: i problemi
  misurati sono elencati a parte
- Fuoco e bianco sono stime sull'anteprima: nei casi dubbi il coach lo dice
- Le soglie sono un punto di partenza da tarare con le prove
- Il coach lavora solo in modalità Foto

### Da provare sul telefono

- [ ] Home → AI Coach: pannello, cambio livello, riduci/espandi
- [ ] Puntare una finestra luminosa, una scena buia, un soggetto che si muove, una lampadina calda
- [ ] Applica suggerimenti → Conferma → i valori cambiano → Annulla modifiche
- [ ] Regia e lezioni, con una prova completata
- [ ] Scatto dal coach: scheda con voto e problemi
- [ ] Ghiera ƒ: valori intermedi, anche con ISO e tempo manuali; il file riporta la ƒ scelta
- [ ] Fotocamera normale: niente tasto coach; Video e cornici come prima

### Fase 5 – risultati delle verifiche (21 dicembre 2026)

**Superato**
- `swift test` su Linux (Swift 6.4.3), commit d0d77d4: **39 test, 0 errori** (logica del Coach, applica/annulla, lezioni, cornice, video).
- Controllo di sintassi di tutti i file Swift (tree-sitter): nessun errore.
- `ignore_failure` rimosso da `codemagic.yaml`: se i test falliscono, la build si ferma.

**Problemi riscontrati**
- La compilazione iOS su GitHub Actions (runner `xcode-27`) resta in coda senza partire: **la compilazione iOS completa non è stata eseguita da me**. Non è un errore del codice, ma non è nemmeno una prova che compili.
- Simboli di Foundation Models non confermati da un compilatore: `capabilities.contains(.vision)`, `supportsLocale`, `.unavailable(.motivo)`. Se Xcode li rifiuta, correggere solo `Sources/Coach/AppleAI.swift`; fallback Vision e regole locali non sono toccati.

**Da verificare sull'iPhone (Codemagic, ramo `fase-5`)**
- Compilazione completa con Xcode.
- Pannello Coach: applica suggerimenti, conferma, annulla.
- Guida fotografica (Regia) e lezioni.
- Scheda dopo lo scatto: stima estetica separata dai problemi misurati.
- Apertura variabile continua (dial ƒ).
- Disponibilità reale di Foundation Models (serve iOS 27, Apple Intelligence attiva, italiano).

## LUMIO DIRECT (ramo `fase-5-direct`, parte da `fase-5-smart-frame`)

Nome ufficiale della guida di inquadratura (prima "Smart Frame"). Vive **solo dentro "AI Coach"**, solo in foto. Nella fotocamera principale non c'è nulla. Niente schede permanenti: il mirino resta protagonista e i consigli del Coach si aprono solo con il tasto lampadina.

### Architettura
| Livello | File | Cosa fa |
|---|---|---|
| Analisi (Vision) | `Coach/Coach.swift` | Ogni 0,6 s (2 s a telefono caldo) trova **tutti** i volti, le persone, gli animali (se la scena è "Animali") e le zone salienti (attenzione + oggetti, solo a telefono fresco). Tra una rilevazione e l'altra il soggetto principale è seguito con `VNTrackObjectRequest` (circa 8 volte al secondo). |
| Scena | `Core/DirectCompose.swift` `Elements` | Sceglie il soggetto principale (viso > persona/animale > oggetto), scarta doppioni e riquadri minuscoli, tiene al massimo 4 elementi secondari. |
| Composizione | `Core/DirectCompose.swift` `Composer` | Genera candidati (solo il soggetto, soggetto + 1 o 2 elementi vicini) e li valuta: soggetto intero e con aria, grandezza adatta al tipo di foto, linee dei terzi (il centro vale solo per ritratti, edifici e dettagli), occhi sul terzo alto, elementi tagliati dal bordo, primo piano che copre il soggetto, zoom minimo. Sceglie il migliore e non cambia per differenze piccole. |
| Guida | `Core/LumioDirect.swift` | Tipo di foto, finestra consigliata, riquadro bersaglio, mossa da fare (una alla volta, stabile 0,7 s), stato "perfetto" con isteresi. |
| Obiettivo | `Core/LumioDirect.swift` `LensGovernor` | Sceglie 0,5×/1×/tele solo se esistono sull'iPhone, con motivo concreto e durevole. |
| Scatto automatico | `Core/DirectCompose.swift` `AutoShooter` | Macchina a stati: attesa → conto → scatto → blocco finché lasci la posizione. |
| Camera | `Camera/CameraModel+Director.swift` | Collega tutto: fuoco, stabilità, luce, zoom, scatto. |
| Interfaccia | `Screens/LumioDirectViews.swift` | Riquadri sottili, linea tratteggiata, una riga di testo, conto alla rovescia. |

### Cosa vedi
- **Riquadro grande** (champagne, verde quando è giusto): come deve diventare il soggetto sullo schermo (posizione e grandezza).
- **Riquadro piccolo** (bianco): dove si trova ora il soggetto. **Linea tratteggiata** tra i due: il percorso. Quando coincidono, resta solo il riquadro verde.
- **Elementi secondari**: riquadri bianchissimi appena visibili. Il principale è quello con la guida.
- **Una riga** in alto: la mossa (Destra, Sinistra, Avvicinati, Allontanati, Inclina su/giù, Alza, Abbassa, Ruota a sinistra/destra) oppure "Puoi scattare" con l'obiettivo in uso. Tratteggiato = soggetto non sicuro ("Buona" invece di "Puoi scattare").
- **Tre interruttori** sotto il mirino: Direct, scatto automatico, consigli del Coach.

### Scatto automatico (spento di serie, lo accendi tu)
Scatta solo se, per almeno 1 secondo di fila: inquadratura "perfetta", soggetto riconosciuto con sicurezza (viso, persona, animale, oppure scena chiara), telefono fermo (rotazione < 0,15 rad/s), fuoco non in movimento, luce sufficiente. Poi conto da 3 con numero grande. **Si annulla** toccando il numero, premendo l'otturatore (scatto a mano), muovendo il telefono (pausa oltre 0,5 s), spegnendo Direct o lo scatto automatico. Dopo uno scatto o un annullo non riparte finché non lasci la posizione. Se non è sicuro, non scatta.

### Obiettivo automatico
Cambia solo se l'obiettivo attuale richiederebbe un ritaglio oltre 2× o sotto 0,8×, il motivo dura 1,2 s, dopo un cambio aspetta 4 s. Non usa l'ultra-grandangolo per ritratti e animali, né ultra/tele con poca luce, né il tele con soggetto vicino. **Non interviene** se stai usando ghiere manuali (EV, ISO, tempo, fuoco, WB), il selettore ƒ, la macro, o se hai cambiato zoom da meno di 10 s. Mai durante il conto dello scatto automatico.

### Limiti dichiarati (nessuna capacità simulata)
- **Alberi, montagne, cielo, edifici**: Vision li riconosce solo come *tipo di scena* (etichetta), non come riquadri. I riquadri vengono da volti, persone, animali e zone salienti. Una montagna o un albero compaiono come riquadro solo se Vision li ritiene "salienti".
- **Primo piano / sfondo**: senza mappa di profondità è una **stima per posizione** (elemento grande e più basso del soggetto = primo piano). Serve solo a evitare composizioni in cui copre il soggetto.
- **Distanza**: mai misurata in metri. La stima si basa sulla grandezza nel mirino e, per il tele, sulla posizione del fuoco (soglia 0,35 non calibrata).
- Gli elementi secondari si aggiornano a ogni rilevazione (0,6 s), il soggetto principale invece è seguito di continuo.
- "Spostati" e "Inclina" non si distinguono dall'immagine: per le persone Alza/Abbassa, altrimenti Inclina. La direzione di "Ruota" è dedotta dal segno della livella (da verificare sul telefono).
- Il tracciamento può perdere il soggetto se si muove molto: torna a "Cerco il soggetto" e riparte dalla rilevazione.
- Con Direct acceso la freccia verso i terzi e i consigli di composizione del Coach non compaiono (li sostituisce Direct); spento, tornano.
- Fusioni (HDR, focus stacking, notte): si salva solo la foto unita; gli originali solo se l'unione fallisce. Invariato.

### Verifiche
- **Eseguite**: test automatici su Linux (vedi risultato nell'ultima riga di questa sezione), controllo di sintassi di tutti i file Swift, revisione manuale del codice iOS.
- **Non eseguite**: compilazione iOS completa con Xcode (il runner Mac di GitHub non parte) e prove sul telefono. Punti a rischio di compilazione: `Coach.swift` (Vision: `VNTrackObjectRequest`, `VNSequenceRequestHandler`, `VNRecognizeAnimalsRequest`, `VNGenerateObjectnessBasedSaliencyImageRequest`), `CameraModel+Director.swift`, `LumioDirectViews.swift` (simboli SF `camera.shutter.button`, `rotate.left`, `arrow.up.to.line`).
- **Prestazioni** (non misurate sul telefono, da verificare): il lavoro Vision pesante gira ogni 0,6 s sulla coda dei fotogrammi, mai sul thread dell'interfaccia; il tracciamento ogni 0,12 s; con il telefono caldo gli intervalli diventano 2 s e 0,35 s e gli oggetti extra si fermano. Il resto è aritmetica su pochi riquadri.
- **Da provare sull'iPhone**: fluidità del mirino, calore dopo 5-10 minuti, riquadro che segue il soggetto, conto e scatto automatico (anche l'annullo), frasi di guida (specie "Ruota"), che l'obiettivo non oscilli, che le ghiere manuali e il selettore ƒ restino liberi.

**Risultato test (22 dicembre 2026): `swift test` su Linux, 79 test, 0 errori** (62 precedenti + 17 nuovi: scelta del soggetto, composizione, riquadri, scatto automatico). Compilazione iOS: non eseguita.
