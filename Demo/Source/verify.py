import json, subprocess, numpy as np
def read(path):
    return np.frombuffer(subprocess.check_output(['ffmpeg','-v','error','-i',path,'-ac','1','-ar','24000','-f','f32le','-']),dtype=np.float32)
out=read('../VibeHardware.mp4')
voice=read('Narration.wav')
score=read('Score.wav')
def compare(x,y):
    n=len(x)
    if n>400000: n=400000
    x=x[:n];y=y[:n]
    corr=np.fft.irfft(np.fft.rfft(y)*np.conj(np.fft.rfft(x)), n=n)
    k=int(corr.argmax())
    return round(float(corr[k]/(x@x)),3), round(((k+n//2)%n-n//2)/24,2)
for c in json.load(open('Edit.json'))['voice']:
    s,d,i=[round(c[k]*24000) for k in ('start','duration','inPoint')]
    print(c['start'],compare(voice[i:i+d],out[s:s+d]))
print('Score',compare(score,out[:len(score)]))
