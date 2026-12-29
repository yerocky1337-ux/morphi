// Питомцы Норы на рабочем столе: живой 3D в прозрачном окне (WebKit + three.js).
// Хост (Pet3DView.swift) присылает: взгляд, раскрытие рта, настроение, жесты.
// Всё сглаживается здесь, поэтому переключения НЕ дёргаются.

import * as THREE from './vendor/three.module.js';
import { GLTFLoader } from './vendor/GLTFLoader.js';
import { RoomEnvironment } from './vendor/RoomEnvironment.js';
import { createPetEffects } from './pet-effects.js';
import { bindPetEyes, pointPetEyes, bindPetLids, restorePetLids, closePetLids } from './pet-gaze.js';

const MODELS = {
  'pet3d-mocha': 'models/Mocha.glb',
  'pet3d-neya': 'models/Neya.glb',
  'pet3d-ember': 'models/Ember.glb',
  'pet3d-snow': 'models/Snow.glb',
  'pet3d-chestnut': 'models/Chestnut.glb',
  'pet3d-luna': 'models/Luna.glb',
  'pet3d-bear': 'models/PolarBear_Pet.glb',
  'pet3d-pixel': 'models/Pixel.glb',
  'pet3d-cat': 'models/Cat_Pet.glb',
};

const idleExtras = {
  'pet3d-mocha': ['Stretch', 'Yawn', 'Munch'],
  'pet3d-neya': ['Gill_Flare'],
  'pet3d-ember': ['Wing_Stretch', 'Sneeze_Spark'],
  'pet3d-snow': ['Wave_Flipper'],
  'pet3d-chestnut': ['Curl_Ball', 'Unroll'],
};

const canvas = document.getElementById('stage');
const renderer = new THREE.WebGLRenderer({
  canvas,
  alpha: true,
  antialias: true,
  premultipliedAlpha: true,
  powerPreference: 'high-performance',
  // Без этого WebKit иногда возвращает пустой буфер при чтении кадра для
  // служебного снимка. Стоимость небольшая, а проверка перестаёт врать.
  preserveDrawingBuffer: true,
});
renderer.setClearColor(0x000000, 0);
renderer.outputColorSpace = THREE.SRGBColorSpace;
renderer.toneMapping = THREE.ACESFilmicToneMapping;
renderer.toneMappingExposure = 1.06;
// Тонкие светлые контуры на белом желейном теле — без этого они «звенят».
renderer.setPixelRatio(Math.min(window.devicePixelRatio || 2, 2));
renderer.debug.checkShaderErrors = true;

const scene = new THREE.Scene();
const camera = new THREE.PerspectiveCamera(30, 1, 0.01, 50);
camera.position.set(0, 0.2, 1.4);

// ---------------------------------------------------------------- освещение
const hemi = new THREE.HemisphereLight(0xeaf1ff, 0xf7fbff, 0.85);
scene.add(hemi);

const key = new THREE.DirectionalLight(0xffffff, 2.1);
key.position.set(1.1, 2.0, 1.6);
scene.add(key);

const fill = new THREE.DirectionalLight(0xdfeaff, 0.9);
fill.position.set(-1.8, 0.9, 1.1);
scene.add(fill);

const rim = new THREE.DirectionalLight(0xffffff, 1.5);
rim.position.set(-0.5, 1.5, -1.9);
scene.add(rim);

// Мягкая студия вместо «плоского» света: даёт блики на желейной поверхности.
const pmrem = new THREE.PMREMGenerator(renderer);
const envTexture = pmrem.fromScene(new RoomEnvironment(), 0.04).texture;
scene.environment = envTexture;

// --------------------------------------------------------------------- модель
let model = null;
let mixer = null;
let actions = {};
let clips = [];
let lunaWing = null;
let emberFire = null;
let baseAction = null;   // Idle / Sleep
let currentAction = null;
let currentName = '';
let oneShotUntil = 0;
let modelKey = '';

