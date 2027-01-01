import * as THREE from './lib/three.module.min.js';
import { MODELS, buildPhone, studio } from './phones.js';

const $ = (s, el = document) => el.querySelector(s), $$ = (s, el = document) => [...el.querySelectorAll(s)];
const clamp = (x, a = 0, b = 1) => Math.min(b, Math.max(a, x)), mix = (a, b, x) => a + (b - a) * x;
const smooth = x => { x = clamp(x); return x * x * x * (x * (x * 6 - 15) + 10) };
const calm = matchMedia('(prefers-reduced-motion: reduce)').matches, root = document.documentElement;
const steps = $$('.step'), copies = steps.map(s => $('.copy', s));

// ---------- Which iPhone ----------
const KEY = 'glassstore-iphone', picker = $('#picker'), go = $('#go');
let model = MODELS[0], chosen = null, onModel = () => {}; // model = what is shown, chosen = what the visitor confirmed
try { chosen = MODELS.find(m => m.id === localStorage.getItem(KEY)) || null } catch { }
if (chosen) model = chosen;
// Screens: n = iOS 26 look, o = iOS 18 look · t = tall, s = short with a Home button
const look = m => `${m.ios < 26 ? 'o' : 'n'}-${m.front === 'home' ? 's' : 't'}`;

function fill(m) {
  const now = m.ios >= 27, text = {
    name: m.name.replace(/ \((\d..) generation\)/, ' ($1 gen)'), ios: m.ios,
    iosLine: `iOS ${m.ios}`, look: m.ios >= 26 ? 'Liquid Glass with iOS 26 or later, or solid' : 'Solid, because Liquid Glass needs iOS 26',
    pair: now ? 'Right on the phone with iOS 27. On older versions, with a pairing file.' : 'With a pairing file that you make on a computer once.',
    pairShort: now ? 'On the phone with iOS 27, or with a pairing file' : 'With a pairing file from a computer',
    computer: now ? `Not with iOS 27, which your ${m.name} can run: GlassStore pairs right on the phone. On older versions you make a pairing file on a computer once.` : `Once. Pairing without a file needs iOS 27, and your ${m.name} stops at iOS ${m.ios}. You make a pairing file on a computer and import it.`,
  };
  for (const e of $$('[data-f]')) e.textContent = text[e.dataset.f];
  root.classList.toggle('is-old', m.ios < 26);
}

$('#models').innerHTML = [...new Set(MODELS.map(m => m.gen))].map(g => `<div class="gen" role="group" aria-label="iPhone ${g}"><span aria-hidden="true">${g}</span><div>${MODELS.filter(m => m.gen === g).map(m => `<label><input type="radio" name="iphone" value="${m.id}" aria-label="${m.name}"><span>${m.short === g ? 'iPhone ' + g : m.short}</span></label>`).join('')}</div></div>`).join('');
const label = m => { go.disabled = !m; go.textContent = m ? `Continue with ${m.name.replace(/ \((\d..) generation\)/, ' $1 gen')}` : 'Pick one to continue' };
function openPicker() {
  root.classList.add('picking'); const r = chosen && $(`#models input[value="${chosen.id}"]`); if (r) r.checked = true;
  label(chosen); if (!picker.open) picker.showModal(); if (r) r.closest('.gen').scrollIntoView({ block: 'center' });
}
$('#models').addEventListener('change', e => { model = MODELS.find(m => m.id === e.target.value); label(model); onModel(true) });
picker.addEventListener('cancel', e => { if (!chosen) e.preventDefault() });
picker.addEventListener('close', () => {
  if (picker.returnValue === 'ok') { chosen = model; try { localStorage.setItem(KEY, chosen.id) } catch { } }
  picker.returnValue = '';
  if (!chosen) return openPicker(); // no way around it the first time
  const back = model !== chosen; model = chosen; root.classList.remove('picking'); fill(model); media(); if (back) onModel(true);
});
go.value = 'ok'; $('#repick').onclick = openPicker; fill(model);

