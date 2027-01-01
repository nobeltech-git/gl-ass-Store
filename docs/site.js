import * as THREE from './lib/three.module.min.js';

const $ = (s, el = document) => el.querySelector(s), $$ = (s, el = document) => [...el.querySelectorAll(s)];
const clamp = (x, a = 0, b = 1) => Math.min(b, Math.max(a, x)), mix = (a, b, x) => a + (b - a) * x;
const smooth = x => { x = clamp(x); return x * x * x * (x * (x * 6 - 15) + 10) };
const calm = matchMedia('(prefers-reduced-motion: reduce)').matches;
const steps = $$('.step'), copies = steps.map(s => $('.copy', s));

// ---------- Demo videos: steps follow the video, and tapping a step jumps to it ----------
const videos = {};
for (const s of $$('[data-video]')) {
  const v = $('video', s), play = $('.play', s), beats = $$('li', s);
  const o = videos[s.dataset.video] = { v, near: false, paused: calm };
  o.sync = () => { if (o.near && !o.paused) v.play().catch(() => { o.paused = true; label() }); else v.pause() };
  const label = () => play.textContent = o.paused ? 'Play' : 'Pause';
  play.onclick = () => { o.paused = !o.paused; o.sync(); label() };
  const mark = () => { let n = 0; beats.forEach((b, i) => { if (v.currentTime >= +b.dataset.t - .05) n = i }); beats.forEach((b, i) => b.classList.toggle('on', i === n)) };
  beats.forEach(b => b.firstElementChild.onclick = () => { v.currentTime = +b.dataset.t; mark() });
  // Load the whole file first, so jumping works on hosts that cannot send part of a file
  const src = $$('source', v).find(x => v.canPlayType(x.type === 'video/mp4' ? 'video/mp4; codecs="avc1.640028"' : x.type)) || $('source', v);
  fetch(src.src).then(r => r.ok ? r.blob() : Promise.reject(r.status)).then(b => { const t = v.currentTime; v.src = URL.createObjectURL(b); v.currentTime = t; o.sync() }).catch(() => {});
  v.addEventListener('timeupdate', mark); v.addEventListener('seeked', mark); mark(); label();
}

let glass = 1;
$('#glass').onclick = e => {
  const on = e.currentTarget.getAttribute('aria-checked') !== 'true';
  e.currentTarget.setAttribute('aria-checked', on); glass = on ? 1 : 0;
  steps[4].querySelector('img').src = on ? 'img/glass.jpg' : 'img/flat.jpg';
};

// ---------- The phone. 1 unit = 1 cm: 7.19 x 15.0 x 0.875, as on Apple's spec sheet ----------
function rounded(w, h, r) {
  const s = new THREE.Shape(), x = w / 2, y = h / 2, k = r * .45; // slightly squarer than a circle, like Apple's corners
  s.moveTo(-x + r, -y); s.lineTo(x - r, -y); s.bezierCurveTo(x - k, -y, x, -y + k, x, -y + r);
  s.lineTo(x, y - r); s.bezierCurveTo(x, y - k, x - k, y, x - r, y);
  s.lineTo(-x + r, y); s.bezierCurveTo(-x + k, y, -x, y - k, -x, y - r);
  s.lineTo(-x, -y + r); s.bezierCurveTo(-x, -y + k, -x + k, -y, -x + r, -y);
  return s;
}
function slab(w, h, d, r, bevel, mat) {
  const g = new THREE.ExtrudeGeometry(rounded(w - bevel * 2, h - bevel * 2, r - bevel), { depth: d - bevel * 2, bevelEnabled: true, bevelSize: bevel, bevelThickness: bevel, bevelSegments: 10, curveSegments: 28 });
  g.translate(0, 0, -(d - bevel * 2) / 2);
  return new THREE.Mesh(g, mat);
}
function plate(w, h, r, mat) {
  const g = new THREE.ShapeGeometry(rounded(w, h, r), 28), p = g.attributes.position, uv = g.attributes.uv;
  for (let i = 0; i < p.count; i++) uv.setXY(i, p.getX(i) / w + .5, p.getY(i) / h + .5);
  return new THREE.Mesh(g, mat);
}

