import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {fileURLToPath, pathToFileURL} from 'node:url';
import {readFileSync as read} from 'node:fs';
import {AnimationMixer,Box3,Vector3} from '../Resources/Pet3D/vendor/three.module.js';
import {GLTFLoader} from '../Resources/Pet3D/vendor/GLTFLoader.js';
import {bindPetEyes,bindPetLids} from '../Resources/Pet3D/pet-gaze.js';

export async function verify(name,extras) {
  const root=new URL('../',import.meta.url);
  const staged=process.argv[2];
  const base=staged || 'Resources/Pet3D/models';
  const file=ext=>read(new URL(base+'/'+name+'.'+ext,root));
  const png=file('png');
  assert.equal(png.readUInt32BE(),0x89504e47);
  assert.equal(png[25],6);
  // The studio portrait is separate from the smaller textures embedded in the GLB.
  const width=png.readUInt32BE(16),height=png.readUInt32BE(20);
  assert(width>=1536 && height===width, name+' portrait: expected square >=1536, got '+width+'x'+height);
  globalThis.self=globalThis;
  globalThis.ProgressEvent ??= class extends Event {};
  let images=0;
  globalThis.createImageBitmap=async blob=>{
    const data=Buffer.from(await blob.arrayBuffer());
    assert.equal(data.readUInt32BE(),0x89504e47);
    const width=data.readUInt32BE(16),height=data.readUInt32BE(20);
    assert(width>=512 && width<=1024 && width===height);
    images++;
    return {width,height};
  };
  const bytes=file('glb');
  assert(bytes.length<4194304);
  const {scene,scenes,cameras,animations}=await new GLTFLoader().parseAsync(
    bytes.buffer.slice(bytes.byteOffset,bytes.byteOffset+bytes.byteLength),'');
  assert(images && scenes.length===1 && !cameras.length);
  const materials=new Set(),morphs=new Set();
  let triangles=0,bones=0;
  scene.traverse(n=>{
    assert(!n.isLight);
    if(n.isBone) bones++;
    if(!n.isMesh)return;
    triangles+=n.geometry.index.count/3;
    materials.add(n.material.name);
    const wash=n.geometry.getAttribute('color');
    assert(wash && wash.count===n.geometry.attributes.position.count,'Missing vertex tint');
    if(n.material.name==='BodyCoat'){
      assert(n.material.color.getHex()!==0xffffff,'Missing base coat pigment');
      assert(n.material.normalMap && n.material.map, 'Missing relief or pigment map');
      assert(n.material.vertexColors,'Vertex tint disabled');
    }
    for(const k of ["Blink","Open"])if(k in (n.morphTargetDictionary||{}))assert.equal(n.morphTargetInfluences[n.morphTargetDictionary[k]],0);
    for(const k of Object.keys(n.morphTargetDictionary||{}))morphs.add(k);
  });
  assert(triangles<=25000 && bones>=16,JSON.stringify({triangles,bones}));
  assert(materials.has('BodyCoat') && materials.has('Iris'));
  for(const key of ['Open','Smile','Blink'])assert(morphs.has(key));
  assert.equal(bindPetEyes(scene).length,2);
  const spans=['Eye_L','Eye_R'].map(key =>
    new Box3().setFromObject(scene.getObjectByName(key),true).getSize(new Vector3()));
  assert(spans[0].length()>0 && spans[0].distanceTo(spans[1])<.001,'Asymmetric eyes');
  assert(bindPetLids(scene).every(group=>group.length));
  const {fps,durationFrames}=JSON.parse(read(new URL((staged||'Tools/'+name)+'/clips.json',root)));
  assert.equal(fps,60);
  for(const id of ['Idle','Walk','Run','Sit','Sleep','Happy_Jump','Love','Look_Around','Click_React','Wink','Blink','Nod',...extras]){
    const clip=animations.find(c=>c.name===id);
    assert(clip && Math.abs(clip.duration-durationFrames[id]/60)<.001,id);
    assert(clip.tracks.some(t=>t.values.some((v,i)=>Math.abs(v-t.values[i%t.getValueSize()])>.0001)),id);
    for(const t of clip.tracks){
      const size=t.getValueSize();
      assert(t.values.every(Number.isFinite));
      if(['Idle','Sleep','Walk','Run'].includes(id)){
        for(let i=0;i<size;i++)assert(Math.abs(t.values[i]-t.values[t.values.length-size+i])<.0001,id+t.name);
      }
    }
    const mixer=new AnimationMixer(scene);
    mixer.clipAction(clip).play();
    for(const f of [0,.25,.5,.75]){
      mixer.setTime(clip.duration*f);
      scene.updateMatrixWorld(true);
      const box=new Box3().setFromObject(scene,true),size=box.getSize(new Vector3());
      assert(size.y>1 && size.y<4 && size.x<4 && size.z<4 && box.min.y>-.6,id+JSON.stringify(box));
    }
    mixer.stopAllAction();
  }
  if(!staged){
    const js=read(new URL('Resources/Pet3D/pet.js',root),'utf8');
    assert(js.includes("'pet3d-"+name.toLowerCase()+"': 'models/"+name+".glb'"));
    assert(/furMaterialNames = .*'BodyCoat'/.test(js));
    const swift=read(new URL('Sources/Pet3D.swift',root),'utf8');
    assert(swift.includes('"pet3d-'+name.toLowerCase()+'"') && swift.includes('"'+name+'.png"'));
  }
  console.log('PASS',name,{triangles,bones,clips:animations.length,bytes:bytes.length});
}

// Reuse each model's own clip list and texture checks when run directly.
if (process.argv[1] && import.meta.url===pathToFileURL(process.argv[1]).href) {
  for (const name of ['PetGaze','Pixel','Mocha','Neya','Ember','Snow','Chestnut','Luna']) {
    const test=fileURLToPath(new URL('./'+name+'/main.mjs',import.meta.url));
    execFileSync(process.execPath,[test],{stdio:'inherit'});
  }
}
