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

## Fase 1 – da provare sul telefono

- [ ] Foto HEIF, JPEG e RAW compaiono in Foto
- [ ] Video compare in Foto
- [ ] Con l'accesso a Foto disattivato scatta, riattivalo e riapri: la foto viene recuperata
- [ ] Imposta ISO, cambia obiettivo pizzicando: l'ISO resta
- [ ] Muovi EV dopo l'ISO: l'esposizione torna automatica
- [ ] HDR con ISO manuale: i tre originali hanno luminosità diverse
- [ ] Salva un profilo con ISO e tempo, premi AUTO, richiamalo
- [ ] La miniatura apre l'editor sull'ultima foto
- [ ] Ricevi una chiamata con la fotocamera aperta: compare l'avviso e poi riparte
- [ ] Livella, guida del soggetto e "Guardati intorno" funzionano come prima
