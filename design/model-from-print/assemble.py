import numpy as np, sys
sys.path.insert(0,'/tmp/w/model'); from stlslice import load
s,c=np.sin(np.radians(10)),np.cos(np.radians(10))
def front_to_dev(v,offY=3.2,offZ=77.0):
    x,y,z=v[...,0],v[...,1],v[...,2]
    # local y -> down the face, local z -> backwards along the face normal
    X=x    # a turn of 170 degrees about x (no mirror)
    Y=y*(-c)+z*(-s)+offY
    Z=y*(s)+z*(-c)+offZ
    return np.stack([X,Y,Z],-1)
F=front_to_dev(load('/tmp/w/model/stl/front.stl'))
B=load('/tmp/w/model/stl/back.stl')
M=load('/tmp/w/model/stl/middle.stl')
print('front dev bounds',F.reshape(-1,3).min(0).round(1),F.reshape(-1,3).max(0).round(1))
print('back bounds',B.reshape(-1,3).min(0).round(1),B.reshape(-1,3).max(0).round(1))
def write_stl(path,tris):
    import struct
    t=tris.astype(np.float32)
    n=np.cross(t[:,1]-t[:,0],t[:,2]-t[:,0]); l=np.linalg.norm(n,axis=1,keepdims=True); n=n/np.maximum(l,1e-9)
    with open(path,'wb') as f:
        f.write(b'\0'*80); f.write(struct.pack('<I',len(t)))
        rec=np.zeros(len(t),dtype=np.dtype([('n','<3f4'),('v','<9f4'),('a','<u2')])); rec['n']=n; rec['v']=t.reshape(-1,9); f.write(rec.tobytes())
write_stl('/tmp/w/model/stl/front_dev.stl',F); write_stl('/tmp/w/model/stl/back_dev.stl',B)
