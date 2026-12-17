import AppKit
import SceneKit
import CoreImage

typealias D = CGFloat
typealias V = SCNVector3
let ink=0x10191D, green=0x83F7CC, paper=0xF4F1E8, red=0xFF6336, mist=0xADC1C1, line=0x314045, white=0xFFFFFF
func color(_ c:Int,_ alpha:D=1)->NSColor {NSColor(srgbRed:D((c>>16)&255)/255,green:D((c>>8)&255)/255,blue:D(c&255)/255,alpha:alpha)}
var ctx:CGContext {NSGraphicsContext.current!.cgContext}
func rect(_ x:D,_ y:D,_ w:D,_ h:D)->CGRect {CGRect(x:x,y:y,width:w,height:h)}
func shape(_ x:D,_ y:D,_ w:D,_ h:D,_ r:D)->CGPath {CGPath(roundedRect:rect(x,y,w,h),cornerWidth:r,cornerHeight:r,transform:nil)}
func box(_ x:D,_ y:D,_ w:D,_ h:D,_ c:Int,_ r:D=0,_ a:D=1){
 ctx.addPath(shape(x,y,w,h,r));ctx.setFillColor(color(c,a).cgColor);ctx.fillPath()
}
func stroke(_ x:D,_ y:D,_ w:D,_ h:D,_ r:D,_ c:Int,_ weight:D=2,_ a:D=1){
 ctx.addPath(shape(x,y,w,h,r));ctx.setStrokeColor(color(c,a).cgColor);ctx.setLineWidth(weight);ctx.strokePath()
}
func dot(_ x:D,_ y:D,_ r:D,_ c:Int,_ a:D=1){box(x-r,y-r,2*r,2*r,c,r,a)}
func txt(_ s:String,_ x:D,_ y:D,_ size:D,_ c:Int,_ bold:Int=1,_ align:D=0,_ mono:Bool=false){
 let wt:[NSFont.Weight]=[.regular,.medium,.semibold,.bold,.heavy]
 let font = mono ? NSFont.monospacedSystemFont(ofSize:size,weight:wt[bold]) : NSFont.systemFont(ofSize:size,weight:wt[bold])
 let string = NSAttributedString(string:s,attributes:[.font:font,.foregroundColor:color(c),.kern:mono ? 0 : -size*0.025])
 string.draw(at:CGPoint(x:x-string.size().width*align,y:y-string.size().height/2))
}
func local(_ x:D=0,_ y:D=0,_ scale:D=1,_ opacity:D=1,_ body:()->Void){
 ctx.saveGState();ctx.translateBy(x:x,y:y);ctx.scaleBy(x:scale,y:scale)
 if opacity<1 {ctx.setAlpha(opacity);ctx.beginTransparencyLayer(auxiliaryInfo:nil)}
 body();if opacity<1 {ctx.endTransparencyLayer()};ctx.restoreGState()
}
func bitmap(_ w:Int,_ h:Int,_ draw:()->Void)->CGImage{
 let b=CGContext(data:nil,width:w,height:h,bitsPerComponent:8,bytesPerRow:w*4,space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
 NSGraphicsContext.saveGraphicsState();NSGraphicsContext.current=NSGraphicsContext(cgContext:b,flipped:true)
 b.translateBy(x:0,y:D(h));b.scaleBy(x:1,y:-1);draw();NSGraphicsContext.restoreGraphicsState()
 return b.makeImage()!
}
func draw(_ im:CGImage,_ x:D,_ y:D,_ w:D,_ h:D){
 local(x,y+h){ctx.scaleBy(x:1,y:-1);ctx.interpolationQuality = .high;ctx.draw(im,in:rect(0,0,w,h))}
}
func ease(_ t:D,_ a:D,_ d:D=1)->D{let u=max(0,min(1,(t-a)/d));return u*u*(3-2*u)}
let scene=SCNScene(), root=SCNNode(), renderer=SCNRenderer(device:MTLCreateSystemDefaultDevice()!,options:nil)
let cam=SCNNode()
cam.camera=SCNCamera();cam.camera!.usesOrthographicProjection=true;cam.camera!.orthographicScale=13.5
cam.position=V(0,0,24);scene.rootNode.addChildNode(cam);scene.rootNode.addChildNode(root)
renderer.scene=scene;renderer.pointOfView=cam;scene.background.contents=NSColor.clear
func light(_ type:SCNLight.LightType,_ power:D,_ pos:V,_ tint:Int){
 let n=SCNNode();n.light=SCNLight();n.light!.type=type;n.light!.color=color(tint);n.light!.intensity=power
 n.position=pos;scene.rootNode.addChildNode(n);if type != .ambient {n.look(at:V(0,0,0))}
}
light(.ambient,380,V(0,0,0),0xE7F6FF)
light(.directional,830,V(-6,10,6),0xFFF6E7)
light(.directional,490,V(6,3,-7),0xDEEBFF)
light(.directional,240,V(3,-2,5),0xECF3FF)
func group(_ parent:SCNNode,_ y:D=0)->SCNNode{let n=SCNNode();parent.addChildNode(n);n.position.y=y;return n}
let base=group(root),pcb=group(root),cables=group(root),lid=group(root),cap=group(lid)
@discardableResult func part(_ p:SCNNode,_ x:D,_ y:D,_ z:D,_ w:D,_ h:D,_ l:D,_ c:Int,_ r:D=0)->SCNNode{
 let g:SCNGeometry
 if l==0 {let a=SCNCylinder(radius:w/2,height:h);a.radialSegmentCount=72;g=a}
 else {let a=SCNBox(width:w,height:h,length:l,chamferRadius:r);a.chamferSegmentCount=8;g=a}
 let m=SCNMaterial();m.diffuse.contents=color(c);m.lightingModel = .blinn;m.specular.contents=color(0x313131);m.shininess=0.33;g.materials=[m]
 let n=SCNNode(geometry:g);n.position=V(x,y,z);p.addChildNode(n);return n
}
let shell=0xF6F1E4, dark=0x182124, gold=0xFFCB64
part(base,0,-0.72,0,9.5,0.64,5.25,dark,0.29)
part(base,0,-0.46,0,9.24,0.28,5,0x394447,0.12)
for x:D in [-4,4] {for z:D in [-1.9,1.9]{
 part(base,x,-1.05,z,0.67,0.18,0,ink)
 part(base,x,-0.21,z,0.35,0.43,0,gold)
 part(base,x,0.01,z,0.16,0.02,0,ink)
}}
part(pcb,-0.8,0,0,6.2,0.16,2.65,0x047758,0.07)
for i in 0..<20 {
 let x=D(i)*0.303-3.68
 for s:D in [-1,1] {
  part(pcb,x,0.09,s*1.19,0.21,0.035,0,gold)
  part(pcb,x,0.115,s*1.19,0.103,0.02,0,ink)
  part(pcb,x,0.09,s*0.82,0.03,0.012,0.49,0x50BD86)
  if i%3 != 1 {part(pcb,x,0.125,s*0.79,0.135,0.07,0.22,0xD9D4BE)}
 }
}
part(pcb,-0.82,0.18,0,1.24,0.18,1.24,dark,0.05).eulerAngles.y=0.7854
part(pcb,-0.82,0.28,0,0.37,0.02,0,0x53605D)
part(pcb,-3.86,0.25,0,1.04,0.4,1.04,0xA7B8BB,0.1)
part(pcb,-4.39,0.25,0,0.05,0.21,0.81,ink)
for x:D in [-2.55,0.81,1.62] {
 part(pcb,x,0.18,0,0.55,0.18,0.66,0xCCD1C6,0.04)
 part(pcb,x,0.29,0,0.41,0.08,0.41,dark)
}
part(cables,2.91,0.4,0,1.1,0.3,1.1,0x858B89,0.08)
part(cables,2.91,0.62,0,0.61,0.29,0,dark)
part(cables,-1.3,0.57,0,4.92,0.14,2.73,0x164F69,0.05)
part(cables,-1.3,0.69,0,4.5,0.15,2.33,ink,0.06)
func wire(_ pts:[SIMD3<Float>],_ c:Int){
 var a=pts[0]
 for i in 1...28 {
  let u=Float(i)/28,v=1-u
  let b=pts[0]*(v*v*v)+pts[1]*(3*v*v*u)+pts[2]*(3*v*u*u)+pts[3]*(u*u*u)
  let n=part(cables,0,0,0,0.102,D(simd_length(b-a))+0.02,0,c)
  n.simdPosition=(a+b)/2;n.simdOrientation=simd_quatf(from:SIMD3(0,1,0),to:simd_normalize(b-a));a=b
 }
}
for i in 0..<6{
 let x=Float(i)*0.305-0.3, j=Float(i)
 wire([[x,0.12,1.2],[x,0.2,2.55-j*0.13],[i<4 ? -3+j*0.45 : 3.15,1.3,2.65-j*0.11],[i<4 ? -2.5+j*0.34 : 2.7+j*0.07,0.64,i<4 ? 1.24:0.42]],[red,0x121A20,0xFFCA32,0x16B7D2,red,dark][i])
}
part(lid,0,0.51,0,9.5,1.65,5.25,shell,0.49)
part(lid,0,-0.348,0,9.24,0.088,4.98,0x060B10,0.044)
part(lid,-1.28,1.332,0,5.48,0.16,3.14,0x475157,0.08)
part(lid,-1.28,1.41,0,5.35,0.12,3,0x081619,0.06)
for i in 0..<7{part(lid,-3.22+D(i)*0.32,0.43,2.62,0.13,0.55,0.055,0x303637,0.025)}
part(lid,3.6,0.45,2.63,0.38,0.14,0.06,0x20BD92,0.03)
cap.position.x=2.94
part(cap,0,1.37,0,1.59,0.1,0,0x957B68)
part(cap,0,1.44,0,1.49,0.13,0,0x40241E)
let key=group(cap)
part(key,0,1.62,0,1.34,0.36,0,0xE33A11)
part(key,0,1.815,0,1.305,0.05,0,0xFF5924)
part(key,0,1.85,0,0.41,0.025,0,0xFFEDDD)
part(key,0,1.871,0,0.29,0.023,0,0xFF5924)
let screen=SCNPlane(width:5.17,height:2.78)
let display=SCNNode(geometry:screen);display.position=V(-1.28,1.48,0);display.eulerAngles.x = -.pi/2;lid.addChildNode(display)
let mat=SCNMaterial();mat.lightingModel = .constant;screen.materials=[mat]
var prev=""
func clockFace(_ sec:Int){
 let s=String(format:"%02d:%02d",sec/60,sec%60)
 if s==prev{return};prev=s
 mat.diffuse.contents=bitmap(930,500){
 box(0,0,930,500,0x081619)
 txt("F O C U S",65,80,45,green,2,0,true)
 for i in 0..<5 {box(746+D(i)*24,65,14,33,green,4)}
 txt(s,465,241,259,0xD3FFF0,2,0.5,true)
 for i in 0..<40{box(68+D(i)*20,414,13,30,i==39 && sec<1500 ? line:green,4)}
 }
}
func model(_ x:D,_ y:D,_ size:D,_ angle:D,_ tilt:D,_ gap:D=0,_ wide:D=0,_ press:D=0,_ sec:Int=1500,_ inside:Bool=false){
 clockFace(sec)
 root.eulerAngles=V(tilt,0,0)
 for n in [base,pcb,cables,lid]{n.eulerAngles.y=angle}
 base.position.y = -gap*3.35;pcb.position.y = -gap*1.32;cables.position.y=gap*0.65;lid.position.y=gap*2.64;lid.isHidden=inside
 cap.scale=V(1+wide*0.50,1,1+wide*0.50);key.position.y = -press*0.17
 let im=renderer.snapshot(atTime:0,with:CGSize(width:1400,height:1400),antialiasingMode:.multisampling4X)
 let w=size*1.35
 ctx.saveGState();ctx.setShadow(offset:CGSize(width:0,height:-0.023*size),blur:size*0.021,color:color(0x000708,0.38).cgColor)
 draw(im.cgImage(forProposedRect:nil,context:nil,hints:nil)!,x-w/2,y-w/2,w,w);ctx.restoreGState()
}
let desk=NSImage(contentsOfFile:"Desk.jpg")!.cgImage(forProposedRect:nil,context:nil,hints:nil)!
let qr:CGImage={
 let filter=CIFilter(name:"CIQRCodeGenerator")!
 filter.setValue(Data("VibeHardware / Focus / Demo only".utf8),forKey:"inputMessage")
 let im=filter.outputImage!.transformed(by:CGAffineTransform(scaleX:15,y:15))
 return CIContext().createCGImage(im,from:im.extent)!
}()
func field(_ c:Int,_ col:Int,_ d:D=46){
 box(0,0,1920,1080,c)
 for i in 0...Int(1920/d){for j in 0...Int(1080/d){dot(D(i)*d,D(j)*d,1.6,col,0.24)}}
}
func badge(_ s:String,_ x:D,_ y:D,_ w:D,_ bg:Int,_ fg:Int){
 box(x,y,w,56,bg,28);txt(s,x+w/2,y+27,25,fg,2,0.5)
}
func tag(_ s:String,_ x:D,_ y:D,_ c:Int){txt(s,x,y,24,c,2,0,true)}
func logo(_ x:D,_ y:D,_ size:D,_ c:Int){
 local(x,y,size/80){
 for i in 0...2{local(0,D(i)*17){ctx.beginPath();ctx.move(to:CGPoint(x:0,y:0));ctx.addLine(to:CGPoint(x:30,y:15));ctx.addLine(to:CGPoint(x:60,y:0));ctx.setLineCap(.round);ctx.setLineJoin(.round);ctx.setLineWidth(9);ctx.setStrokeColor(color(i==0 ? red:c).cgColor);ctx.strokePath()}}
 txt("VibeHardware",88,20,77,c,3)
 }
}
func wave(_ t:D,_ x:D,_ y:D,_ n:Int,_ col:Int){
 for i in 0..<n{
 let k=D(i),h=6+45*abs(sin(k*0.27+t*4)*cos(k*0.1-t*6))*sin(.pi*k/D(n))
 box(x+k*9,y-h/2,5,h,col,2.5)
 }
}
func tap(_ x:D,_ y:D,_ t:D){
 if t < -0.45 || t>0.85{return}
 let p=ease(t,-0.45,0.45),a=1-ease(t,0.14,0.64)
 dot(x+70*(1-p),y+100*(1-p),37,0x000000,a*0.24)
 dot(x+70*(1-p),y+100*(1-p),26,white,a*0.91)
 let r=32+104*ease(t,0,0.8);stroke(x-r,y-r,2*r,2*r,r,white,6,a*p)
}
func row(_ s:String,_ v:String,_ x:D,_ y:D,_ w:D,_ c:Int=paper){
 txt(s,x,y,31,c,1);txt(v,x+w,y,29,c,2,1,true);box(x,y+39,w,1,c,0,0.18)
}
func window(_ title:String){
 box(0,0,1920,1080,0xADC8BE)
 ctx.setShadow(offset:CGSize(width:0,height:-20),blur:42,color:color(ink,0.4).cgColor)
 box(68,56,1784,968,ink,34);ctx.setShadow(offset:.zero,blur:0,color:nil)
 ctx.addPath(shape(68,56,1784,968,34));ctx.clip()
 box(68,56,1784,98,0x202B30)
 for (i,c) in [0xFF6159,0xFFBF32,0x29CC42].enumerated(){dot(118+36*D(i),106,12,c)}
 txt("VibeHardware",248,105,32,white,3)
 txt(title,960,105,30,paper,2,0.5)
 badge("Pair iPhone",1600,77,209,line,white)
 for i in 0...47 {for j in 0...22 {dot(87+38*D(i),177+38*D(j),1.4,0x465651)}}
}
func phone(_ x:D,_ y:D,_ w:D,_ body:()->Void){
 local(x,y,w/1520){
 ctx.setShadow(offset:CGSize(width:0,height:-28),blur:52,color:color(ink,0.35).cgColor)
 box(-19,-19,1558,798,0x63686B,122)
 ctx.setShadow(offset:.zero,blur:0,color:nil)
 stroke(-16,-16,1552,792,120,0xD3D3CA,5)
 box(-11,-11,1542,782,0x050609,115)
 ctx.addPath(shape(7,7,1506,746,98));ctx.clip()
 body()
 box(36,277,54,206,0x030303,27);dot(63,312,13,0x151A28)
 box(607,726,306,8,white,4)
 }
}
func ar(_ t:D,_ w:D=0,_ button:D=0){
 let move=sin(t*0.85)*21, z=ease(t,38,1.1)
 draw(desk,-120+move,-105,1750,984)
 badge("●   Mac connected",117,63,273,ink,green)
 badge("ARKit    /    1 : 1",1180,63,241,ink,paper)
 if z<1{
 local(0,0,1,1-z){
 stroke(365,219,810,330,84,white,5)
 badge("Place on desk",620,606,280,white,ink);tap(772,629,t-38)
 }}
 let press=ease(t,44.4,0.14)-ease(t,44.62,0.2)
 if z>0 {local(0,0,1,z){
 model(760+move,390-140*(1-z),1620+125*z,0.055*sin(t),0.97+0.03*sin(t),0,w,press,max(1,1500-Int(max(0,t-44.5))))
 }}
 tap(1017+move,300+12*sin(t),t-44.5)
 if button>0 {tap(1017+move,300+12*sin(t),t-63.4)}
}
func compose(_ t:D){
 if t<8 {
 field(paper,0x91A9A3)
 let p=ease(t,0.6,3.2)
 model(950+325*p,550,2520-650*p,-0.49+0.06*t,0.74+0.23*p)
 local(115,0,1,ease(t,2.3,0.65)){
 tag("01   /   CONCEPT DEMO",0,160,ink)
 txt("One button.",0,429,88,ink,3)
 txt("25 minutes.",0,540,88,ink,3)
 box(0,658,400*ease(t,4,2.4),9,red,5)
 logo(0,879,52,ink)
 }
 }else if t<15{
 box(0,0,1920,1080,ink)
 let p=ease(t,10,0.85)
 local(960-480*(1-0.45*p),534-350*p,1.58-0.67*p){logo(0,0,80,white)}
 local(0,42*(1-p),1,p){
 txt("What are we making?",960,431,91,white,3,0.5)
 box(343,573,1234,222,0x1E2B2F,44);stroke(343,573,1234,222,44,0x405654)
 txt(String("A one-button focus timer.".prefix(max(0,Int((t-11)*13)))),407,640,45,paper,1)
 badge("New project",404,705,200,line,white);wave(t,1280,735,22,green);dot(1500,733,39,red);txt("↑",1500,726,52,white,2,0.5)
 tap(1500,733,t-14.6)
 }
 }else if t<26.5{
 window("Focus   /   Design")
 box(68,154,612,870,0x172327)
 txt("Design agent",121,227,39,white,3)
 tag("VOICE INPUT",121,329,green);wave(t,377,329,24,green)
 cables.isHidden=t<17.75;let prompts=["Use a Raspberry Pi Pico.","Give it a bright display,","and put the button","on the right."]
 let offsets:[D]=[15,17.2,18.4,19.2]
 for i in 0...3{txt(String(prompts[i].prefix(max(0,Int((t-offsets[i])*19)))),121,419+D(i)*56,39,paper,1)}
 let steps=["Raspberry Pi Pico","OLED display","Push button","Wiring harness"]
 for i in 0...3{
 let u=ease(t,[16.5,18.4,19.8,22.2][i],0.4)
 local(0,20*(1-u),1,u){dot(139,688+D(i)*72,13,green);txt(steps[i],177,688+D(i)*72,32,white)}
 }
 tag("3D   /   ASSEMBLY",743,226,mist)
 let reveal=ease(t,15.4,1.1),e=ease(t,20.15,1.46)-ease(t,24.4,1.75)
 local(0,65*(1-reveal),1,reveal){
 model(1254,570,1500-310*e,-0.48+0.095*(t-15),1.21-0.67*e,0.89*e,0,0,1500,t<20.23)
 }
 badge(t<20.2 ? "Electronics" : (t<25.4 ? "Exploded view":"Assembled"),1112,920,284,line,green)
 }else if t<32{
 cables.isHidden=false;window("Focus   /   Firmware")
 box(68,154,886,870,0x142024);tag("main.py     •     MicroPython",124,224,green)
 let code=["from machine import Pin","from time import sleep","from oled import display_time","start = Pin(15, Pin.IN, Pin.PULL_UP)","seconds = 25 * 60","","while start.value():","    sleep(0.01)","","while seconds > 0:","    display_time(seconds)","    sleep(1)","    seconds -= 1"]
 for (i,s) in code.enumerated(){
 let y=308+D(i)*50
 if i==6 && t>29{box(96,y-23,825,47,0x244A44,9)}
 txt(String(i+1),158,y,25,0x799793,1,1,true);txt(s,188,y,31,i==0 || i==1 || i==6 || i==9 ? green:paper,1,0,true)
 }
 model(1404,524,1270,0.24-0.06*(t-26),0.88)
 badge(t>29 ? "■    Stop":"▶    Run",1273,807,260,green,ink);tap(1411,835,t-29)
 tag(t>29 ? "GP15   HIGH   /   Waiting for press":"Pico simulator   /   Ready",1060,936,t>29 ? green:mist)
 }else if t<37{
 field(ink,0x4B6864)
 tag("LOCAL   /   PEER TO PEER",116,141,green)
 txt("Scan to pair.",115,381,103,white,3)
 txt("iPhone  ↔  Mac",119,507,58,mist,1)
 wave(t,124,813,58,green)
 let p=ease(t,35.25,0.6)
 box(1040,170,710,710,white,62)
 draw(qr,1106,236,578,578)
 let y=220+612*ease(t,32.65,2.45)
 box(1012,y,766,9,0x01DA9F,4)
 local(0,0,1,p){box(1040,170,710,710,green,62);txt("✓",1395,464,263,ink,2,0.5);txt("Connected",1395,671,65,ink,3,0.5)}
 }else if t<52{
 field(paper,0x9BB3AA)
 let p=ease(t,41.4,0.64)
 phone(196+54*p,148-41*p,1528-108*p){ar(t)}
 if p>0 {local(0,22*(1-p),1,p){
 box(245,874,1430,144,ink,37)
 tag("MAC SIMULATOR",303,920,green)
 txt(t<44.5 ? "Waiting for button" : "Countdown running",303,969,31,white,2)
 tag(t<44.5 ? "GP15   HIGH":"GP15   PRESS RECEIVED",802,945,white)
 let j=Int(max(0,t-44.5));txt(String(format:"%02d:%02d",(1500-j)/60,(1500-j)%60),1570,944,65,green,2,1,true)
 }}
 }else if t<65.75{
 field(ink,0x506561)
 let w=ease(t,59,1.05)
 tag("iPhone    /    CAMERA",94,123,green)
 phone(86,263,1080){ar(t,w,1)}
 box(1220,87,627,903,0x1C292E,46)
 txt("Codex Live",1272,164,52,white,3)
 tag("ASTRA 6.3    /    VIDEO",1273,240,green)
 if t<63.6{
 wave(t,1274,348,51,green)
 let lines=["That button looks","a little small.","Can you make","it wider?"]
 for i in 0...3{
 let start:[D]=[52,53,56.3,57.2]
 txt(String(lines[i].prefix(max(0,Int((t-start[i])*20)))),1274,460+D(i)*61,48,white,2)
 }
 let a=ease(t,58.7,0.45)
 local(0,0,1,a){
 box(1267,763,525,150,0x304446,26)
 txt("Button diameter",1307,809,31,mist)
 txt("12 mm  →  18 mm",1307,865,44,green,2,0,true)
 }
 }else{
 txt("Push button",1273,369,52,white,2)
 row("Diameter","18 mm",1273,485,514)
 row("Input","GP15",1273,584,514)
 row("Mode","Pull-up",1273,683,514)
 badge("✓    Connected",1275,804,284,green,ink)
 }
 }else if t<71{
 field(paper,0x91A9A3)
 tag("FOCUS   /   PARTS LIST",116,124,ink)
 txt("Build estimate",112,248,87,ink,3)
 let items=["Raspberry Pi Pico","OLED display","18 mm push button","Wire set","Case filament"]
 let cost=["$4.00","$5.50","$1.20","$0.80","$1.00"]
 for i in 0...4{
 let k=ease(t,65.75+D(i)*0.23,0.54)
 local(0,25*(1-k),1,k){row(items[i],cost[i],122,383+D(i)*85,643,ink)}
 }
 local(0,0,1,ease(t,67,0.6)){txt("Total",121,879,43,ink,3);txt("$12.50",765,875,67,ink,3,1,true)}
 model(1341,544,1590,0.32-0.11*(t-66),0.95,0,1,0,1500-Int(t-44.5))
 }else if t<82.5{
 field(ink,0x52645F)
 let p=ease(t,71.12,1.85)-ease(t,80.32,2.12)
 let e=ease(t,75.45,0.6)
 model(612,542,1710-210*p,-0.36+0.058*(t-71),0.98-0.55*p,1.04*p,1,0,1500-Int(t-44.5))
 tag("FOCUS   /   ASSEMBLY",1232,175,green)
 txt(e<0.5 ? "Inspect layers":"Layered USDZ",1227,292,80,white,3)
 let parts=e<0.5 ? ["Case + button","Display + wires","Pico board","Base plate"] : ["Case   /   Print","Wires   /   Route","Pico   /   Install","Base   /   Print"]
 for i in 0...3{
 let a=ease(t,71.2+D(i)*0.31,0.61)
 local(40*(1-a),0,1,a){
 tag("0"+String(i+1),1232,439+D(i)*83,green);txt(parts[i],1315,439+D(i)*83,38,white,1)
 }}
 local(0,0,1,e){
 badge(t<79.3 ? "Export Focus.usdz":"✓    Focus.usdz saved",1228,832,500,green,ink);tap(1500,854,t-79.23)
 }
 }else{
 field(paper,0x9AB0A4)
 let p=ease(t,82.5,1.2)
 model(1373,555,1620+57*p,-0.19+0.045*(t-83),0.93+0.07*p,0,1,0,1500-Int(t-44.5))
 local(113,30*(1-p),1,p){
 tag("MAC   +   iPHONE     /     CONCEPT DEMO",0,279,ink)
 logo(0,458,91,ink)
 txt("Test the idea before you solder.",0,629,49,ink,1)
 box(0,749,345*ease(t,84,2.5),9,red,4)
 }
 }
}
let args=CommandLine.arguments
for i in Int(args[1])!..<Int(args[2])! {
 autoreleasepool {
 let frame=bitmap(1920,1080){compose(D(i)/30)}
 FileHandle.standardOutput.write(frame.dataProvider!.data! as Data)
 }
}