let eyes = [];
let eyelids = [];
let sleepLidWeight = 0;
const ears = { L: null, R: null };
const earOffset = new THREE.Quaternion();
const earAxis = new THREE.Vector3(0, 0, 1);
const morphMeshes = { open: [], smile: [] };
const furColors = new Map();
const furMaterialNames = new Set(['BodyCoat', 'PolarBear_Body', 'Cat_Body', 'Paw_White', 'Cat_Tail', 'Cat_Tail_Ring']);

let gazeTarget = { x: 0, y: 0 };
const gaze = { x: 0, y: 0 };
let mouthTarget = 0;
let mouth = 0;
let speaking = false;
let conversation = 'idle';
let thinkingWeight = 0;
let speechWeight = 0;
let musicPlaying = false;
let danceWeight = 0;
let dancePhase = 0;
let eyelidPulse = null;
let earFlick = null;
let leftFirst = true;
let mood = 'cheerful';
let dragging = false;
let held = false;
let squash = 0;
let lean = 0;
let nextBlink = 1.8;
let nextIdleGesture = 20;
let animatedTime = 0;
const restScale = new THREE.Vector3();
const reduceMotion = matchMedia('(prefers-reduced-motion: reduce)');
const effects = createPetEffects(scene, camera);
let clipGeneration = 0;

const clock = new THREE.Clock();
let paused = false;
let rafId = 0;
let loaded = false;

window.addEventListener('error', (e) => post('error', 'window: ' + (e.message || e.error)));
window.addEventListener('unhandledrejection', (e) => post('error', 'promise: ' + (e.reason && e.reason.stack || e.reason)));
const consoleError = console.error.bind(console);
console.error = (...args) => { post('error', 'console: ' + args.map(String).join(' ')); consoleError(...args); };

function post(type, detail) {
  try { window.webkit.messageHandlers.petLog?.postMessage({ type, detail }); } catch (_) {}
}

function makeJelly(material) {
  if (!(material.transmission > 0)) return;
  // Передача света в прозрачное окно не работает: WebGL снимает только непрозрачную
  // сцену и на прозрачном фоне даёт грязь. Желейность делаем бликами и мягкой
  // полупрозрачностью — на рабочем столе разницы не видно, а грязи нет.
  material.transmission = 0;
  material.thickness = 0;
  if ('attenuationDistance' in material) material.attenuationDistance = Infinity;
  material.roughness = Math.min(material.roughness ?? 0.25, 0.38);
  if ('clearcoat' in material) material.clearcoat = Math.max(material.clearcoat ?? 0, 0.55);
  if ('clearcoatRoughness' in material) material.clearcoatRoughness = 0.12;
  material.envMapIntensity = 0.9;
  material.transparent = true;
  material.opacity = 0.985;
  material.depthWrite = true;
  material.needsUpdate = true;
}

function fitCamera() {
  const box = new THREE.Box3().setFromObject(model);
  const size = box.getSize(new THREE.Vector3());
  const center = box.getCenter(new THREE.Vector3());
  const aspect = Math.max(0.4, canvas.clientWidth / Math.max(1, canvas.clientHeight));
  const half = Math.max(size.y / 2, size.x / (2 * aspect));
  const fov = THREE.MathUtils.degToRad(camera.fov);
  const distance = (half / Math.tan(fov / 2)) * 1.16;
  // Чуть со стороны — как на превью в Blender: так видна глубина формы.
  if (modelKey === 'pet3d-luna') {
    camera.position.set(center.x + size.x * 0.19, center.y + size.y * 0.04, center.z + distance * 1.12);
  } else if (modelKey === 'pet3d-pixel') {
    camera.position.set(center.x - size.x * 0.65, center.y + size.y * 0.68, center.z + distance);
  } else {
    camera.position.set(center.x + size.x * 0.30, center.y + size.y * 0.05, center.z + distance);
  }
  camera.lookAt(center.x, center.y - size.y * 0.02, center.z);
  camera.near = Math.max(0.01, distance * 0.05);
  camera.far = distance * 6;
  camera.updateProjectionMatrix();

  return { box, size, center };
}

