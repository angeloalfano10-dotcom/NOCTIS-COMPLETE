# /// script
# requires-python = ">=3.12"
# dependencies = ["numpy", "scipy", "imageio-ffmpeg"]
# ///
"""uv run tools/wake_music.py. Original scores, no external samples."""
from pathlib import Path
from functools import lru_cache
import subprocess
import numpy as np
from scipy import signal
from imageio_ffmpeg import get_ffmpeg_exe

S = 44100
out = Path(__file__).resolve().parents[1] / "music"
(out / "opus").mkdir(parents=True, exist_ok=True)
# Each bar lasts two seconds. Scale degrees from the key, 0 rests, dots sustain.
# A / response / development / final cadence. Lower-case v is a major V in minor.
scores = [
 ("First Light",62,False,"piano",[
 "1 3..5 5 2..7 6 8.76 4 5.4.",
 "2 4.68 3 7.53 4 6.54 5 2..5",
 "6 8..9 3 a.75 4 6.89 5 7.25",
 "1 3.55 5 2.57 4 8.64 1 3.1."]),
 ("Porcelain Waltz",65,False,"box",[
 "1 5..321 4 6.4.0. 2 4.6234 5 3.2...",
 "3 7.5357 6 8.6.0. 2 9.8642 5 5...45",
 "4 6.8.65 1 3.5.32 2 4.6.89 5 7...65",
 "1 5..321 4 6.4.68 5 7.5297 1 8....."]),
 ("East Window",57,True,"piano",[
 "1 00333.5. 6 6...5.3. 4 00222.4. v 5.......",
 "6 00333.8. 3 7...5.3. 4 4.6.5.4. v 2...5...",
 "4 6..54.6. 1 8..75.3. 2 4..32.4. v 5...2.5.",
 "6 00333.5. 4 6...8.6. v 5.22..5. 1 8......."]),
 ("Orbit",64,False,"pluck",[
 "1 3..50.23 6 1...0.35 4 6..80.56 5 5...2...",
 "6 8..90.85 3 7..50.35 4 6..50.43 5 2...0.52",
 "2 4..60.89 6 8..50.31 4 4..80.65 5 7..90.75",
 "1 3..50.23 6 1...0.35 4 6..80.56 1 5..38..."]),
 ("Daybreak Run",60,False,"piano",[
 "1 1.358. 3 7.5.3. 4 4.5686 5 5...32",
 "6 3.5689 4 a.8.6. 2 9.8642 5 5...67",
 "4 8.6546 1 5.3213 2 4.6898 5 7.5257",
 "1 1.358. 3 7.5.3. 4 6.8457 1 8....."])
]

@lru_cache(maxsize=240)
def voice(kind,n):
    f=440*2**((n-69)/12)
    t=np.arange(3*S)/S
    x=t*(2*np.pi*f)
    if kind=="piano":
        y=0
        for h,a in enumerate([1,.57,.29,.19,.115,.065,.046,.026,.014,.009],1):
            p=x*h*(1+.000092*h*h)
            y+=a*np.exp(-t*(1.15+f/690+.67*(h-1)))*(np.sin(p)+.42*np.sin(p*1.00145))
        y+=.09*np.exp(-t*48)*np.sin(x*5.31)
        attack=.003
    elif kind=="box":
        y=np.sin(x)*np.exp(-2.2*t)+.32*np.sin(2.003*x)*np.exp(-4*t)+.17*np.sin(3.987*x)*np.exp(-7*t)+.07*np.sin(5.42*x)*np.exp(-15*t)
        attack=.006
    elif kind=="pluck":
        y=np.sin(x+1.15*np.exp(-9*t)*np.sin(2*x))*np.exp(-3.3*t)+.25*np.sin(2*x)*np.exp(-5*t)
        attack=.009
    elif kind=="bow":
        p=x+.054*np.sin(t*31)
        y=sum((np.sin(p*h)+.6*np.sin(p*h*.997)+.55*np.sin(p*h*1.0035))/h**1.65 for h in range(1,8))*.5
        attack=.14
    else:
        y=(np.sin(x)+.65*np.sin(2*x)+.23*np.sin(3*x)+.1*np.sin(4*x))*np.exp(-2*t)
        attack=.014
    return (y*(1-np.exp(-t/attack))).astype('f')