function buildPhone(aniso) {
  const phone = new THREE.Group(), add = (m, x = 0, y = 0, z = 0) => { m.position.set(x, y, z); phone.add(m); return m };
  const metal = new THREE.MeshStandardMaterial({ color: 0x8fadc4, metalness: 1, roughness: .34 });
  const backGlass = new THREE.MeshPhysicalMaterial({ color: 0x86a6bf, metalness: .55, roughness: .42, clearcoat: .5, clearcoatRoughness: .35 });
  const black = new THREE.MeshPhysicalMaterial({ color: 0x020203, roughness: .12, clearcoat: 1, clearcoatRoughness: .05 });
  const ring = new THREE.MeshStandardMaterial({ color: 0xa9c0d2, metalness: 1, roughness: .2 });
  const dark = new THREE.MeshStandardMaterial({ color: 0x0b0d12, metalness: .6, roughness: .35 });
  const T = .875, F = T / 2, B = -T / 2;

  phone.add(slab(7.19, 15, T, 1.28, .2, metal));
  add(plate(7.0, 14.81, 1.2, black), 0, 0, F + .004);

  // Side buttons, and the antenna lines of the aluminium body
  const btn = (x, y, h) => add(slab(.1, h, .26, .05, .03, metal), x, y, 0);
  btn(-3.6, 4.15, .75); btn(-3.6, 2.75, 1.15); btn(-3.6, 1.3, 1.15); btn(3.6, 2.35, 1.85); btn(3.585, -2.1, 1.6);

  // Back: glass panel, full-width camera plateau, three lenses
  const turn = m => { m.rotation.y = Math.PI; return m };
  add(turn(plate(6.25, 9.2, .95, backGlass)), 0, -2.05, B - .006);
  add(slab(6.78, 4.0, .34, 1.12, .13, metal), 0, 5.12, B - .1);
  const P = B - .27, cyl = (r, d, mat, x, y, z) => { const m = add(new THREE.Mesh(new THREE.CylinderGeometry(r, r, d, 64), mat), x, y, z); m.rotation.x = Math.PI / 2; return m };
  const coat = new THREE.MeshPhysicalMaterial({ color: 0x0a1020, roughness: .04, metalness: .3, clearcoat: 1, clearcoatRoughness: .02, iridescence: 1, iridescenceIOR: 1.8 });
  for (const [x, y] of [[2.28, 6.05], [2.28, 4.1], [.5, 5.08]]) {
    cyl(.86, .2, ring, x, y, P - .06); cyl(.77, .22, black, x, y, P - .065);
    for (const [r, z] of [[.6, .18], [.44, .182]]) { const t = add(new THREE.Mesh(new THREE.TorusGeometry(r, .022, 12, 64), dark), x, y, P - z); t.material = dark }
    const lens = add(new THREE.Mesh(new THREE.SphereGeometry(.34, 40, 20, 0, Math.PI * 2, 0, Math.PI / 2), coat), x, y, P - .165); lens.rotation.x = -Math.PI / 2; lens.scale.y = .2;
  }
  cyl(.3, .03, new THREE.MeshStandardMaterial({ color: 0xfff6e0, roughness: .35, emissive: 0x3a3428 }), -2.35, 6.15, P - .005);
  cyl(.3, .03, black, -2.35, 4.05, P - .005);
  cyl(.06, .03, dark, -2.35, 5.1, P - .005);

  // Screens are stacked and faded into each other
  const load = new THREE.TextureLoader(), prep = t => { t.colorSpace = THREE.SRGBColorSpace; t.anisotropy = aniso; return t };
  const screen = new THREE.Group(); phone.add(screen);
  const layer = (t, i) => { const m = plate(6.69, 14.54, 1.03, new THREE.MeshBasicMaterial({ map: prep(t), transparent: true, opacity: 0, toneMapped: false, depthWrite: false })); m.position.z = F + .012; m.renderOrder = i + 1; screen.add(m); return m };
  const img = n => load.load(`img/${n}.jpg`);
  const vid = n => { const t = new THREE.VideoTexture(videos[n].v); t.generateMipmaps = false; return t };
  const L = { welcome: layer(img('welcome'), 0), setup: layer(vid('setup'), 1), home: layer(img('home'), 2), install: layer(vid('install'), 3), flat: layer(img('flat'), 4), glass: layer(img('glass'), 5), done: layer(img('installed'), 6) };
  const island = plate(1.75, .52, .26, new THREE.MeshBasicMaterial({ color: 0, transparent: true })); island.position.set(0, 6.72, F + .016); island.renderOrder = 20; phone.add(island);
  return { phone, L };
}

