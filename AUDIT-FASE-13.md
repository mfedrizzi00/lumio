# LUMIO – Fase 13: report dell’audit

> Aggiornamento del 24 dicembre: I1–I5, I7, I8, I10–I16, C4 e M8 sono corretti nel codice. Vedi `CORREZIONI-FASE-13.md`.

24 dicembre 2026

LUMIO è completa nelle funzioni, ma non è pronta per l’App Store: restano 4 problemi critici e 16 importanti. Non ho trovato funzioni simulate, crash certi o punti in cui un originale venga sovrascritto.

Questo è solo un esame: il codice dell’app non è stato toccato. Il ramo è `fase-13-audit`, nato dalla Fase 12 con i colori dei video già corretti (`358f89c`).

## Decisioni da prendere

- [ ] **Quali problemi correggo.** Propongo prima I1–I5 (foto, spazio e copie), poi i video, poi l’App Store.
- [ ] **HDR, focus stacking e notte della fotocamera (I7).** Li porto sul motore di Focus Fusion, che è migliore?
- [ ] **Studio (I4).** Cancello la copia dell’originale quando chiudi senza modifiche?
- [ ] **App Store.** Nome definitivo, identificativo dell’app, account Apple Developer e lingue.
- [ ] **iPhone supportati.** Oggi basta iOS 18: va bene, o solo i modelli Pro recenti?

## Problemi critici

Tre bloccano la pubblicazione. Il quarto riguarda ogni video SDR esportato: è già corretto, ma non ancora confermato.

| N. | Problema | Dove | Proposta |
| --- | --- | --- | --- |
| C1 | Manca la dichiarazione privacy richiesta da Apple (`PrivacyInfo.xcprivacy`). LUMIO usa quattro famiglie di funzioni da dichiarare: preferenze, date dei file, spazio libero, tempo dall’accensione | `project.yml` | Aggiungere il file con i motivi d’uso |
| C2 | Nell’app non c’è l’informativa privacy, che Apple vuole raggiungibile da dentro l’app e nella scheda dello Store | Manca una schermata | Pagina «Informazioni e privacy», più un indirizzo web per informativa e assistenza |
| C3 | L’app non è distribuibile: IPA senza firma, identificativo provvisorio `com.personale.lumio`, versione mai impostata | `project.yml`, `codemagic.yaml` | Identificativo definitivo, numeri di versione, secondo flusso Codemagic firmato. Quello per SideStore resta |
| C4 | I video SDR di Video Studio uscivano slavati: un rosso (207, 45, 45) diventava (214, 65, 65) | `DevelopEngine.swift` | Già corretto in `358f89c`. Va confermato con la prossima compilazione |

## Problemi importanti

Li ho trovati leggendo il codice. I punti segnati «da misurare» sono rischi: serve l’iPhone per sapere quanto pesano.

### Foto, salvataggio e spazio

| N. | Problema | Dove | Proposta |
| --- | --- | --- | --- |
| I1 | Se il permesso di Foto è negato, dopo ogni scatto LUMIO dice «riprovo più tardi» ma non spiega il motivo. Le foto restano solo dentro l’app e si perdono disinstallandola | `PhotoVault.swift` | Avviso chiaro, pulsante Impostazioni, numero di foto in attesa |
| I2 | Se vai in un’altra app durante un salvataggio lungo, iOS può chiudere LUMIO. L’originale resta al sicuro | `PhotoVault.swift` | Terminare il lavoro quando iOS avvisa che il tempo è finito |
| I3 | Dopo l’esportazione il file resta nella cartella temporanea fino all’esportazione successiva. Con ProRes possono essere decine di GB | `VideoModel.swift`, `StudioModel.swift` | Cancellarlo dopo il salvataggio o la condivisione, e all’avvio |
| I4 | Lo Studio copia l’originale di ogni foto aperta, anche se non cambi nulla. Da Focus Fusion arriva un TIFF fino a circa 200 MB | `StudioProjects.swift` | Togliere la copia se chiudi senza modifiche |
| I5 | Progetti, copie e archivio finiscono nel backup di iCloud. Le cartelle interne si vedono e si possono cancellare dall’app File | `project.yml`, cartelle `studio`, `shots`, `video-studio` | Escludere dal backup ciò che si può rifare. In File solo le foto in attesa |
| I6 | Con la cornice la foto passa a 8 bit e sRGB. Un’esportazione «Display P3» o «TIFF 16 bit» perde colori senza dirlo | `FrameRenderer.swift` | Disegnare la cornice a 16 bit in P3 |
| I7 | HDR, focus stacking e notte della fotocamera usano un vecchio motore a 8 bit sRGB. HDR e stacking escono al massimo a 3600 px. Lo stacking non blocca esposizione e bianco | `Fusion.swift`, `CameraModel+MultiShot.swift` | Usare il motore di Focus Fusion, tenendo gli stessi pulsanti |
| I8 | Un video interrotto e illeggibile resta in attesa per sempre: si riprova a ogni avvio e occupa spazio | `CameraModel+Video.swift` | Controllarlo, dirlo e offrire di eliminarlo |
| I9 | Memoria da misurare: scorrendo molte foto a tutto schermo ognuna può tenere circa 17 MB. Le miniature arrivano fino a circa 420 MB | `PhotoViewer.swift`, `ShotStore.swift` | Liberare le foto lontane e limitare le miniature in MB |

