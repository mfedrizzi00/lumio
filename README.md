# LUMIO

App fotografica personale per iPhone, in SwiftUI e AVFoundation. Si installa con SideStore.

## Struttura

| Cartella | Contenuto |
| --- | --- |
| `Sources/App` | avvio e navigazione |
| `Sources/Core` | logica pura, senza iPhone: è quella coperta dai test |
| `Sources/Camera` | sessione, comandi, scatto, video, profili, scatti multipli, livella |
| `Sources/Screens` | schermata Home e Camera Pro |
| `Sources/Assist` | LUMIO Assist: ingresso, schermata con le due modalità, scheda della foto (Fase 14) |
| `Sources/Coach` | lettura della scena, consigli, lezioni, voto: usati solo da LUMIO Assist |
| `Sources/Fusion` | Focus Fusion: interfaccia e file; fusione rapida della fotocamera |
| `Native` | calcoli in C: fusione, pennello, cielo, filtro audio, stabilizzazione |
| `Resources` | foto fissa della Home |
| `Sources/Video` | Video Studio: montaggio, motore, esportazione (Fase 12) |
| `Sources/Studio` | Photo Studio Pro: motore, preset, esportazione, cornice |
| `Sources/Library` | libreria: foto, album, ricerca, mappa (Fase 9) |
| `Sources/Storage` | copia di sicurezza degli scatti, lettura degli originali da Foto |
| `Sources/Design` | colori, marchio, vetro |
| `Tests` | test della logica pura |

## Build e test

- IPA: Codemagic (`codemagic.yaml`) o GitHub Actions (`.github/workflows/build.yml`), senza firma.
- Test: `swift test` (su Mac; li esegue anche la build).

## Come si salvano gli scatti

Ogni foto e video viene prima scritto in `Documenti/da-salvare`, poi passato a Foto.
Il file si cancella solo quando Foto conferma. Gli scatti rimasti vengono ritentati
all'apertura della fotocamera e della Libreria, e si vedono anche nell'app File, in LUMIO.
Se manca il permesso di Foto, LUMIO lo dice e apre le Impostazioni.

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

## LUMIO DIRECT – ANALYZE & SHOOT (ramo `fase-5-direct-3`, parte da `fase-5-direct`) – superata, vedi l'ultima sezione

Cambio di logica rispetto alla versione precedente, che analizzava di continuo e cambiava idea. Ora: **una analisi, una decisione, una guida che non cambia, scatto solo quando premi tu.** Vive solo dentro "AI Coach", solo in foto. La fotocamera principale non ha nulla.

### Cosa è cambiato (analisi del codice precedente)
| Prima | Ora |
|---|---|
| `DirectorTracker` ricalcolava finestra e composizione a ogni lettura (smussata, ma sempre mobile) | `DirectSession` (`Core/DirectSession.swift`): decide **una volta** e congela il piano |
| `LensGovernor` valutava l'obiettivo di continuo | `LensPlanner.choose` decide l'obiettivo **una volta**, nell'analisi; si seleziona al READY |
| La rilevazione completa si rifaceva ogni 2 s e poteva cambiare soggetto | Dopo l'analisi il Coach segue **solo** il soggetto scelto (`Coach.lockTracking`) e smette di cercare corpi, animali, oggetti (meno calore) |
| Scatto automatico con conto alla rovescia | **Rimosso.** Non scatta mai senza la tua pressione |
| Pannello con testi e tassello obiettivo | Due riquadri, una riga di testo, tre piccoli interruttori |

Non toccati: Fotocamera Pro, Video Pro, selettore ƒ variabile, Cornice, modalità manuale.

### Le quattro fasi
1. **ANALYZE** (3 s dalla prima lettura): il Coach legge volti, persone, animali, oggetti e scena. La sessione sceglie il soggetto (viso se compare nel 40% delle letture, altrimenti il tipo più frequente, posizione mediana), tiene gli elementi secondari presenti nel 40% delle letture, sceglie il tipo di foto, prova più composizioni (`Composer`) e decide la **posizione e grandezza volute** del soggetto sullo schermo e l'**obiettivo**. Durante l'analisi si vedono solo riquadri tenui e una barretta di avanzamento: nessuna mossa.
   - Se non c'è un buon risultato lo dice e ti lascia ripetere: "Non vedo un soggetto chiaro", "La scena si muove troppo: tieni fermo", "Non riconosco un soggetto o una scena chiari", "Non trovo una composizione migliore di questa". Tasto "Ripeti l'analisi".
2. **GUIDE**: il riquadro grande (champagne) è fisso, il riquadro piccolo bianco è il soggetto ora, la linea tratteggiata li collega. Una riga dice la mossa (Destra, Sinistra, Avvicinati, Allontanati, Inclina su/giù, Alza, Abbassa, Ruota a sinistra/destra); cambia solo se resta uguale 0,7 s. Piano, composizione e obiettivo **non cambiano** finché non ripeti l'analisi. Se la scena cambia radicalmente (soggetto perso per più di 1,5 s, o ti sei girato di oltre 40°) lo dice e chiede una nuova analisi.
   - La guida tiene già conto dell'obiettivo scelto: il soggetto è mostrato come lo vedrebbe quell'obiettivo (ingrandimento attorno al centro), così non devi "avvicinarti" per qualcosa che il tele risolve.
3. **READY**: riquadro verde. L'obiettivo deciso si seleziona una volta sola (la composizione non si perde: dopo il cambio il tracciamento riparte dalla posizione attesa). Si controllano fuoco e stabilità: "Metto a fuoco…", "Tieni fermo", "Seleziono l'obiettivo…", poi "Pronto a scattare" con l'obiettivo in uso.
4. **CAPTURE**: scatta solo quando premi. Alla pressione ricontrolla composizione, obiettivo, fuoco e stabilità (aspetta fino a 1,6 s che si assestino). Se tutto è a posto scatta; altrimenti **avvisa prima** ("Non sei ancora in posizione: Spostati a destra", "Il telefono non è abbastanza fermo", "Messa a fuoco in corso", "Obiettivo non ancora selezionato") con due scelte: "Scatta comunque" o "Continua".

### Manuale sempre disponibile
- L'interruttore a mirino spegne Direct: lo scatto è subito quello normale (anche con Direct acceso, durante l'analisi o dopo "perso/cambiata" lo scatto è normale).
- Se usi ghiere manuali (EV, ISO, tempo, fuoco, WB), il selettore ƒ o la macro, o hai cambiato zoom da meno di 10 s, Direct **non cambia obiettivo** (resta quello attuale). Se scegli tu un altro obiettivo durante la guida, la tua scelta diventa il piano.

### Limiti dichiarati (nessuna capacità simulata)
- Alberi, montagne, cielo, edifici: Vision li dà solo come *tipo di scena*, non come riquadri. I riquadri vengono da volti, persone, animali e zone salienti.
- Primo piano / sfondo: stima per posizione, non profondità. Distanza: mai misurata in metri (per il tele si usa la posizione del fuoco, soglia 0,35 non calibrata).
- Il tracciamento (`VNTrackObjectRequest`) può perdere il soggetto se si muove molto: dopo 1,5 s Direct lo dice e chiede una nuova analisi.
- "Spostati" e "Inclina" non si distinguono dall'immagine: per le persone Alza/Abbassa, altrimenti Inclina. Il verso di "Ruota" è dedotto dal segno della livella (da verificare).
- Dopo il cambio di obiettivo l'immagine si assesta: per 0,9 s la guida non giudica. Il tracciamento riparte da dove il soggetto dovrebbe essere: con il tele, un soggetto piccolo può risultare difficile da riagganciare (da provare).
- Con Direct acceso la freccia verso i terzi e i consigli di composizione del Coach non compaiono (li sostituisce Direct).

### Verifiche
- **Eseguite**: test automatici su Linux (risultato in fondo), controllo di sintassi di tutti i file Swift, revisione manuale del codice iOS.
- **Non eseguite**: compilazione iOS con Xcode (il runner Mac di GitHub non parte) e prove su iPhone. Punti a rischio di compilazione: `Coach.swift` (Vision: `VNTrackObjectRequest`, `VNSequenceRequestHandler`, `VNRecognizeAnimalsRequest`, `VNGenerateObjectnessBasedSaliencyImageRequest`), `CameraModel+Director.swift`, `LumioDirectViews.swift` (simboli SF `rotate.left`, `arrow.up.to.line`, `plus.magnifyingglass`).
- **Prestazioni** (da misurare sul telefono): rilevazione pesante ogni 0,6 s solo nei 3 s di analisi; dopo, solo tracciamento (circa 8 al secondo, 3 a telefono caldo) e aritmetica su un riquadro.
- **Da provare sull'iPhone**: analisi che non cambia idea; riquadro verde che non sfarfalla; cambio di obiettivo al READY senza perdere il soggetto; avviso prima dello scatto e "Scatta comunque"; "Ripeti l'analisi" dopo scena cambiata; che ghiere e selettore ƒ restino liberi; fluidità e calore dopo 5-10 minuti.

**Risultato test (22 dicembre 2026): `swift test` su Linux, 77 test, 0 errori** (sessione Analyze/Guide/Ready, obiettivo, composizione). Compilazione iOS: non eseguita.

## LUMIO DIRECT – Fase 6 (ramo `fase-6-direct-pearl`, da `fase-5-direct-3`) – superata, vedi l'ultima sezione

**Riferimento.** Il flusso delle guide allo scatto già note: si punta il telefono e si tocca il pulsante, il coach individua il soggetto migliore, indica dove puntare e in che direzione muoversi, poi blocca l'inquadratura e sceglie lo zoom. Questa è un'implementazione nostra.

### Perché la versione precedente era incerta (analisi del codice)
1. **L'analisi partiva da sola** appena si entrava in AI Coach, mentre l'utente muoveva ancora il telefono: leggeva una scena in movimento e poteva bocciarla o sceglierla a caso.
2. **Il soggetto era il «primo per priorità»** (viso > corpo > oggetto, poi il più grande) letto lettura per lettura; la scelta finale era il tipo più frequente, senza confrontare i candidati.
3. **Il riquadro da seguire non era quello scelto:** dopo la decisione si agganciava l'ultimo soggetto della lettura, non quello deciso.
4. Nessun modo di rifare l'analisi se non un tasto piccolo dentro un messaggio.

### Cosa cambia
| Prima | Ora |
|---|---|
| analisi automatica | **pulsante centrale di analisi**: niente parte finché non lo tocchi (nessun calore, nessun consiglio) |
| primo/priorità per tipo | **classifica per interesse** (`SubjectRanker`): presenza stabile (≥60% delle letture), tipo, grandezza, centralità, fiducia. Un oggetto che compare a tratti o un riquadro piccolo al bordo non vince |
| si seguiva l'ultima lettura | si segue **proprio il soggetto scelto** (`plan.subject`) |
| «Ripeti» dentro un messaggio | lo stesso pulsante: analizza → annulla durante l'analisi → riavvia durante la guida |
| «Seleziono l'obiettivo…» | **«Bloccato…»** → «Metto a fuoco…» → «Pronto a scattare» |

