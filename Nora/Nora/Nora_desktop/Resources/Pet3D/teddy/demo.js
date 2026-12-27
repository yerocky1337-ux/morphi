import * as T from 'three';
import { GLTFLoader } from './vendor/GLTFLoader.js';

const DESKTOP=document.body.hasAttribute('data-native');
const asset=name=>window.TeddyBundle?.[name]||'./'+name;
const STEP=1/60, FADE_FRAMES=15, FADE=FADE_FRAMES*STEP, TOP=.525, SEATED=.39;
const MAIN=['Idle','IdleSit','Walk','Run','Sleep','Happy','Sit','LookAround','SmokeCigarette','SmokeBong'];
const LABELS={
  Idle:'Покой',IdleSit:'Сидит',Walk:'Ходьба',Run:'Бег',Sleep:'Сон',Happy:'Радость',Sit:'Садится',
  LookAround:'Ищет',SmokeCigarette:'Сигарета',SmokeBong:'Бонг',SmokeDragPull:'Тянется к пуфу',
  Idle_A:'Покой А',Idle_B:'Покой Б',Idle_C:'Покой В',Blink:'Моргает',EarTwitch:'Шевелит ухом',
  TailWag:'Машет хвостом',Stretch:'Потягивается',DragHold:'На весу',Falling:'Падает',
  Landing:'Приземляется',WakeUp:'Просыпается',StandFromSit:'Встаёт',Confused:'Растерялся',
  Sneeze:'Чихает',ScratchNose:'Чешет нос',ScratchEar:'Чешет ухо',PokeReact:'Касание',
  PetReact:'Погладить',SitEnter:'Сесть на пуф',SleepEnter:'Заснуть'
};
const PRIORITY={Blink:10,SmokeCigarette:8,SmokeBong:8,LookAround:5};
const CUES={
  cig:{show:30, full:42, transfer:84, mouth:90, lighter:90, lighterUp:106, ignite:144, flash:6,
    stash:157, hidden:179, breaths:[192,237,282,327], trailStart:150, trailStop:337, extinguish:330, gone:345},
  bong:{reveal:30, peak:14, settle:24, pickup:67, grab:90, reach:96, lighter:120, ignite:144, flash:6,
    release:156, fade:165, hidden:180, draw:[157,182,353,375], breaths:[192,252,312], trailStart:150,
    trailStop:363, inhale:180, exhale:360, putBack:372, setDown:420, hide:444, gone:462},
};
const $=id=>document.getElementById(id);
const v=(x=0,y=0,z=0)=>new T.Vector3(x,y,z);
const clock=()=>performance.now()/1000;
const clamp=T.MathUtils.clamp, lerp=T.MathUtils.lerp;
const smooth=x=>{x=clamp(x,0,1);return x*x*(3-2*x);};
const ramp=(x,a,b)=>smooth((x-a)/(b-a));
const wrap=x=>Math.atan2(Math.sin(x),Math.cos(x));
const world=node=>node.getWorldPosition(v());
const quat=node=>node.getWorldQuaternion(new T.Quaternion());
const label=name=>LABELS[name]||name;

