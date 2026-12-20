// Luster on the web: drop an SVG, pick the metal, the lighting and the lines,
// set how the badge rests, turns and comes on, and export a GLB. The badge
// is minted and drawn here, in the browser.
import '@famio/luster/view';
import { Luster } from '@famio/luster';
import { lang, t } from './strings.js';
import { setUpStudioEditor } from './studio-editor.js';

const $ = (id) => document.getElementById(id);
const view = $('view');
const stage = $('stage');
const exportButton = $('export');

document.documentElement.lang = lang;
for (const element of document.querySelectorAll('[data-text]')) element.textContent = t[element.dataset.text];
for (const element of document.querySelectorAll('[data-label]')) element.setAttribute('aria-label', t[element.dataset.label]);

/** The file on stage, as the caption shows it. */
let fileName = '';
/** The last badge struck: what export writes, even after a later document
 *  fails, as the stage keeps showing it; named for the file it came from. */
let badge = null;
let badgeName = '';
let metal = 'gold';
let exporting = false;
/** Counts the files asked for, so one read late gives way to a later one. */
let opened = 0;
const metals = Luster.metals();
// Heard of by the export that needs them.
metals.catch(() => {});
view.setAttribute('aria-label', t.badge);

// Metal

for (const choice of document.querySelectorAll('input[name="metal"]')) {
  choice.onchange = () => (view.metal = metal = choice.value);
}
view.metal = metal;

// Lighting and lines

setUpStudioEditor({ view, stage, t });
$('metal-lines').onchange = (e) => (view.metalLines = e.target.checked);

// Angle: the pose the badge rests at, in degrees here and radians to the
// view. Untouched, the view keeps the engine's, which the sliders show.

const tilt = $('tilt');
const spin = $('spin');
const degrees = (radians) => (radians * 180) / Math.PI;
const radians = (degrees) => (degrees * Math.PI) / 180;
// Within the limit a drag has.
tilt.min = -31;
tilt.max = 31;
spin.min = -180;
spin.max = 180;
for (const slider of [tilt, spin]) slider.step = 1;
/** Whether the sliders have been moved off the engine's pose, in the whole
 *  degrees they show it in. */
let angleMoved = false;
let restingDegrees = { tilt: 7, spin: -20 };
const offRest = () => Number(tilt.value) !== restingDegrees.tilt || Number(spin.value) !== restingDegrees.spin;

const signed = (value) => (value > 0 ? `+${value}` : value < 0 ? `\u2212${-value}` : '0');

function showAngle() {
  $('tilt-value').textContent = `${signed(Number(tilt.value))}°`;
  $('spin-value').textContent = `${signed(Number(spin.value))}°`;
  $('angle-reset').hidden = !angleMoved;
}

/** The sliders at the view's pose, while they have not been moved. */
function syncAngle() {
  if (angleMoved) return;
  restingDegrees = { tilt: Math.round(degrees(view.restingTilt)), spin: Math.round(degrees(view.restingSpin)) };
  tilt.value = restingDegrees.tilt;
  spin.value = restingDegrees.spin;
  showAngle();
}

// Back on the engine's pose, the view is left to keep its own.
tilt.oninput = () => {
  angleMoved = offRest();
  view.restingTilt = angleMoved ? radians(Number(tilt.value)) : null;
  if (!angleMoved) view.restingSpin = null;
  showAngle();
};
spin.oninput = () => {
  angleMoved = offRest();
  view.restingSpin = angleMoved ? radians(Number(spin.value)) : null;
  if (!angleMoved) view.restingTilt = null;
  showAngle();
};
$('angle-reset').onclick = () => {
  angleMoved = false;
  view.restingTilt = null;
  view.restingSpin = null;
  syncAngle();
};
// The engine's pose, until the view has the studio to say its own.
tilt.value = restingDegrees.tilt;
spin.value = restingDegrees.spin;
showAngle();

// Motion: turning on its own, how fast, and which way the face moves.

