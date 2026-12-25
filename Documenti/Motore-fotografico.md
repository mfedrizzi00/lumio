# LUMIO Photography Engine: le basi

25 dicembre 2026. Solo progetto: nessuno di questi motori è nel codice nuovo, e «Scatta per me» non è cambiato. Ruoli, protocolli e file Swift sono già descritti nel documento di architettura approvato il 24 dicembre. Qui ci sono i 13 componenti richiesti, che cosa cambia e come si collega la gara.

## Riconoscere non è scegliere

Sono due esami separati, con prove separate.

| Domanda | Chi risponde | Come si prova |
| --- | --- | --- |
| Che cosa c'è, e dove? | Il vincitore della gara | Foto annotate: trovati, mancati, falsi |
| Che cosa merita una foto? | Composizione e punteggio | Coppie di inquadrature della stessa scena, scelte da persone senza sapere quale è di LUMIO |
| È il momento? | Tempo e prontezza | Video: lo scatto cade nel momento buono indicato prima? |
| È riuscita? | Controllo dello scatto | Foto nitide e mosse, giudicate sul soggetto |

Un modello che riconosce tutto può scegliere pessime fotografie. Il risultato della gara decide solo la prima riga.

## I 13 componenti

| Componente | Riceve → restituisce | Regola principale | Oggi in LUMIO |
| --- | --- | --- | --- |
| 1. Scene Understanding | Immagine e soggetti → tipo di scena, luce, soggetti in gioco | Un valore non misurato resta sconosciuto | Parziale |
| 2. Object Detection | Immagine → soggetti con riquadro e sicurezza | «Incerto», mai un nome inventato | Solo persone, cani e gatti affidabili. **Dipende dalla gara** |
| 3. Subject Tracking | Fotogrammi → posizione, velocità, visibilità | Distingue «coperto» da «perso» | Parziale |
| 4. Scene Structure Analyzer | Immagine e profondità → linee, simmetrie, piani, spazio libero, disturbi | Solo geometria misurata, nessun giudizio | Parziale, dentro la lettura della scena |
| 5. Photographic Composition | Scena e struttura → idee solide e insolite | Ogni idea ha un motivo fotografico concreto | Parziale |
| 6. Composition Scoring | Idee → una foto, una mossa o nessuna | «Nessuna foto convincente» è un risultato normale | Da fare |
| 7. Lens Selection | Idea, luce, obiettivi → obiettivo e ingrandimento | Prima gli obiettivi veri | Parziale |
| 8. Zoom Controller | Obiettivo richiesto → confermato o no | Non prosegue senza conferma | Parziale |
| 9. Exposure | Luce e velocità → tempo, fuoco, bianco | Scena ferma: qualità di Apple. Movimento: tempo nostro | Da fare |
| 10. Timing | Percorso del soggetto → adesso, tra poco, mai | Anticipa il ritardo dello scatto, misurato nella Fase 2 | Da fare |
| 11. Capture Readiness | Stato di tutto → elenco di ciò che manca | Tutto vero nello stesso istante | Parziale |
| 12. Automatic Capture Coordinator | Niente manca, momento giusto → un permesso | Il permesso vale una volta e scade. STOP lo annulla | C'è, da estendere |
| 13. Capture Quality Analyzer | File salvato → riuscita, difetto, non misurabile | Secondo tentativo solo per un difetto verificabile | Da fare |

**Che cosa cambia rispetto al 24 dicembre.** Lo Scene Structure Analyzer diventa un componente a sé: prima linee, simmetrie e piani stavano nella comprensione della scena. Così la struttura si prova da sola, con immagini costruite apposta e risposte note. `AutonomousPhotographer`, che dà gli ordini a tutti, resta sopra i 13. Restano anche i quattro componenti aggiunti allora: profondità, lettura fotografica, secondo parere e gusto personale.

## Come passano i dati

1. **Vede:** 2 → 1 → 4. Il modello pesante lavora qui e poi si libera.
2. **Propone:** 5 → 6. Più idee, un confronto, una scelta oppure nessuna.
3. **Si prepara:** 7 → 8 → 9. L'obiettivo si conferma prima di continuare.
4. **Aspetta:** 3 → 10 → 11. Solo inseguimento, niente modello pesante.
5. **Scatta e controlla:** 12 → 13. Una foto per ogni Avvia.

«Impara e migliora» usa solo i primi due passi, quindi non può scattare da solo. Camera Pro non chiama nessuno di questi componenti.

## Che cosa porta la gara nel motore

| Risultato della gara | Che cosa decide |
| --- | --- |
| Soggetti trovati, per tipo e dimensione | Quale rilevatore usa il componente 2, e quando servono i 6 riquadri |
| Soglia con 9 indicazioni giuste su 10 | Il confine tra «riconosciuto» e «incerto», per ogni famiglia |
| Parole di Apple sui riquadri giusti | Se «trattore» o «statua» si possono dire, o solo «veicolo» |
| Falsi nelle scene senza soggetto | Quanto spesso scatterebbe per niente |
| Tempo e memoria sul processore migliore | Quanti sguardi entrano nei 2 secondi iniziali |

**Il buco già noto:** nessun modello in gara conosce edifici, torri, statue e dettagli. Lì corre solo Apple Vision. Se non basta, il passo successivo è addestrare il vincitore su immagini con licenza adatta, mai sulle foto personali tenute per le prove.

## Ordine di lavoro

| Passo | Si fa | Si chiude quando |
| --- | --- | --- |
| Ora | Gara sull'iPhone, gruppi sviluppo e verifica | Un vincitore, oppure resta Vision |
| Poi | Dieci minuti di lavoro continuo e batteria, solo per i due finalisti | Calore e memoria accettabili |
| 5 | Componenti 1, 2 e 4 | Lettura giusta sulle foto di verifica |
| 6 | Componenti 5 e 6 | Le persone preferiscono la scelta di LUMIO a quella più ovvia |
| 7 | Componenti 3 e da 7 a 13 | Prove dal vivo sull'iPhone |

Ogni passo ha il suo ramo e parte solo dopo l'approvazione.
