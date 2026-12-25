"""Prepara i modelli per la Gara di LUMIO: scarica i pesi ufficiali, li converte in Core ML e, su un Mac, controlla la conversione.

    python prepara.py                    tutti i modelli
    python prepara.py "RF-DETR Large"    solo quelli indicati

Tutti i modelli escono con la stessa forma, così LUMIO li tratta allo stesso modo:
  entra  «immagine»  1 × 3 × lato × lato, già normalizzata con «media» e «scarto»
  escono «punteggi»  1 × N × classi   e   «riquadri»  1 × N × 4 (centro x, centro y, larghezza, altezza, tra 0 e 1)
Il resto è scritto dentro il modello, alla voce «lumio».
"""
import json, os, shutil, subprocess, sys, time, traceback, warnings, zipfile
from pathlib import Path
warnings.filterwarnings('ignore')
import numpy as np, torch, cv2, coremltools as ct

QUI, LAVORO = Path(__file__).resolve().parent, Path(os.environ.get('LAVORO', 'lavoro')).resolve()
FUORI = LAVORO / 'Modelli'
COCO80 = 'person bicycle car motorcycle airplane bus train truck boat,traffic light,fire hydrant,stop sign,parking meter,bench bird cat dog horse sheep cow elephant bear zebra giraffe'
COCO80 = [y for x in COCO80.split(',') for y in ([x] if x in ('traffic light', 'fire hydrant', 'stop sign', 'parking meter') else x.split())] + [''] * 56
TIPI = {'person': 'persona', 'bicycle': 'due-ruote', 'car': 'auto', 'motorcycle': 'due-ruote', 'airplane': 'altro-veicolo', 'bus': 'autobus', 'train': 'altro-veicolo', 'truck': 'camion', 'boat': 'altro-veicolo',
        'bird': 'uccello', 'cat': 'gatto', 'dog': 'cane', 'horse': 'cavallo', 'sheep': 'pecora-capra', 'cow': 'bovino', 'elephant': 'altro-animale', 'bear': 'altro-animale', 'zebra': 'altro-animale', 'giraffe': 'altro-animale'}
CLASSI80 = [TIPI.get(n, '') for n in COCO80]
# RF-DETR usa i numeri originali di COCO, da 1 a 90, con dei buchi
NUMERI = {1: 'person', 2: 'bicycle', 3: 'car', 4: 'motorcycle', 5: 'airplane', 6: 'bus', 7: 'train', 8: 'truck', 9: 'boat', 16: 'bird', 17: 'cat', 18: 'dog', 19: 'horse', 20: 'sheep', 21: 'cow', 22: 'elephant', 23: 'bear', 24: 'zebra', 25: 'giraffe'}
CLASSI91 = [TIPI.get(NUMERI.get(i, ''), '') for i in range(91)]

DFINE = 'https://github.com/Peterande/D-FINE'
DFINE_COMMIT = 'c09540b2475cc6eff45b1e1322bbb28eea19bb26'
DFINE_PESI = 'https://github.com/Peterande/storage/releases/download/dfinev1.0/'
ULTRA = 'https://github.com/ultralytics/assets/releases/download/'
# Fuori dalla gara: RF-DETR XL e 2XL (Platform Model License) e D-FINE con Objects365 (gli autori ne sconsigliano l'uso commerciale)
MODELLI = {
    'RF-DETR Small': ('rfdetr', 'RFDETRSmall', 'Apache 2.0'), 'RF-DETR Medium': ('rfdetr', 'RFDETRMedium', 'Apache 2.0'), 'RF-DETR Large': ('rfdetr', 'RFDETRLarge', 'Apache 2.0'),
    'D-FINE Large': ('dfine', 'l', 'Apache 2.0'), 'D-FINE X': ('dfine', 'x', 'Apache 2.0'),
    # AGPL 3.0: si può provare in privato, non entra in un'app chiusa sull'App Store
    'YOLO26 Medium, solo confronto': ('yolo', 'm', 'AGPL 3.0'), 'YOLO26 X, solo confronto': ('yolo', 'x', 'AGPL 3.0'),
}

def scarica(url, dove):
    if not dove.exists():
        dove.parent.mkdir(parents=True, exist_ok=True); parte = dove.with_suffix('.parte')
        # curl usa i certificati del sistema: il Python di python.org su Mac ne è privo
        subprocess.run(['curl', '-fsSL', '--retry', '3', '-o', str(parte), url], check=True)
        parte.rename(dove)
    return dove

