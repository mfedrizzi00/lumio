# LUMIO

App fotografica personale per iPhone, in SwiftUI e AVFoundation. Si installa con SideStore.

## Struttura

| Cartella | Contenuto |
| --- | --- |
| `Sources/App` | avvio e navigazione |
| `Sources/Core` | logica pura, senza iPhone: è quella coperta dai test |
| `Sources/Camera` | sessione, comandi, scatto, video, profili, fusione, livella |
| `Sources/Screens` | schermata Home e Fotocamera |
| `Sources/Coach` | consigli, guida, voto |
| `Sources/Studio` | editor |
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
