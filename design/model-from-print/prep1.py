# Assemble the shells in device mm, write raw triangles + occluders for the visibility pass.
import numpy as np, sys, json
sys.path.insert(0,'/tmp/w/model')
from stlslice import load
from assemble import front_to_dev
F=front_to_dev(load('stl/front.stl'),offZ=77.0); B=load('stl/back.stl')
T=np.concatenate([F,B]).astype(np.float32)
# window occluder (front local coords -> dev)
w=np.array([[-42.4,-41.0,1.6],[42.4,-41.0,1.6],[42.4,43.6,1.6],[-42.4,43.6,1.6]])
W=front_to_dev(w,offZ=77.0)
occ=[[W[0],W[1],W[2]],[W[0],W[2],W[3]]]
fl=-45.72; S=400
occ+= [[[-S,fl,-S],[S,fl,S],[S,fl,-S]],[[-S,fl,-S],[-S,fl,S],[S,fl,S]]]
O=np.array(occ,dtype=np.float32)
open('vis_tris.bin','wb').write(T.tobytes()); open('vis_occ.bin','wb').write(O.tobytes())
print(len(T),'tris', T.reshape(-1,3).min(0), T.reshape(-1,3).max(0)); print('window',W.round(2))
np.save('asm_tris.npy',T)
