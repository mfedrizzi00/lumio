# LUMIO Fasi 3 e 4: materiale di prova e gara dei modelli AI

24–25 dicembre 2026

## In breve

**Avevi ragione a voler guardare oltre i modelli piccoli.** Nella prova fatta qui, D-FINE X trova molti più soggetti di Small, anche lontani. Per l’App Store però il limite vero è la licenza: taglia fuori YOLO, RF-DETR XL e 2XL e altri modelli molto precisi.

**Nessun modello è scelto.** Questa è la proposta da provare sul tuo iPhone:

1. **I due favoriti sono RF-DETR Large (61 MB) e D-FINE X addestrato solo su COCO (124 MB).** Hanno entrambi licenza Apache 2.0. Il primo non l’ho ancora potuto misurare.
2. **Un solo modello da scaricare**, usato per la scena intera e per i dettagli ingranditi. Luce, linee, composizione e inseguimento li fanno iOS e i nostri calcoli.
3. **Il modello lavora solo nello sguardo iniziale** e poi libera la memoria. Così si può usare anche un modello pesante.
4. **Le tue foto non lasciano i tuoi dispositivi.** Si annotano con una pagina che funziona senza internet, già pronta, e la gara si corre sull’iPhone.

### Che cosa decidere

- [ ] Approvare il piano della Fase 3 e cominciare a fotografare
- [ ] Farmi preparare il banco di prova in Misure, con il solo Vision (Fase 3B)
- [ ] Allegarmi i pesi di RF-DETR Small, Medium e Large, oppure autorizzare Codemagic a scaricarli
- [ ] Lasciare fuori RF-DETR XL e 2XL, come propongo, oppure chiedere a Roboflow le condizioni per un’app

## Modelli valutati

**Un modello più grande serve davvero.** Con la stessa licenza e gli stessi dati, D-FINE X trova il 78% dei veicoli e il 73% delle persone. Small si ferma al 67 e al 57%.

![Soggetti trovati da ogni modello](soggetti-trovati.png)

Misurato qui il 24 e 25 dicembre 2026 su un computer: 60 foto VisDrone da drone, 932 veicoli e 310 persone, circa 8 riquadri per foto. Non sono misure su iPhone.

- **Il vantaggio di X su Small non è un caso:** tra 6 e 18 punti sui veicoli, tra 12 e 20 sulle persone.
- **Passare da Small a Large rende poco:** 5 punti sui veicoli. Sulle persone la differenza può essere casuale.
- **Sui soggetti più lontani**, tra 24 e 40 pixel, X trova il 59% dei veicoli e il 52% delle persone. Small il 47 e il 33%.
- **Limite:** sono foto da drone, molto diverse dalle tue. La prova dice quale dimensione vale la pena portare in gara, non chi vincerà. RF-DETR manca perché da qui non riesco a scaricarne i pesi.

### Precisione pubblicata dagli autori

«COCO» è la prova standard internazionale: più alto è meglio. «Piccoli» è lo stesso voto solo sugli oggetti piccoli. Il tempo è su una scheda NVIDIA T4, **non su iPhone**.

| Modello | Pesi (milioni) | Ingresso (pixel) | COCO | Piccoli | Tempo su T4 |
| --- | --- | --- | --- | --- | --- |
| RF-DETR Nano | 30,5 | 384 | 48,4 | 25,2 | 2,3 ms |
| RF-DETR Small | 32,1 | 512 | 53,0 | 32,0 | 3,5 ms |
| RF-DETR Medium | 33,7 | 576 | 54,7 | 36,1 | 4,4 ms |
| RF-DETR Large | 33,9 | 704 | 56,5 | non trovato | 6,8 ms |
| RF-DETR XL | 126,4 | 700 | 58,6 | non trovato | 11,5 ms |
| RF-DETR 2XL | 126,9 | 880 | 60,1 | 43,2 | 17,2 ms |
| D-FINE Small, COCO | 10,2 | 640 | 48,5 | 29,1 | 3,5 ms |
| D-FINE Medium, COCO | 19,2 | 640 | 52,3 | 33,2 | 5,6 ms |
| D-FINE Large, COCO | 31 | 640 | 54,0 | 36,5 | 8,1 ms |
| **D-FINE X, COCO** | 62 | 640 | 55,8 | 37,3 | 12,9 ms |
| D-FINE Large, con Objects365 | 31 | 640 | 57,3 | 40,6 | 8,1 ms |
| D-FINE X, con Objects365 | 62 | 640 | 59,3 | 42,3 | 12,9 ms |
| YOLO26 Medium | 20,4 | 640 | 53,1 | non trovato | 4,4 ms |
| YOLO26 X | 55,7 | 640 | 57,5 | non trovato | 9,6 ms |
| RT-DETRv4 Large | 31 | 640 | 55,4 | 37,1 | 8,1 ms |
| DEIMv2 X | 50,3 | 640 | 57,8 | non cercato | 13,8 ms |
| ECDet X, con Objects365 | 49 | 640 | 59,9 | non cercato | 12,7 ms |