class Uscite(torch.nn.Module):
    """Porta le uscite di D-FINE e YOLO alla forma comune."""
    def __init__(s, m, tipo): super().__init__(); s.m, s.tipo = m, tipo
    def forward(s, x):
        o = s.m(x)
        if s.tipo == 'dfine': return o['pred_logits'], o['pred_boxes']
        o = (o[0] if isinstance(o, (tuple, list)) else o).transpose(1, 2)
        return o[..., 4:], o[..., :4] / 640

def carica(tipo, quale):
    """Restituisce: funzione x -> (punteggi, riquadri), modello per la conversione, dati da scrivere nel modello, milioni di pesi."""
    dati = dict(lato=640, media=[0, 0, 0], scarto=[1, 1, 1], logit=True, classi=CLASSI80, adatta='stira')
    if tipo == 'rfdetr':
        import rfdetr
        extra = {'pretrain_weights': None} if os.environ.get('PESI_FINTI') else {}
        m = getattr(rfdetr, quale)(device='cpu', **extra); rete = m.model.model.eval()
        dati.update(lato=m.model.resolution, media=[0.485, 0.456, 0.406], scarto=[0.229, 0.224, 0.225], classi=CLASSI91)
        def vai(x):
            with torch.no_grad(): o = rete(x)
            return o['pred_logits'], o['pred_boxes']
        return vai, m, dati, sum(p.numel() for p in rete.parameters()) / 1e6
    if tipo == 'dfine':
        codice = LAVORO / 'D-FINE'
        if not codice.exists():
            subprocess.run(['git', 'clone', '-q', DFINE, str(codice)], check=True); subprocess.run(['git', '-C', str(codice), 'checkout', '-q', DFINE_COMMIT], check=True)
            f = codice / 'src/zoo/dfine/dfine_decoder.py'; t = f.read_text(); a = 'F.linear(x, project.to(x.device)).reshape(-1, 4)'
            assert t.count(a) == 1; f.write_text(t.replace(a, 'torch.matmul(x, project.to(x.device).reshape(-1, 1)).reshape(-1, 4)'))     # stesso conto, scritto come lo capisce Core ML
        if str(codice) not in sys.path: sys.path.insert(0, str(codice))
        from src.core import YAMLConfig
        pesi = scarica(DFINE_PESI + f'dfine_{quale}_coco.pth', LAVORO / f'pesi/dfine_{quale}_coco.pth')
        c = YAMLConfig(str(codice / f'configs/dfine/dfine_hgnetv2_{quale}_coco.yml'), resume=str(pesi)); c.yaml_cfg['HGNetv2']['pretrained'] = False
        k = torch.load(pesi, map_location='cpu', weights_only=False); c.model.load_state_dict(k['ema']['module'] if 'ema' in k else k['model'])
        m = Uscite(c.model.deploy(), 'dfine').eval()
    else:
        from ultralytics import YOLO
        q = YOLO(str(scarica(ULTRA + f'v8.4.0/yolo26{quale}.pt', LAVORO / f'pesi/yolo26{quale}.pt'))).model.float(); q.fuse(verbose=False)
        for z in q.modules():
            if hasattr(z, 'end2end'): z.export, z.format = True, 'coreml'
        m = Uscite(q, 'yolo').eval(); dati.update(logit=False, adatta='fascia')
    def vai(x):
        with torch.no_grad(): return m(x)
    return vai, m, dati, sum(p.numel() for p in m.parameters()) / 1e6

