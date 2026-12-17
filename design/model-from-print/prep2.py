import numpy as np, json, struct, sys
T=np.load('asm_tris.npy').astype(np.float64)
r=json.load(open('vis_counts.json')); vis=np.array(r['c'])/r['N']
keep=vis>0
T=T[keep]; vis=vis[keep]
# drop degenerate
fn=np.cross(T[:,1]-T[:,0],T[:,2]-T[:,0]); area=np.linalg.norm(fn,axis=1)/2
ok=area>1e-6; T=T[ok]; vis=vis[ok]; fn=fn[ok]; area=area[ok]
fn=fn/np.linalg.norm(fn,axis=1,keepdims=True)
print('tris kept',len(T))
P=T.reshape(-1,3); key=np.round(P*1000).astype(np.int64)
_,vid=np.unique(key,axis=0,return_inverse=True); vid=vid.reshape(-1)
nv=vid.max()+1
corner_face=np.repeat(np.arange(len(T)),3)
order=np.argsort(vid,kind='stable'); sv=vid[order]
bounds=np.flatnonzero(np.diff(sv))+1; groups=np.split(order,bounds)
cosc=np.cos(np.radians(32))
cn=np.zeros((len(P),3)); cao=np.zeros(len(P))
for g in groups:
    f=corner_face[g]; N=fn[f]; A=area[f][:,None]
    M=(N@N.T)>cosc
    w=M*A.T  # weights: area of each neighbour face
    s=w@N
    cn[g]=s/np.linalg.norm(s,axis=1,keepdims=True)
    cao[g]=(w@vis[f])/w.sum(1)
# final verts: dedupe by (vid, quantized normal)
qn=np.round(cn*127).astype(np.int64)
k2=np.concatenate([vid[:,None],qn],1)
uk,inv=np.unique(k2,axis=0,return_inverse=True); inv=inv.reshape(-1)
V=np.zeros((len(uk),3)); Nn=np.zeros((len(uk),3)); AO=np.zeros(len(uk))
V[inv]=P; Nn[inv]=cn; 
cnt=np.bincount(inv,minlength=len(uk)); AO=np.bincount(inv,weights=cao,minlength=len(uk))/cnt
print('verts',len(uk),'indices',len(inv))
# to app cm: x=X/10, y=(Y+45.725)/10, z=(Z-85.4786)/10+3.35
Va=np.stack([V[:,0]/10,(V[:,1]+45.725)/10,(V[:,2]-85.4786)/10+3.35],1)
print('app bounds',Va.min(0).round(3),Va.max(0).round(3))
ao=np.clip(AO/0.28,0,1)**0.8
np.savez('mesh.npz',V=Va,N=Nn,AO=ao,I=inv)
# binary: magic, nv, ni; positions f32x3; normals i8x3 + ao u8; indices u16/u32
idx=inv.astype(np.uint16 if len(uk)<65536 else np.uint32)
with open('noctis-body.mesh','wb') as f:
    f.write(b'NCM1'); f.write(struct.pack('<III',len(uk),len(inv),idx.itemsize))
    f.write(Va.astype('<f4').tobytes())
    na=np.zeros((len(uk),4),np.int8); na[:,:3]=np.round(Nn*127).astype(np.int8)
    b=na.view(np.uint8); b[:,3]=np.round(ao*255).astype(np.uint8)
    f.write(b.tobytes()); f.write(idx.astype('<'+idx.dtype.char).tobytes())
import os; print('bytes',os.path.getsize('noctis-body.mesh'))
