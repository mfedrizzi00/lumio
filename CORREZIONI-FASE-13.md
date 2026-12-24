# LUMIO – Fase 13: prima serie di correzioni

24 dicembre 2026 · ramo `fase-13-correzioni`, separato da `main`. I numeri (I1, I2…) sono quelli di `AUDIT-FASE-13.md`.

**In breve:** i 14 problemi richiesti sono corretti nel codice. L'app compila per iOS su Codemagic e i test automatici passano. **Nulla di questa serie è ancora stato provato su un iPhone.**

## Prima di installare

- I tuoi progetti (Studio, Video Studio, preset) vengono spostati una volta sola in una cartella interna. Se dopo reinstalli una versione **precedente**, non li vedrà. Tornando a questa ricompaiono.
- Per sicurezza, prima copia sul computer le cartelle `studio`, `video-studio` e `preset` dall'app File, in LUMIO.

## Che cosa è cambiato

### Priorità 1 – Foto e archiviazione

| N. | Ora |
| --- | --- |
| I1 | Se manca il permesso di Foto, il messaggio lo dice. Un avviso nella fotocamera mostra quanti scatti aspettano e apre le Impostazioni. In Libreria, nelle impostazioni, c'è la sezione «In attesa di Foto» con Riprova. Una foto entra in Libreria solo dopo che il suo file è scritto |
| I2 | Salvataggi di foto, video, Studio, Fusion e montaggi chiedono tempo a iOS quando esci dall'app, e si chiudono bene se il tempo finisce |
| I3 | Il file esportato si cancella dopo il tentativo di salvataggio in Foto. Dopo una condivisione si aspettano 2 minuti, perché un'altra app può ancora copiarlo. All'avvio si tolgono gli avanzi. Si cancellano solo file nelle cartelle di esportazione di LUMIO |
| I4 | Guardare una foto nello Studio non la copia più. La copia si scrive al primo cambiamento, oppure subito se la foto non esiste altrove (risultato di Focus Fusion). I progetti già presenti non si toccano |
| I5 | Nel backup: progetti, montaggi, preset, archivio, scatti in attesa. Fuori: copie ridotte, miniature, esportazioni. Nelle impostazioni della Libreria vedi quanto pesa ogni parte |

**Liberare spazio** è una scelta tua: un pulsante toglie i progetti mai modificati, dopo conferma. LUMIO ne toglie uno solo se in Foto, su questo iPhone, c'è lo stesso file identico. Se non può verificarlo, lo tiene.

### Priorità 2 – Fotocamera e Fusion

**I7: integrato.** HDR e Focus stacking usano il motore di Focus Fusion, con gli stessi pulsanti.

| | Prima | Ora |
| --- | --- | --- |
| Risoluzione | massimo 3600 px | quella degli scatti, 12 MP. Scende solo se manca memoria |
| Colori | 8 bit, sRGB | calcolo a 16 bit, file HEIF a 10 bit in Display P3 |
| Allineamento | solo spostamento | anche rotazione, scala e prospettiva |
| Soggetti mossi (HDR) | non gestiti | riconosciuti |
| Esposizione nello stacking | libera di cambiare | tempo, ISO, diaframma e bianco bloccati |
| Attese | tempo fisso | conferma dell'iPhone, con un tempo massimo |

Si salva solo la foto unita, come hai chiesto. Se l'unione non riesce si salvano gli originali. La notte su cavalletto usa ancora il metodo di prima, a 8 bit: è una media di 8 pose, un lavoro diverso.

### Priorità 3 – Video Studio

| N. | Ora |
| --- | --- |
| I8 | Di una registrazione interrotta si salva la parte leggibile. Se il file non si legge, va in `da-salvare/interrotti` e non si riprova più. Lo elimini tu dalle impostazioni della Libreria |
| I10 | Il montaggio si apre subito. Gli originali su iCloud arrivano dopo, con percentuale e Annulla. Uscendo si ferma tutto. L'esportazione aspetta che ci siano tutti |
| I11 | I salvataggi sono in fila, nell'ordine in cui li chiedi |
| C4 | **Colori SDR confermati** con i motori Apple: rosso (207, 45, 45) → (206, 44, 44), prima (214, 65, 65). HDR identico prima e dopo |