def converti(nome, tipo, m, dati, licenza):
    lato, forma = dati['lato'], (1, 3, dati['lato'], dati['lato'])
    if tipo == 'rfdetr':
        d = LAVORO / 'rfdetr' / nome; shutil.rmtree(d, ignore_errors=True)
        m.export(format='coreml', output_dir=str(d), coreml_precision='float16'); p = next(d.glob('*.mlpackage'))
        k = ct.models.MLModel(str(p), skip_model_load=True); s = k.get_spec()
        entra = s.description.input[0].name; esce = {tuple(o.type.multiArrayType.shape)[-1]: o.name for o in s.description.output}
        ct.utils.rename_feature(s, entra, 'immagine'); ct.utils.rename_feature(s, esce[4], 'riquadri'); ct.utils.rename_feature(s, esce[91], 'punteggi')
        k = ct.models.MLModel(s, weights_dir=k.weights_dir, skip_model_load=True)
    else:
        with torch.no_grad(): t = torch.jit.trace(m, torch.rand(forma), strict=False, check_trace=False)
        # D-FINE a 16 bit perde precisione nella parte finale: lì restano 32 bit
        sicure = ('conv', 'batch_norm', 'relu', 'silu', 'max_pool', 'avg_pool', 'upsample_bilinear', 'upsample_nearest_neighbor')
        bit = ct.precision.FLOAT16 if tipo == 'yolo' else ct.transform.FP16ComputePrecision(op_selector=lambda o: o.op_type in sicure)
        k = ct.convert(t, inputs=[ct.TensorType(name='immagine', shape=forma, dtype=np.float32)], outputs=[ct.TensorType(name='punteggi', dtype=np.float32), ct.TensorType(name='riquadri', dtype=np.float32)],
                       minimum_deployment_target=ct.target.iOS18, compute_precision=bit, skip_model_load=True)
    k.user_defined_metadata['lumio'] = json.dumps(dict(versione=1, nome=nome, licenza=licenza, **dati), separators=(',', ':'))
    d = FUORI / f'{nome}.mlpackage'; shutil.rmtree(d, ignore_errors=True); d.parent.mkdir(parents=True, exist_ok=True); k.save(str(d))
    return d, sum(f.stat().st_size for f in d.rglob('*') if f.is_file()) / 1e6

# MARK: controllo

def prepara(im, d):
    """Come fa LUMIO: «stira» deforma fino al quadrato, «fascia» tiene le proporzioni e riempie di grigio."""
    L, (h, w) = d['lato'], im.shape[:2]
    if d['adatta'] == 'stira': q, giro = cv2.resize(im, (L, L), interpolation=cv2.INTER_AREA if max(h, w) > L else cv2.INTER_LINEAR), (0, 0, 1, 1)
    else:
        k = L / max(h, w); a, b = round(w * k), round(h * k); x, y = (L - a) // 2, (L - b) // 2
        q = np.full((L, L, 3), 114, np.uint8); q[y:y + b, x:x + a] = cv2.resize(im, (a, b), interpolation=cv2.INTER_AREA if k < 1 else cv2.INTER_LINEAR); giro = (x / L, y / L, a / L, b / L)
    return ((q.astype(np.float32) / 255 - np.float32(d['media'])) / np.float32(d['scarto'])).transpose(2, 0, 1)[None], giro

def leggi(p, r, d, giro, minimo):
    p, r = np.asarray(p, np.float32)[0], np.asarray(r, np.float32)[0]
    if d['logit']: p = 1 / (1 + np.exp(-np.clip(p, -50, 50)))
    utili = [i for i, c in enumerate(d['classi']) if c and i < p.shape[1]]; q = p[:, utili]; s, i = q.max(1), q.argmax(1); t = np.nonzero(s >= minimo)[0]; t = t[np.argsort(-s[t])]
    x, y, a, b = giro; out = []
    for j in t:
        cx, cy, w, h = r[j]; v = ((cx - w / 2 - x) / a, (cy - h / 2 - y) / b, w / a, h / b); c = d['classi'][utili[i[j]]]
        if not any(c == o[0] and somiglia(v, o[2]) > 0.55 for o in out): out.append((c, float(s[j]), v))
    return out

def somiglia(a, b):
    w = min(a[0] + a[2], b[0] + b[2]) - max(a[0], b[0]); h = min(a[1] + a[3], b[1] + b[3]) - max(a[1], b[1]); c = max(0, w) * max(0, h)
    return c / (a[2] * a[3] + b[2] * b[3] - c + 1e-9)

def immagini(n):
    """Foto pubbliche di prova (COCO128), con le annotazioni. Servono solo al controllo, non entrano in LUMIO."""
    z = scarica(ULTRA + 'v0.0.0/coco128.zip', LAVORO / 'coco128.zip'); d = LAVORO / 'coco128'
    if not d.exists():
        with zipfile.ZipFile(z) as f: f.extractall(LAVORO)
    out = []
    for f in sorted((d / 'images/train2017').glob('*.jpg'))[:n]:
        t = d / 'labels/train2017' / (f.stem + '.txt'); veri = []
        for r in (t.read_text().split('\n') if t.exists() else []):
            if r: c, x, y, w, h = map(float, r.split()); veri.append((CLASSI80[int(c)], (x - w / 2, y - h / 2, w, h)))
        out.append((cv2.cvtColor(cv2.imread(str(f)), cv2.COLOR_BGR2RGB), [v for v in veri if v[0]]))
    return out