def render(i,title,key,minor,lead,phrases):
    rng=np.random.default_rng(i+1860)
    mix=np.zeros((S*51,2),dtype='f')
    scale=[0,2,3,5,7,8,10] if minor else [0,2,4,5,7,9,11]
    def midi(d):
        o,j=divmod(d-1,7)
        return key+12*o+scale[j]
    def play(at,kind,d,gain,length,pan=0,alter=0):
        pos=int((at+.012+rng.uniform(-.007,.007))*S)
        tail=.43 if kind in ('piano','bow','box') else .14
        a=voice(kind,midi(d)+alter)[:int((length+tail)*S)].copy()
        k=min(len(a),int(tail*S))
        a[-k:]*=np.cos(np.linspace(0,np.pi/2,k))**2
        a*=gain*rng.uniform(.94,1.05)
        mix[pos:pos+len(a),0]+=a*(1-pan)
        mix[pos:pos+len(a),1]+=a*(1+pan)
    for section,p in enumerate([0,1,0,2,1,3]):
        parts=phrases[p].split()
        for b,(ch,bar) in enumerate(zip(parts[::2],parts[1::2])):
            start=8*section+2*b
            root=5 if ch=='v' else int(ch)
            end=section==5 and b==3
            def chord(at,kind,j,gain,length,pan=0):
                deg=root+2*(j%3)+7*(j//3)-7
                play(start+at,kind,deg,gain,length,pan,int(ch=='v' and j%3==1))
            unit=2/len(bar)
            for u,c in enumerate(bar):
                if c in '0.': continue
                d=int(c,16)
                at=start+u*unit
                dur=unit*(1+len(bar[u+1:])-len(bar[u+1:].lstrip('.')))
                play(at,lead,d,1 if u==0 else .86,dur*.91,.06)
                if section>=2 and (u==0 or dur>=.5 or section==5):
                    play(at,'box' if lead!='box' else 'piano',d,.45,dur,-.19)
                if section>=4 and dur>=.49:
                    play(at,'bow',d-7,.42,dur,.22)
            chord(0,'bass' if i in (2,3) else 'piano',-3,.68,1.5,-.05)
            if section>=1 or i==2:
                for j in range(3):
                    chord(.03*j,'bow',j,.20+.035*section,1.69,(-.36,.34,-.16)[j])
            if end:
                for j in range(4): chord(.025*j,'piano',j,.57,1.85,.2)
                continue
            # Five distinct left hands, with additional motion on each return.
            patterns=[
                [0,2,3,4,2,3,4,2],
                [0,None,2,None,1,2],
                [0,2,3,2,0,2,4,3],
                [0,3,2,4,1,3,2,5],
                [0,2,3,1,2,4]]
            pattern=patterns[i]
            for j,h in enumerate(pattern):
                if h is None or (section==0 and j) or (section==1 and j%2): continue
                offset=2*j/len(pattern)
                chord(offset,['piano','piano','bass','pluck','piano'][i],h,
                      .41 if j%2==0 else .29,.39,-.32 if j%2 else .25)
                if i==1 and j in (2,4): chord(offset,'piano',3,.31,.29,.25)
            if section>=3:
                for offset in ([1.333] if i==1 else [1]):
                    chord(offset,'bass',-1,.53,.52)
                if i in (2,3,4):
                    for j in range(2 if section==3 else 4):
                        t=np.arange(int(.16*S))/S
                        thump=np.sin(2*np.pi*(104*t+1.5*(1-np.exp(-45*t))))*np.exp(-24*t)
                        pos=int((start+j*(1 if section==3 else .5))*S)
                        mix[pos:pos+len(t)]+=.44*thump[:,None]
            if section>=4 and b%2==1:
                for j,h in enumerate([2,3,4]):
                    chord(1+j/3,'box' if i!=3 else 'piano',h,.29,.29,.42)
    return master(mix,rng)

def db(a):
    return 10*np.log10(np.mean(a*a)+1e-14)

def master(mix,rng):
    # Diffuse stereo room with early reflections and a short dark tail.
    t=np.arange(S)/S
    dry=mix.mean(axis=1)
    for ch in range(2):
        ir=signal.sosfilt(signal.butter(2,4500,fs=S,output='sos'),rng.normal(size=S))
        ir*=np.exp(-6*t)*(t>.027)
        ir*=.26/np.linalg.norm(ir)
        for ms in [19,37,63,103]:
            ir[int((ms+rng.uniform(-4,4))*S/1000)]=.115
        mix[:,ch]+=signal.oaconvolve(dry,ir)[:len(dry)]
    mix=signal.sosfilt(signal.butter(2,72,'highpass',fs=S,output='sos'),mix,axis=0)[:48*S]
    # Ride levels slowly across phrase boundaries.
    levels=[db(a) for a in np.split(mix,6)]
    gain=np.array([-30,-27,-24,-21,-19,-17])-levels
    mix*=10**(np.interp(np.arange(len(mix))/S,np.arange(4,48,8),gain)[:,None]/20)
    mix[-S:]*=np.cos(np.linspace(0,np.pi/2,S)[:,None])**2
    return .77*np.tanh(mix/.77)

def ff(*args,data=None):
    return subprocess.run([get_ffmpeg_exe(),'-loglevel','error','-y',*map(str,args)],
                          input=data,stdout=subprocess.PIPE,check=True).stdout

def save(path,a,opus=False):
    opts=['-ar','16000','-ac','1','-c:a','libopus','-frame_duration','60','-b:a','26k','-vbr','constrained'] if opus else ['-b:a','224k']
    ff('-f','f32le','-ar',S,'-ac',1 if opus else 2,'-i','-',*opts,path,data=(a.mean(axis=1) if opus else a).astype('<f').tobytes())
    x=np.frombuffer(ff('-i',path,'-ar',16000,'-f','f32le','-'),'<f').reshape(-1,1 if opus else 2)
    assert abs(len(x)/16000-len(a)/S)<.03 and np.max(abs(x))<.99
    return x

if __name__=='__main__':
    reel=[]
    for i,score in enumerate(scores):
        name=f'{i+1:02} '+score[0]
        mix=render(i,*score)
        x=save(out/(name+'.mp3'),mix)
        levels=[round(db(a),1) for a in np.split(x,6)]
        clips=[]
        for j,start in enumerate([0,16,40]):
            a=mix[start*S:start*S+round(7.92*S)].copy()
            a[:441]*=np.linspace(0,1,441)[:,None]
            a[-11025:]*=np.linspace(1,0,11025)[:,None]
            y=save(out/'opus'/(name.replace(' ','_')+f'_{j+1}.ogg'),a,True)
            clips.append(round(db(y),1))
        print(name,levels,clips,flush=True)
        a=mix[40*S:].copy()
        a[:2205]*=np.linspace(0,1,2205)[:,None]
        reel.append(a)
    save(out/'Five finales.mp3',np.concatenate(reel))

