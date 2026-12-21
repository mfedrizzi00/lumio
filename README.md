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

## Smart Frame – Auto Director (ramo `fase-5-smart-frame`, parte da `fase-5`)

Guida di inquadratura nel mirino, integrata nell'analisi del Coach esistente (nessuna riscrittura).

**Cosa fa davvero**
- **Analisi continua:** il Coach già presente riconosce viso, scena (paesaggio, animali, piante, cibo, tramonto) e punto che attira lo sguardo. Per Smart Frame si aggiungono: corpo (Vision), animali (Vision, solo se la scena è "Animali"), edifici (classificazione Vision) e un tracciamento del soggetto fotogramma per fotogramma (`VNTrackObjectRequest`, circa 8 volte al secondo, 3 se il telefono è caldo). La rilevazione completa si rifà ogni 2 secondi o se cambia il tipo di soggetto.
- **Tipo di foto:** ritratto, animale, paesaggio, edificio, dettaglio, scena generica (`SceneKind`). Una scena riconosciuta con fiducia sotto 50% viene ignorata e conta come "scena generica".
- **Riquadro:** giallo mentre guida, verde quando l'inquadratura è giusta; tratteggiato se il soggetto non è sicuro. È la parte di mirino da tenere: quando riempie lo schermo, la composizione è quella consigliata (soggetto sui terzi, viso con occhi sul terzo alto, grandezza del soggetto diversa per tipo di foto). Una linea tratteggiata va dal centro del mirino al riquadro.
- **Guida ai movimenti:** una frase alla volta, la più urgente: Spostati a destra / sinistra, Avvicinati, Allontanati, Inclina verso l'alto / il basso, Alza / Abbassa il telefono (per le persone), Ruota a sinistra / destra (livella). La frase cambia solo se resta uguale 0,7 secondi.
- **Obiettivi automatici:** 0,5× / 1× / tele solo se l'iPhone li ha (letti da `AVCaptureDevice`). Cambia solo se l'obiettivo attuale richiederebbe un ritaglio digitale oltre 2× o sotto 0,8×, e il motivo deve durare 1,2 s; dopo un cambio aspetta 4 s; dopo una scelta tua (zoom o tasti) aspetta 10 s. Non usa l'ultra-grandangolo per ritratti e animali (deformazione) né ultra/tele con poca luce (qualità peggiore) né il tele se il fuoco indica un soggetto vicino. Mai durante registrazione o fusione.
- **Posizione giusta:** riquadro verde, "Inquadratura perfetta", obiettivo in uso, suggerimento finale (solo azioni che l'app sa fare: tenere fermo, toccare per mettere a fuoco, orizzonte dritto, poca luce; usa anche il primo consiglio stabile del Coach se c'è).
- **Auto / manuale:** acceso di serie; il pulsante a mirino a sinistra della barra lo spegne in qualsiasi momento (resta salvato). Spento: nessun riquadro, nessun cambio di obiettivo, tutto come prima.
- **Fallback:** se non c'è soggetto, nessun riquadro e il messaggio "Cerco il soggetto"; dopo 1,5 s senza soggetto l'ultimo riquadro sparisce. Nessun servizio in rete, nessun costo.

**Cosa cambia per il resto dell'app (da sapere)**
- Con Auto Director acceso, la freccia dorata verso i terzi (`SubjectGuide`) e i consigli di composizione "Inquadra più a sinistra…" non compaiono, perché li sostituisce la guida nuova. I consigli sulla luce restano. Spento, tornano come prima.
- Il Coach vive solo nella scelta "AI Coach" della Home: nella fotocamera principale non ci sono pannello, consigli, voto dopo lo scatto né freccia verso i terzi. Anche Smart Frame esiste solo dentro "AI Coach" (lì si spegne con il suo tasto); nella fotocamera principale non c'è.
- Fusioni (HDR, focus stacking, notte): se l'unione riesce si salva in Foto **solo la foto unita**; gli originali si salvano solo se l'unione fallisce. L'AEB semplice (senza unione) salva ancora tutti gli scatti.
- Smart Frame c'è solo entrando da AI Coach e solo in foto. Non toccati: Video Pro, Cornice, Fotocamera Pro, pannello Coach, Regia.

**Limiti dichiarati**
- La distanza dal soggetto non si misura: si stima dalla grandezza nel mirino e, per il tele, dalla posizione del fuoco (soglia 0,35 non calibrata).
- "Spostati" e "Inclina" non si distinguono dall'immagine: per le persone si usa Alza/Abbassa, altrimenti Inclina.
- Direzione di "Ruota a sinistra/destra" dedotta dal segno della livella (da verificare sul telefono).
- Il tracciamento può perdere il soggetto se si muove molto: allora torna a "Cerco il soggetto" e riparte dalla rilevazione.
- Paesaggio e scena generica: il soggetto è poco affidabile, quindi non si chiede mai di allontanarsi e l'ingrandimento è limitato a 2×.

**Verifiche (21 dicembre 2026)**
- Superato: `swift test` su Linux, **62 test, 0 errori** (23 nuovi: tipo di scena, riquadro, terzi, guida ai movimenti, anti-sfarfallio, "perfetto" con isteresi, soggetto perso, suggerimento finale, scelta obiettivi: motivo che dura, cooldown, poca luce, ritratto senza ultra, tele assente, scelta utente rispettata).
- Superato: controllo di sintassi di tutti i file Swift.
- **Non eseguito: compilazione iOS completa con Xcode** (il runner Mac di GitHub non parte). Controllare con Codemagic; le parti a rischio di compilazione sono `Coach.swift` (Vision: `VNTrackObjectRequest`, `VNSequenceRequestHandler`, `VNRecognizeAnimalsRequest`), `CameraModel+Director.swift` e `SmartFrameViews.swift`.
- **Da provare sull'iPhone:** riquadro che segue il soggetto senza ritardi, passaggio a verde, frasi corrette nelle due direzioni (specie "Ruota"), cambio obiettivo automatico (e che non oscilli), calore del telefono dopo alcuni minuti, interruttore acceso/spento, convivenza con Coach e Regia.