// Softboxes around the phone give the metal something to reflect
function studio(renderer) {
  const s = new THREE.Scene(); s.background = new THREE.Color(0x050608);
  const box = (x, y, z, w, h, power, color = 0xffffff) => { const m = new THREE.Mesh(new THREE.PlaneGeometry(w, h), new THREE.MeshBasicMaterial({ color: new THREE.Color(color).multiplyScalar(power), side: THREE.DoubleSide })); m.position.set(x, y, z); m.lookAt(0, 0, 0); s.add(m) };
  box(0, 9, 2, 12, 5, 7); box(-9, 1, 3, 3, 12, 8); box(9, 2, 4, 2.5, 11, 6, 0xcfe4ff); box(3, 3, 11, 7, 4, 2.2); box(-4, -7, 6, 9, 2, 1.5, 0x9cc8ff); box(0, 2, -11, 14, 3, 1.5);
  const g = new THREE.PMREMGenerator(renderer), t = g.fromScene(s, .03).texture; g.dispose(); return t;
}

// ---------- Scroll story ----------
// turn: 180 = back. The phone flips between "No jailbreak" and the setup.
const POSES = [
  { turn: 212, tip: 6, lean: -7, size: .94, y: 0 },
  { turn: 156, tip: -12, lean: 9, size: 1.5, y: -3.4 },
  { turn: -17, tip: 3, lean: 0, size: 1, y: 0 },
  { turn: -13, tip: 2, lean: 0, size: 1, y: 0 },
  { turn: 20, tip: 5, lean: -3, size: 1.06, y: 0 },
  { turn: -24, tip: 4, lean: 4, size: 1, y: 0 },
];
let tops = [], ends = [];
function measure() { tops = steps.map(s => s.offsetTop + s.parentElement.offsetTop); ends = steps.map((s, i) => tops[i] + s.offsetHeight) }
function place(y, vh) { // 0…5; rests on whole numbers while a part's text is pinned
  for (let i = 0; i < steps.length - 1; i++) { const from = ends[i] - vh, to = tops[i + 1]; if (y < to) return i + clamp((y - from) / (to - from || 1)) }
  return steps.length - 1;
}