// Read the transparent canvas once when fitting the model, not while tracking the pointer.
let hitRegionDirty = false;
function reportHitRegion() {
  const gl = renderer.getContext();
  const width = gl.drawingBufferWidth;
  const height = gl.drawingBufferHeight;
  if (width < 2 || height < 2) return;
  const pixels = new Uint8Array(width * height * 4);
  gl.readPixels(0, 0, width, height, gl.RGBA, gl.UNSIGNED_BYTE, pixels);
  const bands = [];
  for (let band = 0; band < 34; band++) {
    const bottom = Math.floor(height * band / 34);
    const top = Math.floor(height * (band + 1) / 34);
    let left = width, right = -1;
    for (let y = bottom; y < top; y++) {
      for (let x = 0; x < width; x++) {
        if (pixels[((y * width + x) * 4) + 3] < 48) continue;
        left = Math.min(left, x);
        right = Math.max(right, x);
      }
    }
    if (right >= left) bands.push([left / width, bottom / height, (right + 1) / width, top / height]);
  }
  if (bands.length) post('hitRegion', { key: modelKey, bands });
}

function resetPoses() {
  pointPetEyes(eyes, 0, 0);
  for (const mesh of morphMeshes.open) {
    const index = mesh.morphTargetDictionary.Open;
    if (index !== undefined) mesh.morphTargetInfluences[index] = 0;
  }
  for (const mesh of morphMeshes.smile) {
    const index = mesh.morphTargetDictionary.Smile;
    if (index !== undefined) mesh.morphTargetInfluences[index] = 0;
  }
}

/// Плавная смена клипа — только весами.
/// Перематывать скорость (warp) между разными клипами нельзя: у Idle 3.6 с,
/// у Blink 0.3 с, и жест начинался бы в 12 раз медленнее, а потом ускорялся.
/// Нулевой фейд не добавляем вовсе: у него опорные точки интерполяции
/// совпадают, и миксер получает бесконечность в весе и масштабе времени.
function crossFade(to, from, fade) {
  if (!from || from === to) return;
  if (!(fade > 0)) { from.stop(); from.enabled = false; return; }
  to.crossFadeFrom(from, fade, false);
}

function play(name, { loop = false, fade = 0.32, restart = true } = {}) {
  const action = actions[name];
  if (!action) { post('warn', 'нет клипа ' + name); return; }
  const from = currentAction;
  // Never turn a looping base into a clamped one-shot of the same name.
  if (!loop && action === baseAction) return;
  if (from === action && restart) action.reset();
  action.setLoop(loop ? THREE.LoopRepeat : THREE.LoopOnce, loop ? Infinity : 1);
  action.clampWhenFinished = !loop;
  action.enabled = true;
  action.setEffectiveTimeScale(1);
  action.setEffectiveWeight(1);
  if (!loop) action.reset();
  action.play();
  crossFade(action, from, fade);
  currentAction = action;
  currentName = name;
  oneShotUntil = loop ? 0 : performance.now() + (action.getClip().duration * 1000) - 60;
}

function setBase(name, fade = 0.45) {
  if (!actions[name]) return;
  const from = currentAction;
  const action = actions[name];
  if (from === action && action.isRunning()) { baseAction = action; return; }
  action.reset().setLoop(THREE.LoopRepeat, Infinity);
  action.clampWhenFinished = false;
  action.enabled = true;
  action.setEffectiveTimeScale(1);
  action.setEffectiveWeight(1);
  action.play();
  crossFade(action, from, fade);
  baseAction = action;
  currentAction = action;
  currentName = name;
  oneShotUntil = 0;
}

function gesture(name, fade = 0.22) {
  if (!actions[name]) return;
  play(name, { loop: false, fade });
}

function moodBase() {
  if (mood === 'sleeping') return 'Sleep';
  if (modelKey === 'pet3d-luna') return 'Idle';
  if (mood === 'tired' || mood === 'lonely') return 'Sit';
  return 'Idle';
}