### Priorità 4 – Compatibilità

| N. | Ora |
| --- | --- |
| I12 | In Video il pulsante del lampo diventa la luce continua, anche mentre registri. Si spegne uscendo e segue lo stato vero, per esempio se iOS la spegne per il calore |
| I13 | L'ingrandimento del tele si legge dalla tripla o dalla doppia fotocamera, o dagli angoli di campo |
| I14 | La Regia propone solo obiettivi presenti |
| I15 | Tolta la chiave non documentata. Il peso di una foto importata si conosce quando ne apri le informazioni. Ordinando per peso, quelle senza dato vanno in fondo e LUMIO lo dice |
| I16 | L'italiano è la lingua dichiarata: anche i pulsanti di iOS la seguono |

### Trovato durante le prove

I motori Apple su Mac hanno rifiutato di scrivere HEIF nelle prove con qualità 100%. Ora LUMIO riprova al 97%, e l'unione della fotocamera ripiega sul JPEG piuttosto che perdersi.

## Test

Versione compilata e provata: commit `9fc5e8c`. Dopo sono cambiati solo i testi di questo report e dell'audit.

### Superati

| Prova | Risultato |
| --- | --- |
| Test Core con Swift 6.2.1 e 6.4.3 | 290 su 290 (17 nuovi) |
| Core in modalità Swift 6 | compila |
| Progetto Xcode | nessun sorgente mancante, lingua italiana presente |
| Compilazione iOS su Codemagic, Xcode 27.2 | riuscita, IPA creata |
| Prove con i motori Apple su Mac | 16 su 16, 4 nuove. Lo stacking di prova risulta 1,8 volte più nitido dello scatto migliore |

I test nuovi controllano: spostamento delle cartelle (anche se bloccato o con doppioni), pulizia dei file di passaggio, video illeggibili, progetti non modificati, ordine dei salvataggi, rapporto del tele, obiettivi, doppioni in Libreria, risoluzione dell'unione. Su Mac: HDR, stacking, scatti di scene diverse e scrittura HEIF.

### Non eseguiti: serve il tuo iPhone

- [ ] Aprire LUMIO: progetti dello Studio, montaggi e preset ci sono ancora tutti
- [ ] Negare Foto, scattare, leggere l'avviso, ridare il permesso: gli scatti arrivano
- [ ] Scattare o fermare un video e passare subito a un'altra app
- [ ] HDR e Focus stacking: nitidezza, colori, risoluzione, tempo di attesa
- [ ] Stacking con diaframma scelto a mano: la luce non cambia tra gli scatti
- [ ] Ricevere una chiamata mentre registri
- [ ] Luce in Video: accendere, cambiare obiettivo, registrare, uscire
- [ ] Montaggio con un originale su iCloud, anche senza rete
- [ ] Esportare un video, salvarlo e condividerlo; poi controllare lo spazio nelle impostazioni della Libreria
- [ ] Aprire una foto nello Studio senza modificarla: non deve comparire tra i progetti
- [ ] Un iPhone con tele diverso o senza tele, se ne trovi uno

## Problemi ancora aperti

- **I6** – Con la cornice la foto esce a 8 bit e sRGB.
- **I9** – Memoria di visore e miniature: da misurare sull'iPhone.
- **C1, C2, C3** – Privacy, identificativo, firma e App Store: rimandati, come hai chiesto.
- **M1–M13** – Miglioramenti consigliati dell'audit. M8 (tempo massimo sugli scatti multipli) è fatto.
- **Foto importate prima** – I pesi già letti restano; per le nuove il dato arriva aprendole.
- **Video registrati e mai chiusi** – Se LUMIO viene chiusa di colpo, si recupera solo ciò che iOS aveva già scritto nel file.
