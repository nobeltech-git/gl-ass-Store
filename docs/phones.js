// Every iPhone that can run GlassStore, and the 3D model built for each one.
import * as THREE from './lib/three.module.min.js';

// Sizes in mm from Apple's spec sheets. r = corner radius, b = black border around the screen.
// edge: uni (one piece of aluminium), soft, flat, round · front: island, notch, home · cam: see CAMERAS · ios: newest iOS it runs
const row = (gen, short, name, w, h, d, r, b, edge, front, cam, color, finish, frame, ios = 27) => ({ id: name.toLowerCase().replace(/[^a-z0-9]+/g, '-').replace(/-$/, ''), gen, short, name, w, h, d, r, b, edge, front, cam, color, finish, frame, ios });
export const MODELS = [
  row('18', 'Pro', 'iPhone 18 Pro', 71.9, 150, 8.75, 13.4, 2.5, 'uni', 'island18', 'plateau', '#844653', 'matte', '#844653'),
  row('18', 'Pro Max', 'iPhone 18 Pro Max', 78, 163.4, 8.75, 13.4, 2.5, 'uni', 'island18', 'plateau', '#844653', 'matte', '#844653'),
  row('17', 'Pro', 'iPhone 17 Pro', 71.9, 150, 8.75, 13.4, 2.5, 'uni', 'island', 'plateau', '#e0702a', 'matte', '#e0702a'),
  row('17', 'Pro Max', 'iPhone 17 Pro Max', 78, 163.4, 8.75, 13.4, 2.5, 'uni', 'island', 'plateau', '#e0702a', 'matte', '#e0702a'),
  row('17', 'Air', 'iPhone Air', 74.7, 156.2, 5.64, 13, 2.55, 'soft', 'island', 'bar', '#c9dcea', 'matte', '#dfe9f0'),
  row('17', '17', 'iPhone 17', 71.5, 149.6, 7.95, 13, 2.4, 'soft', 'island', 'pill', '#aebfdb', 'matte', '#a5b6d2'),
  row('17', '17e', 'iPhone 17e', 71.5, 146.7, 7.8, 11.6, 3.45, 'flat', 'notch13', 'single', '#232426', 'matte', '#2e2f32'),
  row('16', 'Pro', 'iPhone 16 Pro', 71.5, 149.6, 8.25, 13, 2.4, 'soft', 'island', 'triple', '#c2ae97', 'matte', '#b9a287'),
  row('16', 'Pro Max', 'iPhone 16 Pro Max', 77.6, 163, 8.25, 13, 2.4, 'soft', 'island', 'triple', '#c2ae97', 'matte', '#b9a287'),
  row('16', '16', 'iPhone 16', 71.6, 147.6, 7.8, 12.4, 3.2, 'soft', 'island', 'pill', '#7d8fe0', 'matte', '#6c7fd6'),
  row('16', 'Plus', 'iPhone 16 Plus', 77.8, 160.9, 7.8, 12.4, 3.2, 'soft', 'island', 'pill', '#7d8fe0', 'matte', '#6c7fd6'),
  row('16', '16e', 'iPhone 16e', 71.5, 146.7, 7.8, 11.6, 3.45, 'flat', 'notch13', 'single', '#232426', 'matte', '#2e2f32'),
  row('15', 'Pro', 'iPhone 15 Pro', 70.6, 146.6, 8.25, 12.4, 2.75, 'soft', 'island', 'triple', '#8d877f', 'matte', '#8b8378'),
  row('15', 'Pro Max', 'iPhone 15 Pro Max', 76.7, 159.9, 8.25, 12.4, 2.75, 'soft', 'island', 'triple', '#8d877f', 'matte', '#8b8378'),
  row('15', '15', 'iPhone 15', 71.6, 147.6, 7.8, 12.4, 3.2, 'soft', 'island', 'diagonal', '#ead0d3', 'matte', '#e3c3c7'),
  row('15', 'Plus', 'iPhone 15 Plus', 77.8, 160.9, 7.8, 12.4, 3.2, 'soft', 'island', 'diagonal', '#ead0d3', 'matte', '#e3c3c7'),
  row('14', 'Pro', 'iPhone 14 Pro', 71.5, 147.5, 7.85, 12, 3.2, 'flat', 'island', 'triple', '#544a60', 'matte', '#5c5069'),
  row('14', 'Pro Max', 'iPhone 14 Pro Max', 77.6, 160.7, 7.85, 12, 3.2, 'flat', 'island', 'triple', '#544a60', 'matte', '#5c5069'),
  row('14', '14', 'iPhone 14', 71.5, 146.7, 7.8, 11.6, 3.45, 'flat', 'notch13', 'diagonal', '#a5b9cc', 'gloss', '#8fa6bd'),
  row('14', 'Plus', 'iPhone 14 Plus', 78.1, 160.8, 7.8, 11.6, 3.45, 'flat', 'notch13', 'diagonal', '#a5b9cc', 'gloss', '#8fa6bd'),
  row('13', 'Pro', 'iPhone 13 Pro', 71.5, 146.7, 7.65, 11.6, 3.45, 'flat', 'notch13', 'triple', '#9db6cc', 'matte', '#a9c2d6'),
  row('13', 'Pro Max', 'iPhone 13 Pro Max', 78.1, 160.8, 7.65, 11.6, 3.45, 'flat', 'notch13', 'triple', '#9db6cc', 'matte', '#a9c2d6'),
  row('13', '13', 'iPhone 13', 71.5, 146.7, 7.65, 11.6, 3.45, 'flat', 'notch13', 'diagonal', '#1f2a36', 'gloss', '#2b3744'),
  row('13', 'mini', 'iPhone 13 mini', 64.2, 131.5, 7.65, 11, 3.3, 'flat', 'notch13', 'diagonal', '#1f2a36', 'gloss', '#2b3744'),
  row('12', 'Pro', 'iPhone 12 Pro', 71.5, 146.7, 7.4, 11.6, 3.45, 'flat', 'notch', 'triple', '#2f4756', 'matte', '#3c5565'),
  row('12', 'Pro Max', 'iPhone 12 Pro Max', 78.1, 160.8, 7.4, 11.6, 3.45, 'flat', 'notch', 'triple', '#2f4756', 'matte', '#3c5565'),
  row('12', '12', 'iPhone 12', 71.5, 146.7, 7.4, 11.6, 3.45, 'flat', 'notch', 'vertical', '#12385c', 'gloss', '#1e4a73'),
  row('12', 'mini', 'iPhone 12 mini', 64.2, 131.5, 7.4, 11, 3.3, 'flat', 'notch', 'vertical', '#12385c', 'gloss', '#1e4a73'),
  row('11', 'Pro', 'iPhone 11 Pro', 71.4, 144, 8.1, 11, 4.3, 'round', 'notch', 'triple', '#4c5650', 'matte', '#68736b'),
  row('11', 'Pro Max', 'iPhone 11 Pro Max', 77.8, 158, 8.1, 11, 4.3, 'round', 'notch', 'triple', '#4c5650', 'matte', '#68736b'),
  row('11', '11', 'iPhone 11', 75.7, 150.9, 8.3, 11.6, 5.6, 'round', 'notch', 'vertical', '#a9d9c4', 'gloss', '#96c8b2'),
  row('X', 'XS Max', 'iPhone XS Max', 77.4, 157.5, 7.7, 11, 4.3, 'round', 'notch', 'tall', '#e6c9ae', 'gloss', '#e0b48e', 18),
  row('X', 'XS', 'iPhone XS', 70.9, 143.6, 7.7, 11, 4.25, 'round', 'notch', 'tall', '#e6c9ae', 'gloss', '#e0b48e', 18),
  row('X', 'XR', 'iPhone XR', 75.7, 150.9, 8.3, 11.6, 5.6, 'round', 'notch', 'single', '#ef6f58', 'gloss', '#e2614b', 18),
  row('X', 'X', 'iPhone X', 70.9, 143.6, 7.7, 11, 4.25, 'round', 'notch', 'tall', '#e8e9ea', 'gloss', '#d9dadc', 16),
  row('SE', '3rd gen', 'iPhone SE (3rd generation)', 67.3, 138.4, 7.3, 10, 4.45, 'round', 'home', 'small', '#a60f1c', 'gloss', '#b5202c'),
  row('SE', '2nd gen', 'iPhone SE (2nd generation)', 67.3, 138.4, 7.3, 10, 4.45, 'round', 'home', 'small', '#e9eaeb', 'gloss', '#d5d6d8'),
  row('8', 'Plus', 'iPhone 8 Plus', 78.1, 158.4, 7.5, 10.4, 4.85, 'round', 'home', 'wide', '#e8cdbd', 'gloss', '#dcb7a2', 16),
  row('8', '8', 'iPhone 8', 67.3, 138.4, 7.3, 10, 4.45, 'round', 'home', 'small', '#e8cdbd', 'gloss', '#dcb7a2', 16),
];