### Video Studio

| N. | Problema | Dove | Proposta |
| --- | --- | --- | --- |
| I10 | Se un originale è su iCloud, il montaggio resta su «Apro…» senza avanzamento né Annulla. Uscendo in quel momento l’apertura continua | `VideoModel.swift`, `PhotoOriginals.swift` | Percentuale, Annulla e arresto vero |
| I11 | I salvataggi automatici partono in parallelo. Due molto vicini possono finire in ordine inverso e lasciare la versione vecchia | `VideoModel.swift` | Metterli in fila |

### Hardware

| N. | Problema | Dove | Proposta |
| --- | --- | --- | --- |
| I12 | In Video il pulsante del flash si accende ma non fa nulla: la torcia non è gestita | `CameraScreen.swift` | Collegare la torcia, oppure nasconderlo in Video |
| I13 | Su iPhone XS e XS Max il tele è 2×, ma LUMIO lo tratta come 4×: zoom e scritte sbagliati | `CameraModel+Session.swift` | Leggere il rapporto vero, o richiedere modelli più recenti |
| I14 | La Regia del Coach consiglia il tele anche dove non c’è | `Guide.swift` | Proporre solo gli obiettivi presenti |

### Revisione dell’App Store

| N. | Problema | Dove | Proposta |
| --- | --- | --- | --- |
| I15 | Il peso dei file si legge con una chiave non documentata di Foto (`fileSize`). Apple ammette solo funzioni pubbliche | `PhotoOriginals.swift` | Ricavarlo in altro modo, o mostrarlo solo quando è noto |
| I16 | L’app non dichiara l’italiano. I pulsanti di iOS possono comparire in inglese | `project.yml` | Impostare l’italiano come lingua di base |

## Miglioramenti consigliati

Nessuno blocca l’app.

### Per chi la usa

- **M1 – Testi più grandi.** Tutte le dimensioni piccole sono fisse (139 punti): chi ingrandisce i caratteri in iOS non vede differenza.
- **M2 – Risoluzione della foto.** Si scatta sempre alla massima dell’obiettivo. Utile scegliere tra 12, 24 e 48 MP dove esistono.
- **M3 – Ritorno alle schermate.** Da Focus Fusion allo Studio si torna alla Home e il risultato non è più ritoccabile. La Libreria riparte dall’alto.
- **M4 – HDR nelle foto esportate.** Lo Studio non conserva la parte HDR delle foto iPhone.
- **M5 – Esportazione video in secondo piano.** Oggi si ferma se lasci LUMIO. Le versioni recenti di iOS offrono un modo da valutare.
- **M6 – Accesso a poche foto.** Con l’accesso limitato manca il comando per cambiare quali foto LUMIO vede.
- **M7 – Pubblico più largo.** Mancano fotocamera frontale e Live Photo: chi scarica una fotocamera può aspettarsele.

### Robustezza e pulizia

- **M8 – Tempo massimo sugli scatti multipli.** Se iOS non risponde a metà sequenza, i comandi della fotocamera possono restare bloccati. Focus Fusion ha già questa protezione.
- **M9 – Avvisi di calore.** Un cambio di temperatura può cancellare un altro avviso ancora valido.
- **M10 – Codice inutilizzato.** La scheda dei vecchi consigli rapidi, l’interruttore `coach` nei profili e altre sei funzioni non sono più collegate. Si tolgono solo con il tuo via libera.
- **M11 – Codice ripetuto.** Il salvataggio in Foto è scritto tre volte e la condivisione due. Ci sono altri sei blocchi quasi uguali.
- **M12 – Avvisi del compilatore.** Due in `VideoExporter.swift` diventerebbero errori con Swift 6. La mappa usa una funzione superata (`placemark`).
- **M13 – Riferimenti ad altre app.** Commenti e README citano un'app di terzi, e il repository è pubblico.

## Funzioni già complete

Tutte le sezioni sono scritte per intero. «Provato» qui vuol dire con i test o su un Mac: le prove sull’iPhone sono nella sezione dopo.