// ---------- Demo videos: the line follows the video, and tapping a step jumps to it ----------
const videos = {}, blobs = {};
const type = document.createElement('video').canPlayType('video/mp4; codecs="avc1.640028"') ? 'mp4' : 'webm';
for (const s of $$('[data-video]')) {
  const v = $('video', s), play = $('.play', s), beats = $$('li', s), line = $('.beats', s);
  const o = videos[s.dataset.video] = { v, near: false, paused: calm, src: '' };
  const label = () => play.textContent = o.paused ? 'Play' : 'Pause';
  o.sync = () => { if (o.near && !o.paused) v.play().catch(e => { if (e.name === 'NotAllowedError') { o.paused = true; label() } }); else v.pause() };
  // The whole file is loaded first, so jumping works on hosts that cannot send part of a file
  o.load = name => { const url = `video/${name}.${type}`; if (o.src === url) return; o.src = url; (blobs[url] ||= fetch(url).then(r => r.ok ? r.blob() : Promise.reject(r.status)).then(b => URL.createObjectURL(b))).catch(() => { delete blobs[url]; return url }).then(u => { if (o.src === url) { v.src = u; o.sync() } }) };
  play.onclick = () => { o.paused = !o.paused; o.sync(); label() };
  o.mark = () => {
    let n = 0; const t = v.currentTime, T = beats.map(b => +b.dataset.t); T.forEach((x, i) => { if (t >= x - .05) n = i });
    beats.forEach((b, i) => b.classList.toggle('on', i === n));
    const end = T[n + 1] ?? (v.duration || T[n] + 3), f = clamp((t - T[n]) / (end - T[n])), li = beats[n], H = line.clientHeight || 1;
    line.style.setProperty('--at', clamp((li.offsetTop + li.offsetHeight * f) / H).toFixed(4));
  };
  beats.forEach(b => b.firstElementChild.onclick = () => { v.currentTime = +b.dataset.t; o.mark() });
  for (const e of ['timeupdate', 'seeked', 'loadeddata']) v.addEventListener(e, o.mark);
  label(); o.mark();
}
let glass = 1;
function media() { // flat pictures and videos for the chosen phone
  const k = look(model); for (const n in videos) { videos[n].v.poster = `img/${n === 'setup' ? 'welcome' : 'home'}-${k}.jpg`; videos[n].load(`${n}-${k}`) }
  $('#look img').src = `img/${glass ? 'glass' : 'flat'}-${k}.jpg`; $('#fresh img').src = `img/installed-${k}.jpg`;
}
$('#glass').onclick = e => { glass = glass ? 0 : 1; e.currentTarget.setAttribute('aria-checked', !!glass); media() };
if (chosen) media(); else openPicker();

