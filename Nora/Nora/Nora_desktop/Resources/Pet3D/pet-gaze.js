import { Object3D, Vector3 } from './vendor/three.module.js';

// Some GLB exports bake the eyes as separate meshes instead of weighting them to the rig.
export function bindPetEyes(model) {
  model.updateMatrixWorld(true);
  return ['L', 'R'].flatMap(side => {
    const bone = model.getObjectByName('eye_' + side);
    const mesh = model.getObjectByName('Eye_' + side);
    if (!bone || !mesh) return [];
    if (mesh.getObjectByProperty('isSkinnedMesh', true)) {
      return [{ control: bone, rest: bone.quaternion.clone(), skinned: true }];
    }

    const pivot = new Object3D();
    pivot.position.copy(model.worldToLocal(bone.getWorldPosition(new Vector3())));
    model.add(pivot);
    pivot.attach(mesh);
    return [{ control: pivot, rest: pivot.quaternion.clone(), skinned: false }];
  });
}

const clamp = value => Math.max(-1, Math.min(1, value));

export function pointPetEyes(eyes, dx, dy) {
  const horizontal = clamp(dx) * 0.30;
  const vertical = clamp(dy) * 0.18;
  for (const { control, rest, skinned } of eyes) {
    // The exported eye bone maps local X/Z to model Y/X.
    control.quaternion.copy(rest);
    control.rotateOnAxis(skinned ? boneYawAxis : meshYawAxis, horizontal);
    control.rotateOnAxis(skinned ? bonePitchAxis : meshPitchAxis, vertical);
  }
}

const meshYawAxis = new Vector3(0, 1, 0);
const meshPitchAxis = new Vector3(1, 0, 0);
const boneYawAxis = new Vector3(1, 0, 0);
const bonePitchAxis = new Vector3(0, 0, 1);

export function bindPetLids(model) {
  return ['L', 'R'].map(side => {
    const lids = [];
    model.getObjectByName('Eye_' + side)?.traverse(mesh => {
      // The bear exports two copies of the same morph. Applying both makes the eye tall again.
      const index = mesh.morphTargetDictionary?.Blink;
      if (index !== undefined) lids.push({ mesh, index, clipWeight: mesh.morphTargetInfluences[index] });
    });
    return lids;
  });
}

export function restorePetLids(lids) {
  for (const side of lids) {
    for (const { mesh, index, clipWeight } of side) {
      mesh.morphTargetInfluences[index] = clipWeight;
    }
  }
}

export function closePetLids(lids, weights) {
  for (const [side, meshes] of lids.entries()) {
    for (const lid of meshes) {
      const weightsFromClip = lid.mesh.morphTargetInfluences;
      lid.clipWeight = weightsFromClip[lid.index];
      weightsFromClip[lid.index] = Math.max(lid.clipWeight, weights[side]);
    }
  }
}
