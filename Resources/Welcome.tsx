import React from 'react';
import {AbsoluteFill, Composition, registerRoot, useCurrentFrame} from 'remotion';

const frames = 150;
// Each height is projected onto the same plane so the boards, pins and switch stay aligned.
const plane = (height: number) => `matrix(.96 -.188 .35 .74 74 ${181 - height})`;
const dotRows = (rows: number[], x: number, length: number) =>
  rows.map(y => `M${x} ${y}h${length}`).join(' ');

const Paint = () => <defs>
  <radialGradient id="sky" cx="46%" cy="42%" r="66%">
    <stop stopColor="#204769"/><stop offset="1" stopColor="#091629"/>
  </radialGradient>
  <linearGradient id="board" x2=".5" y2="1">
    <stop stopColor="#ffffff"/><stop offset="1" stopColor="#c5daef"/>
  </linearGradient>
  <linearGradient id="edge">
    <stop stopColor="#a7c0da"/><stop offset=".18" stopColor="#849eb9"/>
    <stop offset=".22" stopColor="#6b84a1"/><stop offset="1" stopColor="#455e7e"/>
  </linearGradient>
  <linearGradient id="pcb" x2=".9" y2="1">
    <stop stopColor="#24d6ac"/><stop offset="1" stopColor="#038577"/>
  </linearGradient>
  <linearGradient id="steel" x2=".2" y2="1">
    <stop stopColor="#f6ffff"/><stop offset=".48" stopColor="#b4c9d6"/>
    <stop offset=".8" stopColor="#f5fcff"/><stop offset="1" stopColor="#afbdce"/>
  </linearGradient>
  <linearGradient id="chip" x2=".6" y2="1">
    <stop stopColor="#34516a"/><stop offset="1" stopColor="#0c1d34"/>
  </linearGradient>
  <radialGradient id="cap" cx=".32" cy=".22" r=".78">
    <stop stopColor="#ffcc73"/><stop offset="1" stopColor="#ff702a"/>
  </radialGradient>
  <radialGradient id="lens" cx=".32" cy=".28" r=".68">
    <stop stopColor="#ff7668"/><stop offset=".5" stopColor="#e12929"/>
    <stop offset="1" stopColor="#981127"/>
  </radialGradient>
  <radialGradient id="lit">
    <stop stopColor="#fffce6"/><stop offset=".35" stopColor="#ffe192"/>
    <stop offset=".68" stopColor="#ff7c40"/><stop offset="1" stopColor="#ff2516"/>
  </radialGradient>
  <radialGradient id="glow">
    <stop stopColor="#ff501e"/><stop offset=".4" stopColor="#ff431a" stopOpacity={.67}/>
    <stop offset="1" stopColor="#ff2e12" stopOpacity={0}/>
  </radialGradient>
</defs>;

const Breadboard = () => <>
  <g transform={plane(-27)}>
    <rect x="-12" y="-10" width="734" height="404" rx="28" fill="#081324"/>
  </g>
  <g transform={plane(-17)}>
    <rect x="-12" y="-10" width="734" height="404" rx="28" fill="#263e59" stroke="#557797" strokeWidth="2"/>
  </g>
  <g transform={plane(-8)}>
    <rect width="710" height="380" rx="18" fill="url(#edge)" stroke="url(#edge)" strokeWidth="16"/>
  </g>
  <g transform={plane(9)}>
    <rect width="710" height="380" rx="18" fill="url(#board)" stroke="#f2fdff" strokeWidth="3"/>
    <path d="M0 188H710" stroke="#91a9c4" strokeWidth="12"/>
    <path d="M0 195H710" stroke="#effaff" strokeWidth="3"/>
    <path d="M25 17H685M25 325H685" stroke="#ef796e" strokeWidth="3"/>
    <path d="M25 55H685M25 363H685" stroke="#6ca5dc" strokeWidth="3"/>
    <path d={dotRows([36, 80, 100, 120, 140, 160, 220, 240, 260, 280, 300, 344], 25, 660)}
      stroke="#566d8a" strokeWidth="7" strokeDasharray="7 13" opacity={.78}/>
    <rect x="27" y="100" width="400" height="177" rx="13" fill="#12304f" opacity={.42}/>
    <rect x="497" y="197" width="145" height="137" rx="18" fill="#203956" opacity={.32}/>
  </g>
