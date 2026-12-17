"""Focus, 120 bpm. Electric keys, plucked FM, bass, drum machine and interface cues."""
import numpy as np, wave
R=48000
A=np.zeros((R*90,2))
rng=np.random.default_rng(125)
def play(at,signal,pan=0):
    j=int(at*R); a=signal[:len(A)-j]
    A[j:j+len(a)]+=a[:,None]*np.sqrt([1-pan,1+pan])
def tone(at,n,length,gain,pan=0,style='keys'):
    f=440*2**((n-69)/12)
    t=np.arange(int(length*R))/R
    p=2*np.pi*f*t
    env=np.minimum(1,t/.009)*np.minimum(1,(length-t)/.09)
    if style=='keys':
        a=(np.sin(p+.32*np.sin(2*p)*np.exp(-5*t))+.25*np.sin(p*1.003)+.1*np.sin(2*p))*np.exp(-1.6*t)
    if style=='bass':
        a=(np.sin(p)+.26*np.sin(2*p)+.13*np.sin(3*p))*np.exp(-2.5*t)
    if style=='pluck':
        a=(np.sin(p+1.4*np.exp(-11*t)*np.sin(2.001*p))+.16*np.sin(p*3.01))*np.exp(-5*t)
    if style=='pad':
        a=(np.sin(p)+.5*np.sin(p*1.004))*(1-np.exp(-4*t))*np.minimum(1,(length-t)/.65)
    play(at,a*env*gain,pan)
    if style in ['keys','pluck']:
        for i in range(1,4): play(at+i*.375,a*env*gain*(.28**i),(-1)**i*.57)
def drums(at,k,g):
    t=np.arange(16800)/R
    w=rng.normal(size=len(t))
    if k=='kick':
        a=np.sin(2*np.pi*(48*t+2.9*(1-np.exp(-49*t))))*np.exp(-15*t)
    elif k=='rim':
        a=(np.sin(2*np.pi*372*t)*.48+np.sin(2*np.pi*920*t)*.3+w*.46)*np.exp(-43*t)
    elif k=='hat': a=np.diff(w,prepend=0)*np.exp(-65*t)
    else: a=(w*.4+np.sin(2*np.pi*1350*t))*np.exp(-120*t)
    play(at,a*g,.28 if k=='hat' else 0)
chords=[(38,[54,57,61,64]),(37,[52,57,59,64]),(35,[50,54,57,61]),(33,[52,56,59,62]),(38,[54,57,61,64]),(42,[52,57,61,64]),(40,[55,59,62,66]),(33,[52,57,59,64])]
for bar in range(44):
    t=bar*2
    root,ch=chords[bar%8]
    full=8<=t<32 or 38<=t<52 or 60<=t<82
    for i,n in enumerate(ch):
        tone(t+i*.018,n,2.15,.062,(i-1.5)*.38)
        if 14<=t<82: tone(t+.12,n,2.2,.013,(1.5-i)*.35,'pad')
        if full: tone(t+1.25+i*.007,n,.62,.025,(1.5-i)*.4)
    if t>=6 and t<84:
        tone(t,root,1.13,.16,0,'bass')
        if full: tone(t+1.25,root+(12 if bar%3==2 else 0),.62,.105,0,'bass')
    if full:
        for b in ([0,1,1.75] if bar%4==3 else [0,1]): drums(t+b,'kick',.23)
        for b in [.51,1.51]: drums(t+b,'rim',.071)
        for i in range(8):
            drums(t+i*.25+.012*(i%2),'hat',.019 if i%2 else .007)
    motif=[(0,1),(.75,3),(1.5,2)] if bar%4==0 else [(.25,2),(1,1)] if bar%4==1 else [(.75,3),(1,2),(1.5,0)] if bar%4==2 else [(1.25,1)]
    for b,i in motif:
        if 42<=t<46 or 54<=t<58: continue
        tone(t+b,ch[i]+12,1.15,.051 if full else .075,(-1)**i*.24,'pluck')
for i,n in enumerate([38,54,57,61,64,76]): tone(88+.035*i,n,1.78,.07,0,'keys')
for t in [14.6,29,38,44.49,44.68,63.4,79.23]: drums(t,'click',.18)
for t,ns in [(35.28,[76,81]),(38.25,[69,73]),(44.55,[81]),(59.6,[69,73,76]),(79.4,[73,76,81])]:
    for i,n in enumerate(ns): tone(t+.108*i,n,.68,.105,0,'pluck')
for t in [45.5,46.5,47.5,48.5,49.5,50.5]: drums(t,'click',.056)
for t in [8,15,32,37,52,71,82.5]:
    x=np.arange(33600)/R
    noise=rng.normal(size=len(x))
    play(t-.56,np.convolve(noise,np.ones(25)/25,mode='same')*np.sin(np.pi*x/.7)**3*.117)
A*=np.interp(np.arange(len(A))/R,[0,.5,1,6.9,7.4,8.1,30,30.6,31.6,32,40.1,40.6,41.5,42,50.3,51,52,68.7,69.4,70.7,71,79,80,82.4,83,88.6,89,90],[.5,.52,.33,.33,.55,.33,.33,.57,.53,.33,.33,.56,.54,.33,.33,.51,.33,.33,.55,.55,.33,.33,.58,.59,.33,.33,.54,0])[:,None]
with wave.open('Score.wav','wb') as f:
    f.setparams((2,2,R,0,'NONE',''));f.writeframes((A*32767).clip(-32767,32767).astype('<i2').tobytes())
