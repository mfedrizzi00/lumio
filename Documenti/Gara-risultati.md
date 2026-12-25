# Gara dei modelli: primi risultati

25 dicembre 2026, iPhone 18 Pro (iPhone19,2), iOS 27.2.1. **Provvisori: nessun modello è scelto.** Misurati su 118 foto dell'autore, gruppi sviluppo e verifica. Le 40 foto sigillate non sono state aperte.

Soggetti: 70 veicoli e 26 animali. Soglia di ogni modello fissata sul gruppo di sviluppo, per avere circa 9 indicazioni giuste su 10. Gli oggetti veri non annotati contano come giusti solo se li vede anche un modello di un'altra famiglia: è una stima, non un controllo a occhio.

| Modello | Foto intera | Lontano simulato, 6 riquadri | Tempo foto intera | Tempo 6 riquadri | Memoria massima | App Store |
| --- | --- | --- | --- | --- | --- | --- |
| RF-DETR Small | 82 su 96 | 23 su 96 | 13 ms | 89 ms | 232 MB | Sì |
| RF-DETR Medium | 82 su 96 | 27 su 96 | 16 ms | 110 ms | 300 MB | Sì |
| RF-DETR Large | 83 su 96 | 27 su 96 | 22 ms | 178 ms | 313 MB | Sì |
| **D-FINE Large** | **85 su 96** | **44 su 96** | 28 ms | 197 ms | 425 MB | Sì |
| D-FINE X | 77 su 96 | 21 su 96 | 55 ms | 415 ms | 696 MB | Sì |
| YOLO26 Medium | 86 su 96 | 64 su 96 | 8 ms | 63 ms | 253 MB | No, AGPL |
| YOLO26 X | 84 su 96 | 58 su 96 | 15 ms | 112 ms | 371 MB | No, AGPL |

Apple Vision: 0 veicoli su 70 e 7 animali su 26, contati senza soglia.

## Che cosa si può dire
- **Soggetti vicini:** le differenze possono essere un caso, tranne D-FINE X che fa peggio di D-FINE Large (0 a 8 sui soggetti in disaccordo).
- **Lontano simulato:** D-FINE Large batte RF-DETR Large (21 a 4). YOLO26 X batte D-FINE Large (19 a 5).
- **D-FINE sul Neural Engine sbaglia tutto:** nessuna indicazione uguale al processore. Va usato solo su grafica o processore. RF-DETR e YOLO26 danno gli stessi risultati ovunque.
- **Più grande non è meglio:** D-FINE X è il più lento, il più pesante e trova meno di Large.
- **Edifici, torri e dettagli:** nessun modello li conosce, 0 su 20.

## Che cosa non si può ancora dire
- Come vanno i soggetti davvero lontani. La simulazione incolla una foto piccola su uno sfondo sfocato: può favorire un modello e penalizzarne un altro.
- Batteria e calore in 10 minuti di lavoro. Finora il telefono è rimasto tra normale e tiepido.
- Il giudizio finale: serve il gruppo sigillato, da aprire una volta sola.

## Seconda parte, stessa sera: 17 foto nuove con soggetti piccoli veri

Unite alle 118 di prima. 51 soggetti sotto i 300 pixel (riportati a 12 MP): 42 mezzi, 8 persone, 1 capriolo. Soglie ricalcolate sul gruppo di sviluppo.

| Modello | Piccoli, foto intera | Piccoli, 6 riquadri | Grandi, 6 riquadri |
| --- | --- | --- | --- |
| RF-DETR Small | 29 su 51 | 39 su 51 | 117 su 139 |
| **RF-DETR Medium** | 29 su 51 | **47 su 51** | 118 su 139 |
| RF-DETR Large | 31 su 51 | 46 su 51 | 117 su 139 |
| **D-FINE Large** | 30 su 51 | **46 su 51** | 124 su 139 |
| D-FINE X | 30 su 51 | 40 su 51 | 115 su 139 |
| YOLO26 Medium | 33 su 51 | 42 su 51 | 124 su 139 |
| YOLO26 X | 38 su 51 | 49 su 51 | 121 su 139 |

- **Il vantaggio di D-FINE Large sui soggetti lontani non si conferma.** Con la distanza simulata batteva RF-DETR Large 21 a 4; con foto vere sono pari (4 a 4). La simulazione ingannava.
- **I 6 riquadri servono davvero:** RF-DETR Medium passa da 29 a 47, D-FINE Large da 30 a 46.
- **D-FINE sul Neural Engine sbaglia di nuovo tutto.** RF-DETR funziona ovunque.
- **Il capriolo:** nessun modello dell'app dice il nome giusto. Sulla foto intera diversi lo prendono per una persona.

Limiti: i 51 soggetti vengono da 8 foto, e 35 da due foto della stessa strada. I riquadri nuovi sono stati disegnati con l'aiuto di D-FINE Large e YOLO26 X, poi corretti a mano: è un piccolo vantaggio per loro.

**Finalisti proposti:** RF-DETR Medium e D-FINE Large.

## La finale: regole fissate prima di aprire il sigillo

Scritte il 25 dicembre 2026, prima di guardare le 46 foto sigillate.

1. **Chi corre:** RF-DETR Medium, D-FINE Large e Apple Vision.
2. **Soglie:** quelle di `Strumenti/fase-4/soglie-finale.json`, ricavate dal solo gruppo di sviluppo. Non si toccano più.
3. **Prova che decide:** scena e 6 riquadri. Contano mezzi, persone e animali. La foto intera si riporta a parte.
4. **Vince** chi trova più soggetti, se la differenza non può essere un caso (prova di McNemar, 0,05). Se non si può dire, vince **RF-DETR Medium**: è più veloce, usa meno memoria e funziona su tutti i processori.
5. **Requisito per entrare nell'app:** almeno il 70% dei soggetti da 40 pixel in su, con almeno 8 indicazioni giuste su 10, e almeno 10 punti sopra Apple Vision.
6. **Il risultato si dà due volte:** su tutte le 46 foto e sulle 40 originali. Le 6 aggiunte la sera stessa hanno riquadri disegnati con l'aiuto di D-FINE Large e YOLO26 X, che quindi le avevano già viste.
