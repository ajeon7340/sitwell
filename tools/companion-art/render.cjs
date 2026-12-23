// Run from Sitwell with @napi-rs/canvas 1.2.1. Pass --install to write the catalogs.
// The figure is drawn at each pose on the same 400 x 360 stage as Turtle.
const {createCanvas,Path2D,loadImage}=require('@napi-rs/canvas')
const fs=require('fs'),path=require('path'),out=process.env.dest||__dirname
const sin=Math.sin,pi=Math.PI,lerp=(a,b,t)=>a+(b-a)*t
const ease=x=>x<=0?0:x>=1?1:x*x*(3-2*x)
function render(species,state='Idle',n=0){
 const fox=species==='Fox',portrait=state==='Head'
 const canvas=createCanvas(portrait?432:800,portrait?432:720),g=canvas.getContext('2d')
 g.scale(2,2);g.lineJoin='round';g.lineCap='round'
 const ink=fox?'#643D21':'#58361C',eye='#4B2D15',dark=fox?'#AE562B':'#75472B',light=fox?'#EEA85D':'#C99E72',coat=fox?'#E68B47':'#AC7851',cream='#FFE7CB'
 function grad(x,y,x2,y2,...colors){let p=g.createLinearGradient(x,y,x2,y2);colors.forEach((c,i)=>p.addColorStop(i/(colors.length-1),c));return p}
 function shape(d,fill,stroke=ink,w=6.8){
   const p=typeof d==='string'?new Path2D(d):d
   if(fill){g.fillStyle=fill;g.fill(p)}
   if(stroke){g.lineWidth=w;g.strokeStyle=stroke;g.stroke(p)}
   return p
 }
 const line=(d,c,w)=>shape(d,null,c,w)
 function oval(x,y,a,b,f,s=null,w=4,angle=0){const p=new Path2D();p.ellipse(x,y,a,b,angle,0,2*pi);return shape(p,f,s,w)}
 function local(x,y,r,draw){g.save();g.translate(x,y);g.rotate(r);draw();g.restore()}
 const idle=state==='Idle'?n*pi/10:0,walk=state==='Walk'?n*pi/3:0
 const sleep=state==='Sleep'?1:state==='Wake'?1-ease(n/15):0
 const lean=state==='Posture'?n/47:0
 const bend=lean*.78+.22*ease(lean)
 const tuck=sleep,breath=state==='Sleep'?ease(n/15):0
 const stretch=state==='Stretch'?sin(n*pi/15)**2:0,greet=state==='Greet'?sin(n*pi/15)**2:0
 const step=sin(walk),lift=5*Math.abs(step)+stretch*7
 const blink=state==='Idle'?[0,.43,1,.28,0][n-8]||0:0
 const close=Math.max(blink,ease((tuck-.15)/.54),ease((stretch-.6)/.3))
 const sway=sin(idle)*2+step*2
 const hx=220+63*bend+26*tuck+13*sin(pi*tuck)+sway-stretch*11
 const hy=(fox?123:111)+(fox?130:144)*bend+(fox?88:94)*tuck-3.3*sin(idle)-breath*4-lift-5*stretch
 const tilt=-.046+.105*bend+.076*tuck-.066*stretch-.018*sin(idle)
 // Soft pigment with a darker boundary and reflected warm light.
 function wash(x,y,r,...colors){
  const f=g.createRadialGradient(x,y,1,x,y,r)
  colors.forEach((c,i)=>f.addColorStop(i/(colors.length-1),c))
  return f
 }
 function contour(p,w=6.2){
  line(p,'#4B2C1799',w+1.2)
  line(p,ink,w)
  line(p,fox?'#975332':'#815536',w*.66)
 }
 function painted(p,base,inside,w=6.2){
  const mask=shape(p,base,null)
  g.save();g.clip(mask)
  if(inside)inside()
  line(mask,'#5B2B171A',w+5)
  if(w>5)line(mask,'#FFE6AE55',w+2.4)
  g.restore();contour(mask,w)
 }
 function softEdge(p,fill){
  shape(p,fill,'#FFF1D1A0',1.6)
 }
 function head(){
  const orange=fox?'#E68D48':'#B18360'
  if(fox){
   for(const s of [-1,1])local(s*50,-42,s*(.05+.08*sin(idle)+.1*tuck),()=>{
    g.scale(s,1)
    painted('M-36 -3 C-26 -24 4 -54 20 -51 C36 -48 40 5 19 34Z',
     grad(15,-52,1,23,'#9D502F','#D77A40','#F8AD66'),()=>{
      softEdge('M-20 -6 Q-6 -28 15 -36 Q28 -32 18 17Z',grad(8,-38,6,8,'#FFEDC5','#F4AF8C','#C36C43'))
     },5.5)
   })
  }else{
   for(const [x,y] of [[-63,-46],[56,-51]]){
    local(x,y,0,()=>{
      painted('M-23 -2 C-23 -32 24 -32 24 0 Q22 23 0 22 Q-23 23 -23 -2Z',
       wash(-4,-12,36,'#D3AC7B','#B68660','#86503A'),()=>{
        oval(0,0,12,12,grad(0,-12,0,14,'#654028','#B46D4E'),'#F1D0A7',1.6)
       },5.4)
    })
   }
  }
  const face=fox?'M-36 57 Q-70 53 -86 32 Q-89 29 -80 27 Q-97 19 -94 14 C-73 7 -77 -23 -45 -45 C-13 -66 34 -62 60 -32 C75 -15 72 1 91 11 Q95 15 85 21 Q92 22 89 26 C75 43 58 53 36 57 Q1 66 -36 57Z':'M-42 54 C-80 39 -95 11 -80 -25 C-70 -53 -39 -76 -1 -75 C36 -75 66 -54 77 -23 C98 13 76 43 46 53 Q9 70 -42 54Z'
  painted(face,wash(-12,-42,118,fox?'#F1A75E':'#C49972',orange,fox?'#C26132':'#92603E'),()=>{
   shape('M-92 -13 Q-69 33 -14 31 L19 80 H-96Z','#7F38172B',null)
   const muzzle=fox?'M-65 25 Q-56 12 -29 11 Q-9 10 14 3 Q50 -7 83 13 L73 20 Q81 20 86 25 L52 73 L-22 73 L-63 35 L-52 29Z':'M-58 29 C-57 15 -37 10 -16 8 Q5 6 23 2 C53 -6 87 4 83 26 Q76 65 6 73 Q-46 70 -58 29Z'
   softEdge(muzzle,wash(26,13,64,'#FFF2DD','#FFE6C8','#F3CDA5'))
   for(const x of [-35,65])oval(x,17,16,8,wash(x,16,15,'#EB8D6366','#EB8D6300'))
   if(fox){
    for(const [x,y,a] of [[-26,-20,-.29],[48,-24,.18]])oval(x,y,9,4,'#FFE8B78A',null,0,a)
   }
  },6.3)
  if(!fox){
   for(const side of [-1,1])local(side<0?-58:80,19,side<0?-.08:.1,()=>{
    g.scale(side,1)
    line('M-10 0 Q4 -4 15 -1 M-9 7 Q2 7 11 11',ink,3.1)
   })
  }
  for(const [x,y,s] of [[-18,1,1],[48,-3,-1]]){
    local(x,y,s*(.025-.28*bend),()=>{
     const r=s===1?8.1:7.6
     if(close<.96){
      oval(0,0,r,9.6*(1-close),grad(0,-9,0,10,'#392111','#694123'),'#FFEDCDCC',1.5)
      if(close<.55)oval(-2.4,-3.2,1.65,1.55,'#FFF6DABD')
     }
     const a=lerp(-7,0,close),b=lerp(-8,0,close)
     line('M'+(-s*r)+' '+a+' Q0 '+lerp(-11+5*bend,9,close)+' '+(s*r)+' '+b,eye,3.8)
    })
  }
  shape('M12 13 C12 9 30 8 30 12 Q29 17 22 19 Q15 18 12 13Z',grad(18,10,19,20,'#67432C','#3A2517'),eye,1)
  oval(18,12.6,3.5,1.1,'#E7BC9299')
  const smile='M10 27 Q22 '+(37-21*bend)+' 35 25'
  line(smile,'#FFF9EC',7)
  line(smile,eye,4)
 }
 if(portrait){local(108,fox?119:111,-.045,head);return finish()}
 const squat=bend+tuck,backX=121-44*bend-48*tuck,hip=326-3*breath-3*Math.abs(step)
 const paw=wash(-4,-8,32,fox?'#AA6840':'#946C48',fox?'#854326':'#704329',eye)
 const fur=wash(187,202,151,light,coat,dark)
 const wag=sin(idle)*6+sin(walk)*12+stretch*18
 local(148+90*ease(tuck*1.6),289-41*ease(tuck*1.6),-.09*step,()=>{
  const tip=-116+10*bend,y=(fox?-61:14)-wag
  const plume=fox?'M17 -25 C-45 -12 -65 '+(y-15)+' '+tip+' '+y+' C-121 '+(y+77)+' -65 78 25 32Z':'M23 -42 C-25 13 -86 '+(y-12)+' -116 '+y+' C-141 '+(y+23)+' -18 62 32 19Z'
  painted(plume,wash(-76,-36,111,light,coat,dark),()=>{
   if(fox)softEdge('M-147 -106 L-64 -88 Q-85 -46 -76 -18 L-67 -29 Q-65 -12 -51 0 L-45 -12 Q-32 8 -47 32 L-24 52 L-139 66Z',grad(-100,-52,-103,11,'#FFECC8','#F1C392'))
   shape('M-131 -60 Q-96 45 27 11 L33 80 H-145Z','#70401C29',null)
  })
 })
 const nx=hx-35
 const back='M'+nx+' '+(hy+23)+' C'+(nx-7-63*squat)+' '+(hy+75-207*bend-187*tuck)+' '+(backX-19)+' '+(222-77*bend-96*tuck)+' '+backX+' '+(hip-52)
 arm(true)
 const body=back+' Q'+(backX+18)+' '+(hip+11)+' 203 '+hip+' C272 335 311 305 284 243 Q'+(hx+22)+' '+(hy+90)+' '+(hx+32)+' '+(hy+19)+'Z'
 painted(body,fur,()=>{
  const bib='M'+(hx-14)+' '+(hy+32)+' C'+(hx-9)+' '+(hy+67)+' 164 231 188 278 Q208 310 175 334 C273 358 299 276 271 225 Q'+(hx+18)+' '+(hy+68)+' '+(hx+43)+' '+(hy+31)+'Z'
  softEdge(bib,wash(236,241,102,'#FFF0DA','#FFE1BD','#E7BC90'))
  shape('M96 230 Q143 322 211 314 Q284 311 300 251 L310 341 H96Z','#7A411827',null)
  oval(hx,hy+17,104,59,'#5833131C')
  const leg=backX+46
  local(leg,281,0,()=>{
    shape('M-43 0 C-51 -43 8 -57 20 -21 Q43 16 5 44 H-40Z',grad(8,-57,32,32,coat+'00',coat, dark),null)
    line('M17 -25 Q45 10 9 43',grad(0,-26,0,38,ink+'00',ink+'BB'),3.8)
  })
 })
 for(const s of [-1,1]){
  const x=211+s*45-43*bend-13*tuck+s*step*15
  local(x,319-8*tuck-18*ease((tuck-.62)/.38)-11*Math.max(0,s*step),s*step*.11,()=>{
   painted('M-35 3 C-32 -18 26 -26 35 1 Q40 15 15 15 L-17 15 Q-39 15 -35 3Z',wash(4,-10,38,fox?'#AB6238':'#9C704C',fox?'#904827':'#815332',dark),()=>{},5.7)
  })
 }
 function arm(front,handOnly=false){
  const wave=front?greet:0
  const ax=front?258+8*squat-10*stretch-10*greet:180-12*squat
  const ay=202+35*squat-lift-2*sin(idle)
  const rot=front?(-1.86*stretch-1.73*wave+wave*.16*sin(n*1.48)):2.21*stretch
  local(ax,ay,rot+step*(front?.26:-.26),()=>{
   const dx=front?21+4*squat-14*bend+2*tuck:21-62*bend+7*tuck,dy=front?47-9*squat+1*tuck:47-6*squat
   const arm='M-15 -10 C-20 17 '+(dx-32)+' '+(dy-6)+' '+(dx-14)+' '+(dy+10)+' Q'+(dx+11)+' '+(dy+27)+' '+(dx+19)+' '+dy+' C'+(dx+26)+' '+(dy-21)+' 20 13 16 -12 Q-1 -34 -17 -10'
   const boundary=front?ink:grad(0,-7,0,35,ink+'00',ink+'77',ink)
   if(!handOnly)shape(arm,grad(-10,-10,14,56,front?coat:coat+'00',light,coat),boundary,4.1)
   local(dx,dy,-.26,()=>{
    painted('M-19 -2 C-19 -21 9 -24 18 -8 C30 16 0 25 -14 12 Q-20 8 -19 -2Z',paw,()=>{},3.7)
   })
  })
 }
 arm(true,true)
 arm(false)
 local(hx,hy,tilt,head)
 if(tuck>0){
  const t=ease(tuck),x=lerp(149,309,t),y=lerp(307,291,t)
  g.save()
  // Tail rolls in from the left haunch, rising in front of the feet.
  const a=lerp(96,82,t),b=lerp(278,241,t)
  const wrap='M'+a+' '+b+' C'+(a+40)+' '+(b-36*t)+' '+(x-81*t)+' '+(y+44*t)+' '+x+' '+y+' C'+(x-16)+' '+(y+33+34*t)+' '+(a+22)+' '+(341+52*t)+' '+a+' '+b+'Z'
  g.globalAlpha=ease((tuck-.19)/.2)
  const p=shape(wrap,grad(125,244,160,355,light,coat,dark),null)
  g.save();g.clip(p);if(fox)shape('M'+(x-100)+' 246 l31 46 -19 4 22 21 -25 10 36 36 H340 V232Z',cream,null)
  g.restore();contour(wrap,6.2);g.restore()
 }
 return finish()
 // A fine warm edge and soft pigment texture like the original turtle.
 function finish(){
  const c=createCanvas(canvas.width,canvas.height),brush=c.getContext('2d')
  brush.filter='blur(.83px)'
  brush.drawImage(canvas,0,0)
  return c
 }
}
const animals=['Otter','Fox']
function save(c,n){fs.writeFileSync(path.join(out,n+'.png'),c.toBuffer('image/png'))}
const sample=createCanvas(1440,864),ctx=sample.getContext('2d')
ctx.fillStyle='#F8F1DD';ctx.fillRect(0,0,1440,864)
for(const [i,s] of animals.entries()){
 const poses=[['Idle',0],['Posture',22],['Posture',47],['Sleep',0],['Stretch',7],['Head',0],['Wake',6],['Wake',9],['Walk',2],['Greet',6]]
 poses.forEach(([a,n],j)=>{const f=render(s,a,n);ctx.drawImage(f,j%5*288+(a==='Head'?36:0),i*432+Math.floor(j/5)*216,a==='Head'?216:240,216)})
}
save(sample,'poses')
if(process.argv.includes('--install')){
 const names=new Map()
 for(const folder of ['OtterSprites','SpeciesSprites','OtterHeads','SpeciesHeads']){
  const dir='Resources/'+folder+'.xcassets'
  for(const item of fs.readdirSync(dir)){
   const m=/^(Otter|Fox)(Companion)?(Head|Idle|Posture|ForwardLean|Stretch|Walk|Greet|Wake|Sleep)(\d*).imageset$/.exec(item)
   if(!m)continue
   const meta=JSON.parse(fs.readFileSync(dir+'/'+item+'/Contents.json'))
   const target=dir+'/'+item+'/'+meta.images.find(i=>i.filename).filename
   let state=m[3]==='ForwardLean'?'Posture':m[3],n=Number(m[4])
   if(m[2]&&state==='Wake')n=Math.floor(n/3)
   const key=m[1]+state+n
   if(!names.has(key)){
    const c=render(m[1],state,n),w=c.width,h=c.height,p=c.getContext('2d').getImageData(0,0,w,h).data
    let x1=w,y1=h,x2=0,y2=0
    for(let j=3;j<p.length;j+=4)if(p[j]>5){
     const x=(j>>2)%w,y=Math.floor((j>>2)/w)
     x1=Math.min(x,x1);x2=Math.max(x,x2);y1=Math.min(y,y1);y2=Math.max(y,y2)
    }
    if(Math.min(x1,y1,w-1-x2,h-1-y2)<6||x2-x1<250)throw Error([key,x1,x2,y1,y2])
    names.set(key,c.toBuffer('image/png'))
   }
   if(!fs.existsSync(target))throw Error(target)
   fs.writeFileSync(target,names.get(key))
  }
 }
 for(const a of animals)for(const [s,t] of [['Posture0','Idle0'],['Sleep0','Wake0'],['Idle0','Wake15'],['Stretch0','Idle0'],['Stretch15','Idle0']])if(!names.get(a+s).equals(names.get(a+t)))throw Error(a+s+' / '+t)
 console.log(names.size+' frames verified')
}

for(const a of animals)save(render(a),a+'Idle')
