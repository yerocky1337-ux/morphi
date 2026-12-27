import { readFileSync } from 'node:fs';
import { strict as assert } from 'node:assert';
import { Vector3, Box3, AnimationMixer } from '../../Resources/Pet3D/vendor/three.module.js';
import { GLTFLoader } from '../../Resources/Pet3D/vendor/GLTFLoader.js';
import { bindPetEyes, pointPetEyes, bindPetLids, restorePetLids, closePetLids } from '../../Resources/Pet3D/pet-gaze.js';

globalThis.ProgressEvent ??= class extends Event {
  constructor(type, data) {
    super(type);
    Object.assign(this, data);
  }
};

for (const name of ['PolarBear_Pet', 'Cat_Pet']) {
  const file = new URL('../../Resources/Pet3D/models/' + name + '.glb', import.meta.url);
  const bytes = readFileSync(file);
  const buffer = bytes.buffer.slice(bytes.byteOffset, bytes.byteOffset + bytes.byteLength);
  const { scene, animations } = await new GLTFLoader().parseAsync(buffer, '');
  const centers = () => {
    scene.updateMatrixWorld(true);
    return ['L', 'R'].map(side => {
      const eye = scene.getObjectByName('Eye_' + side);
      return new Box3().setFromObject(eye, true).getCenter(new Vector3());
    });
  };

  const neutral = centers();
  const eyes = bindPetEyes(scene);
  assert.equal(eyes.length, 2);
  assert(centers().every((eye, index) => eye.distanceTo(neutral[index]) < 0.00001));

  for (const [dx, dy] of [[-1, 0], [1, 0], [0, -1], [0, 1]]) {
    pointPetEyes(eyes, dx, dy);
    for (const [index, eye] of centers().entries()) {
      if (dx) assert((eye.x - neutral[index].x) * dx > 0.006, name + ': horizontal ' + dx);
      if (dy) assert((eye.y - neutral[index].y) * -dy > 0.003, name + ': vertical ' + dy);
    }
  }

  pointPetEyes(eyes, 0, 0);
  assert(centers().every((eye, index) => eye.distanceTo(neutral[index]) < 0.00001));
  console.log('PASS:', name, 'both eyes follow left, right, up and down and return to rest');
  const lids = bindPetLids(scene);
  assert(lids.every(side => side.length === 2), name + ': eye and highlight both have lids');

  const eyeHeights = () => {
    scene.updateMatrixWorld(true);
    return ['L', 'R'].map(side => {
      const eye = scene.getObjectByName('Eye_' + side);
      return new Box3().setFromObject(eye, true).getSize(new Vector3()).y;
    });
  };
  const mixer = new AnimationMixer(scene);
  const idle = mixer.clipAction(animations.find(clip => clip.name === 'Idle')).play();
  mixer.update(0.1);
  const open = eyeHeights();
  closePetLids(lids, [1, 0]);
  const wink = eyeHeights();
  assert(wink[0] < open[0] * 0.1);
  assert(wink[1] > open[1] * 0.9);

  restorePetLids(lids);
  mixer.update(0.1);
  closePetLids(lids, [1, 1]);
  assert(eyeHeights().every((height, side) => height < open[side] * 0.1));

  restorePetLids(lids);
  mixer.update(0.1);
  closePetLids(lids, [0, 0]);
  assert(eyeHeights().every((height, side) => height > open[side] * 0.9));

  idle.stop();
  mixer.clipAction(animations.find(clip => clip.name === 'Sleep')).play();
  for (let frame = 0; frame < 300; frame++) {
    restorePetLids(lids);
    mixer.update(1 / 60);
    closePetLids(lids, [1, 1]);
    assert(eyeHeights().every((height, side) => height < open[side] * 0.2));
  }
  console.log('PASS:', name, 'winks, keeps both eyes closed through Sleep and reopens after override');

}
