import json,sys,numpy as np,os
GT={'veicolo':{4,5,6,9},'persona':{1,2}}
def iou(a,b):
    if len(a)==0 or len(b)==0: return np.zeros((len(a),len(b)))
    a=a[:,None];b=b[None]; w=np.clip(np.minimum(a[...,2:],b[...,2:])-np.maximum(a[...,:2],b[...,:2]),0,None).prod(-1); A=lambda z:(z[...,2]-z[...,0])*(z[...,3]-z[...,1]); return w/np.maximum(A(a)+A(b)-w,1e-9)
def inside(b,ig):
    if len(ig)==0 or len(b)==0: return np.zeros(len(b),bool)
    w=np.clip(np.minimum(b[:,None,2:],ig[None,:,2:])-np.maximum(b[:,None,:2],ig[None,:,:2]),0,None).prod(-1); return (w/np.maximum(((b[:,2]-b[:,0])*(b[:,3]-b[:,1]))[:,None],1e-9)).max(1)>.5
def load(p):
    r=[]
    for l in open(p.replace('/images/','/annotations/').replace('.jpg','.txt')):
        v=[int(x) for x in l.strip().strip(',').split(',')]; r.append((v[0],v[1],v[0]+v[2],v[1]+v[3],v[4],v[5]))
    return np.array(r).reshape(-1,6)
B=[(0,16),(16,24),(24,40),(40,64),(64,1e9)]
def run(out,strat,g):
    M=[];N=[]
    for k,(p,sz,r) in enumerate(out):
        a=load(p); gt=a[np.isin(a[:,5],list(GT[g]))&(a[:,4]>0)][:,:4].astype(float); ig=a[(a[:,5]==0)|(a[:,5]==11)|(a[:,4]==0)][:,:4].astype(float)
        s,b=r[strat][g]; i=np.argsort(-s); s,b=s[i],b[i]; q=s>.05; s,b=s[q],b[q]
        if strat=='intera':   # doppioni
            keep=[]; 
            I=iou(b,b); dead=np.zeros(len(b),bool)
            for x in range(len(b)):
                if dead[x]: continue
                keep.append(x); dead|=I[x]>.55
            s,b=s[keep],b[keep]
        I=iou(b,gt); used=np.zeros(len(gt),bool); sc=np.zeros(len(gt)); ign=inside(b,ig)
        for x in range(len(b)):
            c=np.where(~used,I[x],0) if len(gt) else np.array([])
            if len(c) and c.max()>=.5: j=c.argmax(); used[j]=True; sc[j]=s[x]; M.append((k%2,s[x],1))
            elif not ign[x]: M.append((k%2,s[x],0))
        L=np.maximum(gt[:,2]-gt[:,0],gt[:,3]-gt[:,1])
        N+= [(k%2,l,v) for l,v in zip(L,sc)]
    M=np.array(M);N=np.array(N); dev=M[M[:,0]==0]; o=dev[np.argsort(-dev[:,1])]; pr=np.cumsum(o[:,2])/np.arange(1,len(o)+1); ok=np.where(pr>=.8)[0]; t=o[ok[-1],1] if len(ok) else 1
    te=M[(M[:,0]==1)&(M[:,1]>=t)]; T=N[N[:,0]==1]; rec=[(T[(T[:,1]>=a)&(T[:,1]<b)][:,2]>=t) for a,b in B]
    return t,te[:,2].mean(),(T[:,2]>=t).mean(),[(round(100*r.mean()),len(r)) for r in rec]