function start() {
  const canvas = $('canvas'), renderer = new THREE.WebGLRenderer({ canvas, antialias: true, alpha: true, powerPreference: 'high-performance' });
  renderer.toneMapping = THREE.ACESFilmicToneMapping;
  const scene = new THREE.Scene(), cam = new THREE.PerspectiveCamera(24, 1, 1, 200);
  scene.environment = studio(renderer);
  const key = new THREE.DirectionalLight(0xffffff, 1.2); key.position.set(-4, 8, 10); scene.add(key);
  const { phone, L } = buildPhone(renderer.capabilities.getMaxAnisotropy()); scene.add(phone);
  window.addEventListener('pagehide', () => renderer.setAnimationLoop(null));
  window.addEventListener('pageshow', e => e.persisted && renderer.setAnimationLoop(frame));

  let W = 0, H = 0, now = -1, gl = 1, last = 0, px = 0, py = 0, mx = 0, my = 0;
  const resize = () => {
    const w = canvas.clientWidth, h = canvas.clientHeight; measure();
    if (w === W && h === H) return; W = w; H = h;
    renderer.setPixelRatio(Math.min(devicePixelRatio, 2)); renderer.setSize(w, h, false);
    cam.aspect = w / h; cam.updateProjectionMatrix();
  };
  new ResizeObserver(resize).observe(canvas); new ResizeObserver(resize).observe($('.story')); resize();
  if (!calm && matchMedia('(pointer:fine)').matches) addEventListener('pointermove', e => { px = e.clientX / innerWidth - .5; py = e.clientY / innerHeight - .5 });

  const target = () => place(scrollY, innerHeight);
  now = target();
  function frame(t) {
    const dt = Math.min(.05, (t - last) / 1000); last = t;
    if (scrollY > ends.at(-1) + 50) { for (const o of Object.values(videos)) if (o.near) { o.near = false; o.sync() } return }
    const to = target(), ease = calm ? 1 : 1 - Math.exp(-dt * 9); now = Math.abs(to - now) < 1e-4 ? to : mix(now, to, ease);
    gl = mix(gl, glass, calm ? 1 : 1 - Math.exp(-dt * 10)); mx = mix(mx, px, ease * .5); my = mix(my, py, ease * .5);

    const i = Math.min(Math.floor(now), POSES.length - 2), f = smooth(now - i), a = POSES[i], b = POSES[i + 1], p = k => mix(a[k], b[k], f);
    const sway = calm ? 0 : Math.sin(t / 1900), D = Math.PI / 180, narrow = W < 761;
    phone.rotation.set((p('tip') + sway * 1.2 + my * 6) * D, (p('turn') + Math.cos(t / 2300) * (calm ? 0 : 2.5) + mx * 12) * D, p('lean') * D);
    // Distance at which the phone fills the wanted part of the screen's height
    const fill = narrow ? .56 : Math.min(.78, .78 * W / H / 1.15), span = 15 / fill, z = span / 2 / Math.tan(cam.fov / 2 * D);
    cam.position.set(0, 0, z); const vis = span * cam.aspect, s = narrow ? mix(1, p('size'), .6) : p('size');
    phone.scale.setScalar(s); phone.position.set(narrow ? 0 : vis * .235, (narrow ? span * .1 : span * -.035) + p('y') * (narrow ? .6 : 1) + sway * .08, 0);

    // What the screen shows
    const ready = n => videos[n].v.readyState > 1 ? 1 : 0;
    const set = (m, o) => { m.material.opacity = o; m.visible = o > .003 };
    const past = n => smooth((now - n + .6) * 3.5);
    set(L.welcome, 1); set(L.setup, ready('setup')); set(L.home, past(3)); set(L.install, past(3) * ready('install'));
    set(L.flat, past(4)); set(L.glass, past(4) * gl); set(L.done, past(5));
    const near = { setup: now > 1.45 && now < 2.6, install: now > 2.4 && now < 3.6 };
    for (const n in near) if (videos[n].near !== near[n]) { videos[n].near = near[n]; if (near[n] && !videos[n].paused) videos[n].v.currentTime = 0; videos[n].sync() }

    copies.forEach((c, n) => { const o = clamp(1 - Math.abs(now - n) * 2.6), k = +o.toFixed(3); if (c.k === k) return; c.k = k; c.style.opacity = k; c.style.filter = k < 1 && !calm ? `blur(${((1 - k) * 14).toFixed(1)}px)` : ''; c.style.visibility = k ? 'visible' : 'hidden' });
    renderer.render(scene, cam);
  }
  renderer.setAnimationLoop(frame);
}

try { start() } catch (e) {
  console.warn('3D is not available, showing flat screens', e);
  document.documentElement.classList.add('flat'); copies.forEach(c => c.removeAttribute('style'));
  const io = new IntersectionObserver(es => es.forEach(e => { const o = Object.values(videos).find(o => o.v === e.target); o.near = e.isIntersecting; o.sync() }), { threshold: .4 });
  Object.values(videos).forEach(o => io.observe(o.v));
}
