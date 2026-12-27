// Run this expression in DevTools on the locally served browser preview.
(async () => {
  async function ready(win){
    for(let n=0;n<150;n++){
      const error=win.document.getElementById('alert')?.textContent;
      if(error)throw Error(error);
      if(win.teddy)return win.teddy;
      await new Promise(resolve=>setTimeout(resolve,120));
    }
    throw Error('Teddy did not load');
  }
  const near=(a,b)=>Math.abs(a-b)<1e-6;
  const same=(a,b)=>a.every((x,i)=>near(x,b[i]));
  const idle=s=>s.state.startsWith('Idle_');
  const clean=s=>!s.props.Cigarette&&!s.props.Lighter&&!s.props.Table&&!s.props.Bong;
  const floor=s=>near(s.position[1],0)&&!s.support&&!s.air&&!s.phase;
  const seated=s=>s.props.Puff&&s.puff==='ready'&&near(s.support,.39)&&near(s.position[1],s.support)
    &&[0,2].every(i=>near(s.position[i],s.puffPosition[i]));
  const check=(t,pass,text)=>{if(!pass)throw Error(text+' '+JSON.stringify(t.inspect()));};
  const t=await ready(window), status=()=>t.inspect();
  const ok=(pass,text)=>check(t,pass,text);
  const choose=name=>t.choose(name,{randomTrigger:false});
  const until=async(test,text,limit=180)=>{
    for(let i=0;i<limit&&!test(status());i++)await t.advance();
    ok(test(status()),text);
  };
  const saved={...t.options};
  t.options.autoClock=false;t.options.autoTriggers=false;
  try {
    t.reset();
    ok(status().count===31,'31 clips');
    const before=status();
    for(let i=0;i<60;i++){
      ok(choose(i%2?'Walk':'Run'),'accept loop');
      await t.advance(2);
      ok(near(status().baseWeight,1),'no rest-pose leakage on reversal');
      if(i===2)ok(near(status().clipTime,6/60),'resume the outgoing Run phase');
    }
    choose('Run');choose('Walk');choose('Happy');choose('Walk');
    await t.advance();
    ok(near(status().baseWeight,1),'several switches within one frame');
    await t.advance(20);
    ok(status().fading===0&&status().cache<=before.cache+3,'action reuse');
    ok(same(status().position,before.position),'stationary loop root');

    const counters=status().mixerStats;
    for(let i=0;i<64;i++){choose(i%2?'Walk':'Run');await t.advance(16);}
    ok(same(status().mixerStats,counters),'mixer action and binding counts remain stable over 64 completed fades');
    t.reset();choose('Run');await t.advance(17);choose('Sleep');
    let hip=status().hips;
    for(let i=0;i<154;i++){
      await t.advance();
      const p=status().hips;
      ok(Math.abs(p[1]-hip[1])<.046,'continuous Run to Sleep height');
      hip=p;
    }
    ok(status().state==='Sleep'&&seated(status()),'seated sleep after a sprint');
    t.reset();choose('LookAround');await t.advance(31);
    choose('Run');await t.advance();choose('LookAround');await t.advance();
    ok(near(status().clipTime,33/60),'avoid rewinding a visible one-shot');
    await t.advance(145);
    ok(idle(status())&&!status().fading,'one-shot completes once');
    t.reset();choose('Sneeze');await t.advance(11);
    const snout=t.screenPoint('PropAnchor_Mouth');
    choose('Sneeze');await t.advance();
    ok(Math.abs(t.screenPoint('PropAnchor_Mouth')[1]-snout[1])<2,'do not restart an active layer');

    t.reset();choose('ScratchNose');await t.advance(7);choose('Run');
    ok(status().layers&&status().fading,'active overlay and crossfade');
    t.reset();
    ok(!status().layers&&!status().fading&&near(status().baseWeight,1),'reset clears the entire mix');

    const origin=status().position;
    ok(t.findPuff()&&!t.findPuff(),'one search at a time');
    await t.advance(11);
    ok(same(status().position,origin)&&status().yaw===0,'no motion before sight');
    const target=status().puffPosition;
    await t.advance(3);
    ok(near(status().puffScale,1.2),'puff reaches 120 percent at frame 14');
    await t.advance(10);
    ok(near(status().puffScale,1),'settles within 24 frames');
    await t.advance(99);
    ok(status().phase==='scan'&&same(origin,status().position)&&status().yaw===0,'complete both listening poses');
    for(const phase of ['turn','walk','seat']){
      await until(s=>s.phase===phase,'find phase '+phase);
      document.getElementById('puff').click();
      ok(status().props.Puff&&status().puff!=='out'&&same(status().puffPosition,target),'reserve cushion during '+phase);
    }
    await t.advance(150);
    ok(status().state==='Sleep'&&seated(status()),'find and sleep');
    const asleep=status();
    ok(!t.findPuff()&&!choose('LookAround')&&!choose('Blink'),'sleep isolation');
    t.options.autoTriggers=true;await t.advance(1040);t.options.autoTriggers=false;
    ok(status().state==='Sleep'&&seated(status())&&!status().layers&&clean(status())
      &&same(status().position,asleep.position)&&status().yaw===asleep.yaw,'stable sleeping loops');
    choose('Walk');await t.advance(30);
    ok(status().state==='WakeUp'&&seated(status()),'wake before standing');
    choose('Run');await t.advance(72);
    ok(status().state==='StandFromSit','do not skip wake or restart it');
    choose('Walk');await t.advance(90);
    ok(status().state==='Walk'&&floor(status())&&status().puff==='hidden','latest request after standing');

    for(const phase of ['scan','turn','walk']){
      t.reset();t.findPuff();await until(s=>s.phase===phase,'interrupt '+phase);
      const at=status().position;
      choose('Walk');await t.advance(210);
      ok(status().state==='Walk'&&floor(status())&&same(status().position,at)
        &&status().puff==='hidden','cancel search in '+phase);
    }
    t.reset();document.getElementById('puff').click();await t.advance(30);
    const placed=status().puffPosition;
    t.findPuff();await t.advance(8);choose('Run');await t.advance(25);
    ok(status().puff==='ready'&&same(status().puffPosition,placed),'preserve manually placed cushion');
    choose('Sleep');await t.advance(3);choose('Walk');await t.advance(33);
    ok(status().state==='Walk'&&floor(status())&&!status().props.Puff,'abort before lift starts');

    t.reset();choose('Sleep');await t.advance(17);
    choose('Walk');choose('IdleSit');await t.advance(65);
    ok(status().state==='IdleSit'&&seated(status()),'retarget during seat');
    ok(t.findPuff()&&status().state==='SleepEnter','already on cushion');
    await t.advance(22);choose('Sleep');await t.advance(45);
    ok(status().state==='Sleep'&&seated(status()),'repeated sleep does not restart entry');
    choose('IdleSit');await t.advance(100);
    ok(status().state==='IdleSit'&&seated(status()),'wake to sitting');
    choose('StandFromSit');await t.advance(90);
    ok(idle(status())&&floor(status())&&!status().props.Puff,'stand to idle');
    choose('WakeUp');await t.advance(165);
    ok(status().state==='IdleSit'&&seated(status()),'standalone wake has support');
    t.reset();choose('Sit');await t.advance(145);
    ok(idle(status())&&floor(status())&&!status().props.Puff,'Sit remains a standalone preview');

    const random=Math.random;
    try{
      t.reset();Math.random=()=>.149;
      ok(t.choose('Walk')&&status().state==='SmokeCigarette','15 percent idle trigger');
      await t.advance(365);
      ok(status().state==='Walk','requested action after random cigarette');
      t.reset();Math.random=()=>.15;
      ok(t.choose('Run')&&status().state==='Run','15 percent threshold excludes 0.15');
    }finally{Math.random=random;}
    t.reset();choose('SmokeCigarette');await t.advance(119);
    ok(status().props.Cigarette&&status().props.Lighter&&!status().props.Table,'cigarette cues');
    ok(!choose('Walk')&&!t.findPuff(),'priority lock');
    await t.advance(100);
    ok(status().smokeSprites>=12,'cigarette trail and exhale');
    await t.advance(160);
    ok(idle(status())&&clean(status()),'cigarette cleanup');
    choose('SmokeBong');await t.advance(95);
    function onTable(){
      const {propPositions:p,tableScale}=status();
      for(const key of ['Bong','Lighter']){
        ok(p[key]&&p.Table&&near(p[key][1]-p.Table[1],.52*tableScale),key+' rests on scaled table');
      }
    }
    onTable();await t.advance(25);onTable();await t.advance(60);
    ok(status().state==='SmokeBong'&&seated(status())&&status().props.Table&&status().props.Bong,'bong cues');
    await t.advance(105);
    ok(status().smokeSprites>=24&&!status().props.Cigarette,'bong bowl and dense exhale');
    await t.advance(305);
    ok(status().state==='IdleSit'&&seated(status())&&clean(status())&&status().fadeDuration===18,'bong cleanup and 18-frame fade');
    t.options.autoTriggers=true;await t.advance(925);
    ok(status().state==='SmokeBong','boredom trigger');
    t.options.autoTriggers=false;
    t.reset();
    ok(clean(status())&&!status().smokeSprites&&!status().props.Puff,'reset clears props and effects');

    const canvas=document.querySelector('#stage canvas'), h=canvas.clientHeight;
    const capture=Object.getOwnPropertyDescriptor(canvas,'setPointerCapture');
    const focused=document.activeElement;
    canvas.setPointerCapture=()=>{}; // Synthetic pointers lack a native capture ID.
    const ptr=(type,x,y,shiftKey=false)=>canvas.dispatchEvent(new PointerEvent(type,{
      bubbles:true,pointerId:77,button:0,buttons:type==='pointerup'?0:1,clientX:x,clientY:y,shiftKey
    }));
    const drag=(dx,dy,shift=false)=>{
      const [x,y]=t.screenPoint('Head');
      ptr('pointerdown',x,y,shift);ptr('pointermove',x+dx,y+dy,shift);
      return (event='pointerup')=>ptr(event,x+dx,y+dy,shift);
    };
    try {
      await t.advance(20);
      let release=drag(.025*h,-.24*h);
      ok(status().state==='DragHold'&&status().position[1]>.22,'raycast drag lifts bear');
      await t.advance(7);
      ok(status().stretch>0&&status().stretch<=1&&status().shadow<1,'bounded directional stretch and shadow');
      release();
      ok(status().state==='Falling'&&status().air,'release enters falling');
      await t.advance(4);
      const [x,y]=t.screenPoint('Head');
      ptr('pointerdown',x,y);ptr('pointerup',x,y);
      ok(status().air,'tap during fall keeps gravity');
      await until(s=>s.state==='Landing','floor impact');
      ok(near(status().scaleY,.8)&&status().smokeSprites===13,'13 dust particles and initial squash');
      await t.advance(8);ok(near(status().scaleY,1.1),'impact overshoot');
      await t.advance(10);ok(near(status().scaleY,.95),'impact undershoot');
      await t.advance(12);ok(near(status().scaleY,1)&&near(status().stretch,0),'impact settles after 30 frames');
      await t.advance(40);
      ok(idle(status())&&floor(status()),'landing and recovery');

      t.reset();await t.advance(20);
      release=drag(.025*h,-.24*h);await t.advance(7);release();
      await t.advance(3);
      const [fx,fy]=t.screenPoint('Head');
      ptr('pointerdown',fx,fy);await t.advance(14);
      const at=status().position[1];
      ptr('pointermove',fx+10,fy-2);
      ok(status().state==='DragHold'&&!status().air&&Math.abs(status().position[1]-at)<.06,'re-grab at live height');
      ptr('lostpointercapture',fx+10,fy-2);await t.advance(115);
      ok(idle(status())&&floor(status()),'recover after lost capture');

      t.reset();choose('SmokeBong');await t.advance(18);
      const [bx,by]=t.screenPoint('Head');
      ptr('pointerdown',bx,by,true);ptr('pointermove',bx+35,by,true);
      await t.advance(100);
      const locked=status();
      ptr('pointermove',bx+165,by,true);ptr('pointerup',bx+165,by,true);
      await t.advance(8);
      ok(locked.state==='SmokeBong'&&near(status().yaw,locked.yaw)
        &&same(status().propPositions.Table,locked.propPositions.Table),'old rotation cannot detach table');

      t.reset();await t.advance(20);
      release=drag(37,2,true);
      const yaw=status().yaw;
      ok(Math.abs(yaw)>.2,'yaw drag');
      release();await t.advance(20);
      ok(Math.abs(status().yaw-yaw)>.02,'inertia');
      await t.advance(30);
      const stopped=status().yaw;
      await t.advance(20);ok(status().yaw===stopped,'inertia stops');

      t.reset();choose('Sleep');await t.advance(15);
      const height=status().position[1];
      drag(32,0,true)();await t.advance(8);
      ok(status().phase==='seat'&&status().position[1]>height,'yaw does not cancel the lift');
      await t.advance(120);
      ok(status().state==='Sleep'&&seated(status()),'sleep after yaw');
      const cushion=status().puffPosition;
      release=drag(.035*h,-.19*h);
      await t.advance(8);release('pointercancel');
      await until(s=>s.state==='Landing','drop onto cushion');
      ok(near(status().support,.525)&&!near(status().position[0],cushion[0]),'off-centre contact');
      for(let f=0;f<112;f++){
        const prev=status().position;
        await t.advance();
        ok(same(status().puffPosition,cushion)&&Math.abs(prev[0]-status().position[0])<.04,'smooth fixed-cushion landing');
      }
      ok(status().state==='IdleSit'&&seated(status()),'return to sitting after drop');
      choose('Walk');await t.advance(90);
      ok(status().state==='Walk'&&floor(status())&&!status().props.Puff,'return to floor after drop');
    } finally {
      if(capture)Object.defineProperty(canvas,'setPointerCapture',capture);
      else delete canvas.setPointerCapture;
      focused?.focus({preventScroll:true});
    }
    await verifyBridge();
    return 'Teddy OK · 31 clips · 64 completed fades · 720 native drag frames · WebGL / LOD / sleep / props / yaw / RAF / disposal';
  } finally { t.reset();Object.assign(t.options,saved); }

  // Load the same module and GLBs in a separate realm. No changes to the
  // preview's webkit object, clock, visibility, WebGL or observer prototypes.
  async function verifyBridge(){
    const frame=document.createElement('iframe');
    frame.style.cssText='position:fixed;left:-500px;top:0;width:256px;height:256px;border:0';
    const loaded=new Promise(resolve=>frame.onload=resolve);
    frame.srcdoc='<!doctype html><script type="importmap">{"imports":{"three":"./vendor/three.module.js"}}</script>'
      +'<style>body{margin:0}canvas{width:100%;height:100%}</style>'
      +'<body data-native><div id="stage" style="width:256px;height:256px"></div><output id="state"></output><p id="alert"></p>';
    document.body.append(frame);
    try {
      await loaded;
      const w=frame.contentWindow,doc=w.document;
      const pending=new Map(),posts=[];
      let hidden=true,serial=0,now=0,intersection,resize;
      Object.defineProperty(doc,'hidden',{get:()=>hidden});
      Object.defineProperty(w.performance,'now',{value:()=>now});
      w.requestAnimationFrame=fn=>{pending.set(++serial,fn);return serial;};
      w.cancelAnimationFrame=id=>pending.delete(id);
      w.IntersectionObserver=class {constructor(cb){intersection=visible=>cb([{isIntersecting:visible}]);}observe(){}disconnect(){}};
      w.ResizeObserver=class {constructor(cb){resize=cb;}observe(){}disconnect(){}};
      const postMessage=message=>{
        if(message.type==='loaded'){
          const canvas=doc.querySelector('canvas'),gl=canvas.getContext('webgl2');
          const pixel=new Uint8Array(4);
          gl.readPixels(canvas.width/2,canvas.height/2,1,1,gl.RGBA,gl.UNSIGNED_BYTE,pixel);
          message.first={alpha:pixel[3],state:w.teddy.inspect().state,ready:w.petAPI.ready(),width:canvas.width};
        }
        posts.push(message);
      };
      Object.defineProperty(w,'webkit',{value:{messageHandlers:{petLog:{postMessage}}}});
      const script=doc.createElement('script');
      if(window.TeddyBundle)w.TeddyBundle=window.TeddyBundle;
      script.type='module';script.src=w.TeddyBundle?.['demo.js']||new URL('./demo.js',location.href).href;
      doc.body.append(script);
      const pet=await ready(w),api=w.petAPI,s=()=>pet.inspect();
      const test=(pass,text)=>check(pet,pass,'bridge: '+text);
      const first=posts[0];
      test(first?.type==='loaded'&&first.first.ready&&first.first.alpha>0&&idle(first.first),'drawn model at loaded');
      test(first.detail.key==='pet3d-teddy'&&first.detail.clips.length===31&&first.detail.skinned
        &&first.detail.meshCount===3&&first.detail.box.length===2
        &&same(first.detail.size,[256,256,first.first.width]),'loaded payload');
      test(posts.some(p=>p.type==='hitRegion'&&p.detail.bands[0].every(n=>n>=0&&n<=1)),'hit region');
      const visibility=value=>{
        hidden=value;
        doc.dispatchEvent(new w.Event('visibilitychange'));
      };
      const lifecycle=(name,persisted)=>w.dispatchEvent(new w.PageTransitionEvent(name,{persisted}));
      const frameStep=()=>{
        test(pending.size===1,'exactly one pending RAF');
        const [[id,fn]]=pending;
        pending.delete(id);now+=17;fn(now);
        test(pending.size===1,'exactly one successor');
      };
      test(!pending.size,'hidden startup renders once without a RAF');
      visibility(false);frameStep();
      api.setPaused(true);
      const requests=serial,pausedAt=s().clipTime;
      for(let i=0;i<8;i++){api.setPaused(true);visibility(true);visibility(false);intersection(true);resize();}
      test(!pending.size&&serial===requests,'no requests while paused');
      now+=30000;
      visibility(true);api.setPaused(false);
      test(!pending.size,'native resume respects hidden document');
      visibility(false);api.setPaused(false);frameStep();
      test(near(s().clipTime-pausedAt,1/60),'no catch-up after pause');
      intersection(false);visibility(true);visibility(false);
      test(!pending.size,'offscreen blocks resume');
      intersection(true);intersection(true);frameStep();
      lifecycle('pagehide',true);api.setPaused(true);api.setPaused(false);
      test(!pending.size,'page cache suspended');
      lifecycle('pageshow',true);frameStep();
      const stage=doc.getElementById('stage');
      stage.style.height='0px';resize();
      test(!pending.size,'zero-sized window stops');
      stage.style.height='256px';resize();frameStep();
      test(posts.filter(p=>p.type==='loaded').length===1,'only one loaded');
      api.setPaused(true);
      pet.options.autoClock=false;pet.options.autoTriggers=false;
      api.mouth(.7,true);api.gaze(.7,.3);await pet.advance(55);
      const jaw=s().jaw;
      await pet.advance(15);
      test(s().jaw.every((n,i)=>Math.abs(n-jaw[i])<.001),'constant mouth input has bounded rotation');
      test(s().lod===1,'native screen-space LOD1');
      stage.style.height='72px';resize();test(s().lod===2,'miniature uses LOD2');
      stage.style.height='512px';resize();test(s().lod===0,'large view uses LOD0');
      stage.style.height='256px';resize();
      api.mouth(0,false);api.gaze(0,0);
      pet.reset();test(api.play('Rotate'),'manual native turn');await pet.advance(10);
      const frozen=s().yaw;
      test(Math.abs(frozen)>.2,'manual turn has an effect');
      api.setHeld(true);api.setDragged(true);
      test(!api.play('Rotate'),'ignore manual turn while held');
      api.gaze(1,-1);api.mouth(.7,true);
      for(let i=0;i<720;i++){
        api.dragVelocity(i%120<60?6:-6,0);
        await pet.advance();
        const q=s().head;
        test(s().yaw===frozen&&Math.abs(q[3])>.99,'no spinning head or native yaw, frame '+i);
      }
      test(s().stretch>.99&&Math.abs(s().axis[1])<1e-6,'stretch follows horizontal drag');
      api.dragVelocity(0,6);await pet.advance();
      test(s().axis[1]>.99&&s().scaleY<=1.15001,'vertical stretch capped at 15 percent');
      api.setDragged(false);api.setHeld(false);
      await pet.advance(12);
      test(near(s().stretch,0)&&s().yaw===frozen,'12-frame release without yaw');
      api.gaze(0,0);api.mouth(0,false);
      await pet.advance(110);test(idle(s())&&s().yaw===frozen,'stale inertia never resumes');
      for(const [name,frames] of [['Sleep',18],['Sleep',82],['Sit',24]]){
        pet.reset();test(api.playLoop(name,true),'start '+name);
        await pet.advance(frames);
        test(api.playLoop(name,false),'stop during '+s().state);
        await pet.advance(185);
        test(idle(s())&&floor(s())&&!s().props.Puff,'return after stopping '+name);
      }
      pet.reset();api.mood('sleeping');await pet.advance(170);
      test(s().phase==='walk','sleep mood starts search');
      api.mood('cheerful');await pet.advance(275);
      test(idle(s())&&floor(s())&&!s().props.Puff,'cancel sleep mood during approach');
      pet.reset();api.mood('sleeping');await pet.advance(360);
      api.mood('cheerful');await pet.advance(24);api.mood('sleeping');await pet.advance(185);
      test(s().state==='Sleep'&&seated(s()),'sleep requested again while waking');
      api.mood('cheerful');
      pet.reset();api.play('SmokeCigarette');await pet.advance(55);
      api.setDragged(true);await pet.advance(325);api.setDragged(false);
      test(idle(s())&&floor(s())&&clean(s()),'ignored drag cannot trigger a late drop');
      api.playLoop('Sleep',true);await pet.advance(150);
      api.setDragged(true);await pet.advance(30);api.setDragged(false);await pet.advance(2);
      test(s().air,'native release');
      api.setDragged(true);await pet.advance(45);
      test(s().state==='DragHold'&&!s().air,'recapture cancels fall');
      api.setDragged(false);await pet.advance(130);
      test(idle(s())&&floor(s())&&!s().props.Puff,'native drop to idle');
      api.setPaused(false);frameStep();
      lifecycle('pagehide',false);lifecycle('pageshow',true);
      api.setPaused(true);api.setPaused(false);
      test(!pending.size&&s().cache===0&&s().disposed&&s().mixerStats[0]===0,'disposed scene releases actions and cannot restart');
    } finally { frame.remove(); }
  }
})()