def m(out,strat,g,P):
    # soglia fissata sulla meta' A, risultato sulla meta' B, solo soggetti >= 40 px
    A=[[],[]];N=[[],[]]
    for k,(p,sz,r) in enumerate(out):
        a=load(p); gt=a[np.isin(a[:,5],list(GT[g]))&(a[:,4]>0)][:,:4].astype(float); ig=a[(a[:,5]==0)|(a[:,5]==11)|(a[:,4]==0)][:,:4].astype(float)
        s,b=r[strat][g]; i=np.argsort(-s); s,b=s[i],b[i]; q=s>.05; s,b=s[q],b[q]
        I=iou(b,gt); used=np.zeros(len(gt),bool); sc=np.zeros(len(gt)); ign=inside(b,ig); L=np.maximum(gt[:,2]-gt[:,0],gt[:,3]-gt[:,1])
        for x in range(len(b)):
            c=np.where(~used,I[x],0) if len(gt) else np.array([])
            if len(c) and c.max()>=.5:
                j=c.argmax(); used[j]=True; sc[j]=s[x]
                if L[j]>=40: A[k%2].append((s[x],1))
            elif not ign[x] and max(b[x,2]-b[x,0],b[x,3]-b[x,1])>=40: A[k%2].append((s[x],0))
        N[k%2]+=list(sc[L>=40])
    o=np.array(sorted(A[0],reverse=True)); pr=np.cumsum(o[:,1])/np.arange(1,len(o)+1); ok=np.where(pr>=P)[0]; t=o[ok[-1],0]
    B=np.array(A[1]); B=B[B[:,0]>=t]; return 'soglia %.2f trovati %d%% giusti %d%% su %d'%(t,100*(np.array(N[1])>=t).mean(),100*B[:,1].mean(),len(N[1]))

j=json.load(open('vision.json')); O=[]
for f in j['foto']:
    r={}
    for st in('intera','riquadri'):
        a=np.array(f[st],float).reshape(-1,5); i=np.argsort(-a[:,0]); a=a[i]
        if st=='riquadri':
            I=iou(a[:,1:],a[:,1:]); dead=np.zeros(len(a),bool); k=[]
            for x in range(len(a)):
                if dead[x]: continue
                k.append(x); dead|=I[x]>.55
            a=a[k]
        r[st]={'persona':(a[:,0],a[:,1:])}
    O.append(('VisDrone2019-DET-val/images/'+f['f'],(f['w'],f['h']),r))
print('ESITO indicazioni totali',sum(len(o[2]['riquadri']['persona'][0]) for o in O),'intera',sum(len(o[2]['intera']['persona'][0]) for o in O))
c=np.concatenate([o[2]['riquadri']['persona'][0] for o in O]); print('ESITO confidenze',np.percentile(c,[0,10,50,90,100]).round(2))
for st in('intera','riquadri'):
    # senza soglia: tutto quello che Vision restituisce
    tp=fp=0; T=[]
    for k,(p,z,r) in enumerate(O):
        a=load(p); gt=a[np.isin(a[:,5],[1,2])&(a[:,4]>0)][:,:4].astype(float); ig=a[(a[:,5]==0)|(a[:,5]==11)|(a[:,4]==0)][:,:4].astype(float)
        s,b=r[st]['persona']; I=iou(b,gt); used=np.zeros(len(gt),bool); g=inside(b,ig)
        for x in range(len(b)):
            q=np.where(~used,I[x],0) if len(gt) else np.array([])
            if len(q) and q.max()>=.5: used[q.argmax()]=True; tp+=k%2
            elif not g[x]: fp+=k%2
        if k%2: T+=list(zip(np.maximum(gt[:,2]-gt[:,0],gt[:,3]-gt[:,1]),used))
    T=np.array(T); print('ESITO',st,'tutto: giusti %d%% trovati %d%%'%(100*tp/max(1,tp+fp),100*T[:,1].mean()),[(a,b,round(100*T[(T[:,0]>=a)&(T[:,0]<b)][:,1].mean()),int(((T[:,0]>=a)&(T[:,0]<b)).sum())) for a,b in B+[(40,1e9)]])
    for P in(.8,.9):
        try: print('ESITO',st,'precisione',P,m(O,st,'persona',P))
        except Exception as e: print('ESITO',st,P,'non raggiungibile',type(e).__name__)
n=j['nomi']; print('NOMI totale',len(n)); K=['statue','sculpture','monument','tower','castle','church','cathedral','dome','bridge','tractor','train','locomotive','truck','car','vehicle','boat','ship','horse','cow','cattle','sheep','deer','bird','dog','mountain','lake','waterfall','tree','barn','farm','vineyard','building','house','lighthouse','arch','fountain','ruins','temple','clock_tower','machine','harvester','crane','bicycle','motorcycle','silhouette','reflection','shadow']
print('NOMI presenti',[k for k in K if k in n]); print('NOMI assenti',[k for k in K if k not in n]); print('NOMI simili',[x for x in n if any(k in x for k in('statue','sculpt','monument','tower','church','castle','tractor','train','farm','vehicle','build','dome','ruin'))])