RF-DETR Large e D-FINE X hanno un voto COCO quasi uguale, ma RF-DETR pesa la metà e guarda a risoluzione più alta. È il motivo per cui i suoi pesi sono il pezzo mancante più importante.

### Altri modelli esaminati

| Modello | Esito | Motivo |
| --- | --- | --- |
| YOLOE e YOLO-World, cercano qualsiasi parola | Esclusi | Licenze AGPL e GPL |
| Grounding DINO | Escluso | Licenza Apache, ma da [172 milioni di pesi](https://playground.roboflow.com/models/task/open-vocabulary-object-detection): almeno 340 MB |
| RF-DETR Seg, disegna il contorno dei soggetti | Riserva | Apache in tutte le misure, 65–70 MB. Utile per la composizione, se il contorno di Vision non basta |
| Depth Anything V2 Small, profondità | Riserva | Circa 50 MB, solo se LiDAR e indizi non bastano |

## Licenze

Il limite più forte non è l’iPhone, è la licenza. Diversi dei modelli più precisi non si possono mettere in un’app chiusa sull’App Store senza un accordo a pagamento. Testi letti il 24 dicembre 2026. Non sono un avvocato: prima della pubblicazione serve un parere legale.

| Modello | Licenza di codice e pesi | Nell’App Store, a codice chiuso | Prove private |
| --- | --- | --- | --- |
| RF-DETR Nano, Small, Medium, Large | [Apache 2.0](https://github.com/roboflow/rf-detr) | **Sì**, resta aperta la domanda sui dati | Sì |
| RF-DETR Seg, tutte le misure | [Apache 2.0](https://github.com/roboflow/rf-detr) | **Sì**, stessa domanda sui dati | Sì |
| RF-DETR XL e 2XL | [Platform Model License 1.0](https://pypi.org/project/rfdetr-plus/) | **No**, salvo contratto Enterprise. Gli usi fuori dal cloud Roboflow [richiedono un’aggiunta a pagamento](https://roboflow.com/licensing) | Solo con un account Roboflow in regola |
| D-FINE, addestrato solo su COCO | [Apache 2.0](https://github.com/Peterande/D-FINE) | **Sì**, resta aperta la domanda sui dati | Sì |
| D-FINE, addestrato anche su Objects365 | Apache 2.0, ma gli autori [avvertono](https://github.com/Peterande/D-FINE) di non considerare i pesi liberi per uso commerciale | **No**, finché non c’è un chiarimento scritto | Sì |
| YOLO11 e YOLO26 di Ultralytics | [AGPL 3.0](https://www.ultralytics.com/license) | **No**, a meno di aprire tutto il codice di LUMIO o comprare la licenza Enterprise. Vale anche per un modello riaddestrato da noi | Sì |
| RT-DETRv4 | [Apache 2.0](https://github.com/RT-DETRs/RT-DETRv4) | Da chiarire: è addestrato imitando DINOv3, che ha condizioni di Meta | Sì |
| DEIMv2 | [Licenza propria, solo uso non commerciale](https://github.com/Intellindust-AI-Lab/DEIMv2/blob/master/LICENSE.md) | **No**, salvo accordo | Sì, per valutazione |
| EdgeCrafter ECDet | [Licenza propria, solo uso non commerciale](https://github.com/Intellindust-AI-Lab/EdgeCrafter/blob/main/LICENSE.md) | **No**, salvo accordo | Sì, per valutazione |
| Apple Vision | Parte di iOS | **Sì** | Sì |

### La domanda aperta vale anche per RF-DETR

Anche RF-DETR [è pre-addestrato su Objects365](https://arxiv.org/html/2511.09554v2), lo stesso insieme di foto che crea il dubbio su D-FINE. La differenza è che Roboflow dichiara i suoi pesi utilizzabili in prodotti commerciali, mentre gli autori di D-FINE dicono il contrario dei propri. Il rischio quindi è più basso, non nullo.

Il repository di LUMIO oggi è pubblico, ma non dichiara nessuna licenza. Pubblicare il codice non basta quindi a rispettare la AGPL: servirebbe adottarla per tutta l’app.

## Core ML e iPhone 18 Pro

**Sul tuo iPhone nessuno di questi modelli è ancora stato misurato.** I dati pubblicati su altri dispositivi Apple dicono però che anche i modelli grandi possono essere abbastanza veloci per lo sguardo iniziale.

### Quanto pesano, convertiti

| Modello | Core ML a 16 bit | Come lo so | Dove gira |
| --- | --- | --- | --- |
| RF-DETR Nano, Small, Medium | 54, 57, 60 MB | Convertiti qui: struttura vera, pesi casuali | Neural Engine e grafica, secondo gli autori |
| **RF-DETR Large** | **61 MB** | Convertito qui: struttura vera, pesi casuali | Come sopra |
| RF-DETR XL, 2XL | circa 253, 254 MB | Calcolo: due byte per peso | Provati dagli autori solo su Mac |
| D-FINE Small, Medium, Large | 21, 39, 62 MB | Convertiti qui con i pesi veri | Solo grafica e processore. Small a 16 bit si è rotto sul Neural Engine di un Mac |
| D-FINE Small, Medium, Large, versione mista | 32, 52, 81 MB | Convertiti qui con i pesi veri | Small provato su Mac: corretto ovunque. Gli altri da provare |
| D-FINE X | 124 MB, mista 146 | Convertito qui con i pesi veri | Da provare |
| YOLO26 Small, Medium, Large, X | 19, 41, 50, 112 MB | [Pubblicato](https://github.com/ultralytics/ultralytics/blob/main/docs/en/integrations/coreai.md) nel formato Core AI | Neural Engine |

RF-DETR Large pesa solo 4 MB più di Small. La differenza vera è il calcolo: guarda l’immagine a 704 pixel invece di 512.

### Velocità pubblicate su dispositivi Apple

Sono misure degli autori, su dispositivi diversi dal tuo e con metodi diversi. Non si possono confrontare tra loro riga per riga.

| Modello | Dispositivo | Tempo per immagine | Fonte |
| --- | --- | --- | --- |
| YOLO26 X | iPhone 17 Pro | 12–21 ms, secondo il formato | [Ultralytics](https://www.ultralytics.com/blog/core-ai-vs-core-ml-yolo26) |
| YOLO26 Medium | iPhone 17 Pro | 5–12 ms | [Ultralytics](https://docs.ultralytics.com/integrations/coreml) |
| RF-DETR Nano | iPhone 13 | 30–52 ms | [Roboflow](https://github.com/roboflow/rf-detr/blob/develop/docs/exports/coreai.md) |
| RF-DETR Nano | Mac M4 Max, grafica | 7 ms | [Roboflow](https://github.com/roboflow/rf-detr/blob/develop/docs/learn/speed/apple-silicon.md) |
| RF-DETR Small | Mac M4 Max, grafica | 10 ms | come sopra |
| RF-DETR Large | Mac M4 Max, grafica | 16 ms | come sopra |
| RF-DETR Large | Mac M4 Max, con Neural Engine | 56 ms | come sopra |
| RF-DETR 2XL | Mac M4 Max, grafica | 41 ms | come sopra |
| D-FINE, tutte le misure | nessun dispositivo Apple | non trovato |  |

RF-DETR sul Mac è più veloce sulla **grafica** che sul Neural Engine, da Small in su. Il tuo iPhone ha [due Neural Engine da 16 core e 7 core grafici](https://www.apple.com/ph/iphone-18-pro/specs/): quale convenga lì si può solo misurare.

### Il tempo a disposizione

Calcolo dai dati della Fase 2: l’attesa dopo Avvia è di 2,5 secondi. Tolti 0,3 s per la foto e 0,15 per Vision, restano circa 2 secondi per 7 sguardi: la scena e 6 riquadri. Sono **circa 290 ms a sguardo**.

Una stima prudente: RF-DETR Nano su iPhone 13 è da 4 a 8 volte più lento che su M4 Max. Con lo stesso rapporto Large starebbe tra 70 e 125 ms. Rientrerebbe, anche su un telefono molto più vecchio del tuo. **È una stima da confermare**, non una misura.

### Requisiti previsti

| Risorsa | RF-DETR Small o Large | D-FINE X | Modelli da 250 MB | Tipo di valore |
| --- | --- | --- | --- | --- |
| Spazio in più nell’app | 57–61 MB | 124–146 MB | circa 253 MB | misurato, tranne l’ultimo |
| Memoria, almeno | 57–61 MB più i dati di lavoro | 124–146 MB più i dati di lavoro | oltre 253 MB | stima. Si misura nella Fase 4 |
| Margine rimasto dalla Fase 2 | circa 85 MB | circa 85 MB: non basta senza liberare altra memoria | non basta: servirebbe liberare il resto | stima |
| Primo caricamento | 4–10 s su Mac con il Neural Engine, meno di 1 s con la grafica | non noto | non noto | pubblicato dagli autori |
| Calore | basso, se lavora 2 secondi per volta | da verificare: fa molti più calcoli | da verificare | stima |
| Batteria | non stimabile | non stimabile | non stimabile | iOS dà solo scatti del 5% |

Il primo caricamento lungo avviene una volta sola, poi iOS conserva il modello preparato. Va fatto all’installazione, non dopo Avvia.

### Core AI, la novità di iOS 27

Apple ha introdotto **Core AI**, un sistema nuovo accanto a Core ML, che funziona da iOS 27. Il tuo iPhone lo ha. Per YOLO26 X su iPhone 17 Pro è [più veloce di circa un terzo](https://www.ultralytics.com/blog/core-ai-vs-core-ml-yolo26). Ha però difetti noti sul Neural Engine e LUMIO oggi parte da iOS 18. Propongo **Core ML come base** e Core AI come seconda prova sul modello finalista.

## Architettura multimodello consigliata

Le sei funzioni restano tutte, ma serve **un solo modello da scaricare**. Il resto lo fanno iOS e i nostri calcoli.

![Architettura proposta](architettura.png)

### Perché non sei modelli

| Funzione | Scelta | Perché |
| --- | --- | --- |
| A. Scena | Vision, calcoli nostri, LiDAR | Luce, colori e linee si misurano: un modello aggiungerebbe solo un’opinione. Per la profondità lontana c’è una riserva, Depth Anything V2 Small, circa 50 MB |
| B. Oggetti | Il rilevatore vincitore della gara | È l’unico punto dove oggi LUMIO è debole |
| C. Soggetti piccoli | **Lo stesso rilevatore di B**, sui riquadri | Un secondo modello farebbe lo stesso lavoro due volte |
| D. Architettura | Indizi e Vision sul ritaglio | Nessun rilevatore pubblico della gara conosce edifici, torri o statue. Se sulle tue foto non basta, si addestra una versione del vincitore con Open Images, che li contiene |
| E. Composizione | Calcoli nostri | Non ho trovato un modello pronto per iPhone con licenza adatta |
| F. Fotografo | Calcoli nostri | Sono regole: devono essere prevedibili e provabili |

**Trattori.** Nei nomi dei modelli in gara il trattore non c’è. Il rilevatore può dire «veicolo», poi Vision prova il nome sul ritaglio, perché nel suo elenco «trattore» esiste. Quanto spesso ci riesce lo diranno le tue foto.

### Uso selettivo

- **Il modello si carica all’ingresso in «Scatta per me»** e si libera quando la composizione è scelta. Durante la guida lavora solo l’inseguimento.
- **Un modello pesante non viene scartato per questo.** Se è lento ma preciso, può guardare solo la scena e i 2–3 riquadri più promettenti.
- **Con il telefono tiepido** i riquadri scendono da 6 a 3. Con il telefono caldo resta solo Vision. In stato critico ci si ferma senza scattare.
- **Neural Engine, grafica o processore** non si decide a tavolino: si misurano tutte le combinazioni per ogni modello.

## Fase 3: il materiale di prova

Servono circa 200 foto e 20 video tuoi, scattati dal vivo. La pagina per annotarle e i programmi che dividono i gruppi e calcolano i punteggi sono già pronti nello ZIP.

### Che cosa fotografare

Una foto può valere per più categorie: un trattore lontano dietro un albero conta per tre.

| Categoria | Foto, almeno | Video | Che cosa variare |
| --- | --- | --- | --- |
| Automobili, camion, altri veicoli | 35 | 4 | Davanti, dietro, di lato, fermi e in moto |
| Trattori e macchine agricole | 30 | 4 | In campo, al lavoro, con rimorchio, nel capannone |
| Animali | 30 | 4 | Non solo cani e gatti: mucche, cavalli, pecore, uccelli |
| Edifici e monumenti | 25 | 1 | Chiese, torri, castelli, cascine |
| Statue e dettagli architettonici | 25 | 1 | Portali, campane, stemmi, decorazioni in alto |
| Paesaggi e tramonti | 25 | 2 | Alba, mezzogiorno, tramonto, nebbia |
| Scene senza un soggetto interessante | 20 | 2 | Muri, asfalto, erba, stanze vuote |
| Persone | 10 | 2 | Solo chi è d’accordo |
| **Totale** | **200** | **20** |  |

Dentro queste 200, almeno: 50 con un soggetto lontano, 40 con un soggetto in parte nascosto, 40 con più soggetti, 25 con poca luce.

### Come scattare

1. Fotocamera di LUMIO, formato **JPEG**, con «Salva posizione GPS nelle foto» spento. LUMIO scatta a 48 MP: la gara riduce tutto a 12, come farà l’esplorazione. I browser su Windows non aprono gli HEIC.
2. Sempre dal vivo. Mai uno schermo o una stampa.
3. Al massimo 3 foto della stessa scena, da punti diversi. Ripeti 20 scene sia a 1× sia con il tele.
4. Video da 10–20 secondi, con il soggetto che entra, si nasconde o si allontana.
5. Niente ritocchi e niente ritagli.

### I tre gruppi

| Gruppo | Foto | Video | A che cosa serve |
| --- | --- | --- | --- |
| Sviluppo e calibrazione | 100 | 10 | Fissare le soglie e correggere |
| Verifica | 50 | 5 | Confrontare i modelli |
| Test finale, sigillato | 50 | 5 | Il giudizio. Si apre una volta sola |

Il programma divide per **scena**, non per foto. Tutto ciò che viene dallo stesso luogo nello stesso giorno resta insieme. Se i gruppi non si possono fare senza rompere questa regola, si ferma e lo dice. Dopo la divisione scrive un’impronta di ogni file sigillato: se qualcosa cambia, si vede.

### Che cosa si annota

| Voce | Valori |
| --- | --- |
| Tipo di soggetto | Auto, camion, autobus, moto o bici, trattore, macchina agricola, altro veicolo, persona, cane, gatto, bovino, cavallo, pecora o capra, uccello, altro animale, edificio, torre o campanile, statua, dettaglio architettonico, elemento del paesaggio, altro |
| Posizione | Un riquadro disegnato attorno al soggetto |
| Dimensione | Calcolata dal riquadro, in pixel, riportata a una foto da 12 MP |
| Distanza indicativa | Vicino (meno di 10 m), medio (10–50), lontano (50–200), lontanissimo (oltre), non so |
| Visibilità | Intero, in parte nascosto, quasi tutto nascosto, tagliato dal bordo |
| Difficoltà | Facile, media, difficile |
| Soggetto migliore | Quello che fotograferesti tu, oppure nessuno |
| Per tutta la foto | Luogo, giorno, luce, vale la pena fotografarla |

Si annotano **tutti** i soggetti dell’elenco che riconosci guardando la foto a tutto schermo. Una zona piena di soggetti minuscoli si segna come «da ignorare», così non conta né a favore né contro.

### Le foto restano tue

- La pagina di annotazione funziona dal disco e **blocca ogni connessione**. Le foto si aprono solo dentro il browser del tuo computer.
- Il file che esporti contiene riquadri e parole, non immagini e non posizione GPS.
- Le foto stanno in una cartella sul tuo computer con una copia su un disco esterno. Non vanno su GitHub, nemmeno in un repository privato, perché anche quello è un server esterno.
- A me servono solo i numeri. I modelli si provano sul tuo iPhone, non su un computer in rete.

## Fase 4: protocollo della gara

La gara si corre sul tuo iPhone, con le tue foto, senza che nulla esca dal telefono. Regole e soglie sono fissate adesso, prima di vedere qualsiasi risultato.

### Chi partecipa

| Modello | Ruolo |
| --- | --- |
| Apple Vision | Il punto di partenza da battere |
| RF-DETR Small, Medium, Large | Candidati per l’app |
| D-FINE Small, Large e X, solo COCO | Candidati per l’app |
| RF-DETR Nano | Solo se gli altri scaldano troppo |
| D-FINE X con Objects365, YOLO26 Medium e X | Termine di paragone: dicono quanto perdiamo per la licenza |
| RF-DETR XL e 2XL | Fuori, salvo che tu voglia un account Roboflow e valutare il contratto |
| DEIMv2, ECDet | Fuori dall’app per licenza. Rientrano solo se gli autori concedono un accordo |

### Come si svolge

1. **Banco di prova in Misure.** Una schermata nuova, separata, che legge i modelli da File e le foto da una cartella dell’iPhone. I modelli non entrano nell’app e Camera Pro non cambia.
2. **Conversione.** Per ogni modello si confrontano versione originale e convertita sulle stesse foto pubbliche. Deve ritrovare almeno 98 indicazioni sicure su 100.
3. **Prova di peso.** Caricamento, tempo, memoria e stato termico, con grafica, Neural Engine e processore. Chi non carica o chiude l’app esce.
4. **Soglie.** Si fissano sul gruppo di sviluppo, una per famiglia di soggetti: la più bassa che dà almeno 9 indicazioni giuste su 10.
5. **Verifica.** Tutti i modelli rimasti, stesse foto, stessi riquadri, soglie bloccate.
6. **Test finale.** Solo il vincitore, il secondo e Vision. Il gruppo sigillato si apre una volta e la data resta scritta.

### Che cosa si misura

| Misura | Come |
| --- | --- |
| Riconosciuti, mancati, falsi | Un’indicazione è giusta se la famiglia è giusta e il riquadro coincide almeno per metà. Un riquadro che copre tutta la foto non vale |
| Nome giusto | Contato a parte: «camion» su un trattore è un veicolo trovato con il nome sbagliato |
| Soggetti piccoli | Per dimensione: sotto 40 pixel, 40–100, 100–300, oltre 300, su una foto da 12 MP |
| Veicoli e trattori, animali, statue ed edifici | Una riga per ogni tipo, con il numero di casi |
| Falsi nelle scene vuote | Contati a parte: sono gli scatti sbagliati di domani |
| Velocità | Mediana e caso peggiore, primo giro escluso, per la foto intera e per i 6 riquadri |
| Memoria | Prima, massimo e dopo aver liberato il modello |
| Temperatura | Stato termico in 10 minuti di sguardi ripetuti, partendo da normale |
| Batteria | Solo per i finalisti, tre prove da 30 minuti |
| Dopo la conversione | Punteggi della versione che gira davvero sull’iPhone, non di quella originale |

### Come si decide

1. Entra solo un modello che trova almeno il **70% dei soggetti da 40 pixel in su** con almeno 9 indicazioni giuste su 10, e supera Vision di almeno 10 punti.
2. Un modello è migliore di un altro solo se la differenza **non può essere un caso**. Il programma confronta gli stessi soggetti uno per uno e lo dice.
3. A parità vince quello che trova più soggetti lontani. Se sono pari anche lì, il più leggero.
4. Nell’app per l’App Store entra solo un modello con licenza chiarita.
5. Se nessuno passa, resta Vision con gli indizi e si valuta di addestrarne uno nostro.

### Quanto saranno precise le risposte

Con 50 foto di verifica ci saranno circa 100 soggetti. Un 70% vorrà dire «tra il 60 e il 78%». Per i trattori, con 7 o 8 foto, si vedrà solo un successo netto o un fallimento netto. Per questo conviene aggiungere foto prima della Fase 6, come già previsto: 100 per la verifica e 150 sigillate.

## Piano di sviluppo

Ogni fase ha il suo ramo e parte solo dopo la tua approvazione. `main` non si tocca.

| Fase | Che cosa si fa | Si chiude quando |
| --- | --- | --- |
| 3A. Raccolta | Tu scatti e annoti. Io controllo solo i numeri che mi dai | 200 foto e 20 video completi, gruppi chiusi, sigillo integro |
| 3B. Punto di partenza | Banco di prova in Misure con il solo Vision, foto intera e riquadri | I primi numeri veri sulle tue foto |
| 4A. Conversioni | I candidati in Core ML, controllati uno per uno | Almeno 98 indicazioni ritrovate su 100 |
| 4B. Gara | Peso, soglie, verifica, test finale sul tuo iPhone | Il modello è deciso dai numeri, oppure resta Vision |
| 4C. Solo se serve | Addestrare il vincitore su Open Images, per edifici e statue. Mai sulle tue foto, che restano per le prove | Supera la versione di partenza sul gruppo di verifica |
| 5. Leggere la scena | Luce, linee, piani, indizi | Come da architettura approvata |
| 6. Comporre e scegliere | Più composizioni, una scelta | La prova della creatività |
| 7. Fotografare da sola | Momento, scatto, controllo. Prima: soglia di mosso e fuori fuoco, tempo manuale contro qualità di Apple | Prove sull’iPhone |
| 8 e 9 | Impara e migliora, gusto, resistenza e batteria | Criteri finali dell’architettura |

3A e 3B possono andare avanti insieme: mentre fotografi, preparo il banco di prova.

## Che cosa non si sa ancora

| Domanda | Perché manca | Quando si risponde |
| --- | --- | --- |
| Tempi, memoria e calore sull’iPhone 18 Pro | Nessun modello è mai stato eseguito lì | Fase 4B |
| Precisione di RF-DETR misurata da noi | I pesi non si scaricano dal mio ambiente: il sito di Roboflow è bloccato | Appena mi alleghi i file |
| Risultati su trattori, statue, edifici, soggetti nascosti | Mancano le tue foto | Fasi 3B e 4B |
| Precisione di RF-DETR Large sugli oggetti piccoli | Non trovata nelle fonti ufficiali | Fase 4B |
| Prezzo delle licenze Ultralytics e Roboflow Enterprise | Si ottiene solo contattandoli | Se decidi di chiedere |
| Se le foto di Objects365 e COCO limitano l’uso dei pesi | Questione legale aperta | Prima dell’App Store |

### Stato delle verifiche

- **Eseguito qui:** conversioni Core ML, confronto su 120 foto pubbliche da drone, 19 prove della logica e una prova completa della pagina di annotazione in un browser vero.
- **Non eseguito:** niente sull’iPhone in questa fase. Nessun modello è entrato nell’app. Il codice di LUMIO non è cambiato, quindi non serve una compilazione.

### Fonti

Repository ufficiali letti il 24 dicembre 2026: [RF-DETR](https://github.com/roboflow/rf-detr), [D-FINE](https://github.com/Peterande/D-FINE), [Ultralytics](https://github.com/ultralytics/ultralytics), [RT-DETRv4](https://github.com/RT-DETRs/RT-DETRv4), [DEIMv2](https://github.com/Intellindust-AI-Lab/DEIMv2), [EdgeCrafter](https://github.com/Intellindust-AI-Lab/EdgeCrafter), [DINOv3](https://github.com/facebookresearch/dinov3). Studio di RF-DETR: [arXiv 2511.09554](https://arxiv.org/html/2511.09554v2). Licenze: [Roboflow](https://roboflow.com/licensing), [Ultralytics](https://www.ultralytics.com/license). iPhone 18 Pro: [Apple](https://www.apple.com/ph/iphone-18-pro/specs/). Misure della Fase 2: rapporto.