def trovati(a, b, soglia):
    """Quanti elementi di a (tipo, riquadro) si ritrovano in b, uno a uno."""
    presi, n = set(), 0
    for c, r in a:
        m = max(((somiglia(r, q[2]), i) for i, q in enumerate(b) if i not in presi and q[0] == c), default=(0, -1))
        if m[0] >= soglia: presi.add(m[1]); n += 1
    return n

def controlla(vai, d, pacco, foto):
    originale = []; veri = giusti = 0
    for im, v in foto:
        x, g = prepara(im, d); p, r = vai(torch.from_numpy(x)); o = leggi(p.numpy(), r.numpy(), d, g, 0.3); originale.append(o)
        grandi = [q for q in v if max(q[1][2], q[1][3]) > 0.1]; veri += len(grandi); giusti += trovati(grandi, [q for q in o if q[1] >= 0.4], 0.5)
    righe = [f'  originale su COCO128: trovati {giusti} soggetti su {veri} (serve solo a capire che il modello è montato bene)']
    if veri >= 20 and giusti < 0.5 * veri: raise RuntimeError(f'trova solo {giusti} soggetti su {veri}: pesi o classi sbagliati, non va in gara')
    if sys.platform != 'darwin': return righe + ['  versione Core ML: NON eseguita, serve un Mac']
    for su, u in (('processore', ct.ComputeUnit.CPU_ONLY), ('grafica', ct.ComputeUnit.CPU_AND_GPU), ('Neural Engine', ct.ComputeUnit.CPU_AND_NE)):
        try:
            t = time.time(); k = ct.models.MLModel(str(pacco), compute_units=u); car = time.time() - t; tot = ok = 0; ms = []
            for (im, _), o in zip(foto, originale):
                x, g = prepara(im, d); t = time.time(); e = k.predict({'immagine': x}); ms.append((time.time() - t) * 1000)
                sicuri = [(q[0], q[2]) for q in o if q[1] >= 0.5]; tot += len(sicuri); ok += trovati(sicuri, leggi(e['punteggi'], e['riquadri'], d, g, 0.3), 0.8)
            righe.append(f'  Core ML, {su}: ritrovate {ok} indicazioni sicure su {tot} ({100 * ok / max(1, tot):.1f}%), {np.median(ms[1:]):.0f} ms su questo Mac, caricamento {car:.1f} s')
        except Exception as e: righe.append(f'  Core ML, {su}: ERRORE {type(e).__name__}: {str(e)[:200]}')
    return righe

def main():
    voluti = sys.argv[1:] or list(MODELLI); LAVORO.mkdir(parents=True, exist_ok=True); foto = immagini(int(os.environ.get('FOTO', 128))); note, bene = [], 0
    for nome in voluti:
        tipo, quale, licenza = MODELLI[nome]
        try:
            vai, m, dati, mil = carica(tipo, quale); pacco, mb = converti(nome, tipo, m, dati, licenza)
            r = [f'{nome}: {mil:.1f} milioni di pesi, a 32 bit {mil * 4:.0f} MB, convertito {mb:.0f} MB, ingresso {dati["lato"]} px, licenza {licenza}'] + controlla(vai, dati, pacco, foto); bene += 1
        except Exception as e:
            shutil.rmtree(FUORI / f'{nome}.mlpackage', ignore_errors=True)
            r = [f'{nome}: NON RIUSCITO, {type(e).__name__}: {str(e)[:300]}']; traceback.print_exc()
        note += r; print('\n'.join(r), flush=True)
    (FUORI / 'conversioni.txt').parent.mkdir(parents=True, exist_ok=True); (FUORI / 'conversioni.txt').write_text('\n'.join(note) + '\n')
    sys.exit(0 if bene else 1)

if __name__ == '__main__':
    try: main()
    except Exception as e:                  # l'errore deve leggersi anche nella pagina di Codemagic
        traceback.print_exc(); print(f'FERMATO: {type(e).__name__}: {str(e)[:500]}', flush=True); sys.exit(1)