// Camera layouts as seen from the back, in cm from the top left corner.
// bump: [x, y, w, h, r] · lenses: [x, y, ring radius, iris] · flash, lidar, mic: [x, y, radius]
const CAMERAS = {
  triple: { bump: [.32, .32, 3.72, 3.86, 1.02], lenses: [[1.24, 1.24, .78, .3], [1.24, 3.24, .78, .26], [3.02, 2.24, .78, .38]], flash: [3.22, 1.02, .3], lidar: [3.22, 3.46, .3], mic: [2.28, 3.5, .05] },
  diagonal: { bump: [.35, .35, 2.95, 3.05, .82], lenses: [[1.18, 1.2, .66, .3], [2.48, 2.56, .66, .34]], flash: [2.55, 1.12, .24], mic: [1.1, 2.62, .05] },
  vertical: { bump: [.35, .35, 2.8, 2.95, .78], lenses: [[1.16, 1.14, .62, .28], [1.16, 2.52, .62, .34]], flash: [2.5, 1.83, .22], mic: [2.5, 2.5, .05] },
  pill: { bump: [.42, .42, 1.72, 3.5, .86], lenses: [[1.28, 1.28, .68, .3], [1.28, 3.06, .68, .36]], flash: [2.75, 2.17, .24], mic: [2.75, 1.5, .05] },
  tall: { bump: [.5, .55, 1.26, 2.9, .63], lenses: [[1.13, 1.16, .46, .3], [1.13, 2.84, .46, .34]], flash: [1.13, 1.98, .17], mic: [1.13, 2.24, .035] },
  wide: { bump: [.55, .6, 2.5, 1.06, .53], lenses: [[1.08, 1.13, .44, .3], [2.3, 1.13, .44, .34]], flash: [3.5, 1.13, .22], mic: [3.16, 1.13, .035] },
  single: { lenses: [[1.3, 1.3, .68, .36]], flash: [2.5, 1.3, .24], mic: [2.5, .82, .04] },
  small: { lenses: [[1.14, 1.14, .5, .34]], flash: [2.1, 1.14, .2], mic: [1.75, 1.14, .035] },
};

