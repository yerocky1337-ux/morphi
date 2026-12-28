import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { AnimationMixer, Box3 } from '../../Resources/Pet3D/vendor/three.module.js';
import { GLTFLoader } from '../../Resources/Pet3D/vendor/GLTFLoader.js';

// Node has no image decoder. Check embedded PNG headers before handing textures to three.js.
globalThis.self = globalThis;
globalThis.ProgressEvent ??= class extends Event {};
const images = [];
globalThis.createImageBitmap = async blob => {
  const png = Buffer.from(await blob.arrayBuffer());
  assert.equal(png.readUInt32BE(), 0x89504e47);
  images.push([png.readUInt32BE(16), png.readUInt32BE(20)]);
  return { width: 768, height: 768 };
};
const bytes = readFileSync(new URL('../../Resources/Pet3D/models/Luna.glb', import.meta.url));
const { scene, animations, cameras } = await new GLTFLoader().parseAsync(
  bytes.buffer.slice(bytes.byteOffset, bytes.byteOffset + bytes.byteLength), '');
assert.equal(cameras.length, 0);
assert.equal(images.length, 3);
for (const size of images) assert.deepEqual(size, [768, 768]);
const materials = new Map();
scene.traverse(node => {
  assert(!node.isLight);
  if (node.isMesh) materials.set(node.material.name, node.material);
});
assert.equal(materials.size, 8);
assert(materials.has('Pistachio'));
assert.equal(materials.get('Wing').userData.glow.length, 540);
assert.deepEqual(animations.map(c => [c.name, c.duration]), [['Idle', 18]]);
const [idle] = animations;
assert.equal(new Set(idle.tracks.map(t => t.name.split('.')[0])).size, 16);
const mixer = new AnimationMixer(scene);
mixer.clipAction(idle).play();
let closed = false;
for (let frame = 1; frame <= 540; frame++) {
  mixer.setTime(frame / 30);
  const bounds = new Box3().setFromObject(scene);
  assert(!bounds.isEmpty() && [...bounds.min, ...bounds.max].every(Number.isFinite));
  if (scene.getObjectByName('EyeL').scale.z < 0.15 && scene.getObjectByName('EyeR').scale.z < 0.15) closed = true;
}
assert(closed);
console.log('PASS: Luna materials, 18-second motion, blinking and bounds across 540 frames');
