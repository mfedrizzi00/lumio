"""python finale.py lumio-finale.json lumio-annotazioni.json  → conti della finale, con le soglie ferme di soglie-finale.json.
I due file sono privati: non vanno nel repository. Un'indicazione su qualcosa che non è annotato conta come giusta solo se la
vede anche l'altro finalista alla sua soglia. Dentro una zona da ignorare non conta."""
import json,math,os,sys
j=json.load(open(sys.argv[1])); DD=json.load(open(sys.argv[2])); D=DD['foto']; G=DD['gruppi']['foto']; S=json.load(open(os.path.join(os.path.dirname(os.path.abspath(__file__)),'soglie-finale.json')))['soglie']
print({k:j.get(k) for k in ('aperto','sigilloRotto','chiusure','saltate','materiale','sistema')})
for p in j['peso']: print(p['modello'],p.get('problema'),p.get('scelto'),p['statoTermico'],p['memoriaMassima'],[(w['su'][:8],w['medianaMs'],w.get('uguali')) for w in p['prove']])
R={p['modello']:p['foto'] for p in j['prove']}; print([(m,len(x)) for m,x in R.items()], all(G[k]=='sigillato' for x in R.values() for k in x))
F={'veicolo':'auto camion autobus due-ruote trattore agricola altro-veicolo'.split(),'persona':['persona'],'animale':'cane gatto bovino cavallo pecora-capra uccello altro-animale'.split()}
fam=lambda t:next((f for f,x in F.items() if t in x),None)
def iou(a,b):
    w=min(a[0]+a[2],b[0]+b[2])-max(a[0],b[0]);h=min(a[1]+a[3],b[1]+b[3])-max(a[1],b[1]); return 0 if w<=0 or h<=0 else w*h/(a[2]*a[3]+b[2]*b[3]-w*h)
def com(r,z):
    w=min(r[0]+r[2],z[0]+z[2])-max(r[0],z[0]);h=min(r[1]+r[3],z[1]+z[3])-max(r[1],z[1]); return w*h/(r[2]*r[3]) if w>0 and h>0 else 0
lu=lambda f,s:max(s['riquadro'][2]*f['larghezza'],s['riquadro'][3]*f['altezza'])*4032/max(f['larghezza'],f['altezza'])
def corri(m,modo,foto,sg):
    run=R[f'{m}, {modo}']; ok={}; giuste=pool=falsi=0; ex=[]
    altri=[x for x in ('RF-DETR Medium','D-FINE Large') if x!=m]
    for k in foto:
        f=D[k]; V=[h for h in run[k]['indicazioni'] if fam(h[0]) and sg.get(fam(h[0])) is not None and h[1]>=sg[fam(h[0])]]; used=set(); extra=[]
        for h in sorted(V,key=lambda h:-h[1]):
            c=[(iou(h[2:],s['riquadro']),i) for i,s in enumerate(f['soggetti']) if fam(s['tipo'])==fam(h[0]) and i not in used]
            if c and max(c)[0]>=.5: used.add(max(c)[1]); giuste+=1
            elif any(com(h[2:],z)>.5 for z in f['zone']): continue
            elif any(iou(h[2:],e)>=.55 for e in extra): falsi+=1
            elif any(fam(q[0])==fam(h[0]) and q[1]>=S[a]['scena e 6 riquadri'][fam(h[0])] and iou(h[2:],q[2:])>=.5 for a in altri for e in (', foto intera',', scena e 6 riquadri') for q in R[a+e][k]['indicazioni']): pool+=1; extra.append(h[2:])
            else: falsi+=1; ex.append((k,h[0],round(h[1],2),[round(z,2) for z in h[2:]]))
        for i,s in enumerate(f['soggetti']):
            if fam(s['tipo']): ok[k,i]=i in used
    return ok,giuste,pool,falsi,ex
def wil(k,n,z=1.96):
    p=k/n;d=1+z*z/n;q=(p+z*z/2/n)/d;e=z/d*math.sqrt(p*(1-p)/n+z*z/4/n/n);return f'{100*(q-e):.0f}-{100*(q+e):.0f}%'
def mc(a,b):
    x=sum(a[k] and not b[k] for k in a); y=sum(b[k] and not a[k] for k in a); n=x+y; k=min(x,y); return x,y,round(min(1,2*sum(math.comb(n,i) for i in range(k+1))/2**n),3) if n else 1
tutte=[k for k in G if G[k]=='sigillato']; vecchie=[k for k in tutte if not k.startswith('09_')]
for nome,foto in (('46 FOTO',tutte),('40 ORIGINALI',vecchie)):
    print('\n=====',nome,len(foto))
    for modo in ('scena e 6 riquadri','foto intera'):
        O={}
        for m in ('RF-DETR Medium','D-FINE Large','Apple Vision','Apple Vision con nomi'):
            sg=S[m][modo] if m in S else dict(veicolo=0,persona=0,animale=0)
            ok,g,po,fa,ex=corri(m,modo,foto,sg); O[m]=ok; n=sum(ok.values())
            t={f:[sum(v for (k,i),v in ok.items() if fam(D[k]['soggetti'][i]['tipo'])==f),sum(1 for (k,i) in ok if fam(D[k]['soggetti'][i]['tipo'])==f)] for f in F}
            b={q:[sum(v for (k,i),v in ok.items() if lo<=lu(D[k],D[k]['soggetti'][i])<hi),sum(1 for (k,i) in ok if lo<=lu(D[k],D[k]['soggetti'][i])<hi)] for q,lo,hi in (('<40',0,40),('40+',40,1e9),('<300',0,300),('300+',300,1e9))}
            ms=sorted(R[f'{m}, {modo}'][k]['ms'] for k in foto); print(f'{modo:19s} {m:22s} {n}/{len(ok)} [{wil(n,len(ok))}]',t,b,f'giuste {g} sfondo {po} falsi {fa} prec {100*(g+po)/max(1,g+po+fa):.0f}%  ms {ms[len(ms)//2]:.0f}')
        print('   RF/D-FINE disaccordi',mc(O['RF-DETR Medium'],O['D-FINE Large']))