const glance = { x: 0, y: 0, next: 0 };
function applyGaze(dt, explore) {
  if (explore && animatedTime >= glance.next) {
    glance.next = animatedTime + 1.4 + Math.random() * 2.2;
    glance.x = (Math.random() - .5) * .32;
    glance.y = (Math.random() - .5) * .21;
  }
  const weight = explore ? Math.max(0, 1 - Math.hypot(gazeTarget.x, gazeTarget.y)) : 0;
  const ease = 1 - Math.exp(-dt * 11);
  gaze.x += (gazeTarget.x + glance.x * weight - gaze.x) * ease;
  gaze.y += (gazeTarget.y + glance.y * weight - gaze.y) * ease;
  const awake = mood !== 'sleeping';
  pointPetEyes(eyes, awake ? gaze.x : 0, awake ? gaze.y : 0);
}

function applyMouth(dt) {
  const target = speaking ? THREE.MathUtils.clamp(mouthTarget, 0, 1) : 0;
  mouth = THREE.MathUtils.damp(mouth, target, 15, dt);
  for (const mesh of morphMeshes.open) {
    mesh.morphTargetInfluences[mesh.morphTargetDictionary.Open] = mouth * 0.75;
  }
  for (const mesh of morphMeshes.smile) {
    mesh.morphTargetInfluences[mesh.morphTargetDictionary.Smile] = 1 - mouth * 0.75;
  }
}

/// Служебный кадр. Возвращает data URL строкой — Swift забирает его как
/// результат вызова: результат приходит всегда, даже если страница занята.
function grabFrame(tag, bg) {
  renderer.render(scene, camera);
  const width = canvas.width;
  const height = canvas.height;
  const out = document.createElement('canvas');
  out.width = width;
  out.height = height;
  const ctx = out.getContext('2d');
  if (bg === 'check') {
    // Клетка: прозрачные участки без подложки не разглядеть.
    const step = 28;
    for (let y = 0; y < height; y += step) {
      for (let x = 0; x < width; x += step) {
        ctx.fillStyle = ((x / step + y / step) % 2 === 0) ? '#3a3f47' : '#4a5058';
        ctx.fillRect(x, y, step, step);
      }
    }
  } else if (bg && bg !== 'none') {
    ctx.fillStyle = bg;
    ctx.fillRect(0, 0, width, height);
  }
  ctx.drawImage(canvas, 0, 0);
  return out.toDataURL('image/png');
}

function tick() {
  rafId = requestAnimationFrame(tick);
  draw();
}

let lastFrameAt = performance.now();

function draw() {
  lastFrameAt = performance.now();
  try { frame(); } catch (e) { reportError(e); }
}

/// Сторож для притормозившего окна: в прозрачном окне без фокуса WebKit может
/// почти остановить requestAnimationFrame. Тогда картинку ведёт таймер, но
/// редко — раз в четверть секунды. Частый сторож (был раз в 33 мс с порогом
/// 90 мс) сам подогревал кадры и заставлял страницу грузить процессор без
/// пауз: окно выглядело зависшим.
setInterval(() => {   // сторож окна
  if (paused) return;
  if (performance.now() - lastFrameAt > 250) draw();
}, 250);

function reportError(e) {
  if (!reportedError) {
    reportedError = true;
    post('error', 'кадр: ' + (e && e.stack ? e.stack : String(e)));
  }
}
let reportedError = false;

