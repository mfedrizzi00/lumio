import sys,torch,glob,os,shutil,warnings,time,numpy as np; warnings.filterwarnings('ignore')
from lib import *
import coremltools as ct
from PIL import Image
m=load('S-o365+coco')
with torch.no_grad(): t=torch.jit.trace(m,torch.rand(1,3,640,640),strict=False)
sel=lambda op: op.op_type in('conv','batch_norm','relu','silu','max_pool','upsample_nearest_neighbor')
P={'fp32':ct.precision.FLOAT32,'fp16':ct.precision.FLOAT16,'misto':ct.transform.FP16ComputePrecision(op_selector=sel)}
f=sorted(glob.glob('VisDrone2019-DET-val/images/*.jpg'))[::20]; ims=[Image.open(p).convert('RGB').resize((640,640),Image.BILINEAR) for p in f]
ref=[]
for i in ims:
    with torch.no_grad(): a,b=m(torch.from_numpy(np.asarray(i).copy()).permute(2,0,1)[None].float()/255)
    ref.append((a.sigmoid().numpy()[0],b.numpy()[0]))
for n,pr in P.items():
    k=ct.convert(t,inputs=[ct.ImageType(name='image',shape=(1,3,640,640),scale=1/255.)],outputs=[ct.TensorType(name='scores'),ct.TensorType(name='boxes')],minimum_deployment_target=ct.target.iOS18,compute_precision=pr)
    d=f'{n}.mlpackage'; k.save(d); s=sum(os.path.getsize(os.path.join(a,b)) for a,_,c in os.walk(d) for b in c)/1e6
    for u in('CPU_ONLY','CPU_AND_GPU','CPU_AND_NE'):
        try:
            q=ct.models.MLModel(d,compute_units=ct.ComputeUnit[u]); q.predict({'image':ims[0]}); T=time.time(); tot=ok=0; D=[]
            for i,(ra,rb) in zip(ims,ref):
                o=q.predict({'image':i}); a=1/(1+np.exp(-o['scores'][0].astype(np.float64))); b=o['boxes'][0]
                for x in np.argwhere(ra>.5):
                    c=x[1]; tot+=1; R=rb[x[0]]; j=np.where(a[:,c]>.4)[0]
                    if len(j) and np.abs(b[j]-R).max(1).min()<.02: ok+=1; D.append(abs(a[j,c].max()-ra[x[0],c]))
            print('RISULTATO',n,u,round(s,1),'MB',f'conservati {ok}/{tot}','ms',round(1000*(time.time()-T)/len(ims)),flush=True)
        except Exception as e: print('RISULTATO',n,u,'ERRORE',str(e)[:200],flush=True)