</>;

const Pico = () => <>
  <g transform={plane(22)}>
    <rect x="28" y="101" width="400" height="177" rx="12" fill="#064e54"/>
  </g>
  <g transform={plane(32)}>
    <rect x="28" y="101" width="400" height="177" rx="12" fill="url(#pcb)" stroke="#75f6d0" strokeWidth="2"/>
    <g stroke="#b8ffdf" strokeWidth="2" opacity={.45} fill="none">
      <path d="M51 122v14l31 31h110M73 122v9l28 28h65l14 14h24M165 121l30 30h44M105 262v-24l20-20h61M124 262v-22l15-15h42M270 215h43l22 22h36l23 23M285 201h32l25 25h43l26 26M270 185h35l31-31h40l31-31"/>
    </g>
    <path d={dotRows([116, 263], 38, 381)} stroke="#ffcc67" strokeWidth="15" strokeLinecap="round" strokeDasharray=".1 19.9"/>
    <path d={dotRows([116, 263], 38, 381)} stroke="#0a4651" strokeWidth="7" strokeLinecap="round" strokeDasharray=".1 19.9"/>
    <path d={dotRows([151, 229], 192, 85)} stroke="#f1e1bb" strokeWidth="16" strokeDasharray="4 4"/>
    <rect x="186" y="148" width="96" height="86" rx="7" fill="#072a39"/>
    <rect x="186" y="143" width="96" height="84" rx="7" fill="url(#chip)" stroke="#4d6174" strokeWidth="2"/>
    <circle cx="198" cy="155" r="4" fill="#9cadc0"/>
    <path d="M213 179l21 13 21-13M234 192v11" fill="none" stroke="#a3eddb" strokeWidth="6" strokeLinecap="round"/>
    <path d={dotRows([165, 206], 340, 55)} stroke="#ffe5af" strokeWidth="12" strokeDasharray="7 6"/>
    <rect x="334" y="165" width="61" height="41" rx="3" fill="url(#chip)"/>
    <rect x="106" y="156" width="45" height="47" rx="7" fill="url(#steel)"/>
    <circle cx="128" cy="177" r="15" fill="#fffff6"/>
    <rect x="98" y="219" width="33" height="13" rx="5" fill="#286454"/>
    <rect x="101" y="219" width="24" height="9" rx="3" fill="#adff89"/>
    <rect x="294" y="136" width="18" height="58" rx="4" fill="url(#steel)"/>
    <path d="M291 218h31M291 229h31M140 213h29M140 224h29" stroke="#ffe8b2" strokeWidth="6" strokeDasharray="11 6"/>
    <rect x="8" y="150" width="71" height="84" rx="8" fill="#617990"/>
    <rect x="8" y="135" width="71" height="84" rx="8" fill="url(#steel)" stroke="white" strokeWidth="2"/>
    <path d="M31 150v14M31 190v14" stroke="#687c8e" strokeWidth="9"/>
  </g>
</>;

// Pulse length and speed follow each lead from the switch to the Pico, then to the LED.
const Lead = ({path, color, progress}: {path: string; color: string; progress: number}) =>
  <g fill="none" strokeLinecap="round">
    <path d={path} stroke="#11283d" strokeWidth="15" opacity={.24} transform="translate(0 5)"/>
    <path d={path} stroke={color} strokeWidth="13"/>
    <path d={path} stroke="white" opacity={.38} strokeWidth="3" transform="translate(-1 -3)"/>
    <path d={path} stroke="#fff6cc" strokeWidth="9" strokeDasharray="42 500" strokeDashoffset={44 - progress * 420}/>
  </g>;

