"""python classifica.py lumio-gara.json lumio-annotazioni.json  → classifica provvisoria.
I due file sono privati: non vanno nel repository. Un'indicazione su qualcosa che non è annotato conta come giusta solo se la vede
anche un modello di un'altra famiglia. La soglia si fissa sul gruppo di sviluppo, 9 indicazioni giuste su 10."""
import json,sys,math
j=json.load(open(sys.argv[1])); DD=json.load(open(sys.argv[2])); D=DD['foto']; G=DD['gruppi']['foto']
F={'veicolo':'auto camion autobus due-ruote trattore agricola altro-veicolo'.split(),'persona':['persona'],'animale':'cane gatto bovino cavallo pecora-capra uccello altro-animale'.split()}
fam=lambda t:next((f for f,x in F.items() if t in x),None)
def iou(a,b):
    w=min(a[0]+a[2],b[0]+b[2])-max(a[0],b[0]);h=min(a[1]+a[3],b[1]+b[3])-max(a[1],b[1])
    return 0 if w<=0 or h<=0 else w*h/(a[2]*a[3]+b[2]*b[3]-w*h)
R={p['modello']:p['foto'] for p in j['prove']}
casa=lambda m:m.split()[0].split('26')[0]
W,TT=', foto intera',', scena e 6 riquadri'; FAR=' · lontano simulato'
MOD=['RF-DETR Small','RF-DETR Medium','RF-DETR Large','D-FINE Large','D-FINE X','YOLO26 Medium, solo confronto','YOLO26 X, solo confronto']
pool={}
for m in MOD:
    for e in (W,TT):
        for k,v in R[m+e].items():
            for h in v['indicazioni']:
                if h[1]>=.5 and fam(h[0]): pool.setdefault(k,[]).append((casa(m),fam(h[0]),h[2:]))
def lista(m,run,f,q=None):
    out=[];pres={}
    for k,v in R[run].items():
        if q and G[k]!=q: continue
        used=set(); S=[(i,s) for i,s in enumerate(D[k]['soggetti']) if fam(s['tipo'])==f]
        zone=[s['riquadro'] for s in D[k]['soggetti'] if fam(s['tipo'])!=f]
        extra=[]
        for h in sorted([h for h in v['indicazioni'] if fam(h[0])==f],key=lambda h:-h[1]):
            c=[(iou(h[2:],s['riquadro']),i) for i,s in S if i not in used]
            if c and max(c)[0]>=.5: i=max(c)[1]; used.add(i); pres[(k,i)]=h[1]; out.append((h[1],1))
            elif any(iou(h[2:],e)>=.55 for e in extra): out.append((h[1],0))
            else:
                ok=any(a!=casa(m) and b==f and iou(h[2:],r)>=.5 for a,b,r in pool.get(k,[])); out.append((h[1],int(ok))); 
                if ok: extra.append(h[2:])
        for i,s in S: pres.setdefault((k,i),0)
    return out,pres
def tara(o,p=.9):
    o=sorted(o,reverse=True); t=None; n=0
    for i,(s,x) in enumerate(o):
        n+=x
        if i+1<len(o) and o[i+1][0]==s: continue
        if n/(i+1)>=p: t=s
    return t
def wil(k,n,z=1.96):
    p=k/n;d=1+z*z/n;m=(p+z*z/2/n)/d;e=z/d*math.sqrt(p*(1-p)/n+z*z/4/n/n);return f'{100*(m-e):.0f}–{100*(m+e):.0f}%'
CH={}
for e,nome in ((W,'FOTO INTERA'),(TT,'6 RIQUADRI'),(W+FAR,'LONTANO, foto intera'),(TT+FAR,'LONTANO, 6 RIQUADRI')):
    print('\n###',nome)
    for m in MOD:
        r=[];ms=sorted(v['ms'] for v in R[m+e].values()); tot=n=vt=vn=0; ch={}
        for f in ('veicolo','animale'):
            t=tara(lista(m,m+e,f,'sviluppo')[0]); o,p=lista(m,m+e,f); ov,pv=lista(m,m+e,f,'verifica')
            if t is None: t=9
            a=sum(s>=t for s in p.values()); av=sum(s>=t for s in pv.values()); pr=[x for s,x in ov if s>=t]
            r.append(f'{f} {a}/{len(p)} (verifica {av}/{len(pv)}, soglia {t:.2f}, precisione verifica {sum(pr)}/{len(pr)})'); tot+=a;n+=len(p);vt+=av;vn+=len(pv); ch.update({x:s>=t for x,s in p.items()})
        CH[m,e]=ch; print(f'{m:32s} {tot}/{n} [{wil(tot,n)}] verifica {vt}/{vn} | {ms[len(ms)//2]:.0f} ms |',' | '.join(r))
def mc(a,b):
    x=sum(a[k] and not b[k] for k in a); y=sum(b[k] and not a[k] for k in a); n=x+y; k=min(x,y); p=min(1,2*sum(math.comb(n,i) for i in range(k+1))/2**n) if n else 1
    return x,y,round(p,3)
for e in (W,TT+FAR):
    print('\nconfronti',e)
    for a,b in (('D-FINE Large','RF-DETR Large'),('D-FINE X','D-FINE Large'),('D-FINE X','RF-DETR Large'),('RF-DETR Large','RF-DETR Small'),('YOLO26 X, solo confronto','D-FINE Large'),('YOLO26 X, solo confronto','RF-DETR Large')): print(a,'/',b,mc(CH[a,e],CH[b,e]))
