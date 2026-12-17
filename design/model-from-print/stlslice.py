import numpy as np, struct, sys
def load(f):
    b=open(f,'rb').read(); n=struct.unpack('<I',b[80:84])[0]
    a=np.frombuffer(b[84:84+n*50],dtype=np.dtype([('n','<3f4'),('v','<9f4'),('a','<u2')]))
    return a['v'].reshape(-1,3,3).astype(np.float64)
def slice_pts(t,axis,c):
    pts=[]
    for i,j in [(0,1),(1,2),(2,0)]:
        a=t[:,i];b=t[:,j]
        da=a[:,axis]-c; db=b[:,axis]-c
        m=(da*db)<0
        s=da[m]/(da[m]-db[m])
        pts.append(a[m]+(b[m]-a[m])*s[:,None])
    return np.concatenate(pts)
if __name__=='__main__':
    t=load(sys.argv[1]); axis=int(sys.argv[2])
    lo,hi=t[...,axis].min(),t[...,axis].max()
    for c in np.linspace(lo+0.2,hi-0.2,int(sys.argv[3])):
        p=slice_pts(t,axis,c)
        if len(p)==0: continue
        o=[k for k in range(3) if k!=axis]
        print('%s=%6.1f  %s[%6.1f,%6.1f] %s[%6.1f,%6.1f] n=%d'%('xyz'[axis],c,'xyz'[o[0]],p[:,o[0]].min(),p[:,o[0]].max(),'xyz'[o[1]],p[:,o[1]].min(),p[:,o[1]].max(),len(p)))