function radialTexture() {
  const img=document.createElement('canvas');img.width=img.height=128;
  const ctx=img.getContext('2d'), g=ctx.createRadialGradient(64,64,0,64,64,64);
  for(const [at,alpha] of [[0,1],[.4,.74],[.72,.24],[1,0]])g.addColorStop(at,'rgba(255,255,255,'+alpha+')');
  ctx.fillStyle=g;ctx.fillRect(0,0,128,128);
  return new T.CanvasTexture(img);
}
async function run(){
  const stage=$('stage'),scene=new T.Scene(),camera=new T.PerspectiveCamera(36,1,.05,60);
  if(!DESKTOP){scene.background=new T.Color(0xe4dbef);scene.fog=new T.Fog(0xe4dbef,9,25);}
  camera.position.set(3.0,2.4,6.6);camera.lookAt(0,1.05,0);
  const renderer=new T.WebGLRenderer({antialias:true,alpha:DESKTOP,preserveDrawingBuffer:DESKTOP});
  if(DESKTOP)renderer.setClearColor(0,0);
  renderer.setPixelRatio(Math.min(window.devicePixelRatio||1,2));
  renderer.toneMapping=T.ACESFilmicToneMapping;renderer.toneMappingExposure=1.28;
  const canvas=renderer.domElement;
  canvas.tabIndex=0;
  canvas.setAttribute('aria-label','Мишка. Ввод — погладить, стрелки — повернуть, пробел — найти пуфик.');
  stage.prepend(canvas);
  scene.add(new T.HemisphereLight(0xfff6ec,0xa18cc1,1.95));
  for(const [color,power,pos] of [[0xffe6c6,2.4,v(2,5,5)],[0xffd5ec,1.6,v(-5,3,-2)],[0xe1e7ff,.7,v(-4,1,6)]]){
    const l=new T.DirectionalLight(color,power);l.position.copy(pos);scene.add(l);
  }
  const floor=new T.Mesh(new T.PlaneGeometry(200,200),new T.MeshStandardMaterial({color:0xc9bbda,roughness:.92}));
  floor.rotation.x=-Math.PI/2;floor.visible=!DESKTOP;scene.add(floor);
  const radial=radialTexture();
  const shadow=new T.Mesh(new T.PlaneGeometry(2.15,1.55),new T.MeshBasicMaterial({map:radial,color:0x49365d,opacity:.38,transparent:true,depthWrite:false}));
  shadow.rotation.x=-Math.PI/2;shadow.position.y=.006;scene.add(shadow);
  const puffShadow=shadow.clone();puffShadow.material=shadow.material.clone();scene.add(puffShadow);
  const loader=new GLTFLoader();
  const [bear, props, spec]=await Promise.all([loader.loadAsync(asset('Bear.glb')),loader.loadAsync(asset('Props.glb')),
    fetch(asset('clips.json')).then(r=>{if(!r.ok)throw Error('Не удалось прочитать clips.json');return r.json();})]);
  const root=new T.Group(), elastic=new T.Group(), yaw=new T.Group();
  scene.add(root);root.add(elastic);elastic.add(yaw);yaw.add(bear.scene);elastic.matrixAutoUpdate=false;
  const lods=[0,1,2].map(n=>bear.scene.getObjectByName('Bear_LOD'+n));
  if(lods.some(node=>!node))throw Error('В Bear.glb отсутствует уровень детализации');
  let lod=0;
  const switchLOD=index=>{lod=index;lods.forEach((node,i)=>node.visible=i===index);};
  switchLOD(0);
  scene.traverse(node=>{if(node.isMesh)node.frustumCulled=true;});
  const items=Object.fromEntries(['Puff','Cigarette','Lighter','Table','Bong'].map(name=>{
    const obj=props.scene.getObjectByName(name);if(!obj)throw Error('Отсутствует '+name);
    obj.visible=false;scene.add(obj);return [name,obj];
  }));
  function anchor(name,offset=v(),rotation=0){
    const bone=bear.scene.getObjectByName('PropAnchor_'+name);
    if(!bone)throw Error('Отсутствует PropAnchor_'+name);
    const group=new T.Group();group.position.copy(offset);group.rotation.x=rotation;bone.add(group);return group;
  }
  const right=anchor('R',v(0,.01,0),-Math.PI/2), mouth=anchor('Mouth',v(),-Math.PI/2);
  const left=anchor('L'), bongHand=anchor('R',v(0,-.045,0),Math.PI/2);
  const tray=items.Table, bongTray=new T.Group(), lampTray=new T.Group();
  tray.add(bongTray,lampTray);bongTray.position.set(.085,.52,.025);lampTray.position.set(-.14,.52,.06);
  const flame=new T.PointLight(0xffaf69,0,.7,2);scene.add(flame);
  const ember=items.Cigarette.getObjectByName('Ember');
  const bubbles=new T.Group(), bubbleGeometry=new T.SphereGeometry(.009,7,5);
  const bubbleMat=new T.MeshBasicMaterial({color:0xe5ffff,transparent:true,opacity:.73});
  for(let i=0;i<6;i++)bubbles.add(new T.Mesh(bubbleGeometry,bubbleMat));
  items.Bong.add(bubbles);
  const particles=Array.from({length:148},()=>{
    const sprite=new T.Sprite(new T.SpriteMaterial({map:radial,depthWrite:false,transparent:true}));
    sprite.visible=false;scene.add(sprite);return {sprite,end:0};
  });
  const rig=bear.scene, mixer=new T.AnimationMixer(rig);
  const clips=new Map(bear.animations.map(clip=>[clip.name,clip]));
  for(const name of Object.keys(spec.durationFrames))if(!clips.has(name))throw Error('Отсутствует Action '+name);
  const cached=new Map(), fades=new Map(), overlays=new Map(), emitted=new Set();
  const options={autoClock:true,autoTriggers:true};
  const reducedMotion=matchMedia('(prefers-reduced-motion: reduce)');
  const desktop={paused:false, held:false, dragged:false, x:0, y:0, dx:0, dy:0,
    talk:0, mouth:0, mood:'cheerful', speaking:false, music:false, hitAt:-Infinity};
  const hips=rig.getObjectByName('Hips');
  const headBone=rig.getObjectByName('Head'), jawBone=rig.getObjectByName('Jaw');
  const nativePost=(type,detail)=>window.webkit?.messageHandlers?.petLog?.postMessage({type,detail});
  let fadeFrame=0,fadeDuration=FADE_FRAMES;
  let time=0,state='',current=null,callback=null,version=0,previousFrame=-1;
  let blinkAt=0,microAt=0,boredAt=0,hoverAt=Infinity, lastInput=0;
  let sequence=null,support=0,puff='hidden',puffAt=0,puffFrom=1;
  let pointer=null,air=false,rotationSpeed=0,rotateAt=-Infinity;
  let stretch=0,stretchFrom=0,released=-Infinity,impact=-Infinity,movedAt=-Infinity;
  const velocity=v(),stretchDirection=v(0,1,0), ray=new T.Raycaster(), cursor=new T.Vector2(), plane=new T.Plane();
  const scaleQ=new T.Quaternion(), matrix=new T.Matrix4(), inverse=new T.Matrix4(), vertical=new T.Matrix4();
  const variants=['Idle_A','Idle_B','Idle_C'];
  const isLocked=()=>state==='SmokeCigarette'||state==='SmokeBong';

  function action(name,layer=false){
    const key=(layer?'overlay:':'base:')+name;
    if(cached.has(key))return cached.get(key);
    let clip=clips.get(name);
    if(layer){
      const bones=new Set(spec.layers[name]);
      clip=new T.AnimationClip(name+' overlay',clip.duration,
        clip.tracks.filter(t=>bones.has(t.name.split('.')[0])).map(t=>t.clone()));
      T.AnimationUtils.makeClipAdditive(clip,0,clip,60);
    }
    const a=mixer.clipAction(clip);cached.set(key,a);return a;
  }
  function report(name,detail=''){
    $('state').textContent=label(name)+(detail?' · '+detail:'');
    for(const b of document.querySelectorAll('[data-clip]'))b.setAttribute('aria-pressed',
      String(b.dataset.clip===name || (b.dataset.clip==='Idle'&&name.startsWith('Idle_'))));
  }
  function clearProps(){
    for(const n of ['Cigarette','Lighter','Bong','Table'])items[n].visible=false;
    flame.intensity=0;emitted.clear();
  }
  function play(name,after=null){
    if(name==='Idle')name=variants[Math.floor(Math.random()*variants.length)];
    const next=action(name), old=current;
    if(isLocked())clearProps();
    const loop=spec.loops.includes(name);
    // Keep an outgoing action's phase and weight if it is selected again
    // before fading out, including multiple choices in the same tick.
    const continuing=fades.delete(next)||old===next;
    if(old&&old!==next){
      fades.set(old,0);
      for(const tail of fades.keys()){
        const weight=tail.getEffectiveWeight();
        if(weight>0)fades.set(tail,weight);
        else {tail.stop();fades.delete(tail);}
      }
      fadeFrame=0;
      fadeDuration=state==='SmokeBong'&&name==='IdleSit'?18:FADE_FRAMES;
    }
    const start=continuing?next.getEffectiveWeight():0;
    // Timed sequences with a completion callback must run from their own start.
    if(!continuing||next.paused||after)next.reset();
    next.setEffectiveWeight(fades.size?start:1).setEffectiveTimeScale(1);
    next.setLoop(loop?T.LoopRepeat:T.LoopOnce,loop?Infinity:1);next.clampWhenFinished=!loop;next.play();
    for(const track of overlays.values()) {
      if(!name.startsWith('Idle')&&(!['Walk','Run'].includes(name)||track.priority!==PRIORITY.Blink)){
        if(track.end>time+FADE){
          track.action.setEffectiveWeight(track.action.getEffectiveWeight()).fadeOut(FADE);
          track.end=time+FADE;
        }
      }
    }
    state=name;current=next;callback=after;version++;previousFrame=-1;
    blinkAt=time+3+Math.random()*3;microAt=time+6+Math.random()*7;
    boredAt=time+(name==='IdleSit'?15:17+Math.random()*9);
    if(isLocked()){rotationSpeed=0;clearPointer();}
    if(name==='Landing')land();
    if(name==='SmokeBong'){
      tray.position.copy(root.position).setY(0).add(v(Math.sin(yaw.rotation.y)*.95,0,Math.cos(yaw.rotation.y)*.95));
      tray.rotation.y=yaw.rotation.y;
    }
    report(name);return true;
  }
  function blendBase(){
    if(!fades.size)return;
    fadeFrame++;
    const remaining=1-fadeFrame/fadeDuration;
    let sum=0;
    for(const [tail,weight] of fades){
      if(remaining<=0){tail.stop();continue;}
      tail.setEffectiveWeight(weight*remaining);
      sum+=weight*remaining;
    }
    if(remaining<=0)fades.clear();
    current.setEffectiveWeight(Math.max(0,1-sum));
  }
  mixer.addEventListener('finished',event=>{
    if(event.action!==current)return;
    const token=version, next=callback;
    callback=null;
    queueMicrotask(()=>{
      if(token!==version)return;
      if(next)next();
      else play({SleepEnter:'Sleep',SitEnter:'IdleSit',SmokeBong:'IdleSit',WakeUp:'IdleSit'}[state]||'Idle');
    });
  });
  function layer(name,weight=.6){
    if(!spec.layers[name]||isLocked()||!/^(Idle(?:_[ABC]|Sit)?|Walk|Run)$/.test(state))return false;
    if(name!=='Blink'&&!state.startsWith('Idle'))return false;
    if(overlays.has(name))return true;
    const priority=PRIORITY[name]||1;
    for(const [other,entry]of overlays){
      if(!spec.layers[other].some(b=>spec.layers[name].includes(b)))continue;
      if(entry.priority>priority)return false;
      entry.action.fadeOut(4*STEP);entry.end=Math.min(entry.end,time+4*STEP);
    }
    const a=action(name,true);a.stop().reset().setLoop(T.LoopOnce,1).setEffectiveWeight(weight).play();
    overlays.set(name,{action:a,priority,end:time+a.getClip().duration});return true;
  }
  const particleStyles={
    burst:{life:.43,jitter:.06,spread:.94,rise:.18,base:.23,opacity:.58,growth:2.35},
    dust:{life:.60,jitter:0,spread:.52,rise:.10,base:.115,opacity:.52,growth:2.1},
    trail:{life:1.04,jitter:.30,spread:.075,rise:.30,base:.105,opacity:.62,growth:1.7},
    bowl:{life:1.22,jitter:.30,spread:.15,rise:.32,base:.15,opacity:.66,growth:1.95},
    exhale:{life:1.12,jitter:.24,spread:.21,rise:.21,base:.16,opacity:.73,growth:2.05},
    cloud:{life:1.29,jitter:.26,spread:.32,rise:.27,base:.205,opacity:.79,growth:2.1},
  };
  function burst(position,color,count,kind='trail',out=v()){
    const style=particleStyles[kind];
    for(let i=0;i<count;i++){
      const p=particles.find(x=>x.end<=time);if(!p)break;
      const a=i/count*Math.PI*2+Math.random()*.32;
      p.start=time;p.end=time+style.life+Math.random()*style.jitter;
      p.pos=position.clone();
      p.speed=v(Math.cos(a)*style.spread,style.rise+Math.random()*.16,Math.sin(a)*style.spread)
        .addScaledVector(out,.64+Math.random()*.46);
      p.size=style.base*(.87+Math.random()*.28);
      p.opacity=style.opacity;
      p.growth=style.growth;
      p.sprite.material.color.set(color);p.sprite.visible=true;
    }
  }
  function updateParticles(){
    for(const p of particles){
      if(!p.sprite.visible)continue;
      if(p.end<=time){p.sprite.visible=false;continue;}
      const t=(time-p.start)/(p.end-p.start), age=time-p.start;
      p.sprite.position.copy(p.pos).addScaledVector(p.speed,age);
      p.sprite.position.y+=age*age*.07;
      p.sprite.scale.setScalar(p.size*(.6+t*p.growth));
      p.sprite.material.opacity=p.opacity*Math.sin(Math.PI*t)*Math.pow(1-t,.55);
    }
  }
  function trails(prefix,frames,f,emit){
    for(let mark=frames.trailStart;mark<=frames.trailStop;mark+=8){
      onCue(prefix+'trail'+mark,mark,f,emit);
    }
  }
  function exhale(prefix,frames,f,dense){
    for(const mark of frames.breaths){
      for(const [offset,count] of [[0,dense?8:4],[5,dense?7:4],[11,dense?5:3]]){
        onCue(prefix+'breath'+mark+'-'+offset,mark+offset,f,()=>{
          const direction=v(Math.sin(yaw.rotation.y),.1,Math.cos(yaw.rotation.y));
          const start=world(mouth).addScaledVector(direction,.035);
          burst(start,dense?0xf7f5ff:0xf0ebf9,count,dense?'cloud':'exhale',
                direction.multiplyScalar(dense?.60:.43));
        });
      }
    }
  }
  function placePuff(pos){
    items.Puff.position.copy(pos).setY(0);
    puffShadow.position.x=pos.x;puffShadow.position.z=pos.z;
  }
  function showPuff(pos){
    const a=yaw.rotation.y-1.99;
    placePuff(pos||root.position.clone().add(v(Math.sin(a)*1.44,0,Math.cos(a)*1.44)));
    items.Puff.visible=puffShadow.visible=true;puff='in';puffAt=time;
    if(!DESKTOP)$('puff').textContent='Убрать пуфик';
    updatePuff();
    burst(items.Puff.position.clone().add(v(0,.23,0)),0xf7f3ff,17,'burst');
  }
  function hidePuff(){
    if(puff==='hidden'||puff==='out')return;
    puffFrom=items.Puff.scale.x;
    puff='out';puffAt=time;
    if(!DESKTOP)$('puff').textContent='Показать пуфик';
    burst(items.Puff.position.clone().add(v(0,.23,0)),0xf3edff,17,'burst');
  }
  function updatePuff(){
    const f=(time-puffAt)*60;
    let s=1;
    if(puff==='in'){
      s=f<14?1.2*ramp(f,0,14):lerp(1.2,1,ramp(f,14,24));
      if(f>=24){puff='ready';puffAt=time;}
    }else if(puff==='out'){
      s=puffFrom*(f<4?lerp(1,1.15,ramp(f,0,4)):1.15*(1-ramp(f,4,18)));
      if(f>=18){puff='hidden';items.Puff.visible=puffShadow.visible=false;}
    }else if(puff==='ready'&&!reducedMotion.matches){
      s=1+.015*(1-Math.cos((time-puffAt)*2*Math.PI/3));
    }
    items.Puff.scale.setScalar(s);puffShadow.material.opacity=.27*s;
  }
  function blendProp(obj,from,to,t){
    obj.position.copy(world(from)).lerp(world(to),t);
    obj.quaternion.copy(quat(from)).slerp(quat(to),t);
  }
  function onCue(key,frame,f,emit){
    if(previousFrame<frame&&f>=frame&&!emitted.has(key)){emitted.add(key);emit();}
  }
  function propsAt(f){
    const cig=items.Cigarette,lighter=items.Lighter,bong=items.Bong,table=items.Table;
    if(state==='SmokeCigarette'){
      const c=CUES.cig;
      cig.visible=f>=c.show&&f<c.gone;
      blendProp(cig,right,mouth,ramp(f,c.transfer,c.mouth));
      cig.scale.setScalar(ramp(f,c.show,c.full)*(1-ramp(f,c.extinguish,c.gone)));
      lighter.visible=f>=c.lighter&&f<c.hidden;blendProp(lighter,left,left,0);
      lighter.scale.setScalar(ramp(f,c.lighter,c.lighterUp)*(1-ramp(f,c.stash,c.hidden)));
      flame.position.copy(world(left));flame.intensity=f>=c.ignite&&f<c.ignite+c.flash?3.5:0;
      if(ember?.material)ember.material.emissiveIntensity=f>=c.ignite?.5+.5*random(Math.floor(time*10)):0;
      trails('cig',c,f,()=>burst(world(ember||cig),0xe5e1f1,2,'trail'));
      exhale('cig',c,f,false);
    }else {
      const c=CUES.bong, f0=f-c.reveal;
      const s=(f0<c.peak?ramp(f0,0,c.peak):lerp(1,.9,ramp(f0,c.peak,c.settle)))*(1-ramp(f,c.hide,c.gone));
      table.visible=bong.visible=f>=c.reveal&&f<c.gone;
      lighter.visible=table.visible&&f<c.hidden;
      if(!table.visible||s<=1e-7){
        flame.intensity=0;
        if(table.visible)onCue('appear',c.reveal,f,()=>burst(world(tray).add(v(0,.35,0)),0xf4edff,14,'burst'));
        previousFrame=f;
        return;
      }
      table.scale.setScalar(s); // Keep the resting props on the growing tabletop.
      const lifting=ramp(f,c.pickup,c.grab)*(1-ramp(f,c.putBack,c.setDown));
      const [start,reach,leave,end]=c.draw;
      const draw=ramp(f,start,reach)*(1-ramp(f,leave,end));
      const front=v(Math.sin(yaw.rotation.y),0,Math.cos(yaw.rotation.y));
      const inhaling=world(mouth).addScaledVector(front,.075).add(v(0,-.315,0));
      const held=world(bongHand).addScaledVector(front,.055).add(v(0,-.055,0));
      bong.position.copy(world(bongTray)).lerp(held.lerp(inhaling,draw),lifting);
      bong.rotation.set(.16*draw,yaw.rotation.y,0,'YXZ');
      bong.scale.setScalar(s);
      blendProp(lighter,lampTray,left,ramp(f,c.reach,c.lighter)*(1-ramp(f,c.release,c.hidden-1)));
      lighter.scale.setScalar(s*(1-ramp(f,c.fade,c.hidden)));
      flame.position.copy(world(left));flame.intensity=f>=c.ignite&&f<c.ignite+c.flash?3.5:0;
      bubbles.children.forEach((node,i)=>{
        // Integrate speed so a change of rate never teleports a bubble.
        const h=(f*.013+clamp(f-c.inhale,0,c.exhale-c.inhale)*.028+i/6)%1;
        node.visible=f>=c.ignite;node.position.set(Math.sin(i*2)*.031,.055+h*.13,Math.cos(i*2)*.024);
      });
      onCue('appear',c.reveal,f,()=>burst(world(tray).add(v(0,.35,0)),0xf4edff,14,'burst'));
      onCue('vanish',c.hide,f,()=>burst(world(tray).add(v(0,.35,0)),0xf4edff,14,'burst'));
      const bowl=bong.getObjectByName('Bowl')||bong;
      trails('bong',c,f,()=>burst(world(bowl).add(v(0,.04,0)),0xedf2fb,4,'bowl'));
      exhale('bong',c,f,true);
    }
    previousFrame=f;
  }
  const random=n=>((Math.sin(n*12.9898+78.233)*43758.5453)%1+1)%1;
  const wantsSeat=name=>['IdleSit','Sleep','SmokeBong','WakeUp','StandFromSit'].includes(name);
  const finding=()=>sequence?.phase==='scan'||sequence?.phase==='turn'||sequence?.phase==='walk';
  function cancelFind(){
    if(!finding())return;
    if(sequence.createdPuff)hidePuff();
    sequence=null;
  }
  function seat(goal){
    const distance=Math.hypot(root.position.x-items.Puff.position.x,root.position.z-items.Puff.position.z);
    if(puff==='hidden')showPuff(root.position);
    else if(puff==='out'||distance>.57){
      // A manually placed cushion elsewhere must disappear before reappearing here.
      hidePuff();
      sequence={phase:'prepare',goal};
      return play('Idle');
    }
    const s=sequence={phase:'seat',at:time,start:root.position.clone(),goal};
    return play('SitEnter',()=>{
      root.position.y=support=SEATED;sequence=null;
      fromSeat(s.goal);
    });
  }
  function wake(goal){
    const s=sequence={phase:'wake',goal:goal==='WakeUp'?'IdleSit':goal};
    return play('WakeUp',()=>{sequence=null;fromSeat(s.goal);});
  }
  function fromSeat(name){
    if(name==='IdleSit'||name==='SmokeBong')return play(name);
    if(name==='Sleep')return play('SleepEnter');
    if(name==='WakeUp')return wake('IdleSit');
    const s=sequence={phase:'stand',at:time,y:root.position.y,goal:name==='StandFromSit'?'Idle':name};
    return play('StandFromSit',()=>{
      root.position.y=support=0;sequence=null;
      if(wantsSeat(s.goal))seat(s.goal);
      else {hidePuff();play(s.goal);}
    });
  }
  function findPuff(){
    if(isLocked()||state==='Sleep'||state==='SleepEnter'||sequence||pointer||air||desktop.held)return false;
    lastInput=time;
    if(support>0)return choose('Sleep');
    const createdPuff=puff==='hidden'||puff==='out';
    if(createdPuff)showPuff();
    rotationSpeed=0;
    sequence={phase:'scan',at:time,deadline:time+5,target:items.Puff.position.clone(),yaw:yaw.rotation.y,createdPuff};
    play('LookAround',()=>{if(sequence?.phase==='scan')report('LookAround','Ищу пуфик');});
    return true;
  }
  function updateSequence(){
    if(!sequence)return;
    const s=sequence;
    if(s.phase==='prepare'){
      if(puff==='hidden')seat(s.goal);
      return;
    }
    const age=time-s.at;
    if(s.phase==='scan'){
      if(time>=s.deadline){cancelFind();play('Confused');return;}
      if(puff==='hidden'||puff==='out'||age<.18)return;
      const d=s.target.clone().sub(root.position), angle=Math.atan2(d.x,d.z);
      const forward=world(mouth).sub(world(headBone)).setY(0);
      const gaze=Math.atan2(forward.x,forward.z);
      if(Math.abs(wrap(angle-gaze))<1.09)s.seen=true;
      // Let both listening poses finish. The final ear flick cues the turn.
      if(s.seen&&age>=133*STEP){
        s.phase='turn';s.at=time;s.dest=angle;s.start=root.position.clone();
        report('LookAround','Нашёл пуфик');
      }
    }else if(s.phase==='turn'){
      yaw.rotation.y=s.yaw+wrap(s.dest-s.yaw)*ramp(age,0,24*STEP);
      if(age>=24*STEP){s.phase='walk';s.at=time;play('Walk');report('Walk','Иду к пуфику');}
    }else if(s.phase==='walk'){
      const t=ramp(age,0,.88);
      root.position.x=lerp(s.start.x,s.target.x,t);root.position.z=lerp(s.start.z,s.target.z,t);
      if(age>=.88)seat('Sleep');
    }else if(s.phase==='seat'){
      // Ease an off-centre landing onto the cushion without moving the prop.
      const t=ramp(age,0,30*STEP);
      root.position.lerpVectors(s.start,items.Puff.position,t);
      root.position.y=lerp(s.start.y,SEATED,t);
    }else if(s.phase==='stand'){
      root.position.y=lerp(s.y,0,ramp(age,0,55*STEP));
    }
  }
  function choose(name,{randomTrigger=true}={}){
    if(!clips.has(name)||isLocked()||pointer||air)return false;
    lastInput=time;
    if(spec.layers[name]&&name!=='TailWag')return layer(name,name==='Blink'?1:.6);
    if(name==='LookAround'&&(state==='Sleep'||state==='SleepEnter'||sequence?.goal==='Sleep'))return false;
    if(name==='SleepEnter')name='Sleep';
    if(name==='SitEnter')name='IdleSit';
    // Complete the support change once, then honour the most recent request.
    if(sequence&&!finding()){
      if(sequence.phase==='prepare'&&!wantsSeat(name)){sequence=null;return play(name);}
      if(sequence.phase==='wake'&&name==='WakeUp')name='IdleSit';
      if(sequence.phase==='stand'&&name==='StandFromSit')name='Idle';
      sequence.goal=name;
      return true;
    }
    if(finding()){cancelFind();report(state);}
    if(name===state&&spec.loops.includes(name))return true;
    if(state==='Sleep'||state==='SleepEnter')return name==='Sleep'||wake(name);
    if(support===TOP&&wantsSeat(name))return seat(name);
    if(support>0)return fromSeat(name);
    if(randomTrigger&&state.startsWith('Idle_')&&!name.startsWith('Idle_')&&name!=='Idle'&&
        !['SmokeCigarette','SmokeBong','DragHold','Falling','Landing'].includes(name)&&Math.random()<.15)
      return play('SmokeCigarette',()=>wantsSeat(name)?seat(name):play(name));
    if(wantsSeat(name))return seat(name);
    return play(name);
  }
  function cast(e){
    const rect=canvas.getBoundingClientRect();
    cursor.set(2*(e.clientX-rect.left)/rect.width-1,1-2*(e.clientY-rect.top)/rect.height);
    ray.setFromCamera(cursor,camera);
  }
  function hit(e){
    cast(e);root.updateMatrixWorld(true);
    lods[lod].traverse(obj=>{if(obj.isSkinnedMesh)obj.computeBoundingSphere();});
    return ray.intersectObject(lods[lod],true).length>0;
  }
  function clearPointer(){
    const id=pointer?.id;
    pointer=null;
    if(id!=null&&canvas.hasPointerCapture(id))canvas.releasePointerCapture(id);
  }
  const listeners=new AbortController();
  const listen=(name,fn)=>canvas.addEventListener(name,fn,{signal:listeners.signal});
  let pendingHover=null,hoverCheck=0;
  // AppKit owns native dragging. The demo owns its own pointer captures.
  if(!DESKTOP){
  listen('contextmenu',e=>e.preventDefault());
  listen('pointerdown',e=>{
    if(pointer||isLocked()||![0,2].includes(e.button)||!hit(e))return;
    e.preventDefault();canvas.focus({preventScroll:true});canvas.setPointerCapture(e.pointerId);
    lastInput=time;hoverAt=Infinity;pendingHover=null;
    pointer={id:e.pointerId,x:e.clientX,y:e.clientY,lastX:e.clientX,at:clock(),
      mode:e.button===2||e.shiftKey?'yaw':'drag',moved:false,prev:root.position.clone(),offset:v()};
    if(pointer.mode==='drag'){
      plane.setFromNormalAndCoplanarPoint(camera.getWorldDirection(v()),world(root).add(v(0,1.1,0)));
      const point=ray.ray.intersectPlane(plane,v());
      if(point)pointer.offset.copy(root.position).sub(point);
    }else rotationSpeed=0;
  });
  listen('pointermove',e=>{
    if(!pointer){
      pendingHover=e;
      return;
    }
    if(e.pointerId!==pointer.id||(!pointer.moved&&Math.hypot(e.clientX-pointer.x,e.clientY-pointer.y)<4))return;
    if(!pointer.moved){
      if(pointer.mode==='drag'){
        // A tap during a fall must not suspend gravity.
        sequence=null;air=false;support=0;rotationSpeed=0;velocity.set(0,0,0);
        pointer.offset.add(root.position).sub(pointer.prev);
        pointer.prev.copy(root.position);
      }else if(finding()){
        cancelFind();play('Idle');
      }
      pointer.moved=true;
    }
    const now=clock(),dt=clamp(now-pointer.at,STEP/4,.08);
    if(pointer.mode==='yaw'){
      const speed=(e.clientX-pointer.lastX)*.013;yaw.rotation.y+=speed;rotationSpeed=clamp(speed/dt,-12,12);
    }else{
      if(state!=='DragHold')play('DragHold');
      cast(e);
      const point=ray.ray.intersectPlane(plane,v());
      if(point){
        point.add(pointer.offset);
        point.set(clamp(point.x,-2.5,2.5),clamp(point.y,0,2.65),clamp(point.z,-2.5,2.5));
        velocity.lerp(point.clone().sub(pointer.prev).divideScalar(dt),.42);
        if(velocity.lengthSq()>.035)stretchDirection.copy(velocity).normalize();
        root.position.copy(point);pointer.prev.copy(point);movedAt=time;
      }
    }
    pointer.at=now;pointer.lastX=e.clientX;
  });
  function release(e){
    if(!pointer||pointer.id!==e.pointerId)return;
    const p=pointer;clearPointer();lastInput=time;
    if(!p.moved){if(e.type==='pointerup')layer('PokeReact');return;}
    if(p.mode==='yaw'){
      if(clock()-p.at>.12)rotationSpeed=0;
      rotateAt=time;return;
    }
    if(time-movedAt>.085)velocity.set(0,0,0);
    velocity.clampLength(0,4).multiplyScalar(.69);
    stretchFrom=stretch;released=time;air=true;support=0;play('Falling');
  }
  for(const event of ['pointerup','pointercancel','lostpointercapture'])listen(event,release);
  listen('pointerleave',()=>{pendingHover=null;hoverAt=Infinity;});
  listen('keydown',e=>{
    if(e.code==='Space'){e.preventDefault();findPuff();}
    else if(e.key==='Enter'){e.preventDefault();layer('PetReact');}
    else if(['ArrowLeft','ArrowRight'].includes(e.key)&&!isLocked()&&!sequence){
      e.preventDefault();rotationSpeed=e.key==='ArrowLeft'?-3:3;rotateAt=time;
    }
  });
  }
  function land(){
    impact=time;
    burst(root.position.clone().add(v(0,.025,0)),0xeee4f3,13,'dust');
  }
  function contact(){
    return puff!=='hidden'&&puff!=='out'&&Math.hypot(root.position.x-items.Puff.position.x,root.position.z-items.Puff.position.z)<.57?TOP:0;
  }
  function physics(){
    if(!pointer&&!desktop.held&&!finding()&&!isLocked()&&time-rotateAt<40*STEP){
      yaw.rotation.y+=rotationSpeed*STEP;rotationSpeed*=Math.exp(-8.9*STEP);
    }
    if(air){
      velocity.y-=9.8*STEP;velocity.x*=Math.exp(-1.9*STEP);velocity.z*=Math.exp(-1.9*STEP);
      root.position.addScaledVector(velocity,STEP);
      root.position.x=clamp(root.position.x,-2.6,2.6);root.position.z=clamp(root.position.z,-2.6,2.6);
      const height=contact();
      if(root.position.y<=height&&velocity.y<=0){
        air=false;root.position.y=height;support=height;velocity.set(0,0,0);
        play('Landing',()=>height>0?seat('IdleSit'):play('Idle'));
      }
    }
    if(pointer?.mode==='drag'&&pointer.moved){
      const goal=clamp(velocity.length()/4.1,0,1)*Math.exp(-Math.max(0,time-movedAt-.02)*20);
      stretch=lerp(stretch,goal,1-Math.exp(-23*STEP));
    }else stretch=stretchFrom*(1-ramp(time,released,released+12*STEP))||0;
    const f=(time-impact)/STEP;
    const sy=f<8?lerp(.8,1.1,ramp(f,0,8)):f<18?lerp(1.1,.95,ramp(f,8,18)):lerp(.95,1,ramp(f,18,30));
    scaleQ.setFromUnitVectors(v(0,1,0),stretchDirection);
    matrix.makeRotationFromQuaternion(scaleQ);inverse.copy(matrix).invert();
    elastic.matrix.copy(matrix).scale(v(1-.08*stretch,1+.15*stretch,1-.08*stretch)).multiply(inverse)
      .premultiply(vertical.makeScale(1+(1-sy)*.23,sy,1+(1-sy)*.23));
    elastic.matrixWorldNeedsUpdate=true;
    const jump=state==='Happy'?Math.max(0,world(hips).y-root.position.y-.57):0;
    const h=clamp((root.position.y+jump)/2.5,0,1);
    shadow.position.x=root.position.x;shadow.position.z=root.position.z;
    shadow.scale.setScalar(1-.45*h);shadow.material.opacity=.37*(1-.66*h);
  }
  // Three can skip writing a constant track. Remove procedural offsets before
  // sampling the next pose so the jaw and gaze never accumulate rotations.
  const headPose=new T.Quaternion(),jawPose=new T.Quaternion();
  let adjusted=false;
  function restorePose(){
    if(!adjusted)return;
    headBone?.quaternion.copy(headPose);
    jawBone?.quaternion.copy(jawPose);
    adjusted=false;
  }
  function reset(){
    clearPointer();air=false;sequence=null;support=0;root.position.set(0,0,0);yaw.rotation.y=0;
    desktop.dragged=desktop.held=false;desktop.hitAt=-Infinity;hoverAt=Infinity;lastInput=time;
    desktop.dx=desktop.dy=desktop.mouth=0;pendingHover=null;
    if(!DESKTOP)$('puff').textContent='Показать пуфик';
    restorePose();mixer.stopAllAction();current=null;fades.clear();overlays.clear();
    impact=released=rotateAt=-Infinity;stretch=stretchFrom=rotationSpeed=0;velocity.set(0,0,0);
    clearProps();for(const p of particles){p.sprite.visible=false;p.end=0;}
    puff='hidden';items.Puff.visible=puffShadow.visible=false;play('Idle');
    physics();mixer.update(0);
  }
  function tick(){
    time+=STEP;physics();updatePuff();restorePose();blendBase();mixer.update(STEP);updateSequence();
    if(sequence?.phase==='scan'&&sequence.seen){
      const f=(time-sequence.at)/STEP;
      if(f>125){
        headPose.copy(headBone.quaternion);jawPose.copy(jawBone.quaternion);
        adjusted=true;
        const d=sequence.target.clone().sub(root.position);
        // Keep the neck inside its anatomical range, even for an antipodal target.
        const wanted=clamp(wrap(Math.atan2(d.x,d.z)-sequence.yaw),-.96,.96);
        headBone.quaternion.slerp(new T.Quaternion().setFromAxisAngle(v(0,1,0),wanted),ramp(f,125,133));
      }
    }else if(DESKTOP&&!reducedMotion.matches&&!isLocked()&&state!=='Sleep'&&state!=='SleepEnter'){
      if(headBone)headPose.copy(headBone.quaternion);
      if(jawBone)jawPose.copy(jawBone.quaternion);
      adjusted=true;
      const blend=1-Math.exp(-12*STEP);
      desktop.dx=lerp(desktop.dx,desktop.x,blend);desktop.dy=lerp(desktop.dy,desktop.y,blend);
      desktop.mouth=lerp(desktop.mouth,desktop.talk,blend);
      if(!sequence&&!desktop.dragged){
        headBone?.rotateY(desktop.dx*.16);
        headBone?.rotateX(desktop.dy*.11+((desktop.music&&state.startsWith('Idle_'))?.035*Math.sin(time*8):0));
      }
      jawBone?.rotateX(-desktop.mouth*.32);
    }
    for(const [name,entry] of overlays)if(time>=entry.end){entry.action.stop();overlays.delete(name);}
    if(isLocked())propsAt(current.time*60);
    if(!pointer&&!sequence&&!air&&!isLocked()){
      if(pendingHover&&time>=hoverCheck){
        if(hit(pendingHover)){if(hoverAt===Infinity)hoverAt=time+.85;}
        else hoverAt=Infinity;
        pendingHover=null;hoverCheck=time+.08;
      }
      if(time>=hoverAt){hoverAt=Infinity;layer('PetReact');}
      if(time>=blinkAt){blinkAt=time+3+Math.random()*3;layer('Blink',1);}
      if(time>=microAt){
        microAt=time+6+Math.random()*9;
        const variants=['EarTwitch','Sneeze','ScratchNose','ScratchEar'];
        layer(variants[Math.floor(Math.random()*variants.length)]);
      }
      if(options.autoTriggers&&!desktop.held&&!desktop.speaking&&time>=boredAt&&time-lastInput>15){
        if(state==='IdleSit')play('SmokeBong');
        else if(state.startsWith('Idle_')){
          if(Math.random()<.15)play('SmokeCigarette');
          else if(Math.random()<.34)findPuff();
          else play('Idle');
        }
      }
    }
    updateParticles();
    updateLOD();
  }
  function updateLOD(){
    const d=camera.position.distanceTo(root.position);
    const projected=height*1.1/(Math.max(d,1)*Math.tan(camera.fov*Math.PI/360));
    const level=projected<(lod===2?98:88)?2:projected<(lod===1?258:241)?1:0;
    if(level!==lod)switchLOD(level);
  }

  if(!DESKTOP){
    for(const name of Object.keys(spec.durationFrames)){
      const b=document.createElement('button');const main=MAIN.includes(name);
      b.textContent=label(name);b.dataset.clip=name;b.title=name+' · '+spec.durationFrames[name]+' кадров';
      b.onclick=()=>choose(name);$(main?'main-clips':'extra-clips').append(b);
    }
    for(const id of ['find','puff','reset'])$(id).disabled=false;
    $('find').onclick=findPuff;$('reset').onclick=reset;
    $('puff').onclick=()=>{
      if(support||sequence||air||pointer||isLocked())return;
      if(puff==='hidden'||puff==='out')showPuff();else hidePuff();
    };
  }
  function frameDesktop(dt){
    const activity=!!sequence||items.Table.visible||items.Puff.visible;
    const distance=activity ? 7.1 : 5.26;
    // Keep room for the cushion and the exhale while the puppet stays inside
    // Nora's existing transparent window and OS-managed drag region.
    const center=items.Puff.visible?root.position.clone().lerp(items.Puff.position,.42):root.position.clone();
    center.y=1.09;
    const goal=center.clone().add(v(1.42,.61,5.26).multiplyScalar(distance/5.26));
    camera.position.lerp(goal,rendered?1-Math.exp(-11*dt):1);
    // Translate the camera along its optical axis. Panning or hiding the
    // cushion must never change the apparent yaw while the window moves.
    camera.lookAt(center.copy(camera.position).sub(v(1.42,.61,5.26)));
  }
  function reportHit(){
    if(time>=desktop.hitAt){
      desktop.hitAt=time+.14;
      camera.updateMatrixWorld();
      const bounds=new T.Box3().setFromObject(lods[lod]);
      let left=1,right=0,bottom=1,top=0;
      for(const x of [bounds.min.x,bounds.max.x])for(const y of [bounds.min.y,bounds.max.y])for(const z of [bounds.min.z,bounds.max.z]){
        const p=v(x,y,z).project(camera);
        left=Math.min(left,(p.x+1)/2);right=Math.max(right,(p.x+1)/2);
        bottom=Math.min(bottom,(p.y+1)/2);top=Math.max(top,(p.y+1)/2);
      }
      const band=[left,bottom,right,top].map(x=>clamp(x,0,1));
      nativePost('hitRegion',{key:'pet3d-teddy',bands:[band]});
    }
  }
  const frustum=new T.Frustum(), vp=new T.Matrix4(), sphere=new T.Sphere(v(),1.7);
  let onScreen=true,suspended=false,disposed=false,rendered=false;
  let width=0,height=0,last=0,queue=0,raf=null;
  const canPaint=()=>!disposed&&!suspended&&width>0&&height>0&&onScreen&&!document.hidden&&!desktop.paused;
  function schedule(){
    if(raf===null&&canPaint())raf=requestAnimationFrame(paint);
  }
  function syncClock(){
    if(!canPaint()){
      if(raf!==null)cancelAnimationFrame(raf);
      raf=null;
    }else if(raf===null){
      last=clock();queue=0;schedule();
    }
  }
  function resize(){
    if(disposed)return;
    const w=stage.clientWidth,h=stage.clientHeight;
    if(w!==width||h!==height){
      width=w;height=h;
      if(w>0&&h>0){
        camera.aspect=w/h;
        camera.fov=DESKTOP?34:w/h<.79?42:36;
        camera.updateProjectionMatrix();renderer.setSize(w,h,false);desktop.hitAt=-Infinity;
        updateLOD();
        // A native host may keep the window hidden until it receives loaded.
        // Bootstrap once at real size without waiting for a visible RAF.
        if(DESKTOP&&!rendered)draw(0);
      }
    }
    syncClock();
  }
  const size=new ResizeObserver(resize);
  const observer=new IntersectionObserver(entries=>{
    onScreen=entries[entries.length-1].isIntersecting;syncClock();
  });
  function paint(){
    raf=null;
    if(!canPaint())return;
    const now=clock(),dt=clamp(now-last,0,.075);last=now;
    draw(dt);
    schedule();
  }
  function draw(dt){
    if(options.autoClock&&dt>0&&queue+dt<STEP){queue+=dt;return;}
    if(DESKTOP)frameDesktop(dt+queue);
    camera.updateMatrixWorld();
    frustum.setFromProjectionMatrix(vp.multiplyMatrices(camera.projectionMatrix,camera.matrixWorldInverse));
    sphere.center.copy(root.position).y+=1;
    if(options.autoClock&&(frustum.intersectsSphere(sphere)||air||sequence||pointer)){
      queue+=dt;while(queue>=STEP){tick();queue-=STEP;}
    }else queue=0;
    renderer.render(scene,camera);
    if(!DESKTOP)return;
    if(!rendered){
      if(renderer.getContext().isContextLost())return;
      const bounds=new T.Box3().setFromObject(lods[0]);
      rendered=true;
      nativePost('loaded',{key:'pet3d-teddy',clips:[...clips.keys()],
        box:[bounds.min.toArray(),bounds.max.toArray()],
        size:[canvas.clientWidth,canvas.clientHeight,canvas.width],meshCount:3,skinned:true});
    }
    reportHit();
  }
  function pageHide(event){
    if(!event.persisted){dispose();return;}
    suspended=true;syncClock();
  }
  function pageShow(){suspended=false;syncClock();}
  function dispose(){
    if(disposed)return;
    disposed=true;syncClock();observer.disconnect();size.disconnect();listeners.abort();
    clearPointer();pendingHover=null;version++;callback=null;
    document.removeEventListener('visibilitychange',syncClock);
    removeEventListener('pagehide',pageHide);
    removeEventListener('pageshow',pageShow);
    mixer.stopAllAction();
    for(const a of cached.values())mixer.uncacheClip(a.getClip());
    mixer.uncacheRoot(rig);cached.clear();
    overlays.clear();fades.clear();
    const geometries=new Set(),materials=new Set(),textures=new Set([radial]),skeletons=new Set();
    scene.traverse(node=>{
      if(node.geometry)geometries.add(node.geometry);
      if(node.skeleton)skeletons.add(node.skeleton);
      if(node.material)for(const m of Array.isArray(node.material)?node.material:[node.material])materials.add(m);
    });
    for(const material of materials){
      for(const value of Object.values(material))if(value?.isTexture)textures.add(value);
      material.dispose();
    }
    geometries.forEach(g=>g.dispose());skeletons.forEach(s=>s.dispose());
    textures.forEach(texture=>{texture.dispose();texture.image?.close?.();});
    renderer.dispose();
    if(!DESKTOP)for(const button of document.querySelectorAll('button[data-clip],#find,#puff,#reset'))button.onclick=null;
  }
  addEventListener('pagehide',pageHide);
  addEventListener('pageshow',pageShow);
  document.addEventListener('visibilitychange',syncClock);
  // Drives the same fixed-step simulation as the interactive preview.
  window.teddy={options,choose,reset,findPuff,
    async advance(frames=1){for(let i=0;i<frames;i++){tick();await Promise.resolve();}},
    screenPoint(name='Head'){
      camera.updateMatrixWorld();
      const p=world(rig.getObjectByName(name)).project(camera), rect=canvas.getBoundingClientRect();
      return [rect.left+(p.x+1)*rect.width/2,rect.top+(1-p.y)*rect.height/2];
    },
    inspect(){return {state,cache:cached.size,fading:fades.size,layers:overlays.size,count:clips.size,
      clipTime:current.time,baseWeight:[current,...fades.keys()].reduce((sum,a)=>sum+a.getEffectiveWeight(),0),
      phase:sequence?.phase||null,position:root.position.toArray(),yaw:yaw.rotation.y,puff,
      puffPosition:items.Puff.position.toArray(),support,air,
      propPositions:Object.fromEntries(Object.entries(items).filter(([,obj])=>obj.visible).map(([name,obj])=>[name,obj.position.toArray()])),
      tableScale:items.Table.scale.x,jaw:jawBone?.quaternion.toArray(),head:headBone.quaternion.toArray(),
      lod,stretch,axis:stretchDirection.toArray(),puffScale:items.Puff.scale.x,shadow:shadow.scale.x,
      hips:world(hips).toArray(),scaleY:elastic.matrix.elements[5],fadeDuration,disposed,
      mixerStats:[mixer.stats.actions.total,mixer.stats.bindings.total],
      layersPlaying:[...overlays.keys()],
      smokeSprites:particles.filter(p=>p.sprite.visible).length,
      props:Object.fromEntries(Object.entries(items).map(([name,obj])=>[name,obj.visible]))};}};
  if(DESKTOP){
    const aliases={Happy_Jump:'Happy',Wave:'Happy',Love:'PetReact',Click_React:'PokeReact',
      Wink:'Blink',Nod:'PetReact',Look_Around:'LookAround',Fall_Land:'Landing',Yawn:'Stretch'};
    const fur=new Map();
    rig.traverse(node=>{
      const materials=Array.isArray(node.material)?node.material:[node.material];
      for(const mat of materials)if(mat?.name==='Honey plush'&&!fur.has(mat))fur.set(mat,mat.color.clone());
    });
    function nativeGesture(name){
      if(name==='FindPuff')return findPuff();
      if(name==='Rotate'){
        if(!sequence&&!isLocked()&&!desktop.held&&!pointer&&!air){rotationSpeed=4;rotateAt=time;return true;}
        return false;
      }
      return choose(aliases[name]||name,{randomTrigger:false});
    }
    window.petAPI={
      ready:()=>rendered&&!disposed,
      play:nativeGesture,
      playLoop(name,on){
        if(name==='Sit')name='IdleSit';
        if(!on){
          const goal=finding()||state==='SleepEnter'?'Sleep':sequence?.goal||state;
          if(name!==goal&&!(name==='Idle'&&goal.startsWith('Idle_')))return false;
        }
        return choose(on?name:'Idle',{randomTrigger:false});
      },
      setDragged(value){
        const dragged=!!value;
        if(desktop.dragged===dragged||isLocked())return;
        desktop.dragged=dragged;lastInput=time;
        if(dragged){
          sequence=null;air=false;rotationSpeed=0;
          support=0;
          hidePuff();
          pointer={mode:'drag',moved:true};
          velocity.set(0,0,0);stretchDirection.set(0,1,0);
          rotateAt=movedAt=impact=-Infinity;
          play('DragHold');
        }else{
          pointer=null;velocity.set(0,0,0);stretchFrom=stretch;released=time;
          air=true;
          play('Falling');
        }
      },
      dragVelocity(x,y){
        if(!desktop.dragged||!Number.isFinite(x)||!Number.isFinite(y))return;
        const right=5.26/Math.hypot(1.42,5.26);
        velocity.set(x*right,y,-x*right*1.42/5.26).clampLength(0,6);
        if(velocity.lengthSq()>.035)stretchDirection.copy(velocity).normalize();
        movedAt=time;
      },
      setHeld(value){
        desktop.held=!!value;
        if(desktop.held){rotationSpeed=0;rotateAt=-Infinity;}
      },
      conversation(value){desktop.speaking=value==='speaking';if(value!=='idle')lastInput=time;},
      setMusic(value){desktop.music=!!value;},
      mood(value){
        if(value===desktop.mood)return;
        desktop.mood=value;
        if(isLocked()||desktop.dragged)return;
        if(value==='sleeping'){
          if(sequence&&!finding())choose('Sleep',{randomTrigger:false});
          else if(state!=='Walk'&&state!=='Run')findPuff();
        }else if(finding()||sequence?.goal==='Sleep'||state==='Sleep'||state==='SleepEnter'){
          choose('Idle',{randomTrigger:false});
        }
      },
      gaze(x,y){desktop.x=clamp(Number(x)||0,-1,1);desktop.y=clamp(Number(y)||0,-1,1);},
      mouth(value,speaking){desktop.talk=speaking?clamp(Number(value)||0,0,1):0;},
      tint(hex){
        const color=/^#[0-9a-f]{6}$/i.test(hex)?new T.Color(hex):null;
        for(const [mat,original] of fur){mat.color.copy(original);if(color)mat.color.lerp(color,.88);}
      },
      surprise(){nativeGesture('Happy');},
      setPaused(value){
        if(desktop.paused===!!value)return;
        desktop.paused=!!value;desktop.hitAt=-Infinity;
        syncClock();
      },
      captureData(){renderer.render(scene,camera);return canvas.toDataURL('image/png');},
    };
  }
  reset();resize();
  size.observe(stage);observer.observe(stage);
}
run().catch(error=>{
  $('state').textContent='Ошибка 3D-сцены';
  $('alert').textContent=error.message+' · Проверь локальный HTTP-сервер и файлы GLB.';
  if(DESKTOP)window.webkit?.messageHandlers?.petLog?.postMessage({type:'error',detail:String(error)});
  console.error(error);
});