const speed = $('speed');
speed.min = 0.15;
speed.max = 2.5;
speed.step = 0.05;
// The engine's: about once in twelve seconds.
speed.value = 0.5;
let direction = 1;

function turnOnItsOwn() {
  const on = $('auto-rotate').checked;
  view.autoRotateSpeed = direction * Number(speed.value);
  view.autoRotate = on;
  $('speed-value').textContent = t.perTurn(Math.round((2 * Math.PI) / Number(speed.value)));
  $('motion-settings').classList.toggle('off', !on);
  for (const input of $('motion-settings').querySelectorAll('input')) input.disabled = !on;
}

$('auto-rotate').onchange = turnOnItsOwn;
speed.oninput = turnOnItsOwn;
for (const choice of document.querySelectorAll('input[name="direction"]')) {
  choice.onchange = () => {
    direction = Number(choice.value);
    turnOnItsOwn();
  };
}
turnOnItsOwn();

// Entrance: how a new badge comes on. A new one plays at once on the badge
// on screen; Replay plays it again.

const entrance = $('entrance');
const duration = $('duration');
const reducedMotion = matchMedia('(prefers-reduced-motion: reduce)');

function showEntrance() {
  const none = entrance.value === 'none';
  duration.disabled = none;
  $('duration-value').textContent = t.seconds(Number(duration.value).toFixed(1));
  $('replay').disabled = none || !badge || reducedMotion.matches;
}

entrance.onchange = () => {
  view.entrance = entrance.value;
  showEntrance();
};
duration.oninput = () => {
  view.entranceDuration = Number(duration.value);
  showEntrance();
};
// The same entrance set again plays again.
$('replay').onclick = () => (view.entrance = entrance.value);
view.entrance = entrance.value;
view.entranceDuration = Number(duration.value);
showEntrance();

function showReducedMotion() {
  $('reduced-motion').hidden = !reducedMotion.matches;
  showEntrance();
}
reducedMotion.addEventListener('change', showReducedMotion);
showReducedMotion();

// Opening

const pick = $('pick');
// An image type in accept has a phone offer its photos and camera first, and
// neither holds an SVG. iOS also files an SVG as XML; Android shows one only
// when any file will do, and `open` turns away the rest. iPadOS reads as a Mac
// but for its touch points.
const agent = navigator.userAgent;
if (/iPhone|iPad|iPod/.test(agent) || (/Macintosh/.test(agent) && navigator.maxTouchPoints > 1)) {
  pick.accept = 'application/xml,text/xml';
} else if (/Android/.test(agent)) {
  pick.accept = 'application/octet-stream';
}
$('open').onclick = () => pick.click();
pick.onchange = () => {
  if (pick.files[0]) open(pick.files[0]);
  // The same file again is a change too.
  pick.value = '';
};

async function open(file) {
  const mine = ++opened;
  if (!(file.type === 'image/svg+xml' || /\.svg$/i.test(file.name))) {
    return alert(t.cannotOpen, t.notSvg(file.name));
  }
  let bytes;
  try {
    bytes = new Uint8Array(await file.arrayBuffer());
  } catch (e) {
    if (mine !== opened) return;
    $('file').textContent = caption(file.name, true);
    return alert(t.cannotOpen, e.message);
  }
  if (mine === opened) show(bytes, file.name);
}

function show(bytes, name) {
  fileName = name;
  $('file').textContent = name;
  $('placeholder').hidden = true;
  view.source = bytes;
}

// ?studio opens the studio editor on a sample badge, for trying it out.
if (new URLSearchParams(location.search).has('studio')) {
  fetch('/samples/fuji.svg')
    .then((r) => r.arrayBuffer())
    .then((b) => !fileName && show(new Uint8Array(b), 'fuji.svg'))
    .catch(() => {});
}