const Button = ({press, ring, cue}: {press: number; ring: number; cue: number}) => <>
  <g transform={plane(19)}>
    <rect x="498" y="186" width="140" height="136" rx="14" fill="#0c192c"/>
  </g>
  <g transform={plane(38)}>
    <rect x="498" y="186" width="140" height="136" rx="14" fill="url(#chip)" stroke="#19283c" strokeWidth="3"/>
    {[510, 626].map(x => <path key={x} d={`M${x} 200v110`} stroke="#9aabc1" strokeWidth="10" strokeLinecap="round" strokeDasharray=".1 109.9"/>)}
    <circle cx="568" cy="254" r="58" fill="#071426" stroke="#6a849f" strokeWidth="3"/>
    <circle cx="568" cy="254" r="52" fill="#b43913"/>
  </g>
  <g transform={plane(62 - press * 21)}>
    <circle cx="568" cy="254" r="52" fill="url(#cap)" stroke="#ffe39d" strokeWidth="2"/>
    <circle cx="568" cy="254" r={54 + ring * 50} fill="none" stroke="white" strokeWidth="5" opacity={cue * (1 - ring)}/>
  </g>
</>;

const Light = ({power}: {power: number}) => <g transform="translate(685 123)">
  <path d="M-17 25V-7M17 19V-7" stroke="#51637a" strokeWidth="9"/>
  <path d="M-19 25V-7M15 19V-7" stroke="#d8ebfa" strokeWidth="3"/>
  <g opacity={power}><circle cy="-24" r="134" fill="url(#glow)"/></g>
  <ellipse rx="41" ry="18" fill="#87142b"/>
  <path d="M-35 -38a35 35 0 0 1 70 0V-3c0 20-70 20-70 0Z" fill="url(#lens)"/>
  <g opacity={power}>
    <path d="M-35 -38a35 35 0 0 1 70 0V-3c0 20-70 20-70 0Z" fill="url(#lit)"/>
  </g>
  <path d="M-21 -36q0-14 12-19" fill="none" stroke="white" strokeWidth="8" strokeLinecap="round" opacity={.8}/>
  <path d="M-38 -5q36 24 76 0" stroke="#ff8973" strokeWidth="5" fill="none" opacity={.74}/>
</g>;

const Welcome = () => {
  const frame = useCurrentFrame();
  const ramp = (start: number, duration: number) => Math.min(1, Math.max(0, (frame - start) / duration));
  const press = ramp(21, 6) - ramp(106, 5);
  const power = (ramp(53, 5) - ramp(112, 8)) * (.95 + .05 * Math.cos(frame * Math.PI / 18));
  const phase = frame / frames * 2 * Math.PI;
  return <AbsoluteFill style={{backgroundColor: '#091629'}}>
    <svg width={960} height={540} viewBox="0 0 960 540">
      <Paint/>
      <rect width="960" height="540" fill="url(#sky)"/>
      <path d={dotRows(Array.from({length: 17}, (_, i) => i * 32 + 14), 16, 942)}
        stroke="#92cde4" strokeWidth="3" opacity={.25} strokeLinecap="round" strokeDasharray=".1 31.9"/>
      <g transform={`translate(0 ${6 * Math.sin(phase)})`}>
        <Breadboard/>
        <Pico/>
        <Lead path="M458 149C449 37 645 39 702 142" color="#179c7e" progress={0}/>
        <path d="M508 269l-4-23 26-7-26-62 12-21" fill="none" stroke="#9affc9" strokeWidth="5"
          strokeLinecap="round" strokeDasharray="30 200" strokeDashoffset={34 - ramp(35, 10) * 184}/>
        <Lead path="M676 290C630 256 597 254 549 268" color="#25334d" progress={0}/>
        <Lead path="M650 269C605 196 540 192 508 269" color="#147df7" progress={ramp(26, 21)}/>
        <Lead path="M516 156C509 87 559 90 564 151L668 148" color="#f67622" progress={ramp(44, 19)}/>
        <g transform="translate(612 150) rotate(-2)">
          <rect x="-33" y="-11" width="66" height="22" rx="9" fill="#e3b97d"/>
          <path d="M-20-11v22M-8-11v22M4-11v22" stroke="#9d3e1a" strokeWidth="6"/>
          <path d="M20-11v22" stroke="#fcea8e" strokeWidth="6"/>
        </g>
        <Button press={press} ring={ramp(20, 24)} cue={ramp(4, 12)}/>
        <Light power={power}/>
      </g>
    </svg>
  </AbsoluteFill>;
};

registerRoot(() => <Composition id="Welcome" component={Welcome}
  width={960} height={540} fps={30} durationInFrames={frames}/>);