// ---------- Scroll story. turn: 180 = back. The phone flips between the second part and the setup ----------
const POSES = [
  { turn: 209, tip: 7, lean: -7, size: .97, y: 0 },
  { turn: 150, tip: 9, lean: 8, size: 1.6, y: -4 },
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
  renderer.toneMapping = THREE.LinearToneMapping; renderer.toneMappingExposure = .82;
  renderer.shadowMap.enabled = true; renderer.shadowMap.type = THREE.PCFSoftShadowMap;
  const scene = new THREE.Scene(), cam = new THREE.PerspectiveCamera(20, 1, 1, 300), D = Math.PI / 180;
  scene.environment = studio(renderer);
  const key = new THREE.DirectionalLight(0xffffff, 1), sc = key.shadow.camera; key.position.set(-7, 12, 14); key.castShadow = true;
  key.shadow.mapSize.setScalar(innerWidth < 761 ? 1024 : 2048); key.shadow.radius = 5; key.shadow.normalBias = .02; sc.left = sc.bottom = -13; sc.right = sc.top = 13; sc.near = 1; sc.far = 60;
  const holder = new THREE.Group(); scene.add(holder, key, key.target);

  // Screens are stacked and faded into each other
  const loader = new THREE.TextureLoader(), cache = {}, aniso = renderer.capabilities.getMaxAnisotropy();
  const pic = (n, k) => cache[n + k] ||= (() => { const t = loader.load(`img/${n}-${k}.jpg`); t.colorSpace = THREE.SRGBColorSpace; t.anisotropy = aniso; return t })();
  const film = {}; for (const n in videos) { const t = film[n] = new THREE.VideoTexture(videos[n].v); t.colorSpace = THREE.SRGBColorSpace; t.generateMipmaps = false }
  const mats = {}; for (const n of ['welcome', 'setup', 'home', 'install', 'flat', 'glass', 'installed']) mats[n] = new THREE.MeshBasicMaterial({ transparent: true, opacity: 0, toneMapped: false, depthWrite: false, map: film[n] || null });
  let phone = null, spin = 0;
  const use = m => {
    if (phone) { holder.remove(phone.group); phone.dispose() }
    phone = buildPhone(m); const { w, h, r, z } = phone.screen, k = look(m), g = phone.sheet(w, h, r);
    Object.keys(mats).forEach((n, i) => { if (!film[n]) { mats[n].map = pic(n, k); mats[n].needsUpdate = true } const o = new THREE.Mesh(g, mats[n]); o.position.z = z; o.renderOrder = i + 3; phone.group.add(o) });
    holder.add(phone.group);
  };
  use(model); onModel = turn => { use(model); if (turn && !calm) spin = 1 };
  window.addEventListener('pagehide', () => renderer.setAnimationLoop(null));
  window.addEventListener('pageshow', e => e.persisted && renderer.setAnimationLoop(frame));

  let W = 0, H = 0, now = 0, gl = 1, last = 0, px = 0, py = 0, mx = 0, my = 0, pick = root.classList.contains('picking') ? 1 : 0;
  const resize = () => {
    const w = canvas.clientWidth, h = canvas.clientHeight; measure();
    if (w === W && h === H || !w) return; W = w; H = h;
    renderer.setPixelRatio(Math.min(devicePixelRatio, 2)); renderer.setSize(w, h, false); cam.aspect = w / h; cam.updateProjectionMatrix();
  };
  new ResizeObserver(resize).observe(canvas); new ResizeObserver(resize).observe($('.story')); resize();
  if (!calm && matchMedia('(pointer:fine)').matches) addEventListener('pointermove', e => { px = e.clientX / innerWidth - .5; py = e.clientY / innerHeight - .5 });

  const target = () => place(scrollY, innerHeight);
  now = target();
  function frame(t) {
    const dt = Math.min(.05, (t - last) / 1000), picking = root.classList.contains('picking'); last = t;
    if (!picking && scrollY > ends.at(-1) + 50) { for (const o of Object.values(videos)) if (o.near) { o.near = false; o.sync() } return }
    const to = target(), e = k => calm ? 1 : 1 - Math.exp(-dt * k); now = Math.abs(to - now) < 1e-4 ? to : mix(now, to, e(9));
    gl = mix(gl, glass, e(10)); mx = mix(mx, px, e(4)); my = mix(my, py, e(4)); pick = mix(pick, picking ? 1 : 0, e(6)); spin = mix(spin, 0, e(4.5));

    const i = Math.min(Math.floor(now), POSES.length - 2), f = smooth(now - i), a = POSES[i], b = POSES[i + 1];
    const gate = { turn: 205, tip: 5, lean: 0, size: .96, y: 0 }, p = k => mix(mix(a[k], b[k], f), gate[k], pick);
    const sway = calm ? 0 : Math.sin(t / 1900), narrow = W < 761;
    holder.rotation.set((p('tip') + sway * 1.2 + my * 7) * D, (p('turn') + spin * 300 + Math.cos(t / 2300) * (calm ? 0 : 2.5) + mx * 14) * D, p('lean') * D);
    // Distance at which a 15 cm phone fills the wanted part of the screen's height; bigger iPhones really look bigger
    const fill = narrow ? mix(.56, .33, pick) : Math.min(.78, .78 * W / H / 1.15), span = 15 / fill, s = narrow ? mix(1, p('size'), .45) : p('size');
    cam.position.set(0, 0, span / 2 / Math.tan(cam.fov / 2 * D)); const vis = span * cam.aspect;
    holder.scale.setScalar(s); holder.position.set(narrow ? 0 : vis * .24, (narrow ? span * mix(.1, .31, pick) : span * mix(-.035, 0, pick)) + p('y') * (narrow ? .6 : 1) + sway * .08, 0);
    key.target.position.copy(holder.position); key.position.set(holder.position.x - 7, holder.position.y + 12, 14);

    // What the screen shows
    const ready = n => videos[n].v.readyState > 1 ? 1 : 0, set = (n, o) => { mats[n].opacity = o; mats[n].visible = o > .003 }, past = n => smooth((now - n + .6) * 3.5);
    set('welcome', 1); set('setup', ready('setup')); set('home', past(3)); set('install', past(3) * ready('install')); set('flat', past(4)); set('glass', past(4) * gl); set('installed', past(5));
    const near = { setup: !picking && now > 1.45 && now < 2.6, install: !picking && now > 2.4 && now < 3.6 };
    for (const n in near) { const o = videos[n]; if (o.near !== near[n]) { o.near = near[n]; if (near[n] && !o.paused) o.v.currentTime = 0; o.sync() } if (o.near && !o.paused) o.mark() }

    copies.forEach((c, n) => { const o = clamp(1 - Math.abs(now - n) * 2.6), k = +o.toFixed(3); if (c.k === k) return; c.k = k; c.style.opacity = k; c.style.filter = k < 1 && !calm ? `blur(${((1 - k) * 12).toFixed(1)}px)` : ''; c.style.visibility = k ? 'visible' : 'hidden' });
    renderer.render(scene, cam);
  }
  renderer.setAnimationLoop(frame);
}

try { start() } catch (e) {
  console.warn('3D is not available, showing flat screens', e);
  root.classList.add('flat'); copies.forEach(c => c.removeAttribute('style'));
  const io = new IntersectionObserver(es => es.forEach(e => { const o = Object.values(videos).find(o => o.v === e.target); o.near = e.isIntersecting; o.sync() }), { threshold: .4 });
  Object.values(videos).forEach(o => io.observe(o.v));
}