view.addEventListener('statechange', ({ detail }) => {
  if (detail.state === 'ready') {
    badge = detail.badge;
    badgeName = fileName;
    $('file').textContent = fileName;
    syncAngle();
  } else if (detail.state === 'failed') {
    if (fileName) $('file').textContent = caption(fileName, true);
    alert(t.cannotMake, detail.error?.message ?? '');
  }
  settleExport();
  showEntrance();
});

/** Export writes the badge on stage, and none while another is being struck
 *  in its place. */
function settleExport() {
  exportButton.disabled = !badge || exporting || view.state === 'minting';
}

function caption(name, failed) {
  return failed ? `${name}  (${t.unreadable})` : name;
}

// Dropping

const carriesSvg = (e) => [...e.dataTransfer.types].some((type) => type === 'Files' || type === 'image/svg+xml' || type === 'text/plain');
/** A link or text dragged within the page is not dropped on the stage. */
let draggingHere = false;
document.addEventListener('dragstart', () => (draggingHere = true));
document.addEventListener('dragend', () => (draggingHere = false));

window.addEventListener('dragover', (e) => {
  if (draggingHere || !carriesSvg(e)) return;
  e.preventDefault();
  e.dataTransfer.dropEffect = 'copy';
  stage.classList.add('dropping');
});
window.addEventListener('dragleave', (e) => {
  // Leaving the window, not one element for another; Safari names no
  // element either way, so the pointer has to be outside too.
  const outside = e.clientX <= 0 || e.clientY <= 0 || e.clientX >= innerWidth || e.clientY >= innerHeight;
  if (!e.relatedTarget && outside) stage.classList.remove('dropping');
});
// A drag given up with Escape ends with neither; the pointer moves again.
window.addEventListener('mousemove', () => stage.classList.remove('dropping'));
window.addEventListener('drop', async (e) => {
  if (draggingHere) return;
  e.preventDefault();
  stage.classList.remove('dropping');
  const file = e.dataTransfer.files[0];
  if (file) return open(file);
  // An SVG dragged from another page or a design tool, as its text.
  const text = e.dataTransfer.getData('image/svg+xml') || e.dataTransfer.getData('text/plain');
  opened++;
  if (/<svg[\s>]/i.test(text)) return show(new TextEncoder().encode(text), 'badge.svg');
  alert(t.cannotOpen, t.noSvg);
});

// Export

exportButton.onclick = exportGlb;

async function exportGlb() {
  if (exportButton.disabled) return;
  // What is on stage now, whatever is opened while it is written.
  const writing = badge;
  const name = badgeName;
  exporting = true;
  settleExport();
  exportButton.textContent = t.exporting;
  try {
    const glb = await writing.glb({ metal: (await metals)[metal] });
    const link = document.createElement('a');
    link.href = URL.createObjectURL(new Blob([glb], { type: 'model/gltf-binary' }));
    link.download = `${exportBase(name)}.glb`;
    link.click();
    setTimeout(() => URL.revokeObjectURL(link.href), 60_000);
  } catch (e) {
    alert(t.cannotExport, e.message ?? String(e));
  } finally {
    exporting = false;
    settleExport();
    exportButton.textContent = t.export;
  }
}

/** The download's name: the file's, without its extension, never hidden. */
function exportBase(name) {
  const stem = name.trim().replace(/\.[^.]*$/, '').replace(/^\.+/, '');
  return stem || 'badge';
}

// Keys, as the Mac app's menu has them.

window.addEventListener('keydown', (e) => {
  if (!(e.metaKey || e.ctrlKey) || e.altKey || $('alert').open) return;
  // By the key's place, whatever the layout writes there.
  if (e.code === 'KeyO' && !e.shiftKey) {
    e.preventDefault();
    pick.click();
  } else if (e.code === 'KeyE' && e.shiftKey) {
    e.preventDefault();
    exportGlb();
  }
});

// Alerts

function alert(title, message) {
  const dialog = $('alert');
  $('alert-title').textContent = title;
  $('alert-message').textContent = message;
  if (!dialog.open) dialog.showModal();
}