// ---------- Geometry ----------
const N = 26;
function outline(w, h, r) { // rounded rectangle with Apple's squarer, continuous corners; always the same number of points
  const p = [], e = 2 / 2.35, x = w / 2 - r, y = h / 2 - r;
  for (const [sx, sy, s] of [[1, 1, 0], [-1, 1, 1], [-1, -1, 2], [1, -1, 3]]) for (let i = 0; i <= N; i++) {
    const a = i / N * Math.PI / 2, t = s % 2 ? Math.PI / 2 - a : a, c = Math.pow(Math.cos(t) + 1e-9, e), q = Math.pow(Math.sin(t) + 1e-9, e);
    p.push([sx * (x + r * c), sy * (y + r * q)]);
  }
  return p;
}
// A body made of one outline that shrinks by `inset` at height `z`, listed from front (+z) to back
function loft(w, h, r, profile, { front = false, back = false } = {}) {
  const pos = [], uv = [], idx = [], put = (x, y, z) => { pos.push(x, y, z); uv.push(x / w + .5, y / h + .5); return pos.length / 3 - 1 };
  const ring = ([i, z]) => outline(w - 2 * i, h - 2 * i, Math.max(.01, r - i)).map(([x, y]) => [x, y, z]);
  const rings = profile.map(ring), M = rings[0].length;
  rings.forEach(R => R.forEach(p => put(...p)));
  for (let k = 0; k < rings.length - 1; k++) for (let i = 0; i < M; i++) { const a = k * M + i, b = k * M + (i + 1) % M, c = a + M, d = b + M; idx.push(a, c, b, b, c, d) }
  const g = new THREE.BufferGeometry(), cap = (R, f) => { const o = put(0, 0, R[0][2]), s = R.map(p => put(...p)); for (let i = 0; i < M; i++) f ? idx.push(o, s[i], s[(i + 1) % M]) : idx.push(o, s[(i + 1) % M], s[i]) };
  if (front) cap(rings[0], true);
  if (back) cap(rings.at(-1), false);
  g.setAttribute('position', new THREE.Float32BufferAttribute(pos, 3)); g.setAttribute('uv', new THREE.Float32BufferAttribute(uv, 2)); g.setIndex(idx); g.computeVertexNormals();
  return g;
}
function edge(T, rf, rb) {
  const p = [], n = 12;
  for (let i = 0; i <= n; i++) { const a = i / n * Math.PI / 2; p.push([rf * (1 - Math.sin(a)), T / 2 - rf * (1 - Math.cos(a))]) }
  for (let i = 0; i <= n; i++) { const a = i / n * Math.PI / 2; p.push([rb * (1 - Math.cos(a)), -T / 2 + rb * (1 - Math.sin(a))]) }
  return p;
}
const sheet = (w, h, r) => r < .05 && w > 1 && h > 1 ? new THREE.PlaneGeometry(w, h) : loft(w, h, r, [[0, 0], [.004, 0]], { front: true });
const bevel = (z, top, soft = .03) => [[0, z], [0, top + soft], [soft * .3, top + soft * .3], [soft, top]]; // raised towards the back