Flusso: **tocchi** → analisi ~3 s (anello di avanzamento, nessun suggerimento) → **guida** (riquadro grande fisso = dove deve stare il soggetto, riquadro piccolo = dov'è, linea tratteggiata, una sola mossa) → **blocco** (riquadro verde, composizione ferma, obiettivo scelto una volta, fuoco e stabilità) → **scatti tu**; dopo la pressione ricontrollo composizione, obiettivo, fuoco e stabilità e, se qualcosa non va, avviso con «Scatta comunque» / «Continua». Lo scatto manuale resta sempre: con Direct spento, in analisi o dopo «scena cambiata» il pulsante scatta come sempre.

Interfaccia: sotto il mirino solo tre tasti (Direct on/off · pulsante di analisi · consigli). Nessuna scheda; i consigli del Coach si aprono solo se li chiedi.

### Architettura (invariata nel resto dell'app)
`Coach` (Vision) → `DirectorSample` → `DirectSession` (Core, logica pura) → `DirectView` → overlay SwiftUI. Nuovo: `SubjectRanker` in `Sources/Core/DirectCompose.swift`. Pro (ISO, tempo, WB, EV, ƒ), RAW/ProRAW, Video Pro, tutti gli obiettivi: non toccati. Con controlli manuali, ƒ o macro attivi, o zoom cambiato da meno di 10 s, Direct **non cambia obiettivo**.

### Possibile / non possibile
- **Possibile (fatto):** viso, corpo, animali e oggetti salienti con riquadri; tipo di scena; tracciamento del soggetto scelto; scelta tra 0,5×/1×/tele; blocco; ricontrollo prima dello scatto.
- **Non fatto:** alberi, montagne, edifici come riquadri (solo come tipo di scena); distanza reale (non misurata: «vicino» è una stima dal fuoco); un modello estetico addestrato che dica *quale* soggetto è «bello» (la classifica è una regola, non un giudizio appreso); sapere cosa farà un soggetto in movimento. Per questi servirebbe un modello dedicato (Core ML) o il sensore LiDAR.

### Apertura variabile (ƒ) – verifica
Il codice della ƒ variabile è **presente e invariato** rispetto alla fase 4 verificata: ghiera «ƒ variabile» sotto il mirino e chip in Strumenti. Compare **solo** se l'app è compilata con Xcode 27 (`#if compiler(>=6.4)`) **e** l'obiettivo ha il diaframma variabile (iOS 27). Altrimenti spariva in silenzio: ora in Strumenti compare la scritta con il motivo. `codemagic.yaml` usa `xcode: latest`: se la build non è con Xcode 27, la ƒ non si vede. Non verificato su iPhone.

### Verifiche
- `swift test` su Linux (GitHub Actions, job `test`): **82 test, 0 fallimenti**. Nuovi: soggetto più interessante (non il primo), candidato instabile ignorato, soggetto scelto passato al tracciamento, classifica, nulla parte prima del tocco.
- Controllo di sintassi Swift (tree-sitter) passato.
- **Compilazione iOS/Xcode: NON eseguita** (il runner Mac di GitHub non parte). **Prova su iPhone: NON eseguita.**
- Da verificare su iPhone: che l'analisi parta solo dal tocco; che il soggetto scelto sia quello giusto in scene con più elementi; che il riquadro verde non sfarfalli; il cambio obiettivo al blocco (il tracciamento può perdere soggetti piccoli dopo il tele); «Scatta comunque»; ghiere e ƒ liberi; calore dopo qualche minuto. Punti a rischio di compilazione: `Coach.swift` (Vision), `CameraModel+Director.swift`, `LumioDirectViews.swift`.

## LUMIO DIRECT – Correzione del riconoscimento (ramo `direct-recognition-fix`, da `fase-6-direct-pearl`)

Sostituisce la logica descritta nelle due sezioni precedenti. Pulsante di analisi, scatto solo su pressione e colori nero/champagne/arancione restano uguali.

### Perché diceva «Non riconosco un soggetto o una scena chiari»
1. **Causa principale.** Un oggetto era accettato solo se la *scena* aveva un nome in un elenco fisso (cibo, animali, piante, edifici, paesaggio, tramonto). Una scrivania non c'è: veniva sempre rifiutata, con qualunque confidenza. Un test dava per giusto questo comportamento.
2. Il riquadro grande della zona di attenzione cancellava come doppioni gli oggetti al suo interno, prima del confronto.
3. Circa 5 rilevazioni vere erano copiate su una ventina di letture: la «presenza» era in parte finta.
4. I tracciatori di Vision (massimo 16 per gestore) non venivano liberati e l'errore era ignorato.
5. Con il telefono in orizzontale Vision riceveva un'immagine coricata.
6. Al buio, senza viso, corpo o animale, la scena diventava «Notte» e veniva sempre rifiutata.
7. Il rilevatore di persone cercava solo la metà superiore del corpo, ma la composizione lo trattava come figura intera.

### Come funziona ora
| Fase | Cosa fa | File |
|---|---|---|
| Analisi, circa 2,5 s | immagine ridotta e raddrizzata; visi, corpi, animali, oggetti staccati dallo sfondo, zone di attenzione, più la nostra lettura della scena | `SceneVision.swift`, `SceneReader.swift` |
| Scelta | confronto per stabilità, tipo, grandezza, posizione, contrasto, luce, accordo tra rilevatori, composizione possibile, zoom necessario | `DirectCompose.swift` |
| Blocco | un solo piano: soggetto, posizione, obiettivo e zoom | `DirectSession.swift` |
| Tracciamento | segue solo il soggetto; una volta al secondo controlla che i colori siano ancora i suoi; se lo perde lo cerca per 3 s | `Coach.swift` |
| Pronto | applica obiettivo e zoom una volta, ritrova il soggetto, mette a fuoco | `CameraModel+Director.swift` |

- **A. Soggetto:** qualunque oggetto staccato dallo sfondo, anche senza nome. Il nome («Monitor», «Bottiglia»…) compare solo se Vision è sicuro e non decide mai nulla.
- **B. Scena senza oggetti:** composizione sulla zona che spicca di più; se c'è solo l'orizzonte, va su un terzo.
- **C. Scena difficile:** dice perché (troppo buio, troppa luce, superficie uniforme, immagine mossa, nessun elemento che spicca) e cosa fare. Si può sempre riprovare.

Il riquadro bianco sta sull'oggetto vero, quello champagne è l'arrivo. Gli angoli chiari mostrano la parte che resterà dopo lo zoom. Lo zoom arriva al massimo a 2× di ritaglio sull'obiettivo scelto. Con comandi manuali, ƒ o macro attivi DIRECT non tocca obiettivo, zoom o fuoco. Se il cambio non riesce, tiene l'obiettivo attuale.

### Verifiche
| Tipo | Stato |
|---|---|
| `swift test` su Linux | **97 test, 0 fallimenti** (41 su DIRECT e immagini) |
| Immagini di esempio (14, foto e disegni) | lette dal pixel alla composizione **senza Vision**: 9 scene utili trovano un soggetto, 4 vuote danno il consiglio giusto, 1 orizzonte |
| Rilevatori di Apple | **non provati**: servono dispositivi Apple. `VisionMacImageTests` parte alla fine della build Codemagic, solo informativo: cercare le righe `VISION` nel log |
| Controllo di sintassi | passato |
| Compilazione iOS completa | **non eseguita** |
| Prova su iPhone | **non eseguita** |

### Limiti
- La scrivania nei test è un disegno, non la foto segnalata.
- La nostra lettura della scena vede contrasto e colore, non oggetti: su una foto affollata può scegliere una parte dell'oggetto. Un soggetto dello stesso colore dello sfondo può sfuggire.
- Se la luce cambia di molto mentre il soggetto è perso, non viene ritrovato (somiglianza misurata 0,50, minimo 0,55): chiede una nuova analisi.
- Le soglie sono tarate sulle immagini di esempio, non sull'iPhone. La distanza resta una stima dal fuoco.
- Core ML: un modello come YOLO saprebbe dire «monitor» e «bottiglia» con il riquadro, ma aggiunge peso, licenze da verificare e calore. Non serve per scegliere il soggetto; si può valutare dopo la prova.

### Da provare su iPhone
Scrivania con più oggetti; oggetto singolo; persona; animale; paesaggio; poca luce; parete vuota (deve dare un consiglio); coprire il soggetto un secondo e scoprirlo; telefono in orizzontale nei due versi (frecce giuste); cambio di obiettivo al «Bloccato…»; ghiere, ƒ, RAW e Video; calore dopo qualche minuto.

## Fase 7 – Photo Studio Pro (ramo `fase-7-photo-studio-pro`, da `direct-recognition-fix`)

### Com'era
Un solo file con 10 cursori, 4 preset nel codice e nessun salvataggio: chiudendo si perdeva tutto. Il RAW era aperto come una foto qualunque, la copia senza cornice non riportava i dati di scatto e la Galleria non sapeva ritrovare l'originale. `Editor.swift` è stato sostituito; la Cornice è riusata senza cambi.

### Com'è fatto
| Parte | File |
|---|---|
| Ricetta (solo numeri), curve, HSL, annulla/ripeti | `Core/Recipe.swift` |
| Matematica di luce e colore, tabella 3D per la GPU | `Core/ColorMath.swift` |
| Ritaglio, raddrizzamento, prospettiva, dimensioni e metadati di uscita | `Core/StudioGeometry.swift` |
| Preset: regole, file `.lumiopreset`, archivio, raccolte | `Core/Presets.swift` |
| Progetti: originale intatto + ricetta | `Core/StudioProjects.swift` |
| Sviluppo con Core Image e motore RAW di Apple | `Studio/DevelopEngine.swift` |
| Interfaccia | `Studio/EditorView.swift`, `ColorPanels.swift`, `PresetPanel.swift`, `ExportSheet.swift` |

**Strumenti.** Luce: esposizione (EV reali), contrasto, alte luci, ombre, bianchi, neri. Colore: temperatura, tinta, vividezza, saturazione, HSL su 8 colori, curve RGB e per canale. Effetti: vignettatura e ampiezza, grana e dimensione, sfumatura (neri sollevati, effetto pellicola). Dettaglio: nitidezza e raggio, texture, chiarezza, riduzione rumore. Geometria: ritaglio, rotazione, riflesso, raddrizzamento, prospettiva. Un cursore alla volta, con valore, passi − e +, Azzera.

**Non distruttivo.** L'originale è copiato byte per byte nella cartella `studio` e reso di sola lettura. La ricetta si salva da sola 0,8 s dopo l'ultima modifica e quando l'app va in secondo piano. Ogni anteprima ed esportazione riparte dall'originale: nessuna perdita accumulata. La stessa foto riapre lo stesso progetto. Gli originali occupano spazio: si vede in fondo all'elenco, si elimina tenendo premuto.

**Preset.** Nome, descrizione, copertina, raccolta, modifica, aggiornamento, duplicazione, intensità 0–100%. Non contengono ritaglio, raddrizzamento e cornice. «Si adatta alla luce della foto» confronta la luminosità mediana delle due foto e corregge l'esposizione di metà della differenza, al massimo 1 EV. Temperatura e tinta sono relative allo scatto, quindi valgono per RAW e JPEG.

**File `.lumiopreset`.** JSON con `format`, `version`, `minimumReader`, `presets`. In importazione: tipo, dimensione, versione, numeri fuori limite corretti, regolazioni sconosciute saltate e segnalate, copertine non valide tolte. Un formato futuro si legge solo se dichiara di essere compatibile. Mai sovrascritto un preset esistente.

**RAW e ProRAW.** `CIRAWFilter` sviluppa i dati del sensore; il JPEG incorporato non è mai usato. Se iOS non sa leggere il file, lo Studio lo dice.

| Regolazione | Nel RAW |
|---|---|
| Esposizione, temperatura, tinta | sui dati del sensore |
| Tutte le altre | dopo lo sviluppo, sull'immagine RGB |

Conseguenza: per recuperare luci bruciate in un RAW si abbassa l'**esposizione**; «Alte luci» scurisce i toni chiari già sviluppati.

**Esportazione.** JPEG, HEIF (10 bit, 8 se il telefono non riesce), TIFF 16 bit; qualità, lato lungo, Display P3 o sRGB, dati di scatto, posizione GPS spenta di serie. Mai ingrandita. Con la cornice l'immagine passa a 8 bit sRGB.

**Galleria.** «Sviluppa in Studio» apre l'originale da Foto. Vale per gli scatti fatti da questa versione in poi: prima il collegamento non veniva salvato.

### Verifiche
| Tipo | Stato |
|---|---|
| `swift test` su Linux | **132 test, 0 fallimenti** (35 nuovi) |
| Colore su foto vere, con la stessa formula della GPU | passato, e controllato a occhio su 3 foto e 20 regolazioni |
| Tabella 3D contro formula | con una ricetta pesante, errore medio sotto 1 su 255 in esportazione |
| Core Image, RAW, formati, metadati, 44 MP | **scritti, non eseguiti**: `StudioMacImageTests` parte alla fine della build Codemagic, solo informativo. Righe `MOTORE` nel log |
| `prova.dng` | file valido per LibRaw; con il motore Apple da provare |
| Controllo di sintassi | passato |
| Compilazione iOS completa | **non eseguita** |
| Prova su iPhone | **non eseguita** |

### Limiti
- Alte luci e ombre agiscono sui toni di tutta la foto, non zona per zona come in Lightroom. Per ridare corpo si usa Chiarezza.
- L'anteprima è di 2000 pixel: ingrandendo molto non si vede ogni pixel dell'originale.
- Le foto HDR si sviluppano in gamma standard: la mappa HDR non passa nella copia.
- Niente maschere, pennelli o rimozione oggetti.

### Da provare su iPhone
Ogni cursore; HSL e curve; ritaglio con ogni proporzione e telefono verticale/orizzontale; HEIF, JPEG, RAW e ProRAW da Foto e da File; chiudere l'app a metà e riaprire; creare, modificare, duplicare, eliminare un preset; mandarne uno a un altro telefono e riaprirlo; esportare nei tre formati e controllare dati e colori in Foto; ProRAW a 48 MP (tempo, memoria, calore); Cornice; poi Fotocamera, DIRECT, Video e Galleria come prima.

## Fase 7 – aggiornamento metadati (ramo `fase-7-metadata-update`, da `fase-7-photo-studio-pro`)

**Pannello ⓘ** accanto alle informazioni della foto: formato (distingue ProRAW, RAW Bayer, HEIC, JPEG, TIFF), risoluzione, dimensione, profilo colore, dispositivo, obiettivo, focale, ISO, tempo, ƒ, data, posizione, IPTC e tutti gli altri EXIF. In champagne la legenda dei dati letti dall'originale; ciò che nel file non c'è è scritto «Non disponibile». Nessun valore è stimato.

**Conservazione.** All'importazione l'originale è copiato byte per byte, quindi con tutti i suoi dati. La ricetta non li tocca. Ogni copia esportata viene **riletta**: se manca un dato si prova ad aggiungerlo senza ricomprimere, e se manca ancora lo Studio dice quale.

**Posizione.** Scelta esplicita: «Rimuovi posizione» (di serie) o «Includi posizione». Rimuovere toglie le coordinate e i nomi dei luoghi scritti nell'IPTC. Se dopo la scrittura la posizione fosse ancora nel file, la copia viene eliminata e l'esportazione segnala l'errore.

**Correzione.** Le foto unite dalla fotocamera (HDR, focus, notte) uscivano senza dati di scatto: ora tengono quelli dello scatto di riferimento.

| Dato | JPEG | HEIF | TIFF |
|---|---|---|---|
| EXIF, fotocamera, obiettivo, data | previsto | previsto | previsto |
| GPS | previsto | previsto | previsto |
| IPTC | previsto | previsto, da confermare | previsto |
| Note riservate Apple, dati DNG | no | no | no |

«Previsto» = scritto e controllato dal codice, ma **non ancora provato con il motore Apple**: lo dicono le righe `MOTORE` del log Codemagic.

**Limiti**
- La fotocamera di LUMIO **non registra la posizione**: servirebbe il permesso alla localizzazione. Il GPS si conserva solo se il file lo contiene.
- Se nel selettore di Foto si disattiva «Posizione», iOS la toglie prima che LUMIO legga il file.
- Una posizione aggiunta o cambiata a mano nell'app Foto sta nella libreria, non nel file: non si vede.
- RAW e ProRAW: matrici colore, profili DNG e note Apple restano solo nell'originale. LUMIO non scrive file RAW.
- Il profilo colore di un RAW può risultare «Non disponibile»: è corretto, si assegna allo sviluppo.

| Verifica | Stato |
|---|---|
| `swift test` su Linux | **138 test, 0 fallimenti** (6 nuovi su metadati, GPS, RAW e privacy) |
| Scrittura e rilettura reale in JPEG, HEIF, TIFF | scritta in `StudioMacImageTests`, **non eseguita** |
| Compilazione iOS completa | **non eseguita** |
| Prova su iPhone | **non eseguita** |

Da provare su iPhone: ⓘ su una foto HEIC, una ProRAW e una ricevuta via chat (molti dati mancanti); esportare nei tre formati una foto della fotocamera Apple con posizione, prima togliendola e poi includendola, e controllare in Foto; ⓘ su un HDR scattato con LUMIO.

## Fase 8 – LUMIO Focus Fusion (ramo `fase-8-focus-fusion`, da `fase-7-metadata-update`)

Due strumenti distinti nella Home, alla voce **Fusion**: Focus Stacking (2–20 foto) e HDR (2–9 foto). La fusione rapida dentro la fotocamera non è cambiata.

### Percorso
Scelta dello strumento → foto da Foto o File, RAW compresi → sequenza riconosciuta, con ordine, EV e foto estranee segnalate → **conferma** → allineamento e unione con avanzamento e Annulla → risultato, mappa, cursori, pennello → **Salva** o **Scarta**. Nulla parte prima della conferma. Gli originali si leggono soltanto; le copie di lavoro si cancellano uscendo.

### Architettura
| Parte | File |
|---|---|
| Calcoli: allineamento, nitidezza, esposizione, movimento, piramidi | `Native/lumiofusion.c` (C, più core) |
| Riconoscimento della sequenza | `Core/FusionSequence.swift` |
| Sessione: allinea, decide, unisce, corregge | `Core/FusionEngine.swift` |
| Lettura e scrittura a 16 bit, RAW con `CIRAWFilter` | `Fusion/FusionFiles.swift` |
| Stato e interfaccia | `Fusion/FusionModel.swift`, `FusionView.swift` |

- **Allineamento:** spostamento, rotazione, scala e prospettiva, dal piccolo al grande, su strutture locali che non dipendono da esposizione e contrasto. Ogni foto riceve un voto: sotto 0,55 è esclusa e l'app lo dice (la stessa scena sta sopra 0,75, foto diverse intorno a 0,2).
- **Focus stacking:** per ogni zona si misura quale foto ha più dettaglio fine; le zone lisce seguono quelle sicure vicine. L'unione avviene su piramidi laplaciane a più livelli.
- **HDR:** ogni zona pesa di più dove è esposta bene, con dettaglio e colore. «Ombre» e «Alte luci» cambiano quali scatti si usano, non applicano una curva. Dove uno scatto non corrisponde a ciò che il riferimento fa prevedere, qualcosa si è mosso: lì si usa il contenuto del riferimento.
- **Correzione:** si sceglie uno scatto e si dipinge dove usarlo; «Automatico» cancella. La mappa mostra quale scatto è usato.
- **Memoria:** una foto alla volta a piena risoluzione. Massimo 24 MP, meno se il telefono ha poca memoria libera: in quel caso è scritto.

**API Apple:** Core Image, ImageIO, PhotosUI, Photos. Non usata `VNHomographicImageRegistrationRequest`: non dà un voto di qualità e non è verificabile fuori dai dispositivi Apple. Metal: da valutare dopo aver misurato i tempi sull'iPhone.

### Verifiche
| Tipo | Stato |
|---|---|
| `swift test` su Linux | **154 test, 0 fallimenti** (16 su Focus Fusion) |
| Focus stacking su una foto vera con sfocature, movimenti e rumore simulati | fusione 36,5 dB contro 27,2 dello scatto migliore e 26,5 della media semplice |
| HDR su una foto vera con 6 stop di differenza simulati | pixel bruciati dal 18% a quasi zero; soggetto mosso senza fantasma |
| Allineamento, 7 foto e 105 prove | errore massimo sotto 1 pixel in quasi tutte, da 30–50 iniziali; caso peggiore 2 pixel, su un fiore molto sfocato |
| Memoria e concorrenza del codice C | controllate con AddressSanitizer, UBSan e ThreadSanitizer |
| Lettura e scrittura con Core Image, RAW | scritte in `StudioMacImageTests`, **non eseguite** |
| Compilazione iOS completa | **non eseguita** |
| Sequenze vere scattate con l'iPhone | **non provate** |

### Limiti
- Le sequenze dei test nascono da foto vere ma le sfocature sono simulate. In una macro reale, attorno ai bordi di un oggetto molto vicino davanti a uno sfondo lontano può restare un alone: si corregge con il pennello.
- HDR: con «Ombre» o «Alte luci» al massimo, un cielo liscio può mostrare sfumature innaturali. Se il soggetto si muove dove il riferimento è bruciato o nero, il movimento non si vede: serve il pennello.
- La fusione HDR può dare un contrasto più morbido, soprattutto nelle zone chiare: si ridà corpo nello Studio.
- Il risultato HDR è una foto normale (non HDR per schermi luminosi), pronta per lo Studio.
- Se l'app viene chiusa durante una fusione, si ricomincia: non viene salvata a metà.

### Da provare su iPhone
Macro con 5–10 fuochi, a mano e su appoggio; 3 e 5 esposizioni AEB di un tramonto; una persona che cammina; una foto estranea nella sequenza; ProRAW; annullare a metà; pennello con foto ingrandita; salvataggio nei tre formati con ⓘ nello Studio; tempi, memoria e calore con 10 foto. Poi Fotocamera, DIRECT, Video, Studio e Galleria come prima.

## Fase 8 – Scatto automatico LUMIO (ramo `fase-8-auto-capture`, da `fase-8-focus-fusion`)

Fusion ha due modalità. **Fotografie esistenti** funziona come prima. **Scatto automatico LUMIO** inquadra, scatta la sequenza, la unisce e salva solo la foto finale. Il motore di fusione è lo stesso, l'acquisizione è separata. La fotocamera principale non è stata toccata.

### Come lavora
| Passo | Focus Stacking | HDR |
|---|---|---|
| Prima | telefono fermo, poi esposizione e bianco bloccati; due fotogrammi per vedere se il soggetto si muove | telefono fermo, poi fuoco e bianco bloccati |
| Analisi | l'obiettivo passa per 17 posizioni e si misura dove ogni zona è più nitida: ne escono intervallo e passo | esposizioni di prova sul mirino finché luci e ombre rientrano: ne escono gli scatti (passi di 2 EV al massimo) |
| Scatto | conferma dell'obiettivo, posizione riletta, telefono fermo, foto | tempi diversi, ISO solo se il tempo non basta; più esposizioni in un colpo solo se il formato lo permette |
| Dopo ogni foto | mosso → si rifà una volta; inquadratura, soggetto o luce cambiati → ci si ferma e si dice perché | gli stessi controlli, più il confronto tra le esposizioni registrate e quelle richieste |
| Manuale | da, a, numero di scatti | 3, 5 o 7 scatti a 1, 1,5 o 2 EV |

Se la scena non ne ha bisogno (tutto già a fuoco, o contrasto che sta in uno scatto) l'app lo dice e non scatta.

### Obiettivi limitati
- **Fuoco senza posizioni precise:** si usa l'autofocus su punti diversi e si scatta solo dove il fuoco cambia davvero. L'app lo dichiara. Senza nemmeno questo, il Focus Stacking automatico è disattivato.
- **Senza tempi manuali:** bracketing di iOS a passi fissi, dichiarato. Senza nemmeno questo, HDR automatico disattivato.
- **RAW:** solo se l'obiettivo lo offre; il RAW del sensore non c'è in Macro. Con ProRAW gli scatti HDR sono uno alla volta. Gli scatti sono da 12 MP, per averli tutti uguali.

### Scatti temporanei
Una cartella privata per sequenza (`Core/WorkArea.swift`), dentro lo spazio temporaneo dell'app: mai in Foto, mai in Galleria. Si cancella con Scarta, uscendo, annullando e a ogni errore. Ogni cartella porta la firma dell'avvio che l'ha creata: al riavvio si cancellano solo quelle rimaste da una chiusura improvvisa.

### Dati nella foto finale
Restano data, fotocamera e parametri dello scatto di riferimento. Si aggiungono `CompositeImage` (3 = scatti automatici, 2 = importati), il numero di scatti e l'elenco con tempo, ISO, ƒ e posizione del fuoco. Lo Studio li mostra in ⓘ alla voce «Fusione LUMIO». Vale ora anche per le foto importate.

### File
`Core/CapturePlan.swift` (decisioni), `Core/SequenceRunner.swift` (sequenza e controlli), `Core/WorkArea.swift`, `Fusion/SequenceCamera.swift` (AVFoundation), `Fusion/AutoCaptureModel.swift`, `Fusion/AutoCaptureView.swift`. API: `setFocusModeLocked(lensPosition:)`, `setExposureModeCustom`, `setWhiteBalanceModeLocked`, `AVCapturePhotoBracketSettings`, `AVCaptureVideoDataOutput`, `CMMotionManager`. `isZeroShutterLagEnabled` è spento: altrimenti iOS può consegnare una foto presa prima della richiesta, con il fuoco precedente.

### Verifiche
| Tipo | Stato |
|---|---|
| `swift test` su Linux | **173 test, 0 fallimenti** (19 nuovi) |
| `swift test` sul Mac di Codemagic | 172 su 173: falliva un confronto di percorsi (`/var` e `/private/var`), corretto e **da rieseguire** |
| Sequenza fuoco con fotocamera finta davanti a una foto vera, scena da 0,20 a 0,80 | 14 scatti da 0,21 a 0,79; fusione 34,4 dB contro 26,3 dello scatto migliore |
| Sequenza HDR, stessa prova | −3, −1,5, 0, +2, +4 EV; fuoco e ISO costanti |
| Annullo, mosso, soggetto o luce che cambiano, calore, interruzione, scatto fallito, obiettivo bloccato | si ferma, cancella gli scatti, ridà gli automatismi |
| Chiusura improvvisa | provata creando gli avanzi e simulando il riavvio, non chiudendo l'app su iPhone |
| Il codice di acquisizione non usa Foto né Galleria | controllato da un test sui file sorgente |
| Sintassi di tutti i file | controllata; **non** equivale alla compilazione |
| Compilazione iOS completa | **non eseguita** |
| Fuoco, tempi, movimento su iPhone | **non provati**: i test della logica non dimostrano che la fotocamera sia precisa |

### Da provare su iPhone
1. Fiore o oggetto vicino, telefono appoggiato, Macro e 1×: numero di scatti, nitidezza, tempo totale. Poi a mano.
2. Manuale: muovendo «Da» e «A» il mirino deve cambiare fuoco.
3. HDR su finestra o tramonto, HEIF e RAW. In ⓘ gli scatti devono avere tempi diversi.
4. Muovere il telefono a metà; annullare; ricevere una chiamata; bloccare lo schermo.
5. Dopo Salva: in Foto **una sola** foto. Dopo Scarta: nessuna.
6. Chiudere l'app a metà sequenza e riaprirla: Foto e Galleria invariate.
7. Fotografie esistenti, Fotocamera, DIRECT, Video, Studio e Galleria come prima.

Le soglie di movimento e di nitidezza sono state tarate senza iPhone: è probabile che vadano ritoccate dopo le prime prove.

## Fase 9 – Library Pro (ramo `fase-9-library-pro`, da `fase-8-auto-capture`)

La Galleria diventa **Libreria**: Foto, Album, Mappa. Tutto sul telefono, nessun cloud.

### Com'era e perché si è cambiato
| Prima | Problema | Adesso |
|---|---|---|
| `index.json` con una riga di testo per foto | niente ricerca per ISO, data, obiettivo | ogni voce ha i dati letti dal file |
| ogni modifica riscriveva tutto l'elenco | lento con migliaia di foto | un diario: una stella è una riga in più |
| esportazioni e fusioni salvate fuori dalla Galleria | non si ritrovavano | sono voci distinte, con origine |
| cronologia persa chiudendo lo Studio | non si tornava indietro | fino a 40 punti per foto |
| coordinate mai scritte | mappa vuota per gli scatti di LUMIO | facoltative, spente di serie |

La vecchia Galleria viene letta alla prima apertura e lasciata dov'è.

### Architettura
| Parte | File |
|---|---|
| Voce, lettura dei metadati, GPS, date | `Core/LibraryRecord.swift` |
| Archivio: istantanea, diario, copia precedente, album | `Core/LibraryStore.swift` |
| Ricerca, ordinamento, mesi, gruppi della mappa | `Core/LibraryQuery.swift` |
| Cronologia delle modifiche | `Core/StudioProjects.swift` (`RecipeVersion`) |
| Miniature, copie ridotte, nuove voci | `Library/ShotStore.swift` |
| Foto: importazione, dati, eliminazione, esportazione | `Library/PhotosLink.swift`, `Storage/PhotoOriginals.swift` |
| Interfaccia | `Library/LibraryView.swift`, `PhotoViewer.swift`, `AlbumsView.swift`, `LibrarySearchSheet.swift`, `LibraryMapView.swift` |
| Posizione | `Storage/Locator.swift` |

### Regole
- **Originali:** stanno in Foto e si leggono soltanto. Una foto modificata resta **una voce**, con la sua ricetta. Focus Stacking, HDR, unioni ed esportazioni sono voci separate.
- **Importare da Foto** non copia nulla: si tiene il riferimento. Da File la foto entra in Foto, una volta sola.
- **Dati mancanti:** non si stimano. Se una ricerca chiede un dato che la foto non ha, la foto è esclusa e viene contata.
- **Eliminare:** «Togli dalla Libreria» lascia l'originale in Foto; «Elimina anche da Foto» lo sposta in Eliminati di recente, con la conferma di iOS. Uno scatto non ancora arrivato in Foto non si può eliminare: è l'unica copia.
- **Chiusura improvvisa:** la riga a metà si scarta e il resto resta. Se l'archivio si rovina si riparte dalla copia precedente più il diario.

### Privacy della mappa
- Le coordinate si leggono e si raggruppano sul telefono. LUMIO non le invia.
- Il disegno della mappa arriva da Apple, che riceve la **zona guardata**. Cercando una località riceve il **testo scritto**. L'app lo dice prima di aprire la mappa.
- I nomi dei luoghi non si ricavano da soli, perché servirebbe inviare le coordinate: li dà l'utente, o sono già scritti nella foto (IPTC).
- Condividendo un originale con la posizione, l'app avvisa.

### Verifiche
**Aggiornamento 23 dicembre 2026:** compilata su Codemagic e provata dall'utente, che riferisce «andava tutto». Le righe qui sotto sono lo stato alla consegna.

| Tipo | Stato |
|---|---|
| `swift test` su Linux | **197 test, 0 fallimenti** (24 nuovi) |
| Archivio con 20.000 foto finte, su Linux in debug | apertura 0,4 s · prima ricerca 0,5 s · successive 0,05 s · una stella sotto 1 ms · mappa 0,04 s |
| Diario interrotto, archivio rovinato, compattazione a metà | recuperati |
| Dati, GPS, RAW e ProRAW, video, album, eliminazione, cronologia | provati nella logica, con metadati costruiti |
| Sintassi di tutti i file | controllata; **non** equivale alla compilazione |
| Prima compilazione su Codemagic (22 dic) | fallita: `CameraScreen` apriva lo Studio con il comando di prima. Corretto, **da rieseguire** |
| Foto, mappa, posizione, scorrimento, video su iPhone | **non provati** |

### Limiti
- Vecchi scatti di LUMIO: i dati completi arrivano dando accesso a Foto. Quelli mai collegati a Foto restano con la riga di testo.
- Foto solo in iCloud: la Libreria non le scarica per leggere i dati. Data, misure e posizione ci sono lo stesso; ISO e obiettivo arrivano quando l'originale è sul telefono.
- La dimensione del file arriva da un'informazione di Foto che iOS può non dare: in quel caso manca.
- Le foto ritoccate nell'app Foto di Apple si vedono nella versione originale.
- Con accesso «limitato» si vedono solo le foto autorizzate.

### Da provare su iPhone
1. Aprire la Libreria: le foto di prima devono esserci tutte.
2. Scattare HEIF, RAW, ProRAW, DIRECT e un video: devono comparire con l'etichetta giusta.
3. Modificare una foto, chiudere, riaprirla dalla Libreria: «Riprendi», confronto, cronologia, ripristino.
4. Esportare dallo Studio e salvare un HDR e un Focus Stacking: tre voci distinte, con ⓘ corretto.
5. «Tutte le foto e i video di Foto»: scorrimento, salto tra i mesi, memoria e calore con migliaia di foto.
6. Accendere «Scrivi dove scatto», scattare all'aperto, guardare la mappa. Poi spegnerlo: la foto dopo non deve avere coordinate.
7. Eliminare nei due modi e controllare in Foto. Esportare un album.
8. Chiudere l'app di colpo durante un'importazione e riaprirla.
9. Fotocamera, DIRECT, Video, Studio e Fusion come prima.

## Fase 10 – GPS e Camera Pro Advanced (ramo `fase-10-camera-pro-advanced`, da `fase-9-library-pro`)

### Problemi trovati prima di iniziare
| Problema | Correzione |
|---|---|
| GPS già scritto dalla Fase 9, ma con l'interruttore solo nella Libreria e senza controlli | interruttore «Salva posizione GPS nelle foto» anche nella fotocamera, stato leggibile, file riletto dopo lo scatto |
| Auto e Pro non esistevano | due modalità vere, sotto lo scatto insieme a Video |
| Permesso della fotocamera negato: schermo nero e un avviso di 3 secondi | schermata con il pulsante per Impostazioni |
| Zebra, peaking e istogramma si spegnevano a ogni uscita | si ricordano |
| Nessun segno del punto toccato né dell'esposizione reale | riquadro di fuoco e scala di esposizione |

ISO, tempo, fuoco, WB, ƒ continua, RAW, ProRAW, motore di DIRECT, Video, Studio, Fusion e Libreria non sono stati riscritti.

### GPS
- **Permessi:** mai chiesto, consentito, negato, bloccato da restrizioni, solo approssimativo. Ogni stato ha il suo testo e, dove serve, il pulsante per Impostazioni. Con la posizione approssimativa l'errore è di chilometri: non si scrive.
- **Quando:** la posizione si legge alla pressione, non quando il file è pronto. Vale solo se ha meno di 60 secondi e un errore fino a 200 m. Altrimenti si scatta lo stesso, senza luogo.
- **Come:** solo il blocco GPS dell'EXIF, gli altri dati passano identici. Dopo lo scatto LUMIO rilegge il file: se il luogo manca, chiede a iOS di riscriverlo con i dati originali più il GPS.
- **Privacy:** il codice della posizione non usa la rete. La cartografia resta di Apple, come spiegato nella Fase 9. Se usi iCloud Foto, è iOS a sincronizzare le foto, luogo compreso.

| Formato | Luogo nel file | Se il file non lo accetta |
|---|---|---|
| HEIF, JPEG | sì | luogo in Foto e nella Libreria |
| RAW, ProRAW (DNG) | richiesto a iOS e controllato; **da confermare su iPhone** | luogo in Foto e nella Libreria, ma non nel DNG copiato altrove |
| Video | nei dati QuickTime, dall'inizio della ripresa | video senza luogo |

### Fotocamera
- **Avvio:** l'app si apre sulla fotocamera principale a 1×. La casetta in alto porta alla Home. La miniatura apre l'ultimo scatto nello Studio, o la Libreria se non hai ancora scattato.
- **Auto:** nessun valore a schermo. Tocco = fuoco e luce, dito su e giù = luminosità, tenere premuto = blocco AE/AF.
- **Obiettivo automatico** (solo in Auto, si spegne): apre la macro da molto vicino; al buio sostituisce il tele con l'obiettivo più luminoso. Si ferma se scegli tu lo zoom, durante uno scatto, con DIRECT e con il RAW del sensore.
- **Pro:** solo i comandi che l'obiettivo offre, più la scala di esposizione da −3 a +3 EV e lo stato del fuoco. Passando ad Auto i valori si mettono da parte e tornano rientrando in Pro, tranne il fuoco.
- **Pannello:** Mirino, Scatto o Ripresa, Altro. Griglie: terzi, aurea, quadrati, centro. La livella si può spegnere.
- **DIRECT:** pulsante accanto allo scatto, con lo stesso funzionamento di prima. Consigli e voti del Coach restano solo in AI Coach.

### File
`Core/GeoFix.swift`, `Core/CameraPro.swift` (regole), `Storage/Locator.swift` (riscritto), `Camera/CameraModel+Pro.swift`, `Screens/CameraIndicators.swift`, `Screens/ToolsSheet.swift` (riordinato).

### Verifiche
| Tipo | Stato |
|---|---|
| `swift test` su Linux | **214 test, 0 fallimenti** (17 nuovi) |
| JPEG e HEIF veri scritti e riletti con il GPS | test pronto, gira solo sul Mac: lo esegue Codemagic (righe `GPS …`) |
| Sintassi di tutti i file | controllata; **non** equivale alla compilazione |
| Compilazione iOS completa | **non eseguita** |
| Fotocamera, GPS, obiettivo automatico su iPhone | **non provati** |

I test hanno trovato due errori nell'obiettivo automatico, corretti: la macro aperta da sola non si richiudeva, e dopo una pausa cambiava obiettivo senza aspettare.

### Limiti
- La posizione del fuoco non è una distanza in metri: le soglie della macro automatica (0,04 e 0,80) e del buio (ISO 1600 e 320) vanno tarate su iPhone.
- EV agisce solo con l'esposizione automatica; con ISO e tempo manuali si guarda la scala.
- Il RAW del sensore non accetta zoom: si scatta all'obiettivo pieno.

### Da provare su iPhone
1. Primo avvio: permesso della fotocamera, anche negandolo.
2. Accendere il GPS, scattare all'aperto in HEIF, JPEG, RAW e ProRAW. In ⓘ e sulla mappa deve esserci il punto giusto. Poi spegnerlo e riscattare.
3. GPS con permesso negato e con «Posizione esatta» spenta.
4. Auto: tocco, dito su e giù, blocco, fiore a pochi centimetri, tele di sera.
5. Pro: ogni comando su ogni obiettivo, scala di esposizione, passaggio Auto → Pro.
6. DIRECT dal pulsante nuovo e da AI Coach.
7. Video, bracketing, HDR, Fusion, Studio, Libreria, profili C1–C3.

## Fase 11 – Editing Advanced e Home (ramo `fase-11-editing-advanced`, da `fase-10-camera-pro-advanced`)

Alla nascita di questo ramo non risulta ancora un esito di Codemagic per la Fase 10: un errore di compilazione può venire da una delle due fasi. La fotocamera non è stata toccata.

### Home
- La scheda «SCATTA – Fotocamera» mostra sempre la stessa foto, `Resources/HomeFotocamera.jpg`, compresa nell'app. Non legge più la Libreria. Forma, angoli, titolo e collegamento sono quelli di prima; logo e altre schede non cambiano.
- La foto: El Capitan nel parco di Yosemite, «Photo of Valley» di Aniket Doele, da Unsplash (`M6XC789HLe8`), con licenza Unsplash: uso e modifica liberi. Scelta dall'utente. Dalla raccolta elementary/wallpapers, ritagliata in verticale e virata sui toni champagne. Per cambiarla basta sostituire il file tenendo il nome.

### Com'era lo Studio
C'erano già, e restano: tutte le regolazioni richieste, HSL e curve, preset personali, RAW e ProRAW dal sensore, annulla e ripeti, esportazione JPEG/HEIF/TIFF con qualità, dimensioni e scelta sul GPS. Mancavano maschere, proporzioni 3:4 e 9:16, confronto affiancato, cronologia dentro l'editor.

### Cosa cambia
- **Sei sezioni:** Look, Regola (Luce, Dettaglio), Colore (Bilanciamento, HSL, Curve), Maschere, Effetti (Vignetta e grana, Cornice), Ritaglia (Formato, Raddrizza e prospettiva). Un pannello e un cursore alla volta; il valore si legge sullo strumento già usato.
- **Maschere:** soggetto, cielo, pennello, radiale, lineare, fino a 8 per foto. Ognuna ha 14 regolazioni sue. Pennello e gomma correggono qualsiasi maschera, anche quelle riconosciute. Si possono invertire, spegnere, duplicare, eliminare.
- Le maschere sono legate alla foto originale: ritagliare, ruotare o raddrizzare dopo non le sposta. Non entrano nei Look.
- **Look:** quattro nuovi (Ritratto, Pellicola, Notte, Neve). Creazione, modifica e condivisione restano come prima.
- **Confronto:** tenere premuto mostra l'originale; un tocco breve mette prima e dopo fianco a fianco con la linea da trascinare.
- **Cronologia:** passi della sessione, a cui saltare senza perdere quelli dopo, e momenti salvati nelle sessioni di prima.
- **Ritaglio:** 3:4, 4:5, 1:1, 9:16, 16:9 più 4:3, 3:2, 2:3, 5:4. Le proporzioni sono quelle scritte, non seguono più il verso della foto. I progetti vecchi tengono il loro ritaglio.

### File
- `Core/Masks.swift` (maschere, pennellate, file `.lmk`), `Core/GeometryMap.swift` (dal dito al punto dell'originale), `Native/lumiomask.c` (pennello e cielo).
- `Studio/MaskMaker.swift` (soggetto con Vision, cielo, maschere sulla GPU), `Studio/MaskPanel.swift`, `Studio/StudioHistorySheet.swift`.
- Soggetto e cielo si calcolano una volta e restano accanto all'originale nel progetto: anteprima, esportazione e Libreria usano la stessa maschera.

### Verifiche
- **Test locali (Linux):** 237 test su 237, 23 nuovi: pennello, gomma, inversione, forme, cielo, file della maschera, ricette vecchie e rovinate, Look, proporzioni, posizione del tocco dopo rotazione, prospettiva e ritaglio, cronologia, privacy GPS in esportazione, foto della Home.
- **Controllo dei tipi (Linux):** editor, modello, maschere e motore passano il compilatore Swift con librerie Apple *finte*. Trova gli errori di scrittura, **non** è una compilazione iOS.
- **Cielo provato su foto vere:** bene su 8 paesaggi, in parte su 3 (nuvole molto luminose, aurora, crepuscolo), sbagliato su un canyon dove il cielo non tocca il bordo alto.
- **Compilazione iOS:** riuscita su Codemagic il 23 dicembre 2026 (commit 59eea7f, insieme alla Fase 10), comprese le prove con i motori Apple.
- **iPhone:** in attesa di riscontro.
- Aggiunti test per Mac (solo informativi su Codemagic): maschere sulla GPU contro la formula, zona fuori dalla maschera invariata, soggetto e cielo con i motori Apple.

### Limiti
- iOS non offre un riconoscimento del cielo per foto qualsiasi: il metodo è nostro. Se la foto contiene già la maschera del cielo di Apple si usa quella. In foto senza cielo può scegliere uno sfondo liscio: LUMIO avvisa quando Vision non vede un cielo.
- Con i RAW, scurire una zona con una maschera non recupera luci già bruciate nello sviluppo generale: prima si abbassa l'esposizione generale.
- Le foto iPhone lavorano in gamma standard: la parte HDR dello schermo non si modifica.

### Da provare su iPhone
- Home: stessa foto dopo nuovi scatti e dopo il riavvio.
- Soggetto e cielo su JPEG, HEIF, RAW e ProRAW, e tempo di attesa.
- Pennello e gomma con un dito, zoom con due, anche a foto ingrandita; fluidità con più maschere.
- Maschera radiale e lineare su una foto già ritagliata e ruotata.
- Esportazione con maschere uguale all'anteprima, con e senza GPS.
- Foto da LUMIO DIRECT, HDR e Focus Stacking aperte nello Studio.
- Progetti della Fase 7–9: si riaprono con le stesse modifiche.

## Fase 12 – Video Studio Pro e nuova Home (ramo `fase-12-video-studio-pro`, da `fase-11-editing-advanced`)

### Home
- In alto la scheda Fotocamera, con la stessa foto, titolo e collegamento. Sotto, **AI Coach** in un pulsante a tutta larghezza. Poi quattro pulsanti: Studio, Fusion, Video Studio, Libreria.
- Per far posto ad AI Coach la scheda Fotocamera è un po' più bassa (circa 450 punti invece di 525 su iPhone 18 Pro). La larghezza è uguale.
- LUMIO DIRECT resta nella fotocamera e AI Coach resta com'era: cambia solo il punto da cui si apre.
- Video Studio apre l'editor. Per registrare si usa sempre la Fotocamera in modalità Video.

### Com'è fatto
- `Core/VideoProject.swift`, `VideoEditing.swift`: il progetto e le operazioni. Il tempo è un numero intero (120 000 parti al secondo), così ogni frequenza ha fotogrammi esatti.
- `Core/VideoColor.swift` (Apple Log, LUT, sfondo verde), `VideoAudio.swift` (volumi, voce sopra la musica, allineamento), `VideoMotion.swift` (stabilizzazione, maschere che seguono), `VideoExport.swift`, `VideoStore.swift`.
- `Native/lumioaudio.c` (equalizzatore, compressore, volume percepito, allineamento), `Native/lumiomotion.c` (movimento tra due fotogrammi).
- `Sources/Video`: lettura dei file, motore dei fotogrammi con Core Image, composizione, esportazione, interfaccia.
- I pannelli Look, HSL, Curve, Ritaglio e Maschere sono **gli stessi dello Studio** (`Studio/EditHost.swift`), non copie. Anche il motore del colore è lo stesso, con un percorso in più per l'HDR.
- I video presi da Foto non si copiano, se LUMIO può leggere Foto: il progetto tiene solo il riferimento. Se cancelli l'originale da Foto, la clip resta vuota e LUMIO avvisa.

### Funzioni
- **Livelli** Semplice, Avanzato, Pro: ognuno aggiunge strumenti. Tornare a un livello più semplice nasconde gli strumenti, non le modifiche.
- **Montaggio:** più video e foto, traccia principale, 3 tracce sovrapposte, 4 audio, titoli. Dividere, accorciare, spostare, duplicare, staccare il suono. Annulla, ripeti, cronologia. Progetti salvati da soli.
- **Colore per clip:** tutte le regolazioni dello Studio, Look personali, HSL, curve, maschere (persone, pennello, radiale, lineare). Pennello e radiale possono seguire il soggetto.
- **Audio:** volume fino al 200%, dissolvenze, equalizzatore, compressore, riduzione del fondo, lato, volume uguale per tutti, musica che si abbassa sotto la voce, allineamento automatico di un microfono esterno.
- **Effetti:** 7 transizioni, 7 animazioni dei titoli, velocità da 0,1× a 16×, velocità variabile con curva, movimento nel quadro, sfocatura, bagliore, grana, fusioni, sfondo verde, stabilizzazione.
- **Pro:** progetto HDR HLG, Apple Log e Log 2 convertiti da soli, LUT .cube, ProRes.
- **Esportazione:** 720p, 1080p, 1440p, 4K; da 23,976 a 120 fotogrammi; HEVC, H.264, ProRes; qualità o bitrate a mano; spazio previsto, tempo rimasto, annullamento; Foto, Libreria e condivisione.

### Correzione dopo la prima consegna
- **Errore:** `Sources/Core/VideoColor.swift`, riga 76, moltiplicazione di due matrici colore scritta in una riga sola. Swift 6.2.1 rinunciava a verificarla («unable to type-check this expression in reasonable time»).
- **Perché era sfuggito:** i test giravano solo con Swift 6.4.3, che ci riesce. Riprodotto con la 6.2.1 prima di correggere.
- **Correzione:** la stessa moltiplicazione in tre cicli con tipi espliciti, sommando nello stesso ordine. Un test nuovo confronta 500 matrici a caso: risultati identici fino all'ultimo bit.
- **Stesso problema altrove:** il compilatore ha misurato ogni espressione. Una nei test (`VideoStudioTests`, riga 535) si sarebbe bloccata allo stesso modo ed è corretta. Alleggerite anche quattro più lente, che compilavano già: `CameraPro`, `CapturePlan`, `FusionSequence`, `Masks`. I conti non cambiano.
- **Swift 6:** `DevelopMath` dichiarato leggibile da più processori insieme. L'app resta in modalità Swift 5, come prima.
- Se l'anteprima video non si può preparare, ora LUMIO lo dice invece di restare nera.
- Nessuna funzione tolta, semplificata o spenta. Home invariata.

### Verifiche
- **Test Core (Linux): 273 eseguiti, 273 superati, 0 falliti**, con Swift 6.2.1 e con Swift 6.4.3. Sono i 272 di prima più quello sulle matrici.
- **Test non eseguiti su Linux: 13.** Servono i motori Apple e girano solo su un Mac: 1 sul GPS nei file (parte con `swift test` su Codemagic) e 12 tra sviluppo foto, Vision e montaggio video (passo informativo di Codemagic). Risultati sotto.
- **Tempi del compilatore (6.2.1):** nel codice dell'app nessuna espressione oltre 0,4 secondi.
- **Modalità Swift 6:** la parte Core compila senza errori.
- **Codice C:** pennello, cielo, filtro audio, volume, allineamento e movimento provati con dati a caso e controlli di memoria: nessun errore.
- **Progetto Xcode:** generato con XcodeGen su Linux. 127 sorgenti su 127 presenti, più foto della Home, MediaToolbox e VideoToolbox.
- **Controllo dei tipi (Linux, 6.2.1):** navigazione, Home, Studio e Video Studio passano il compilatore con librerie Apple *finte*. **Non** è una compilazione iOS: un nome sbagliato in una API di Apple può sfuggire.
- **AI Coach, DIRECT, fotocamera e Fusion:** le cartelle `Camera`, `Coach` e `Fusion` sono identiche alla Fase 11, che Codemagic ha compilato. In Core sono cambiate solo le espressioni alleggerite, coperte dai test.
- **Libreria:** cambiati solo il pulsante «Video Studio» sui video e la registrazione dei montaggi esportati. Queste righe non sono nel controllo dei tipi.
- **Compilazione iOS completa: riuscita su Codemagic** il 24 dicembre 2026 (Xcode 27.2, Release, commit `a5c256c`), IPA creata. Superato lì anche `swift test`, con il test sul GPS nei file. La correzione dei colori qui sotto è successiva e **non ancora compilata per iOS**.
- **Prove con i motori Apple (Codemagic, 24 dicembre): 12 eseguite, 12 superate.** Sviluppo foto, RAW, maschere, metadati, Fusion, riconoscimento delle scene e montaggio video in HEVC, H.264, HEVC HDR e ProRes.
  - La prima volta il montaggio usciva nero: la prova apriva i video di esempio senza trattenerne il file. L'app lo trattiene, e con la stessa apertura dell'app funziona.
  - **Clip illeggibile:** prima LUMIO avrebbe esportato nero senza dirlo. Ora l'esportazione si ferma con un messaggio.
  - **Colori slavati nei video SDR:** la prova passava, ma con una tolleranza troppo larga. Un rosso (207, 45, 45) usciva (214, 65, 65). LUMIO scriveva con la curva 2,4 e iOS rileggeva con 1,96. Ora scrive con la stessa curva con cui iOS rilegge. La prova adesso accetta al massimo 5 livelli su 255 di differenza e controlla anche l'HDR. **Da confermare alla prossima compilazione.**
- **iPhone:** niente di questa fase è stato provato.

### Limiti
- **Slow motion:** rallentare un video a 30 fotogrammi ripete i fotogrammi. Per un rallentatore fluido serve una ripresa a 60 o 120.
- **HDR:** HLG a 10 bit. I dati Dolby Vision degli originali non si riscrivono.
- **Log 2:** la conversione usa i valori pubblicati da Apple; la resa è nostra, non identica ad altre app.
- **ProRes:** solo se iOS dice che il telefono sa scriverlo. Non si può esportare in Apple Log.
- **Cielo** come maschera: solo nelle foto. Nei video tremerebbe.
- **Musica:** file audio e video. I brani di Apple Music sono protetti e non si possono usare.
- **Esportazione:** LUMIO deve restare aperta sullo schermo, altrimenti si ferma e lo dice.
- La cronologia passo per passo vale per la sessione aperta. Il montaggio invece resta.

### Da provare su iPhone
- Importare un video HDR della fotocamera, uno in Log e uno in ProRes: colori giusti in progetto standard e HDR.
- Fluidità dell'anteprima con due clip in dissolvenza e un video sopra.
- Linea del tempo: scorrere, pizzicare, trascinare i bordi, tenere premuto e spostare.
- Equalizzatore e compressore: suono in anteprima uguale a quello esportato.
- Stabilizzazione e maschera che segue su una ripresa a mano.
- Esportazione 4K: durata, sincronia del suono, calore, tempo.
- Chiudere e riaprire un progetto. Aprire Video Studio da un video della Libreria.
- Pannelli dello Studio foto: devono funzionare come prima, perché ora sono condivisi.

## Fase 13 – prima serie di correzioni (ramo `fase-13-correzioni`, da `fase-13-audit`)

Report completo: `CORREZIONI-FASE-13.md`. L'audit di partenza: `AUDIT-FASE-13.md`.

- **Cartelle** (`Core/AppFolders.swift`): progetti, montaggi, preset e copie ridotte passano da Documenti ad Application Support. In File resta visibile solo `da-salvare`. Lo spostamento non sovrascrive e non cancella nulla.
- **File di passaggio** (`TempFiles`): ogni esportazione ha la sua cartella e si toglie dopo il salvataggio, la condivisione o al riavvio.
- **Studio**: aprire una foto non la copia. La copia dell'originale nasce al primo cambiamento.
- **Fotocamera**: HDR e Focus stacking usano `Fusion/QuickFusion.swift`, cioè il motore di Focus Fusion. La notte resta com'era.
- **Video Studio**: salvataggi in fila (`SaveQueue`), originali iCloud con percentuale e Annulla, luce continua in Video.
- **Compatibilità**: rapporto del tele letto dal telefono, solo obiettivi presenti nella Regia, nessuna chiave privata di Foto, italiano dichiarato.

## Fase 14 – LUMIO Assist, passo 1: Home e accessi (ramo `fase-14-assist-accessi`, da `fase-13-correzioni`)

Sostituisce gli accessi descritti nelle fasi 5, 6, 10 e 12: AI Coach e DIRECT non sono più voci separate.

### Cosa cambia
- **Home:** sotto la scheda Fotocamera, che resta uguale, c'è **LUMIO Assist**. Studio, Fusion, Video Studio e Libreria come prima.
- **LUMIO Assist** ha due modalità, più le Lezioni:
  - **Impara e migliora:** i consigli di AI Coach, lo scatto manuale e il commento alla foto.
  - **Scatta per me:** parte solo con Avvia, sceglie il soggetto, guida e scatta da solo. STOP è sempre visibile.
- **Camera Pro:** tolti il pulsante DIRECT e tutto il codice dell'assistente. Il resto dell'interfaccia non cambia.
- **Preferenze separate:** quello che si cambia in Assist non modifica le impostazioni di Camera Pro.
- **Regia:** «Fai tu» diventa «Prepara». Imposta obiettivo e apertura, non scatta.

### Scatto automatico
`CaptureGate` (`Core/Assist.swift`) scatta solo se per 0,8 secondi di fila restano veri tutti questi punti: soggetto presente e riconosciuto con precisione, posizione giusta, obiettivo applicato, fuoco ed esposizione fermi, telefono fermo. Se uno manca, il conto riparte da zero.
- Un anello color ambra si chiude prima dello scatto.
- Una sola foto per ogni Avvia.
- Se il soggetto non è certo, LUMIO non scatta da sola: chiede di farlo a te.
- Chiamata, app in secondo piano o telefono troppo caldo fermano la modalità.

### Verifiche
- **Test Core:** 300 superati su 300 con Swift 6.2.1 e 6.4.3 (Linux); 301 su 301 sul Mac di Codemagic. I nuovi sono 10, tra cui 2.000 sequenze a caso in cui lo scatto non parte mai in anticipo né due volte.
- **Compilazione iOS completa: riuscita su Codemagic** il 24 dicembre 2026 (Release, commit `8726f18`), IPA creata. Le modifiche successive riguardano solo questo README.
- **Prove con i motori Apple (stessa compilazione):** 16 superate su 16.
- **iPhone:** niente di questo passo è stato provato.

### Limiti
- Il riconoscimento è ancora quello di prima: soggetti lontani o piccoli possono sfuggire. Il motore nuovo è la Fase B.
- Lo scatto automatico non controlla ancora le luci bruciate né i movimenti improvvisi nella scena (Fase D).
- In Assist il formato si vede ma si sceglie in Camera Pro.

### Da provare su iPhone
1. Home: LUMIO Assist si apre; Studio, Fusion, Video Studio e Libreria come prima.
2. Camera Pro: nessun DIRECT né consigli; foto, RAW, video, HDR e obiettivi come prima.
3. Impara e migliora: consigli, scatto, commento alla foto, una lezione con la prova.
4. Scatta per me: Avvia su un oggetto vicino; anello, una sola foto, poi fermo.
5. STOP durante la guida e durante l'anello: nessuna foto.
6. Muovere il telefono mentre l'anello si chiude: il conto riparte.
7. Mettere l'app in secondo piano durante la guida: al ritorno è ferma e non scatta.
8. Cambiare impostazioni in Assist e tornare in Camera Pro: devono essere quelle di prima.

## Fase 14 – LUMIO Assist, passo 2: correzioni di «Scatta per me» (ramo `fase-14-correzioni-scatto`, da `fase-14-assist-accessi`)

Primo passo del progetto Autonomous Photographer: quattro difetti trovati nell'audit (D1–D4). Camera Pro non cambia.

### Cosa cambia
- **Fuoco (D1):** il punto di fuoco e di esposizione segue il soggetto mentre sposti il telefono (`FocusAim`, `Core/Assist.swift`). Prima restava dov'era il soggetto all'inizio. Lo scatto parte solo se il punto è sul soggetto da almeno 0,3 secondi e il fuoco è fermo.
  - Il punto si sposta al massimo ogni mezzo secondo e ignora il tremolio della mano.
  - A ogni Avvia si riparte dal centro. Durante la guida il tocco sul mirino non fa nulla, perché LUMIO lo cambierebbe subito.
- **Flash (D2):** in LUMIO Assist è sempre spento. La scelta di Camera Pro resta com'era.
- **RAW con zoom (D3):** il RAW puro azzera lo zoom. Se l'inquadratura lo richiede, «Scatta per me» usa ProRAW, oppure HEIF. Il formato in alto è quello che varrà davvero e il messaggio finale lo dice.
- **Conferma (D4):** la vibrazione di riuscita arriva quando la foto è salvata in Foto. Se qualcosa va storto la vibrazione è diversa e c'è il motivo. Intanto si legge «Salvo la foto…».

### Verifiche
- **Test Core:** 305 superati su 305 con Swift 6.2.1 e 6.4.3 (Linux); 306 su 306 sul Mac di Codemagic. I nuovi sono 5, tra cui 1.000 percorsi a caso del soggetto: il fuoco non è mai considerato buono se è altrove.
- **Compilazione iOS completa:** riuscita su Codemagic il 24 dicembre 2026 (Release, commit `4b23f22`), IPA creata. Dopo è cambiato solo questo README.
- **Prove con i motori Apple (stessa compilazione):** 16 superate su 16.
- **iPhone:** niente di questo passo è stato provato.

### Limiti
- «Fuoco sul soggetto» vuol dire punto di fuoco giusto e autofocus fermo. La nitidezza della foto fatta non si misura ancora (passo 5 del progetto).
- La zona di fuoco dell'iPhone è più larga di un soggetto molto piccolo: può prendere anche lo sfondo.
- Il pulsante «Scatta tu» resta finché il nuovo motore non sa aspettare o rinunciare.

### Da provare su iPhone
1. Avvia su un oggetto vicino con lo sfondo lontano. Segui le indicazioni spostando il telefono: nella foto dev'essere nitido l'oggetto.
2. Accendi il flash in Camera Pro, poi usa Scatta per me: non deve partire. Tornando in Camera Pro dev'essere ancora acceso.
3. Scegli RAW in Camera Pro, poi Scatta per me con zoom a 2×: in alto si legge ProRAW e la foto ha la stessa inquadratura del mirino.
4. La vibrazione finale arriva insieme a «Salvata».
5. Togli a LUMIO il permesso di Foto e scatta: vibrazione diversa e avviso. Poi ridai il permesso: la foto deve arrivare.
6. Camera Pro: tocco, blocco del fuoco, RAW e flash come prima.

## Fasi 3 e 4 di LUMIO Assist – materiale di prova e gara dei modelli (ramo `fase-3-4-progetto`, da `fase-2-misure-iphone`)

Solo progetto e strumenti: **il codice dell'app non cambia e nessun modello AI è stato integrato o scelto.** Non serve ricompilare.

- **Documento:** `Documenti/Fase-3-4-progetto.md`. Contiene modelli, licenze, architettura, protocollo e piano.
- **Pagina per annotare le foto:** `Strumenti/fase-3/LUMIO-materiale-di-prova.html`. Si apre con un doppio clic, non usa internet e blocca ogni connessione. Istruzioni in `Strumenti/fase-3/LEGGIMI.md`.
- **Foto personali:** mai in questo repository, che è pubblico.

### Verifiche
- **Logica della pagina:** 22 prove superate su 22 (`node Strumenti/fase-3/prova.js`).
- **Pagina in Chrome:** 14 controlli superati su 14 sulla versione veloce, con un file di annotazioni reale e immagini finte: ripresa del lavoro, foto da finire, gruppi, sigillo, nessuna richiesta di rete. Usata dall'autore sul suo computer nella versione precedente.
- **Test Core:** non rieseguiti, perché `Sources` e `Tests` sono identici alla Fase 2 (321 su 321).
- **Compilazione iOS e iPhone:** nessuna prova nuova in questa fase.

## Fase 2 di LUMIO Assist – misure reali su iPhone (ramo `fase-2-misure-iphone`, da `fase-14-correzioni-scatto`)

Prima di costruire il nuovo motore servono numeri veri. Prima di questa fase LUMIO non registrava nessun tempo, memoria, batteria o risultato: la strumentazione è stata aggiunta.

### Dove si trova
LUMIO Assist → **Misure**, in fondo. È spenta finché non accendi «Registra le misure». Spenta non scrive nulla.

### Com'è fatta
- `Core/Lab*.swift`: dati, statistiche, archivio, schede delle prove e rapporto. Logica pura, provata con i test.
- `Lab/LabCamera.swift`: una fotocamera a parte, preparata come quella di «Scatta per me». Camera Pro e gli scatti normali non passano da qui.
- `Lab/LabCamera.swift`, `LabFrameTap`: passa i fotogrammi al `Coach` vero e misura quanto ci mette. Il codice del Coach non cambia.
- `Lab/LabRunner.swift`: esegue le sette prove, una alla volta.
- File esistenti toccati: solo `ContentView` (una schermata in più) e `AssistView` (la voce «Misure»).

### Le sette prove
| N. | Prova | Che cosa misura |
| --- | --- | --- |
| 1 | Scatti e file | Tempi di scatto, dimensioni e peso di HEIF, JPEG e ProRAW, suono |
| 2 | Altri obiettivi | Le stesse cose con ultra-grandangolo e tele, più il cambio di obiettivo |
| 3 | Avvio di Scatta per me | Primo fotogramma e prima proposta, con la modalità vera |
| 4 | Tempi di analisi | Ogni rilevatore di Vision, a 1024, 2048 e 4032 pixel e su 6 riquadri |
| 5 | Riconoscimento | Nove tipi di soggetto, 10 inquadrature ciascuno. Giudichi tu |
| 6 | Dieci minuti | Memoria, stato termico, batteria e fotogrammi, con e senza riconoscimento |
| 7 | Sotto carico | Scatto e riconoscimento a riposo e con il processore occupato |

### Dati e foto
- Le foto di prova si misurano in memoria. La scrittura si prova su un file temporaneo, tolto subito. Non passano da Foto né dalla Libreria.
- L'archivio (`misure.jsonl`) sta solo sull'iPhone e contiene numeri e risposte: nessuna immagine, nessuna posizione. LUMIO non invia niente: il rapporto lo condividi tu.
- Il rapporto separa sempre misurati, stimati, non verificabili e confronto con gli obiettivi.

### Che cosa iOS non permette di misurare
Temperatura in gradi (solo quattro stati), consumo della sola LUMIO, batteria più fine di circa 5 punti, istante reale della luce sul sensore. Core ML: nel progetto non c'è nessun modello.

### Verifiche
- **Test Core:** 321 superati su 321 con Swift 6.2.1 e 6.4.3 (Linux). I nuovi sono 16.
- **Controllo dei tipi delle schermate nuove:** riuscito su Linux con librerie Apple finte. Non sostituisce la compilazione.
- **Compilazione iOS completa:** riuscita su Codemagic (fatta dall'autore), app installata.
- **iPhone 18 Pro, iOS 27.2.1, 24 dicembre 2026:** prove eseguite. Sei valide, la 5 chiusa come parziale.

### Risultati su iPhone (mediane misurate)
| Prova | Risultato |
| --- | --- |
| 1 e 2 | Foto pronta a 12 MP in 239–299 ms, a 48 MP in 623–989 ms. Primo scatto a 48 MP HEIF: 1012–1057 ms. Cambio obiettivo: circa 875 ms, il primo passaggio al tele 1401 e 1716 ms |
| 3 | Proposta in 2,6–2,9 s, 5 avvii su 5 (2,5 s sono un'attesa fissa nel codice). Memoria massima 251 MB |
| 4 | Riconoscimento completo: 19 ms a 1024 px, 24 a 4032, 147 su 6 riquadri |
| 5 (parziale) | Tipo giusto: persone 6 su 6, animali 6 su 11, veicoli 0 su 7. Le altre sei categorie NON misurate |
| 6 | 10 minuti, stato termico sempre normale. Memoria 85 MB con la sola fotocamera, 136 con il riconoscimento, stabile. Batteria non valutabile: iOS la mostra a scatti del 5% |
| 7 | Con 4 lavori continui su 6 core la foto resta pronta in 275 ms, stato termico normale |

Punto debole: il riconoscimento, non la velocità. Nessun modello AI scelto.

**Non ancora misurati:** batteria, tempo di scatto manuale contro qualità automatica, soglia di mosso e fuori fuoco, calore al sole o a telefono già caldo, Core ML.

### Limiti
- Le misure valgono per quel telefono, quella versione di iOS e quella luce.
- «Comando → istante dell'immagine» usa l'orario che il sistema scrive nella foto. Può essere negativo: con lo scatto a ritardo zero l'immagine è di un attimo prima del comando.
- Nella prova 5 la risposta «dentro un riquadro?» è troppo generosa: molti riquadri coprono quasi tutta la foto. Vale solo il tipo indicato dai rilevatori.
- La prova 5 guarda un fotogramma solo. «Scatta per me» ne guarda diversi prima di decidere, quindi può fare un po' meglio.
- La prova 6 fa lavorare il riconoscimento senza pause: è il caso peggiore.

## Fase 3B – Gara: Apple Vision sulle foto dell'autore (ramo `fase-3b-gara-vision`, da `fase-3-4-progetto`)

Serve un punto di partenza misurato prima di provare i modelli AI. **Nessun modello è stato aggiunto né scelto.** «Scatta per me» non cambia.

### Come si usa
1. Metti `lumio-annotazioni.json` dentro la cartella delle foto e porta la cartella sull'iPhone.
2. LUMIO Assist → **Misure** → in fondo, **Gara** → «Scegli la cartella» → «Avvia». Lascia LUMIO aperta.
3. «Condividi l'ultimo risultato»: il file è `lumio-gara.json`.

### Che cosa prova
| Nome | Che cosa fa |
| --- | --- |
| Apple Vision, foto intera | Persone, cani e gatti sulla foto a 1024 px |
| Apple Vision, scena e 6 riquadri | Lo stesso, più sei riquadri ingranditi |
| Apple Vision con nomi, foto intera | In più, prova a dare un nome a ogni oggetto trovato |
| Apple Vision con nomi, scena e 6 riquadri | Le due cose insieme |

Ogni prova si ripete con la **distanza simulata**: la foto si rimpicciolisce finché il soggetto più grande misura 120 px in un'inquadratura da 12 MP. A parte si registrano le parole di Apple sui riquadri disegnati a mano.

### Foto e privacy
Le foto si leggono dalla cartella scelta: LUMIO non le copia, non le modifica e non le invia. Il risultato contiene nomi di file, riquadri, parole e numeri. Le foto del gruppo sigillato non si aprono.

### Verifiche
- **Test Core:** 329 superati su 329 con Swift 6.2.1 e 6.4.3 (Linux). I nuovi sono 8.
- **Logica dei punteggi:** 24 prove su 24. Provata anche sulle annotazioni vere con risultati inventati: tutto trovato dà 148 su 148, niente trovato dà 0.
- **Controllo dei tipi delle schermate nuove:** riuscito su Linux con librerie Apple finte. Non sostituisce la compilazione.
- **Compilazione iOS:** NON eseguita. Si fa con Codemagic.
- **iPhone:** NON provata. Nessun risultato di Apple Vision su queste foto è ancora disponibile.

### Limiti
- La distanza simulata toglie solo pixel: niente foschia né prospettiva. Non sostituisce foto di soggetti davvero lontani.
- Nelle prove «con nomi» il tempo è un po' più alto del necessario: persone e animali si cercano due volte.
- Se LUMIO va in secondo piano la prova si interrompe e non salva. Il risultato precedente resta.
- Con i gruppi non ancora chiusi il risultato serve a preparare la gara, non a decidere.

File toccati tra quelli esistenti: solo `Sources/Lab/LabView.swift` (la voce «Gara»).

## Fase 4 – Gara dei modelli AI (ramo `fase-4-gara-modelli`, da `fase-3b-gara-vision`)

La schermata **Misure → Gara** ora fa correre anche i modelli Core ML, accanto ad Apple Vision che resta il riferimento. **Nessun modello è scelto e nessuno è dentro l'app:** si leggono dalla cartella che scegli.

### Come si usa
1. **Codemagic, flusso «Prepara i modelli per la gara»**, una volta sola: produce `LUMIO-modelli.zip`. Vedi `Strumenti/fase-4/LEGGIMI.md`.
2. **Codemagic, flusso «Crea IPA»**, su questo ramo.
3. Nella pagina `Strumenti/fase-3/LUMIO-materiale-di-prova.html` finisci le foto senza nome, chiudi i gruppi e salva.
4. Metti nella cartella delle foto il file salvato e la cartella `Modelli`, poi copia tutto sull'iPhone.
5. Misure → Gara: scegli la cartella e fai correre un concorrente per volta. I risultati si aggiungono allo stesso file.

### Che cosa fa per ogni modello
- **Peso:** caricamento, primo sguardo, mediana e massimo di 20 sguardi, memoria. Su processore, grafica, Neural Engine e scelta di iOS.
- **Conti giusti:** confronta ogni processore con il solo processore centrale. Corre sul più veloce che dà almeno il 98% di indicazioni uguali.
- **Gara:** foto intera, scena e 6 riquadri, e di nuovo con la distanza simulata. Stesse foto, stessi ritagli e stessa regola per i doppioni per tutti, Vision compreso.
- **Se LUMIO si chiude** durante un modello, chi aveva già finito è salvo e alla riapertura lo dice.
- **Se il telefono scotta** aspetta.

### Annotazioni
- `node Strumenti/fase-3/controlla.js file.json [cartella]` cerca riquadri sbagliati, dati mancanti e percorsi che non esistono.
- La pagina confronta l'aspetto delle foto: quelle quasi uguali restano nello stesso gruppo, anche con date diverse o senza data. Non riconosce lo stesso luogo fotografato in modo diverso in giorni diversi.
- Le foto aggiunte dopo la chiusura si possono dividere senza toccare i gruppi già chiusi.

### Verifiche
- **Test Core:** 340 superati su 340 con Swift 6.2.1 e 6.4.3 (Linux). Nuovi in questa fase: 11.
- **Logica dei gruppi e dei punteggi:** 29 prove su 29. Pagina provata in Chrome con immagini finte.
- **Conversione in Core ML:** riuscita qui per 7 modelli su 7. D-FINE e YOLO26 con i pesi veri, RF-DETR solo con la struttura vera e pesi casuali: i suoi pesi da qui non si scaricano.
- **Modelli Core ML eseguiti:** sì, su un Mac di Codemagic (tutte le indicazioni sicure ritrovate, 7 modelli su 7) e sull'iPhone.
- **Controllo dei tipi delle schermate:** riuscito su Linux con librerie Apple finte. Non sostituisce la compilazione.
- **Compilazione iOS:** riuscita su Codemagic il 25 dicembre 2026. Dopo è cambiata solo la scelta del file delle annotazioni in Gara, da ricompilare.
- **iPhone 18 Pro:** gara eseguita con Apple Vision e tutti e 7 i modelli. Risultati in `Documenti/Gara-risultati.md`.

### Non ancora fatto
- Batteria e dieci minuti di lavoro continuo: dopo la gara, solo per i due finalisti.
- Il motore fotografico è solo progettato: `Documenti/Motore-fotografico.md`.

### La finale
In Gara, quando la cartella contiene tutte le foto sigillate e i due finalisti, compare **La finale**. Corrono RF-DETR Medium, D-FINE Large e Apple Vision, una volta sola.
- Prima controlla che ogni foto sigillata sia identica a quella del giorno in cui si sono chiusi i gruppi.
- La data di apertura resta scritta nel risultato, `lumio-finale.json`. Chi ha finito non corre di nuovo; se si interrompe si riprende da chi manca.
- Regole e soglie sono state fissate prima: `Documenti/Gara-risultati.md` e `Strumenti/fase-4/soglie-finale.json`.
- **Risultato, 25 dicembre 2026, su iPhone 18 Pro:** vince RF-DETR Medium per la regola del pari (56 soggetti su 69, D-FINE Large 58). Il requisito è superato sulle 46 foto e mancato di poco sulle 40 originali. Numeri e limiti in `Documenti/Gara-risultati.md`.
- **Stato:** test Core e controllo dei tipi superati. App compilata su Codemagic e finale eseguita sull'iPhone 18 Pro il 25 dicembre 2026.

## Fase 5, primo passo: RF-DETR Medium in «Scatta per me»
Ramo `fase-5-riconoscimento`. Il vincitore della gara entra nell'app per essere provato sul campo.

- **Dove:** solo in «Scatta per me». Si apre entrando e si libera uscendo. Camera Pro e «Impara e migliora» non lo aprono.
- **Come:** Vision resta attivo. RF-DETR aggiunge persone, animali e mezzi, con le soglie ferme della finale: scena e 6 riquadri durante l'analisi, solo la scena quando ritrova un soggetto perso o il telefono è caldo.
- **Scelta:** un mezzo riconosciuto vale più di un oggetto qualunque e meno di volti, animali e persone. Un soggetto lontano resta in gara anche se è piccolo.
- **Nomi:** Auto, Autobus, Due ruote, Cane, Gatto, Uccello. Camion e trattori sono «Mezzo», perché il modello li confonde; diventa «Trattore» solo se lo dice Vision con sicurezza. Gli altri animali sono «Animale».
- **Se il modello non si apre:** LUMIO lo dice e continua con Vision, come prima.
- **Il modello:** `Riconoscimento/RFDETRMedium.mlpackage`, 61 MB, licenza Apache 2.0 allegata. Tutto sul telefono.

### Verifiche
- **Test Core:** 349 superati su 349 con Swift 6.2.1 e 6.4.3 (Linux), 9 nuovi.
- **Controllo dei tipi:** riuscito per il modello. `Coach.swift` e la fotocamera non sono coperti: li verifica solo la compilazione.
- **Compilazione iOS:** riuscita su Codemagic il 25 dicembre 2026, con il modello dentro l'app.
- **iPhone 18 Pro:** da fare. Tempi, calore e qualità delle scelte dentro la fotocamera non sono ancora misurati.

## Fase 15 – rifiniture (ramo `fase-15-rifiniture`, da `fase-5-riconoscimento`)
Cinque difetti rimasti aperti dall'audit. Nessuna funzione nuova.

| Difetto | Ora |
| --- | --- |
| Con la cornice la foto usciva a 8 bit e sRGB (I6) | Foto, carta e scritte si uniscono con Core Image: la foto tiene Display P3 e le sfumature a 16 bit |
| Da Focus Fusion allo Studio si perdeva il risultato (M3) | Lo Studio si apre sopra Focus Fusion: chiudendolo il risultato è ancora lì e si può ritoccare |
| La Libreria ripartiva dall'alto (M3) | Tornando dallo Studio o da Video Studio si ritrovano scheda, album, filtri, ordine e foto. Entrando dalla Home si parte da capo, come prima |
| Un cambio di temperatura cancellava altri avvisi (M9) | Ogni avviso ha la sua causa e finisce solo con quella. Se ne mostra uno, il più importante |
| I testi piccoli erano fissi (M1) | Seguono la dimensione scelta in iOS, fino al 30% in più. Restano fissi mirino, ghiere, linea del tempo ed etichette sulle miniature |

**Numero di versione:** Codemagic scrive il numero della compilazione nell'app e nel nome del file (per esempio `Lumio-1.0.47.ipa`). In Impostazioni si vede quale versione è installata.

### Verifiche
- **Test Core:** 352 superati su 352 con Swift 6.2.1 e 6.4.3 (Linux), 3 nuovi.
- **Controllo dei tipi:** superato per Studio, Home, Video Studio e parti comuni. Focus Fusion e Libreria non sono coperti: li verifica la compilazione.
- **Compilazione iOS:** riuscita su Codemagic il 25 dicembre 2026, versione 1.0.47.
- **Motori Apple su Mac:** nessuna prova fallita. Con la cornice una sfumatura che a 8 bit ha 6 livelli ne tiene 1000, e il rosso di Display P3 resta fuori da sRGB.
- **iPhone:** da fare.
- **Non provati:** testi più grandi nelle schermate vere; memoria con Focus Fusion e Studio aperti insieme.

## Fase 16 – Focus Fusion: l'unione rifatta (ramo `fase-16-fusione`, da `fase-15-rifiniture`)
Vale per Focus Fusion e per HDR e Focus stacking della fotocamera: usano lo stesso motore.

| Difetto trovato su sequenze vere | Ora |
| --- | --- |
| Un solo movimento per tutta la foto lasciava 1–2 pixel di scarto a 12 MP | Dopo l'allineamento generale si corregge lo scarto zona per zona, su una griglia 24 × 18 (`lf_mesh`) |
| Fuoco: ogni zona era una media, risultato morbido e aloni attorno agli oggetti vicini | A ogni misura di dettaglio vince la foto più nitida, punto per punto; la mappa fa da guida (`lf_blend_add_focus`) |
| HDR: ogni zona finiva a metà strada, i bianchi uscivano grigi | Le foto si riportano alla luce della scena, in stop, e si uniscono lì. Poi si comprime solo la luce d'insieme, senza aloni (`lf_blend_add_light`, `lf_blend_finish_light`) |
| HDR: una scena ferma poteva sembrare mossa, con macchie | Il movimento si cerca per intervalli e ignora le differenze larghe e morbide dell'iPhone (`lf_motion`) |

«Ombre» e «Alte luci» ora agiscono sulla luce d'insieme. Pennello, mappa, annullo e formati non cambiano.

### Misure (al computer, non sull'iPhone)
| Prova | Prima | Adesso |
| --- | --- | --- |
| Fuoco, 6 scatti da 12 MP simulati a mano libera: somiglianza con la foto giusta | 37,2 dB | 41,1 dB |
| Scarto di allineamento mediano, HDR simulato a 12 MP | 0,37–0,39 px | 0,09–0,16 px |
| HDR a 12 MP: dettaglio fedele all'originale | 0,949 | 0,960 |
| Fuoco, 3 sequenze vere: nitidezza media | 29,3 / 17,7 / 14,5 | 30,8 / 19,2 / 14,8 |

### Verifiche
- **Test Core:** 357 superati su 357 con Swift 6.2.1 e 6.4.3 (Linux), 5 nuovi.
- **Codice C:** nessun errore con AddressSanitizer e UBSan sulle sequenze di prova.
- **Compilazione iOS:** riuscita su Codemagic, `Lumio-1.0.48.ipa` (57,79 MB); prove con i motori Apple senza test falliti.
- **iPhone (26 dicembre, 1.0.48, scatto automatico HDR di uno schermo acceso in una stanza buia):** non va ancora bene. Lo schermo esce quasi bianco e la stanza resta scura. Riprodotto al computer dalle miniature della schermata: il motore comprime male la luce quando una zona è molto più chiara del resto. Da capire anche le esposizioni scelte: servono gli scatti veri. Tempi, memoria e calore non sono misurati.
- **Per questo:** nella scheda «Salva il risultato», dopo uno scatto automatico, c'è «Condividi gli scatti»: le singole foto com'erano, senza la posizione. Se la posizione non si può togliere (RAW) non si condividono.

### Limiti
- Le sequenze vere usate qui sono pubbliche e fino a 3 MP; quelle da 12 MP sono simulate da una foto sola. Nessuna viene da LUMIO.
- Attorno a un oggetto molto vicino davanti a uno sfondo lontano può restare un alone leggero.
- Se il soggetto si muove dove il riferimento è bruciato, non c'è niente da cui copiarlo: serve il pennello.

## Fase 17 – «Scatta per me»: sceglie meglio e guida meglio (ramo `fase-17-occhio`, da `fase-16-fusione`)

| Difetto | Ora |
| --- | --- |
| Il modello conosce solo persone, animali e mezzi: un ponte o una chiesa erano «Soggetto», o non venivano scelti | L'IA di Apple già presente nell'iPhone (iOS 27, sul telefono, senza internet) vede il mirino con i riquadri numerati e dice quale fotografare e come si chiama (`SceneMind`, `SceneMarks`). Le posizioni restano quelle misurate dai rilevatori |
| Le cose piccole e lontane non entravano in gara | La prima lettura guarda anche cinque ritagli ingranditi (`SceneVision.closer`); li giudica solo l'IA |
| Prima di uno zoom 4× si chiedeva una precisione dell'1% del mirino | Prima dello zoom basta mirare; la precisione si chiede dopo, sulla foto vera |
| Tra 1× e il tele lo zoom si fermava a 2×, e poi «Avvicinati» | Si ritaglia fin quasi al tele; se non basta si accetta un soggetto più piccolo, fino a metà |
| Soggetto sbagliato: si doveva ricominciare | Un tocco sul mirino lo cambia, anche dove nessuno aveva visto niente. Gli altri soggetti trovati si vedono con il nome |
| Non si capiva chi fosse il soggetto | Il resto della scena è un po' più scuro |

Se l'IA di Apple è spenta, non risponde o non fa in tempo (10 secondi), LUMIO decide come prima. Sotto il nome del soggetto c'è scritto chi ha scelto e in quanto tempo.

### Verifiche
- **Test Core:** 375 superati su 375 con Swift 6.2.1 e 6.4.3 (Linux), 18 nuovi. L'IA nei test è finta: provano le regole, non la sua bravura.
- **Compilazione iOS:** riuscita su Codemagic, `Lumio-1.0.52.ipa` (57,86 MB) con le correzioni qui sotto; prove con i motori Apple senza test falliti.
- **iPhone, prima prova (26 dicembre, 1.0.51, uno scaffale con modellini):** l'IA ha risposto in **7,5 secondi**, oltre il limite di 6, quindi ha scelto LUMIO: tutto lo scaffale. La guida non arrivava mai a «pronto» e non scattava. Bontà delle scelte, calore e batteria non sono misurati.

### Corretto dopo la prima prova
| Difetto | Ora |
| --- | --- |
| Non scattava: il riquadro d'arrivo aveva una forma diversa dal soggetto seguito | Stessa forma, e si confronta la grandezza invece dei lati (`SubjectRanker`, `lock`) |
| In posizione, ma nessuna indicazione | Il limite di «pronto» e quello delle indicazioni sono lo stesso: fuori posizione c'è sempre un consiglio |
| «Avvicinati» senza fine | La grandezza la corregge lo zoom (`refit`); si chiede di camminare solo quando lo zoom è finito |
| IA lenta | Modello caricato entrando nella schermata, immagine e domanda più piccole, scelta usata prima dei nomi, altri rilevatori fermi mentre pensa. Il guadagno si vede solo sull'iPhone |
| Attesa al buio | Si vedono i candidati e se ne può toccare uno; con l'IA si aspetta fino a 10 secondi |

### Inquadrare un luogo (dopo la 1.0.52, **non ancora compilato né provato sull'iPhone**)
Quando il posto intorno conta (lo dice l'IA, oppure la scena è un paesaggio o un edificio) si cerca un'inquadratura, non solo un oggetto: `Composer.place` prova più finestre e tiene quella con il soggetto grande ma di lato, cielo sopra, terra o acqua sotto, e le persone piccole vicine tutte dentro. Un mezzo, un animale o una persona in un luogo restano più piccoli.
