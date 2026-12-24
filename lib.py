import sys,torch,re,urllib.request
sys.path.insert(0,'dfine')
from src.core import YAMLConfig
C='dfine/configs/dfine/'
M={'N-coco':(C+'dfine_hgnetv2_n_coco.yml','dfine_n_coco.pth'),'S-coco':(C+'dfine_hgnetv2_s_coco.yml','dfine_s_coco.pth'),
'S-o365+coco':(C+'objects365/dfine_hgnetv2_s_obj2coco.yml','dfine_s_obj2coco.pth'),'S-o365':(C+'objects365/dfine_hgnetv2_s_obj365.yml','dfine_s_obj365.pth'),
'M-o365+coco':(C+'objects365/dfine_hgnetv2_m_obj2coco.yml','dfine_m_obj2coco.pth')}
class Net(torch.nn.Module):
    def __init__(s,cfg):
        super().__init__(); s.m=cfg.model.deploy()
    def forward(s,x):
        o=s.m(x); return o['pred_logits'],o['pred_boxes']
def load(name):
    y,p=M[name]; cfg=YAMLConfig(y,resume=p)
    if 'HGNetv2' in cfg.yaml_cfg: cfg.yaml_cfg['HGNetv2']['pretrained']=False
    k=torch.load(p,map_location='cpu',weights_only=False); st=k['ema']['module'] if 'ema' in k else k['model']
    cfg.model.load_state_dict(st); return Net(cfg).eval()
