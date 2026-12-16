"""Four additional NOCTIS pieces. Run after studio_wake.py."""
from studio_wake import cache, out, S, db, save, sample, library, Reverb, sf, np, re, signal
from functools import lru_cache

for kind,prefix,offset in [('nylon','nylon',1),('steel','acoustic',1),('flute','LDFlute',2),('tranh','tranh',2)]:
    bank=library[kind,0]={}
    for path in sorted((cache/'gallery').glob(prefix+'*')):
        note,sharp,num=re.search(r'_([A-G])([s#]?)(\d)',path.name).groups()
        n=12*(int(num)+offset)+'C D EF G A B'.index(note)+bool(sharp)
        # Exclude two mislabeled guitar takes.
        if (kind,n) not in [('nylon',74),('nylon',71)]:bank[n]=path

@lru_cache(120)
def take(k,n):
    if k not in ('nylon','steel','flute','tranh'):return sample(k,n,0)
    bank=library[k,0]
    src=min(bank,key=lambda t:abs(n-t))
    a,s=sf.read(bank[src],always_2d=True,frames=4*S,dtype='float32')
    trim=max(0,np.argmax(abs(a).max(1)>.035*abs(a).max())-int(s*.006))
    a=a[trim:]
    cents={59:17,61:38,63:19,66:0,68:0,71:0,73:0,75:0}.get(src,0) if k=='tranh' else 0
    a=signal.resample(a,round(len(a)*S/s*2**((src-n+cents/100)/12)),axis=0)
    a=signal.sosfilt(signal.butter(2,5400 if k=='tranh' else 8300,fs=S,output='sos'),a,axis=0)
    a[:100]*=np.linspace(0,1,100)[:,None]
    return a/max(np.sqrt(np.mean(a[:S//3]**2)),abs(a).max()/11)

# Bar strings index the notes below. Dots hold a note and zero leaves space.
songs=[
 ('Terracotta','nylon',[59,60,62,64,65,67,69,71,72,74],
 [[45,52,57,60],[41,48,53,57],[48,52,55,60],[43,50,55,59],[40,47,52,56]],
 ['4..327 5.4.2. 6.432. 3...12','7.9876 5..457 6.9242 3.14..',
  '9..874 7.5.2. 4.6321 4...34','7.4327 5.42.. 4.31.. 2.....'],
 ['0123','0124','1024','0140']),
 ('Open Road','steel',[57,59,61,62,64,66,67,69,71,73,74],
 [[50,57,62,66],[45,52,57,61],[47,54,59,62],[43,50,55,59]],
 ['6..580.6 5...3.1. 2..460.5 4...2.5.','8.6.4..2 7..690.7 6.8.a.86 5...0.45',
  '9..876.4 6..54.24 7.9.b.97 8...5.8.','6..58.06 5..315.. 7.9.7.54 4.......'],
 ['0123','2301','2031','0130']),
 ('River Lanterns','tranh',[59,61,63,66,68,71,73,75,78,80],
 [[47,54,59,63],[44,51,56,59],[42,49,54,61],[51,58,63,66]],
 ['3...24.. 5.4.3... 2..13.24 3.......','6.54..35 4...2.1. 3.45..67 6.......',
  '8...76.4 5.65..31 2.4.57.5 4.....02','3..245.6 8.76..54 2..45.42 1.......'],
 ['0120','1200','3122','0120']),
 ('Amber Courtyard','nylon',[62,63,66,67,69,70,72,74,75,78],
 [[50,57,62,66],[51,58,63,67],[43,50,55,58],[48,55,60,63]],
 ['1..23.41 2...0.32 4..565.4 3...2.1.','5.65..43 4..21.24 7.65..42 3...1...',
  '8..765.3 4.56..74 2..432.1 3.45..65','5.431.23 4..565.4 2.32..02 1.......'],
 ['0120','0230','0210','0210'])]

def compose(i,song):
    title,lead,notes,chords,lines,harmony=song
    mix=np.zeros((51*S,2),'f')
    rng=np.random.default_rng(42+i)
    def hit(t,k,n,g,d,pan=0):
        r={'flute':.17,'cello':.4,'pizz':.22,'tranh':.56}.get(k,.32)
        a=take(k,n)[:round((d+r)*S)].copy()
        l=min(len(a),round(r*S))
        a[-l:]*=np.cos(np.linspace(0,np.pi/2,l))[:,None]**2
        if k in ('cello','flute'):
            l=min(len(a),int(S*(.17 if k=='cello' else .04)))
            a[:l]*=np.sin(np.linspace(0,np.pi/2,l))[:,None]**2
        j=round(S*(t+.036+.019*np.sin(t*np.pi)+rng.uniform(-.007,.007)))
        mix[j:j+len(a)]+=a*(g*rng.uniform(.94,1.04)*np.array([1-pan,1+pan]))
    for st,p in enumerate([0,1,0,2,1,3]):
        for b,bar in enumerate(lines[p].split()):
            t=8*st+2*b
            c=chords[int(harmony[p][b])]
            end=st==5 and b==3
            for u,ch in enumerate(bar):
                if ch in '.0':continue
                n=notes[int(ch,16)-1]
                rest=bar[u+1:]
                d=(1+len(rest)-len(rest.lstrip('.')))*2/len(bar)
                at=t+u*2/len(bar)
                flute=(i==3 and st>=1 and (b%2==0 or st>=4)) or (i==2 and st in (2,4,5) and b%2==1)
                g=.85 if u else 1
                hit(at,lead,n,g*(.46 if flute else 1),d*.9,.09)
                if flute:hit(at,'flute',n+12*(i==3),.69*g,d*.82,-.1)
                if i in (2,3) and st>=2 and u and d>=.48:
                    hit(at-.079,lead,notes[max(0,int(ch,16)-2)],.33,.06,.12)
                if st>=4 and d>.48 and i in (0,1):
                    hit(at+.014,'harp',n+12,.28,d,-.24)
            bass=lead if i<2 else 'harp' if i==2 else 'nylon'
            hit(t,bass,c[0],.59,1.5,-.17)
            if st>=2:hit(t,'pizz' if i in (1,3) else 'cello',c[0]-12 if c[0]>=48 else c[0],.32,1.58,-.06)
            if end:
                for j,q in enumerate(c[1:]):hit(t+.042*(j+1),bass,q,.42,1.68,-.22)
                continue
            if i==1:
                for j,beat in enumerate([.5,.875,1.25,1.75]):
                    if st==0 or (st<3 and j%2):continue
                    for a,q in enumerate(c[1:][::(-1 if j%2 else 1)]):
                        hit(t+beat+.016*a,'steel',q,.21 if j%2 else .27,.19 if j%2 else .34,-.32)
                if st>=2:hit(t+1,'steel',c[1],.48,.63,-.16)
            else:
                rhythm=[[0,1,2,3,2,1],[0],[0,2,1,3,2,1,3,2],[0,1,2,0,3,2,1,2]][i]
                for j,h in enumerate(rhythm):
                    if not j or (st==0 and j!=len(rhythm)//2) or (st<3 and j%2):continue
                    k='tranh' if i==2 and h>1 else bass
                    hit(t+2*j/len(rhythm),k,c[h],.36 if h else .45,.46,-.26)
            if st>=3 and b in (1,3):
                for j,q in enumerate(c[1:]):
                    hit(t+1.25+.23*j,'harp' if i!=3 else 'nylon',q+12,.21,.26,.34)
    x=Reverb(room_size=.48,damping=.62,wet_level=.093,dry_level=.5,width=.94)(mix.T.copy(),S).T[:48*S]
    x=signal.sosfilt(signal.butter(2,58,'highpass',fs=S,output='sos'),x,axis=0)
    gains=np.array([-30,-27,-24,-21,-19,-17])-[db(a) for a in np.split(x,6)]
    x*=10**(np.interp(np.arange(len(x))/S,np.arange(4,48,8),gains)[:,None]/20)
    x[-S:]*=np.cos(np.linspace(0,np.pi/2,S)[:,None])**2
    return .78*np.tanh(x/.78)

if __name__=='__main__':
    for i,song in enumerate(songs):
        name=f'{6+i:02} '+song[0]
        x=compose(i,song)
        sf.write(out/(name+'.flac'),x,S,subtype='PCM_24')
        y=save(out/(name+'.mp3'),x)
        print(name,[round(float(db(a)),1) for a in np.split(y,6)],flush=True)
        for j,t in enumerate([0,16,40]):
            a=x[t*S:t*S+round(7.92*S)].copy()
            a[:441]*=np.linspace(0,1,441)[:,None]
            a[-11025:]*=np.linspace(1,0,11025)[:,None]
            save(out/'opus'/(name.replace(' ','_')+f'_{j+1}.ogg'),a,True)