| Sezione | Cosa c’è | Cosa è provato | Punti aperti |
| --- | --- | --- | --- |
| Camera Pro | Auto, Pro, Video, ƒ variabile, RAW, ProRAW, AEB, macro, profili, aiuti nel mirino, GPS | Regole di esposizione, obiettivi, formati video e profili | I1, I2, I7, I8, I12, I13 |
| LUMIO DIRECT | Analisi, guida, scelta dell’obiettivo, ricontrollo prima dello scatto. Scatta solo se premi | 36 test e rilevatori Apple su 9 immagini | Nessuno |
| AI Coach | Consigli misurati, applica e annulla, regia, lezioni, giudizio dopo lo scatto | Regole e lezioni. Senza Apple Intelligence usa regole locali e lo dice | I14 |
| Library Pro | Album, raccolte, ricerca, mappa, stelle, confronto, zip, eliminazione sicura | 24 test, compreso un archivio rovinato | I9, I15 |
| Photo Studio Pro | Luce, colore, HSL, curve, maschere, geometria, preset, cornice, cronologia, esportazione | Test, più motore Apple: strumenti, RAW, metadati e GPU | I4, I6 |
| Focus Fusion | Sequenza automatica, HDR, stacking, mappa, correzione a mano | Test, più lettura e scrittura dei file su Mac | I4 |
| Video Studio Pro | Tagli, velocità, suono, titoli, LUT, Log, HDR, maschere, stabilizzazione, esportazione | 36 test, più quattro esportazioni vere su Mac | C4, I3, I10, I11 |
| Home e navigazione | Tutte le sezioni raggiungibili, ritorni gestiti | Controllo del codice e compilazione iOS | M3 |

### Come lavorano insieme

- **Un solo motore di colore** per Studio, Libreria, Focus Fusion e Video Studio: anteprima ed esportazione usano gli stessi passaggi. Una modifica lì tocca tutti e quattro, quindi va riprovata ovunque.
- **Gli originali non si toccano.** Studio, Fusion e Video Studio scrivono sempre file nuovi.
- **Un solo archivio** collega scatti, progetti ed esportazioni. Se una foto sparisce da Foto la voce viene segnata.
- **Posizione.** Le coordinate non partono mai da sole. La mappa di Apple si apre solo dopo un avviso.
- **Hardware.** Obiettivi, formati, fps, codec, macro, bracketing e ƒ si leggono dal telefono. Le eccezioni sono I12, I13 e I14.

## Verifiche fatte

| Verifica | Risultato |
| --- | --- |
| Test Core, Swift 6.2.1 e 6.4.3 | 273 superati su 273 |
| Accessi contemporanei alla memoria (Thread Sanitizer) | Nessun conflitto nei 273 test |
| Errori di memoria in Swift e C (Address Sanitizer, Valgrind) | Nessun errore, nessuna perdita |
| Analisi statica del codice C | 8 avvisi, tutti smentiti da Valgrind |
| Righe Core coperte dai test | 91,8%. Le più scoperte: zebra e peaking, consigli, lezioni e regole del Coach (51–59%) |
| Compilazione iOS su Codemagic | Riuscita su `a5c256c`, il commit prima della correzione dei colori |
| Prove con i motori Apple su Mac | 12 su 12, sullo stesso commit |

## Test mancanti

I test automatici coprono la logica. Fotocamera, schermate e permessi si possono provare solo a mano.

### Serve un vero iPhone

- [ ] **Permessi:** negare Foto, fotocamera, microfono e posizione, poi usare ogni sezione
- [ ] **Interruzioni:** chiamata, blocco schermo e cambio di app durante foto, HDR, video ed esportazione
- [ ] **RAW e ProRAW:** scatto, luogo, apertura nello Studio, esportazione, condivisione
- [ ] **DIRECT:** scelta del soggetto, cambio di obiettivo, blocco dello scatto se non sei in posizione
- [ ] **Focus Fusion:** precisione del fuoco, soggetti mossi, calore dopo più sequenze
- [ ] **Video:** 4K a 120 fps, Log, HDR, ProRes, microfoni esterni, spazio quasi finito
- [ ] **Video Studio:** colori rispetto all’originale, sincronia del suono, montaggio lungo in 4K
- [ ] **Memoria:** scorrere 200 foto a tutto schermo con una Libreria di migliaia di foto
- [ ] **iCloud:** aprire foto e montaggi con originali non scaricati, anche senza rete
- [ ] **Accessibilità:** VoiceOver nelle azioni principali
- [ ] **Altri modelli:** un iPhone senza tele e uno con iOS 18. La revisione può provarla anche su iPad

### Serve un Mac (Codemagic)

- [ ] Compilazione iOS e prova dei colori su `358f89c`, HDR compreso
- [ ] Compilazione firmata e caricamento su TestFlight
- [ ] Controllo delle perdite di memoria nell’app con Instruments
- [ ] Prove automatiche delle schermate nel simulatore, oggi assenti
- [ ] Suono in esportazione: le quattro esportazioni di prova sono mute

## Fonti

- [Linee guida per la revisione delle app, Apple](https://developer.apple.com/app-store/review/guidelines/): funzioni pubbliche (2.5.1), uso su iPad (2.4.1), informativa nell’app (5.1.1)
- [Requisiti SDK per l’invio, Apple](https://developer.apple.com/news?id=k1mtkt1k): da aprile 2027 serve l’SDK di iOS 27. LUMIO si compila già con Xcode 27.2
- [Dichiarazione privacy, documentazione Microsoft](https://learn.microsoft.com/dotnet/maui/ios/privacy-manifest): famiglie di funzioni e rischio di rifiuto. La pagina di Apple non era raggiungibile durante l’audit
