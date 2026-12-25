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