function frame() {
  const dt = Math.min(clock.getDelta(), 1 / 20);
  animatedTime += dt;
  const time = animatedTime;
  const now = performance.now();

  restorePetLids(eyelids);
  if (mixer) mixer.update(dt);
  // Сила свечения крыльев из Blender синхронизирована с кадрами Motion.
  if (emberFire) {
    const pulse = reduceMotion.matches ? 0 : 0.19 * Math.sin(time * 1.85);
    emberFire.emissiveIntensity = mood === 'sleeping' ? 0 : 0.82 + pulse;
  }
  if (lunaWing && baseAction) {
    const frame = Math.max(0, Math.round(baseAction.time * 30) - 1);
    lunaWing.emissiveIntensity = mood === 'sleeping' ? 0 : lunaWing.userData.glow[frame] ?? 0;
  }

  // Возврат к базовому клипу после жеста.
  if (oneShotUntil && now > oneShotUntil) {
    oneShotUntil = 0;
    if (baseAction) {
      const from = currentAction;
      // Не перематываем базу в начало: Idle уже идёт своим чередом, а сброс
      // на нулевой кадр давал видимый скачок после каждого жеста.
      if (!baseAction.isRunning()) baseAction.reset();
      baseAction.setLoop(THREE.LoopRepeat, Infinity);
      baseAction.enabled = true;
      baseAction.setEffectiveWeight(1);
      baseAction.play();
      crossFade(baseAction, from, 0.28);
      currentAction = baseAction;
      currentName = baseAction.getClip().name;
    }
  }

  if (model) {
    const pixel = modelKey === 'pet3d-pixel';
    const lessMotion = reduceMotion.matches;
    const talking = conversation === 'speaking' || speaking;
    const free = conversation === 'idle' && !talking && !dragging && !held;
    const dancing = musicPlaying && free && (currentName === 'Idle' || currentName === 'Sit') && !oneShotUntil && !lessMotion;
    const idle = currentName === 'Idle' && !oneShotUntil && free && !dancing;
    danceWeight = THREE.MathUtils.damp(danceWeight, dancing ? 1 : 0, 6, dt);
    if (danceWeight > 0.002) dancePhase += dt * Math.PI * 3.8;
    else dancePhase = 0;
    const bounce = (1 - Math.cos(dancePhase)) * 0.5 * danceWeight;
    const groove = Math.sin(dancePhase * 0.5) * danceWeight;
    if (idle && time >= nextIdleGesture) {
      nextIdleGesture = time + 24 + Math.random() * 22;
      nextBlink = Math.max(nextBlink, time + 2.5);
      const gestures = ['Nod', 'Happy_Jump', 'Look_Around', 'Blink_Twice'];
      if (!lessMotion) {
        if (idleExtras[modelKey]) {
          const choices = ['Nod', 'Look_Around', 'Wink', ...idleExtras[modelKey]];
          gesture(choices[Math.floor(Math.random() * choices.length)]);
        } else if (pixel) {
          const pixelGestures = [...gestures, 'Wave', 'Wink', 'Stretch', 'Squint'];
          gesture(pixelGestures[Math.floor(Math.random() * pixelGestures.length)]);
        } else if (Math.random() < 0.45) earFlick = { time, side: Math.random() < 0.5 ? 'L' : 'R' };
        else gesture(gestures[Math.floor(Math.random() * gestures.length)]);
      }
    } else if (time >= nextBlink && !oneShotUntil && currentName === 'Idle' && !dragging && !held) {
      nextBlink = time + 3.5 + Math.random() * 3;
      if (!lessMotion) {
        if (idleExtras[modelKey] && idle) {
          // Keep the breathing clip running while the lids move.
          eyelidPulse = { time, together: true, repeat: Math.random() < .18 };
        } else if (!pixel && idle && Math.random() < 0.35) {
          leftFirst = !leftFirst;
          eyelidPulse = { time, leftFirst };
        } else if (conversation !== 'thinking') gesture('Blink', 0.1);
      }
    }
    applyGaze(dt, idle && !lessMotion && !!idleExtras[modelKey]);
    const sleep = mood === 'sleeping' ? 1 : 0;
    sleepLidWeight = lessMotion ? sleep : THREE.MathUtils.damp(sleepLidWeight, sleep, 16, dt);
    if (Math.abs(sleepLidWeight - sleep) < 0.01) sleepLidWeight = sleep;
    const elapsed = eyelidPulse ? time - eyelidPulse.time : 0;
    if (elapsed >= (eyelidPulse?.repeat ? .58 : .44)) eyelidPulse = null;
    const lidWeights = [0, 1].map(side => {
      if (!eyelidPulse || !idle || lessMotion) return sleepLidWeight;
      if (eyelidPulse.together) {
        const t = elapsed - (eyelidPulse.repeat && elapsed >= .32 ? .32 : 0);
        const lid = t < .085 ? t / .085 : Math.max(0, 1 - (t - .085) / .155);
        return Math.max(sleepLidWeight, lid * lid * (3 - 2 * lid));
      }
      const delay = (side === 0) === eyelidPulse.leftFirst ? 0 : 0.14;
      const progress = THREE.MathUtils.clamp((elapsed - delay) / 0.24, 0, 1);
      return Math.max(sleepLidWeight, Math.sin(progress * Math.PI) ** 2);
    });
    closePetLids(eyelids, lidWeights);
    if (earFlick && idle && !lessMotion) {
      const elapsed = (time - earFlick.time) / 0.48;
      if (elapsed >= 1) earFlick = null;
      else {
        const angle = Math.sin(Math.PI * elapsed) * Math.sin(Math.PI * 2 * elapsed) * 0.2;
        ears[earFlick.side]?.quaternion.multiply(earOffset.setFromAxisAngle(earAxis, angle));
      }
    }
    applyMouth(dt);
    thinkingWeight = THREE.MathUtils.damp(thinkingWeight, conversation === 'thinking' ? 1 : 0, 8, dt);
    speechWeight = THREE.MathUtils.damp(speechWeight, talking ? 1 : 0, 10, dt);
    const surprise = effects.update(now, thinkingWeight, lessMotion, () => {
      if (conversation === 'idle' && !talking && !dragging) gesture('Happy_Jump', 0.14);
    });
    // Едва заметное парение: питомец «висит» на рабочем столе, а не стоит на подставке.
    const breathing = lessMotion || pixel ? 0 : Math.sin(time * 2.0) * 0.014;
    model.position.y = dragging ? 0.02 : breathing * 0.24 + bounce * 0.027;
    const walking = currentName === 'Walk' || currentName === 'Run';
    const stride = Math.sin(time * (currentName === 'Run' ? 14 : 9));
    const targetSquash = dragging ? 0.055 : walking && !pixel ? 0.025 * stride : 0;
    const targetLean = dragging ? -0.07 : walking ? 0.025 * stride : groove * 0.095;
    squash = THREE.MathUtils.damp(squash, lessMotion ? 0 : targetSquash, 14, dt);
    lean = THREE.MathUtils.damp(lean, lessMotion ? 0 : targetLean, 14, dt);
    model.scale.set(restScale.x * (1 + squash * 0.5), restScale.y * (1 - squash + breathing), restScale.z);
    const turn = lessMotion || dragging || walking || mood === 'sleeping' ? 0 : 1;
    const ponder = thinkingWeight * 0.085;
    const talkNod = speechWeight * (mouth * 0.1 + Math.sin(time * 4.1) * 0.024);
    const listeningTilt = conversation === 'listening' ? -0.052 : 0;
    model.rotation.z = (pixel && walking ? 0 : lean) + (ponder + listeningTilt - surprise * 0.06) * turn;
    if (!pixel || !dragging) model.rotation.y = THREE.MathUtils.damp(model.rotation.y, gaze.x * 0.22 * turn, 8, dt);
    const pitch = gaze.y * 0.14 - ponder * 0.38 + talkNod - surprise * 0.075 + groove * 0.032;
    model.rotation.x = THREE.MathUtils.damp(model.rotation.x, pitch * turn, 8, dt);
  }

  renderer.render(scene, camera);
  if (model && hitRegionDirty) {
    hitRegionDirty = false;
    reportHitRegion();
  }
}