// ---------- Painted details ----------
const paint = (w, h, draw, srgb = true) => { const c = document.createElement('canvas'); c.width = w; c.height = h; draw(c.getContext('2d'), w, h); const t = new THREE.CanvasTexture(c); if (srgb) t.colorSpace = THREE.SRGBColorSpace; t.anisotropy = 8; return t };
const disc = (g, x, y, r, fill) => { g.beginPath(); g.arc(x, y, r, 0, 7); g.fillStyle = fill; g.fill() };
function lensTexture(iris) {
  return paint(512, 512, (g, S) => {
    const c = S / 2, rad = (r, ...stops) => { const q = g.createRadialGradient(c, c, 0, c, c, r); stops.forEach(([a, k]) => q.addColorStop(a, k)); return q };
    g.fillStyle = '#040405'; g.fillRect(0, 0, S, S);
    disc(g, c, c, c * .8, rad(c * .8, [0, '#0c0c0e'], [.75, '#212126'], [.97, '#34343a'], [1, '#08080a']));   // barrel
    disc(g, c, c, c * .7, rad(c * .7, [0, '#08080a'], [.8, '#141417'], [1, '#26262b']));
    for (let i = 0; i < 9; i++) { g.beginPath(); g.arc(c, c, c * (.68 - i * .035), 0, 7); g.strokeStyle = `rgba(150,150,175,${.05 + (i % 3 === 0 ? .09 : 0)})`; g.lineWidth = 1.5; g.stroke() }
    const r = c * iris * 1.25;
    disc(g, c, c, r * 1.18, '#1c1b24'); disc(g, c, c, r, rad(r, [0, '#050507'], [.45, '#101118'], [.72, '#1d1d2a'], [.9, '#2b2836'], [1, '#0a0a0d']));
    g.globalCompositeOperation = 'lighter';
    const glow = (x, y, R, k) => { const q = g.createRadialGradient(x, y, 0, x, y, R); q.addColorStop(0, k); q.addColorStop(1, 'transparent'); disc(g, x, y, R, q) };
    glow(c - r * .3, c - r * .34, r * .55, 'rgba(110,125,170,.6)'); glow(c + r * .36, c + r * .4, r * .42, 'rgba(110,80,140,.4)'); glow(c - r * .34, c - r * .4, r * .13, 'rgba(240,246,255,.95)');
  });
}
let shared;
function parts() {
  if (shared) return shared;
  const grain = paint(256, 256, (g, S) => { const d = g.createImageData(S, S); for (let i = 0; i < d.data.length; i += 4) { d.data[i] = d.data[i + 1] = d.data[i + 2] = 110 + Math.random() * 145; d.data[i + 3] = 255 } g.putImageData(d, 0, 0) }, false);
  grain.wrapS = grain.wrapT = THREE.RepeatWrapping; grain.repeat.set(13, 27);
  const flash = paint(256, 256, (g, S) => { const c = S / 2; disc(g, c, c, c, '#8f8c87'); for (let i = 0; i < 16; i++) disc(g, c, c, c * (.94 - i * .055), i % 2 ? '#c9c6bf' : '#dedbd4'); disc(g, c, c, c * .22, '#ece6cf'); disc(g, c, c, c * .1, '#fffdf4') });
  const glass = (o) => new THREE.MeshPhysicalMaterial({ roughness: .07, clearcoat: 1, clearcoatRoughness: .03, ...o });
  shared = {
    grain, black: glass({ color: 0x030304, clearcoat: .12, specularIntensity: .15 }),
    shade: new THREE.MeshBasicMaterial({ map: null, color: 0, transparent: true, depthWrite: false, alphaMap: paint(128, 128, (g, S) => { const c = S / 2, q = g.createRadialGradient(c, c, c * .5, c, c, c); q.addColorStop(0, '#8a8a8a'); q.addColorStop(.35, '#4a4a4a'); q.addColorStop(1, '#000'); g.fillStyle = '#000'; g.fillRect(0, 0, S, S); disc(g, c, c, c, q) }, false) }), dark: new THREE.MeshStandardMaterial({ color: 0x050506, roughness: .6 }),
    lens: [.26, .28, .3, .34, .36, .38].reduce((o, i) => (o[i] = glass({ map: lensTexture(i), roughness: .12, clearcoat: .03, specularIntensity: .06 }), o), {}),
    dome: glass({ color: 0x05060c, roughness: .02, metalness: .2, iridescence: .35, iridescenceIOR: 1.5, iridescenceThicknessRange: [180, 420] }),
    flash: new THREE.MeshPhysicalMaterial({ map: flash, emissiveMap: flash, emissive: 0xffffff, emissiveIntensity: .13, roughness: .25, clearcoat: 1 }),
    home: new THREE.MeshStandardMaterial({ color: 0x55565a, metalness: 1, roughness: .3 }), eye: glass({ color: 0x0b1030, roughness: .05 }),
  };
  return shared;
}

