"""Pack the nine Studio masters into 7.92 second phrases for the alarm timer."""
from wake_music import S, out, save
import soundfile as sf
import numpy as np
dest=out.parent/'ai/noctis-overlay/music'
dest.mkdir(exist_ok=True)
masters=sorted((out/'Studio').glob('0*.flac'))
assert len(masters)==9
for i,f in enumerate(masters):
    x,s=sf.read(f)
    assert s==S and len(x)==48*S and int(f.name[:2])==i+1
    for j in range(6):
        a=x[j*8*S:j*8*S+round(7.92*S)].copy()
        a[:441]*=np.linspace(0,1,441)[:,None]
        a[-3528:]*=np.linspace(1,0,3528)[:,None]
        save(dest/f'wake{i+4}_{j}.ogg',a*.84,True)
    print(f.name,flush=True)