// Supersample small silhouettes without multiplying the cost of large windows.
function updateDensity(width, height) {
  const native = Math.min(window.devicePixelRatio || 2, 2);
  const ratio = idleExtras[modelKey]
    ? Math.max(native, Math.min(3, 1024 / Math.max(width, height, 1))) : native;
  if (renderer.getPixelRatio() !== ratio) renderer.setPixelRatio(ratio);
}

function resize() {
  const width = Math.max(1, canvas.clientWidth || window.innerWidth);
  const height = Math.max(1, canvas.clientHeight || window.innerHeight);
  updateDensity(width, height);
  renderer.setSize(width, height, false);
  camera.aspect = width / height;
  camera.updateProjectionMatrix();
  if (model) { effects.fit(fitCamera()); hitRegionDirty = true; }
}
window.addEventListener('resize', resize);

const loader = new GLTFLoader();

async function load(key) {
  if (key === modelKey && model) return true;
  if (!MODELS[key]) { post('warn', 'неизвестный питомец: ' + key); return false; }
  const generation = ++clipGeneration;
  const gltf = await loader.loadAsync(MODELS[key]);
  if (generation !== clipGeneration) return false;

  if (model) {
    mixer?.stopAllAction();
    mixer?.uncacheRoot(model);
    scene.remove(model);
    model.traverse((node) => {
      if (node.isMesh) {
        node.geometry?.dispose();
        const materials = Array.isArray(node.material) ? node.material : [node.material];
        materials.forEach((m) => m?.dispose());
      }
    });
  }

  model = gltf.scene;
  // Pixel is authored in metres. Convert once to the scale of the desktop scene.
  if (key === 'pet3d-pixel') model.scale.setScalar(20);
  restScale.copy(model.scale);
  squash = 0;
  lean = 0;
  nextBlink = animatedTime + 1.8;
  nextIdleGesture = animatedTime + 20;
  dragging = false;
  modelKey = key;
  updateDensity(canvas.clientWidth, canvas.clientHeight);
  eyes = [];
  sleepLidWeight = mood === 'sleeping' ? 1 : 0;
  ears.L = ears.R = null;
  eyelidPulse = earFlick = null;
  morphMeshes.open = [];
  morphMeshes.smile = [];
  furColors.clear();
  lunaWing = null;
  emberFire = null;
  effects.clearSurprise();
  model.traverse((node) => {
    if (node.isMesh) {
      node.frustumCulled = key === 'pet3d-pixel';
      const materials = Array.isArray(node.material) ? node.material : [node.material];
      materials.forEach(makeJelly);
      for (const material of materials) {
        const luna = key === 'pet3d-luna';
        if (key === 'pet3d-ember' && material.name === 'Fire') emberFire = material;
        if (luna && material.name === 'Wing' && material.userData.glow) lunaWing = material;
        if ((furMaterialNames.has(material?.name) || (luna && material.name === 'Pistachio')) && !furColors.has(material)) {
          furColors.set(material, material.color.clone());
        }
      }
      if (materials.some(material => material?.name === 'Mouth_Line')) {
        // Дуга улыбки лежит на кривой поверхности мордочки.
        const positions = node.geometry.attributes.position;
        for (let index = 0; index < positions.count; index++) {
          positions.setZ(index, positions.getZ(index) + 0.005);
        }
        positions.needsUpdate = true;
      }
      if (node.morphTargetDictionary) {
        if ('Open' in node.morphTargetDictionary) morphMeshes.open.push(node);
        if ('Smile' in node.morphTargetDictionary) morphMeshes.smile.push(node);
      }
    }
    if ((node.isBone || node.type === 'Bone') && (node.name === 'ear_L' || node.name === 'ear_R')) {
      ears[node.name.endsWith('L') ? 'L' : 'R'] = node;
    }
  });

  eyes = bindPetEyes(model);
  eyelids = bindPetLids(model);
  scene.add(model);
  model.updateMatrixWorld(true);
  const fitted = fitCamera();
  effects.fit(fitted);
  hitRegionDirty = true;

  mixer = new THREE.AnimationMixer(model);
  clips = (gltf.animations || []).filter((clip) => {
    // Интерполятор three.js перебирает значения кватерниона по четыре.
    const invalidRotation = clip.tracks.find((track) => track.ValueTypeName === 'quaternion'
      && track.createInterpolant().valueSize !== 4);
    if (!invalidRotation) return true;
    post('error', `${key}: ${clip.name}, неверный формат поворота ${invalidRotation.name}`);
    return false;
  });
  if (key === 'pet3d-luna') {
    // Во сне оставляем дыхание и удерживаем глаза в закрытой фазе моргания.
    const idle = clips.find(clip => clip.name === 'Idle');
    const sleep = idle.tracks.filter(t => t.name.startsWith('Luna.') || t.name.startsWith('Body.'));
    for (const track of idle.tracks.filter(t => /^Eye[LR]\.scale$/.test(t.name))) {
      sleep.push(new THREE.VectorKeyframeTrack(track.name, [0], [1, 1, 0.114]));
    }
    clips.push(new THREE.AnimationClip('Sleep', idle.duration, sleep));
  }
  actions = {};
  for (const clip of clips) actions[clip.name] = mixer.clipAction(clip);

  resetPoses();

  baseAction = null;
  currentAction = null;
  setBase(moodBase(), 0);
  loaded = true;
  post('loaded', {
    key,
    clips: clips.map((c) => c.name),
    box: [fitted.box.min.toArray().map((n) => +n.toFixed(3)), fitted.box.max.toArray().map((n) => +n.toFixed(3))],
    size: [canvas.clientWidth, canvas.clientHeight, canvas.width],
    nodeCount: (() => { let n = 0; model.traverse(() => { n += 1; }); return n; })(),
    meshCount: (() => {
      let n = 0;
      model.traverse((o) => { if (o.isMesh) n += 1; });
      return n;
    })(),
    skinned: (() => {
      let n = 0;
      model.traverse((o) => { if (o.isSkinnedMesh) n += 1; });
      return n;
    })(),
  });
  return true;
}