// ---------- Build one phone. 1 unit = 1 cm, front faces +z ----------
export function buildPhone(m) {
  const S = parts(), G = new THREE.Group(), W = m.w / 10, H = m.h / 10, T = m.d / 10, R = m.r / 10, F = T / 2, B = -T / 2, own = [];
  const mat = o => { const x = new THREE.MeshPhysicalMaterial(o); own.push(x); return x };
  const add = (g, x, cx = 0, cy = 0, z = 0, shadow = true) => { const o = new THREE.Mesh(g, x); o.position.set(cx, cy, z); o.castShadow = o.receiveShadow = shadow; G.add(o); return o };
  const uni = m.edge === 'uni', round = m.edge === 'round', polished = round || (m.edge === 'flat' && m.cam === 'triple');
  const bx = x => W / 2 - x, by = y => H / 2 - y; // from "back view, top left" to model space

  // Frame, with the antenna lines printed into its color
  const lines = paint(4, 2048, (g, w, h) => { g.fillStyle = '#fff'; g.fillRect(0, 0, w, h); g.fillStyle = '#8b8385'; for (const y of uni ? [1.62, H - 1.62] : m.front === 'home' ? [.62, H - .62] : [1.35, H - 1.35]) g.fillRect(0, y / H * h - .045 / H * h, w, .09 / H * h) });
  own.push(lines);
  const metal = mat({ color: m.frame, map: lines, metalness: 1, roughness: polished ? .16 : .4, bumpMap: polished ? null : S.grain, bumpScale: .2 });
  const plain = mat({ color: m.frame, metalness: 1, roughness: polished ? .16 : .38, bumpMap: polished ? null : S.grain, bumpScale: .2 });
  const [rf, rb] = uni ? [.2, .34] : round ? [T * .44, T * .46] : m.edge === 'soft' ? [.13, .15] : [.05, .05];
  add(loft(W, H, R, edge(T, rf, rb), { front: true, back: true }), metal);

  // Front glass and its black border
  const fi = uni ? .09 : round ? rf * .62 : rf * .8;
  const fz = F;
  add(loft(W - 2 * fi, H - 2 * fi, R - fi, [[.05, fz + .012], [.02, fz + .008], [0, fz - .03]], { front: true }), S.black);

  // Back
  const skin = mat(m.finish === 'gloss' ? { color: m.color, metalness: .1, roughness: .3, clearcoat: 1, clearcoatRoughness: .03 } : { color: m.color, metalness: uni ? .9 : .55, roughness: uni ? .5 : .46, clearcoat: uni ? 0 : .25, clearcoatRoughness: .5, bumpMap: S.grain, bumpScale: .25 });
  const seam = mat({ color: new THREE.Color(m.color).multiplyScalar(.3), metalness: .6, roughness: .6 });
  if (uni) {
    const gw = W - .8, gt = 4.92, gh = H - gt - .36;
    add(loft(gw + .025, gh + .025, 1.03, [[0, B + .02], [0, B - .003]], { back: true }), seam, 0, by(gt + gh / 2));
    add(loft(gw, gh, 1.02, [[0, B + .02], [0, B - .005], [.012, B - .009]], { back: true }), skin, 0, by(gt + gh / 2));
  } else {
    const i = round ? rb * .6 : rb * .75;
    add(loft(W - 2 * i, H - 2 * i, R - i, [[0, B + .05], [0, B + (round ? .012 : -.002)], [.02, B - .006], [.06, B - .01]], { back: true }), skin);
  }

  // Cameras
  const c = CAMERAS[m.cam] || {};
  let lenses = c.lenses, base = B - .01, ringMat = plain, { flash, lidar, mic } = c;
  if (m.cam === 'plateau') { // rises softly out of the body, then a thin groove and the flat face
    const k = W - 7.19, x = .13, y = .08, w = W - .26, h = 4.68 + k * .1, r = R - .13, rise = .2, soft = .4, cx = 0, cy = by(y + h / 2), p = [[0, B + .08]];
    for (let i = 0; i <= 14; i++) { const t = i / 14; p.push([soft * t, B - rise * (t * t * (3 - 2 * t)) + .03 * (1 - t)]) }
    add(loft(w, h, r, p, { back: true }), plain, cx, cy);
    add(loft(w - .83, h - .83, r - .415, [[0, B - .15], [0, B - rise - .003]], { back: true }), seam, cx, cy);
    add(loft(w - .88, h - .88, r - .44, bevel(B - .15, B - rise - .055, .035), { back: true }), plain, cx, cy);
    base = B - rise - .055;
    lenses = [[1.45, 1.42, .78, .26], [1.45, 3.36, .78, .3], [3.27 + k * .2, 2.39, .78, .38]]; flash = [W - 1.37, 1.38, .33]; mic = [W - 1.37, 2.41, .04]; lidar = [W - 1.37, 3.43, .33];
  } else if (m.cam === 'bar') {
    const w = W - .3, h = 2.5, cy = by(.16 + h / 2);
    add(loft(w, h, 1.2, [[0, B + .04], [.02, B - .1], [.06, B - .19], [.14, B - .24], [.22, B - .25]], { back: true }), skin, 0, cy);
    base = B - .25; lenses = [[1.45, 1.41, .78, .36]]; flash = [W - 1.5, 1.41, .3]; mic = [W - 2.3, 1.41, .04];
  } else if (c.bump) {
    const [x, y, w, h, r] = c.bump, up = m.cam === 'tall' || m.cam === 'wide' ? .1 : .13;
    const glass = mat({ color: m.color, metalness: m.finish === 'gloss' ? .2 : .1, roughness: m.finish === 'gloss' ? .4 : .22, clearcoat: 1, clearcoatRoughness: m.finish === 'gloss' ? .35 : .05 });
    add(loft(w, h, r, [[0, B + .03], [0, B - up + .05], [.02, B - up + .015], [.06, B - up]], { back: true }), m.cam === 'tall' || m.cam === 'wide' ? S.black : glass, bx(x + w / 2), by(y + h / 2));
    base = B - up;
    if (m.cam === 'tall' || m.cam === 'wide') add(loft(w + .08, h + .08, r + .04, [[0, B + .03], [0, B - up + .03], [.03, B - up + .01], [.05, B - up + .01]], { back: true }), plain, bx(x + w / 2), by(y + h / 2));
  }
  const inBump = (x, y) => m.cam === 'plateau' || m.cam === 'bar' || (c.bump && x > c.bump[0] && x < c.bump[0] + c.bump[2] && y > c.bump[1] && y < c.bump[1] + c.bump[3]);
  const face = (g, x, px, py, z) => { const o = add(g, x, bx(px), by(py), z); o.rotation.x = -Math.PI / 2; return o }; // lathe shapes stand up towards the back
  for (const [x, y, r, iris] of lenses) {
    const h = m.cam === 'tall' || m.cam === 'wide' ? .045 : m.cam === 'small' ? .1 : .17, V = (a, b) => new THREE.Vector2(a, b), lip = r * .11;
    face(new THREE.LatheGeometry([V(r + .035, 0), V(r + .012, .012), V(r, .035), V(r, h - .05), V(r - .008, h - .022), V(r - .025, h - .006), V(r - .045, h), V(r - lip, h), V(r - lip - .012, h - .012), V(r - lip - .014, h - .05)], 72), ringMat, x, y, base);
    const under = add(new THREE.CircleGeometry(r * 1.45, 48), S.shade, bx(x + .05), by(y + .08), base - .004, false); under.rotation.y = Math.PI; under.renderOrder = 2;
    const d = add(new THREE.CircleGeometry(r - lip - .01, 64), S.lens[iris], bx(x), by(y), base - h + .016); d.rotation.y = Math.PI;
    const dome = face(new THREE.SphereGeometry(r * iris * .78, 36, 14, 0, Math.PI * 2, 0, Math.PI / 2), S.dome, x, y, base - h + .018); dome.scale.y = .16; dome.castShadow = false;
  }
  const dot = ([x, y, r], k, out = .012) => { const z = inBump(x, y) ? base : B - .01, rim = add(new THREE.CircleGeometry(r + .018, 48), seam, bx(x), by(y), z - .003, false), o = add(new THREE.CircleGeometry(r, 48), k, bx(x), by(y), z - out, false); rim.rotation.y = o.rotation.y = Math.PI; o.receiveShadow = true };
  if (flash) dot(flash, S.flash); if (lidar) dot(lidar, S.black); if (mic) dot(mic, S.dark, .005);

  // Buttons
  const key = (side, y, h, t = .22) => { const o = add(loft(t, h, t / 2, [[0, -.05], [0, .012], [.012, .026], [.03, .032]].map(([i, z]) => [i, -z]), { back: true }), plain, side * W / 2, by(y), 0); o.rotation.y = -side * Math.PI / 2; return o };
  const kh = T * .3, newer = m.ios === 27 && /1[5-8]/.test(m.gen) && !/15|15 Plus$/.test(m.name) || /15 Pro/.test(m.name);
  key(-1, newer ? 3.25 : 3.05, newer ? .72 : .5, kh); key(-1, 4.55, 1.02, kh); key(-1, 6, 1.02, kh); key(1, m.front === 'home' ? 3.5 : 5.2, m.front === 'home' ? 1 : 1.7, kh);
  if (/^1[678]$/.test(m.gen) && !/e$/.test(m.name)) { const o = add(sheet(kh * 1.1, 1.75, kh * .55), plain, W / 2 + .003, by(9.7), 0); o.rotation.y = Math.PI / 2 }

  // Bottom: port, screws, speaker holes
  const low = (w, h, x, k = S.dark) => { const o = add(sheet(w, h, h / 2 - .001), k, x, -H / 2 - .003, 0, false); o.rotation.x = Math.PI / 2 };
  low(/1[5-8]/.test(m.gen) ? .9 : .78, /1[5-8]/.test(m.gen) ? .32 : .24, 0);
  for (const s of [-1, 1]) { low(.13, .13, s * .78); for (let i = 0; i < 5; i++) low(.14, .14, s * (1.15 + i * .25)) }

  // Screen area and what sits on it
  const b = m.b / 10, home = m.front === 'home', sw = W - 2 * b, sh = home ? sw / .5634 : H - 2 * b, z = fz + .014;
  const screen = { w: sw, h: sh, r: home ? .02 : Math.max(.5, R - b * .95), z };
  const over = (g, k, x, y, dz) => { const o = add(g, k, x, y, z + dz, false); o.renderOrder = 20; return o };
  const top = H / 2 - b;
  const flat = own[own.push(new THREE.MeshBasicMaterial({ color: 0, transparent: true })) - 1];
  if (/island/.test(m.front)) {
    const small = m.front === 'island18', w = small ? 1.44 : 2.07, h = small ? .55 : .61; over(sheet(w, h, h / 2 - .001), flat, 0, top - .12 - h / 2 - (small ? .03 : 0), .006);
    over(new THREE.CircleGeometry(.1, 32), S.eye, w / 2 - h / 2, top - .12 - h / 2 - (small ? .03 : 0), .008);
  } else if (/notch/.test(m.front)) { const w = m.front === 'notch13' ? 2.68 : 3.48, h = .54; over(sheet(w, h + .4, .22), flat, 0, top - h / 2 + .2, .006); over(new THREE.CircleGeometry(.1, 32), S.eye, m.front === 'notch13' ? -w / 2 + .45 : w / 2 - .5, top - .25, .008) }
  if (home) { const g = new THREE.TorusGeometry(.55, .018, 12, 72); add(g, S.home, 0, -H / 2 + .86, fz + .014, false); add(sheet(1.05, .1, .049), S.dark, 0, H / 2 - .85, fz + .016, false); add(new THREE.CircleGeometry(.1, 32), S.eye, -1.0, H / 2 - .85, fz + .016, false) }
  else { const o = add(sheet(1.1, .05, .024), S.dark, 0, H / 2 - fi - .05, fz + .016, false); o.renderOrder = 1 }

  return { group: G, screen, sheet, dispose() { G.traverse(o => o.geometry?.dispose()); own.forEach(x => x.dispose()) } };
}

