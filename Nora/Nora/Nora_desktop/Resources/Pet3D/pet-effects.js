import * as THREE from './vendor/three.module.js';

/// A few low-cost billboards in the model's space. The window remains transparent.
export function createPetEffects(scene, camera) {
  const makeGlyph = (geometry, color) => {
    const material = new THREE.MeshBasicMaterial({ color, transparent: true, toneMapped: false, depthWrite: false });
    const mesh = new THREE.Mesh(geometry, material);
    mesh.visible = false;
    scene.add(mesh);
    return mesh;
  };

  const dotShape = new THREE.CircleGeometry(1, 16);
  const dots = Array.from({ length: 3 }, () => makeGlyph(dotShape, 0xc3ebff));
  const starShape = new THREE.Shape();
  for (let point = 0; point < 10; point++) {
    const angle = Math.PI / 2 + point * Math.PI / 5;
    const radius = point % 2 === 0 ? 1 : 0.45;
    const x = Math.cos(angle) * radius;
    const y = Math.sin(angle) * radius;
    if (point === 0) starShape.moveTo(x, y); else starShape.lineTo(x, y);
  }
  starShape.closePath();
  const starGeometry = new THREE.ShapeGeometry(starShape);
  const star = makeGlyph(starGeometry, 0xffe6a3);
  const glints = [0xe8f5ff, 0xb9e8ff, 0xf6f2ff, 0xffe6a3, 0xb9e8ff].map(color => makeGlyph(starGeometry, color));
  const length = 3.1;
  const catchTime = 0.72;
  const releaseTime = 1.48;
  const clamp = value => Math.max(0, Math.min(1, value));
  const center = new THREE.Vector3();
  const size = new THREE.Vector3(1, 1, 1);
  let surpriseStartedAt = null;
  let waved = false;

  function show(mesh, x, y, radius, opacity, rotation = 0) {
    mesh.visible = opacity > 0.015;
    if (!mesh.visible) return;
    mesh.material.opacity = opacity;
    mesh.position.set(center.x + size.x * x, center.y + size.y * y, center.z + size.z * 0.56);
    mesh.scale.setScalar(size.y * radius);
    mesh.quaternion.copy(camera.quaternion);
    if (rotation) mesh.rotateZ(rotation);
  }

  function clearSurprise() {
    surpriseStartedAt = null;
    star.visible = false;
    glints.forEach(mesh => { mesh.visible = false; });
  }

  return {
    fit(bounds) {
      center.copy(bounds.center);
      size.copy(bounds.size);
    },
    startSurprise(now) {
      if (surpriseStartedAt !== null) return;
      surpriseStartedAt = now;
      waved = false;
    },
    clearSurprise,
    update(now, thinking, lessMotion, onCatch) {
      dots.forEach((dot, index) => {
        const shimmer = lessMotion ? 0.8 : 0.68 + 0.27 * Math.sin(now * 0.006 - index * 0.85);
        show(dot, 0.27 + index * 0.073, 0.39 + index * 0.016, 0.013, thinking * shimmer);
      });

      if (surpriseStartedAt === null) return 0;
      const elapsed = (now - surpriseStartedAt) / 1000;
      if (elapsed >= length) { clearSurprise(); return 0; }
      if (lessMotion) {
        const fade = Math.min(1, elapsed / 0.18, (length - elapsed) / 0.28);
        show(star, 0.38, 0.33, 0.063, fade);
        glints.forEach(mesh => { mesh.visible = false; });
        return 0;
      }

      const fall = clamp(elapsed / catchTime);
      const landed = fall * fall * (3 - 2 * fall);
      if (fall >= 1 && !waved) { waved = true; onCatch(); }
      const lift = clamp((elapsed - releaseTime) / (length - releaseTime));
      const orbit = lift * Math.PI * 1.68;
      const x = 0.32 - 0.052 * (1 - landed) + Math.sin(orbit) * 0.22 * lift;
      const y = 0.25 + 0.24 * (1 - landed) + lift * 0.34;
      const fade = clamp(elapsed / 0.16) * clamp((1 - lift) * 2.5);
      show(star, x, y, 0.064 + Math.sin(lift * Math.PI) * 0.015, fade, orbit + (1 - landed) * 0.5);
      glints.forEach((mesh, index) => {
        const lag = index * 0.14;
        const trail = clamp(lift - lag);
        const angle = trail * Math.PI * 1.68 + index * 0.32;
        const glow = clamp(lift * 9 - index * 0.3) * clamp((1 - lift) * 2);
        show(mesh, 0.32 + Math.sin(angle) * 0.23 * trail - index * 0.046,
          0.25 + trail * 0.39, 0.028 - index * 0.002, glow, angle);
      });
      return Math.sin(Math.PI * fall);
    },
  };
}
