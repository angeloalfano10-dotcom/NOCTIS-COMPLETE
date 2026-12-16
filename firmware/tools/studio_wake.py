"""NOCTIS acoustic sessions. See music/Studio/Credits.txt for sample sources."""
from wake_music import S, out, scores, save, db
from functools import lru_cache
import re
import soundfile as sf
import numpy as np
from scipy import signal
from pedalboard import Reverb

cache=out.parent/'deps/instruments'
out=out/'Studio'
(out/'opus').mkdir(exist_ok=True,parents=True)
library={}
for pattern,kind,octave in [('*.mp3','grand',1),('susvib*.wav','cello',2),
 ('Vln*.wav','violin',2),('pizz*.wav','pizz',2),('KSHarp*.wav','harp',1)]:
    for f in cache.glob(pattern):
        note,sharp,num=re.search(r'([A-G])([s#]?)(\d)',f.name).groups()
        n=12*(int(num)+octave)+'C D EF G A B'.index(note)+bool(sharp)
        v=int(f.stem.split('v')[1]) if kind=='grand' else 0
        library.setdefault((kind,v),{})[n]=f
for k in ['petal','electric']:
    library[k,0]={int(f.stem[len(k):]):f for f in cache.glob(k+'*.aif')}

@lru_cache(220)
def sample(k,n,v):
    bank=library[k,v]
    src=min(bank,key=lambda t:abs(n-t))
    x,s=sf.read(bank[src],frames=S*5,always_2d=True,dtype='float32')
    tuning={'petal':.19,'electric':.09,'harp':-.075}.get(k,0)
    ratio=2**((n-src-tuning)/12)*s/S
    if ratio!=1:
        x=signal.resample(x,round(len(x)/ratio),axis=0)
    if k=='grand':
        x=x[max(0,np.argmax(abs(x[:6000]).max(axis=1)>.035*abs(x[:12000]).max())-200):]
    if k in ('petal','electric'):
        x=signal.sosfilt(signal.butter(2,2900,fs=S,output='sos'),x,axis=0)
    x=x[:4*S].astype('f')
    x[:80]*=np.linspace(0,1,80)[:,None]
    x/=max(np.sqrt(np.mean(x[:S//2]**2)),abs(x).max()/10)
    return x

def arrange(i,score):
    title,key,minor,_,phrases=score
    rng=np.random.default_rng(16+i)
    mix=np.zeros((51*S,2),'f')
    scale=[0,2,3,5,7,8,10] if minor else [0,2,4,5,7,9,11]
    def midi(d):return key+12*((d-1)//7)+scale[(d-1)%7]
    def hit(t,k,n,g,dur,pan=0,vel=0):
        v=[3,6,9,12][int(np.clip(stage//2+vel,0,3))] if k=='grand' else 0
        release={'grand':.45,'harp':.58,'pizz':.28,'electric':.29,'petal':.36}.get(k,.39)
        a=sample(k,n,v)[:round((dur+release)*S)].copy()
        l=min(len(a),round(S*release))
        a[-l:]*=np.cos(np.linspace(0,np.pi/2,l))[:,None]**2
        if k in ('violin','cello','petal'):
            l=min(len(a),int(S*(.31 if k=='petal' else .17)))
            a[:l]*=np.sin(np.linspace(0,np.pi/2,l))[:,None]**2
        pos=round(S*(t+.022+rng.uniform(-.011,.011)+.023*np.sin(np.pi*t/2)))
        mix[pos:pos+len(a)]+=a*(g*rng.uniform(.94,1.055)*np.array([1-pan,1+pan]))
    for stage,idx in enumerate([0,1,0,2,1,3]):
        seq=phrases[idx].split()
        for b,(ch,bar) in enumerate(zip(seq[::2],seq[1::2])):
            t=stage*8+2*b
            root=5 if ch=='v' else int(ch)
            chord=[midi(root+j-7)+(ch=='v' and j==2) for j in [0,2,4]]
            low=chord[0]-12
            if low<36:low+=12
            last=stage==5 and b==3
            # Pedal lifts before the next change of harmony.
            for u,c in enumerate(bar):
                if c in '0.':continue
                n=midi(int(c,16))
                off=2*u/len(bar)
                rest=bar[u+1:]
                d=2*(1+len(rest)-len(rest.lstrip('.')))/len(bar)
                g=(1 if u==0 else .86 if d>=.48 else .72)
                hit(t+off,'grand',n,g,max(d*.91,min(1.94-off,d+.29)),.035,int(stage>=3 and (u==0 or d>.6)))
                if i==3 or (i==0 and stage>=4 and d>=.5):
                    hit(t+off,'electric',n,.57*g if i==3 else .15*g,d*.76,.15)
                if i==1 and (stage>=1 or u==0):
                    hit(t+off,'harp',n+12,.35*g,d*.74,-.23)
                if stage>=3 and d>=.5 and i in (0,2,4):
                    hit(t+off,'violin',n,.34 if i==2 else .21,d*.87,.22)
                if stage>=4 and (u==0 or last):
                    hit(t+off+.015,'grand',n+12,.34,d,-.08,-1)
            hit(t,'grand',low,.50,1.78,-.095,-1)
            if i==2 or stage>=2:
                hit(t,'cello' if i in (0,2) else 'pizz',low,.45 if i==2 else .34,1.65,-.18)
            if stage>=1:
                for j,q in enumerate(chord):
                    if i==3 or (i in (0,2) and stage>1):
                        hit(t+.017*j,'petal',q+12,.14 if i==3 else .065,1.66,(-.27,.23,.05)[j])
                    if i==2 or (stage>=3 and i!=3):
                        hit(t+.02*j,'violin' if q>=56 else 'cello',q,.135 if i!=2 else .21,1.73,.14*(j-1))
            if last:
                for j,q in enumerate(chord):
                    hit(t+.024*j,'grand',q,.46,1.45,-.08)
                continue
            hands=[[0,2,3,4,2,3,4,2],[0,None,2,None,1,2],[0,2,3,2,0,2,4,3],
                   [0,3,2,4,1,3,2,5],[0,2,3,1,2,4]][i]
            for j,h in enumerate(hands):
                if h is None or (stage==0 and j and (i!=1 or j%2)) or (stage==1 and j%2):continue
                pos=2*j/len(hands)
                q=chord[h%3]+12*(h//3)
                k='harp' if i==4 or (i==0 and stage==3) else 'electric' if i==3 else 'grand'
                hit(t+pos,k,q,.34 if j%2==0 else .25,min(1.9-pos,.67),-.15,-1)
                if i==1 and j in [2,4]:hit(t+pos,'grand',chord[0]+12,.27,.25,-.11,-1)
            if stage>=3 and i in (1,3,4):
                hit(t+(4/3 if i==1 else 1),'pizz',low+7,.36,.48,.12)
            if stage>=3 and b%2:
                for j in range(3):
                    hit(t+1+j/3,'harp',chord[j]+12,.25,.32,.28)
    room=Reverb(room_size=.58,damping=.62,wet_level=.115,dry_level=.5,width=.94)
    x=room(mix.T.copy(),S).T[:48*S]
    x=signal.sosfilt(signal.butter(2,52,'highpass',fs=S,output='sos'),x,axis=0)
    levels=[db(a) for a in np.split(x,6)]
    gain=np.array([-30,-27,-24,-21,-19,-17])-levels
    x*=10**(np.interp(np.arange(len(x))/S,np.arange(4,48,8),gain)[:,None]/20)
    x[-S:]*=np.cos(np.linspace(0,np.pi/2,S)[:,None])**2
    return .8*np.tanh(x/.8)

if __name__=='__main__':
    reel=[]
    for i,score in enumerate(scores):
        name=f'{i+1:02} '+score[0]
        x=arrange(i,score)
        sf.write(out/(name+'.flac'),x,S,subtype='PCM_24')
        y=save(out/(name+'.mp3'),x)
        print(name,[round(float(db(a)),1) for a in np.split(y,6)],flush=True)
        for j,t in enumerate([0,16,40]):
            a=x[t*S:t*S+round(7.92*S)].copy()
            a[:441]*=np.linspace(0,1,441)[:,None]
            a[-11025:]*=np.linspace(1,0,11025)[:,None]
            save(out/'opus'/(name.replace(' ','_')+f'_{j+1}.ogg'),a,True)
        a=x[32*S:40*S].copy()
        a[:2205]*=np.linspace(0,1,2205)[:,None]
        a[-13230:]*=np.linspace(1,0,13230)[:,None]
        reel.append(a)
    save(out/'Sampler.mp3',np.concatenate(reel))
