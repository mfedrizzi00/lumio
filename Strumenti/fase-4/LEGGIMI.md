# Modelli per la gara

`prepara.py` scarica i pesi ufficiali, li converte in Core ML, li porta tutti alla stessa forma e, su un Mac, controlla la conversione su 128 foto pubbliche. Si avvia da Codemagic, flusso **Prepara i modelli per la gara**. Il risultato è `LUMIO-modelli.zip`.

| Modello | Convertito | Licenza | Può entrare nell'app |
| --- | --- | --- | --- |
| RF-DETR Small, Medium, Large | 57, 60, 60 MB | Apache 2.0 | Sì |
| D-FINE Large, X (solo COCO) | 81, 146 MB | Apache 2.0 | Sì |
| YOLO26 Medium, X | 41, 112 MB | AGPL 3.0 | **No**, solo confronto privato |

Fuori: RF-DETR XL e 2XL (Platform Model License, serve un contratto) e D-FINE con Objects365 (gli autori ne sconsigliano l'uso commerciale).

- I pesi e i modelli non vanno nel repository: il `.gitignore` li esclude.
- `conversioni.txt`, dentro lo ZIP, dice quante indicazioni sicure la versione Core ML ritrova rispetto all'originale, su processore, grafica e Neural Engine. Sotto 98 su 100 un modello va guardato prima di fidarsi.
- Le foto di prova (COCO128) sono già state viste dai modelli durante l'addestramento: servono solo a capire se il modello è montato bene, non a scegliere.
- `requisiti.txt` contiene le versioni esatte per Mac con Python 3.11.