// Large soft lights with a falloff, so metal shows gradients and not hard white blocks
export function studio(renderer) {
  const s = new THREE.Scene(); s.background = new THREE.Color(0x020203);
  const soft = paint(256, 256, (g, S) => { const d = g.createImageData(S, S); for (let y = 0; y < S; y++) for (let x = 0; x < S; x++) { const u = Math.abs(x / S - .5) * 2, v = Math.abs(y / S - .5) * 2, k = Math.pow(Math.max(0, 1 - u ** 3), 1.4) * Math.pow(Math.max(0, 1 - v ** 3), 1.4) * 255, i = (y * S + x) * 4; d.data[i] = d.data[i + 1] = d.data[i + 2] = k; d.data[i + 3] = 255 } g.putImageData(d, 0, 0) }, false);
  const box = (x, y, z, w, h, power, color = 0xffffff) => { const m = new THREE.Mesh(new THREE.PlaneGeometry(w, h), new THREE.MeshBasicMaterial({ map: soft, color: new THREE.Color(color).multiplyScalar(power), side: THREE.DoubleSide, blending: THREE.AdditiveBlending, depthWrite: false, transparent: true })); m.position.set(x, y, z); m.lookAt(0, 0, 0); s.add(m) };
  box(-1, 11, 4, 16, 8, 6.5); box(-11, 2, 3, 6, 16, 7); box(11, 3, 1, 4, 16, 9, 0xe6efff); box(-5, 5, 12, 9, 9, 1.9); box(7, -3, 12, 8, 12, .7, 0xffeadf); box(0, -11, 4, 16, 6, 1.2); box(0, 3, -12, 18, 5, 1.5);
  const g = new THREE.PMREMGenerator(renderer), t = g.fromScene(s, .015).texture; g.dispose(); return t;
}