// ------------------------------------------------------------------- API хоста
window.petAPI = {
  async load(key) { try { return await load(key); } catch (e) { post('error', String(e)); return false; } },
  play(name) { if (!actions[name]) return false; gesture(name); return true; },
  playLoop(name, on) {
    if (!actions[name]) return false;
    if (on) setBase(name, 0.2);
    else setBase(moodBase(), 0.25);
    return true;
  },
  setDragged(value) { dragging = !!value; },
  setHeld(value) { held = !!value; },
  conversation(state) {
    conversation = state;
    if (state !== 'idle') nextIdleGesture = animatedTime + 20;
  },
  surprise() { effects.startSurprise(performance.now()); },
  setMusic(value) { musicPlaying = !!value; },
  tint(hex) {
    const color = /^#[0-9a-f]{6}$/i.test(hex) ? new THREE.Color(hex) : null;
    for (const [material, original] of furColors) {
      material.color.copy(original);
      if (color) material.color.lerp(color, 0.88);
    }
  },
  gaze(dx, dy) { gazeTarget = { x: Number(dx) || 0, y: Number(dy) || 0 }; },
  mouth(value, isSpeaking) { mouthTarget = Number(value) || 0; speaking = !!isSpeaking; },
  mood(value) {
    if (value === mood) return;
    const wasSleeping = mood === 'sleeping';
    mood = String(value);
    const baseName = baseAction?.getClip().name;
    if (baseName === 'Walk' || baseName === 'Run') return;
    if (wasSleeping || mood === 'sleeping') setBase(moodBase(), 0.22);
    else if (oneShotUntil === 0) setBase(moodBase(), 0.6);
  },
  reload() { return window.petAPI.load(modelKey); },
  setPaused(value) {
    const next = !!value;
    if (next === paused) return;
    paused = next;
    if (paused) {
      effects.clearSurprise();
      cancelAnimationFrame(rafId);
      rafId = 0;
    } else if (!rafId) {
      clock.getDelta();
      tick();
    }
  },
  ready() { return loaded; },
  // Служебный снимок: кадр холста с подложкой, чтобы модель было видно.
  captureData(tag, bg) { try { return grabFrame(tag, bg || 'check'); } catch (e) { return 'error:' + String(e); } },
};

resize();
tick();
post('boot', 'ok');

// Ключ питомца едет в адресе страницы — модель начинает грузиться сразу.
const wanted = new URLSearchParams(location.search).get('pet');
if (wanted) window.petAPI.load(wanted);
