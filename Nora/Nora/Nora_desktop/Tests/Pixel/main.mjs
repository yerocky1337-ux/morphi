import {readFileSync} from 'node:fs';
import {strict as assert} from 'node:assert';
import {AnimationMixer,Box3, Vector3} from '../../Resources/Pet3D/vendor/three.module.js';
import {GLTFLoader} from '../../Resources/Pet3D/vendor/GLTFLoader.js';
globalThis.ProgressEvent ??= class extends Event {constructor(type,data){super(type);Object.assign(this,data);}};
const bytes=readFileSync(new URL('../../Resources/Pet3D/models/Pixel.glb',import.meta.url));
const {scene,animations}=await new GLTFLoader().parseAsync(bytes.buffer.slice(bytes.byteOffset,bytes.byteOffset+bytes.byteLength),'');
const expected={Idle:180,Wave:120,Walk:72,Run:42,Happy_Jump:72,Blink:24,Blink_Twice:54,Wink:60,Squint:84,Sleep:240,Sit:180,
 Look_Around:144,Nod:66,Click_React:54,Fall_Land:48,Love:108,Yawn:126,Stretch:96,Dance:120};
const dims=new Box3().setFromObject(scene,true).getSize(new Vector3()).toArray().map(x=>Math.round(x*1000));
assert.deepEqual(dims,[90,55,25]);
assert.deepEqual(animations.map(c=>c.name).sort(),Object.keys(expected).sort());
const mixer=new AnimationMixer(scene);
let count=0,min=Infinity;
for(const c of animations) {
  assert.equal(c.tracks.length,42);
  assert(Math.abs(c.duration*60-expected[c.name])<.001);
  for(const t of c.tracks) {
    const n=t.getValueSize();
    assert(t.values.every(Number.isFinite));
    for(let i=0;i<n;i++) assert(Math.abs(t.values[i]-t.values[t.values.length-n+i])<.0001,c.name+' '+t.name);
  }
  const action=mixer.clipAction(c).reset().play();
  for(let i=0;i<expected[c.name];i++) {
    mixer.update(1/60);
    scene.updateMatrixWorld(true);
    const y=new Box3().setFromObject(scene,true).min.y;
    assert(y>=-.00001,c.name+' frame '+i+' '+y);
    if(c.name!=='Happy_Jump')assert(y<.00001,c.name+' lifted '+i+' '+y);
    min=Math.min(min,y);
    count++;
  }
  action.stop();
}
let prev;
for(let i=0;i<76;i++){
  const action=mixer.clipAction(animations[i%animations.length]).reset().play();
  if(prev) prev.crossFadeTo(action,.25,false);
  for(let j=0;j<16;j++) {
    mixer.update(1/60);
    scene.updateMatrixWorld(true);
    const y=new Box3().setFromObject(scene,true).min.y;
    assert(y>=-.00001,'fade '+i+' '+y);
  }
  prev=action;
}
assert.equal(mixer.stats.actions.total,19);
mixer.stopAllAction();
mixer.uncacheRoot(scene);
assert.equal(mixer.stats.actions.total,0);
console.log('PASS: Pixel 90×55×25 mm, 19 clips, '+count+' frames, min Y '+min+', 75 fades and disposal');
