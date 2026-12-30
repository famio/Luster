// Luster on the web: drop an SVG, pick the metal, the lighting and the lines,
// engrave the back, set how the badge rests, turns and comes on, and export a
// GLB. The badge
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
/** Whether the failure of the file on stage has been told: each setting
 *  changed tries it again. */
let failureTold = false;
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

// Back: a logo and a text engraved on it. Each is tried on a plain disc before
// the badge is given it, so what cannot be engraved is told of beside its own
// control, and never stands in the way of the badge.

const disc = new TextEncoder().encode('<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 10 10"><circle cx="5" cy="5" r="5"/></svg>');
const engravable = (part) => Luster.mint(disc, { back: { parts: [part] } });

/** What is engraved: the logo's bytes and its file's name, and the text. */
let backLogo = null;
let backLogoName = '';
let backText = '';
/** Counts the logos asked for, so a slower one gives way to a later one. */
let logosAsked = 0;
const logoScale = $('back-logo-scale');
const textScale = $('back-text-scale');
const backTextField = $('back-text');
const picked = (name) => document.querySelector(`input[name="${name}"]:checked`).value;

function engrave() {
  clearTimeout(sizing);
  sizing = 0;
  const parts = [];
  if (backLogo) parts.push({ logo: backLogo, scale: Number(logoScale.value) });
  if (backText) parts.push({ text: backText, scale: Number(textScale.value) });
  if (picked('back-order') === 'text') parts.reverse();
  // Null, not a back without parts, which is the same badge minted again.
  view.back = parts.length ? { parts, arrangement: picked('back-arrangement') } : null;
  showBack();
}

function showBack() {
  $('back-logo-name').textContent = backLogo ? backLogoName : t.none;
  $('back-logo-remove').hidden = !backLogo;
  logoScale.disabled = !backLogo;
  textScale.disabled = !backText;
  $('back-logo-scale-value').textContent = t.times(Number(logoScale.value).toFixed(1));
  $('back-text-scale-value').textContent = t.times(Number(textScale.value).toFixed(1));
  // Which comes first and how they are set takes both.
  for (const id of ['back-order', 'back-arrangement']) {
    $(id).classList.toggle('off', !(backLogo && backText));
    for (const input of $(id).querySelectorAll('input')) input.disabled = !(backLogo && backText);
  }
}

async function openBackLogo(file) {
  const mine = ++logosAsked;
  try {
    if (!isSvg(file)) throw new Error(t.notSvg(file.name));
    const bytes = new Uint8Array(await file.arrayBuffer());
    await engravable({ logo: bytes });
    if (mine !== logosAsked) return;
    backLogo = bytes;
    backLogoName = file.name;
    engrave();
  } catch (e) {
    if (mine === logosAsked) alert(t.cannotUseLogo, e.message ?? String(e));
  }
}

const backLogoPick = $('back-logo-pick');
$('back-logo-open').onclick = () => backLogoPick.click();
backLogoPick.onchange = () => {
  if (backLogoPick.files[0]) openBackLogo(backLogoPick.files[0]);
  backLogoPick.value = '';
};
$('back-logo-remove').onclick = () => {
  logosAsked++;
  backLogo = null;
  engrave();
  // The button goes, and the focus with it.
  $('back-logo-open').focus();
};

function noteBackText(error) {
  $('back-text-note').textContent = error ?? t.backTextNote;
  $('back-text-note').classList.toggle('error', Boolean(error));
  backTextField.setAttribute('aria-invalid', String(Boolean(error)));
}

/** The text last tried, and its trial, which never fails. */
let triedText = '';
let textTrial = Promise.resolve();
let typing = 0;

/** Engraves what the field holds, or says why it cannot be and leaves what
 *  was there. Settled once the view has been given it. */
function engraveBackText() {
  clearTimeout(typing);
  const text = plain(backTextField.value);
  if (text !== triedText) {
    triedText = text;
    textTrial = tryBackText(text);
  }
  return textTrial;
}

async function tryBackText(text) {
  let problem;
  if ([...text].length > 100) {
    problem = t.tooLong;
  } else if (text) {
    try {
      await engravable({ text });
    } catch (e) {
      const unknown = [...new Set(text)].filter((c) => !/[\s!-~年月日]/.test(c));
      problem = e.kind === 'unsupportedText' ? t.cannotEngrave(unknown.join(' ')) : (e.message ?? String(e));
    }
  }
  if (text !== triedText) return;
  noteBackText(problem);
  if (problem) return;
  backText = text;
  engrave();
}

// Once the typing pauses, and not while a date in Japanese is still letters
// to convert; or at once, tidied, as the field is left or Return pressed.
backTextField.oninput = (e) => {
  clearTimeout(typing);
  if (!e.isComposing) typing = setTimeout(engraveBackText, 600);
};
backTextField.oncompositionend = () => backTextField.oninput({ isComposing: false });
backTextField.onchange = () => {
  backTextField.value = plain(backTextField.value);
  engraveBackText();
};

/** Text with its full-width letters, and the quotes and dashes a keyboard
 *  makes of the plain ones, as the ASCII that can be engraved. */
function plain(text) {
  return text.normalize('NFKC').replace(/[‘’]/g, "'").replace(/[“”]/g, '"').replace(/—/g, '--').replace(/[–−]/g, '-').trim();
}

// The size shown follows the slider; the badge, once it pauses: each new size
// gives up the mint before it.
let sizing = 0;
for (const slider of [logoScale, textScale]) {
  slider.oninput = () => {
    showBack();
    clearTimeout(sizing);
    sizing = setTimeout(engrave, 150);
  };
}
for (const choice of document.querySelectorAll('input[name="back-order"], input[name="back-arrangement"]')) choice.onchange = engrave;
noteBackText();
showBack();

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
/** Rests the badge on the side that is not showing, whichever a drag or its
 *  own turning has left it on. */
$('turn-over').onclick = () => {
  const rest = (degrees) => {
    spin.value = degrees;
    spin.oninput();
  };
  const isBack = (radians) => Math.cos(radians) < 0;
  const now = Number(spin.value);
  const over = now > 0 ? now - 180 : now + 180;
  const showing = view.pose ? isBack(view.pose.spin) : isBack(radians(now));
  if (showing === isBack(radians(now))) return rest(over);
  // It rests on that side already, and only a new pose turns the badge.
  rest(over);
  rest(now);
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
backLogoPick.accept = pick.accept;
$('open').onclick = () => pick.click();
pick.onchange = () => {
  if (pick.files[0]) open(pick.files[0]);
  // The same file again is a change too.
  pick.value = '';
};

const isSvg = (file) => file.type === 'image/svg+xml' || /\.svg$/i.test(file.name);

async function open(file) {
  const mine = ++opened;
  if (!isSvg(file)) {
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
  failureTold = false;
  view.source = bytes;
}

view.addEventListener('statechange', ({ detail }) => {
  if (detail.state === 'ready') {
    badge = detail.badge;
    badgeName = fileName;
    $('file').textContent = fileName;
    failureTold = false;
    syncAngle();
  } else if (detail.state === 'failed') {
    if (fileName) $('file').textContent = caption(fileName, true);
    if (!failureTold) alert(t.cannotMake, detail.error?.message ?? '');
    failureTold = true;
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

/** Whether a drag is text for a field, which takes it as any does. */
const forField = (e) => e.target.matches?.('input[type="text"]') && ![...e.dataTransfer.types].includes('Files');

window.addEventListener('dragover', (e) => {
  if (draggingHere || !carriesSvg(e)) return;
  if (forField(e)) return stage.classList.remove('dropping');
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
  if (draggingHere || forField(e)) return;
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
  exporting = true;
  settleExport();
  exportButton.textContent = t.exporting;
  try {
    // With the text just typed and the size just set.
    await engraveBackText();
    if (sizing) engrave();
    await struck();
    // What is on stage now, whatever is opened while it is written.
    const writing = badge;
    const name = badgeName;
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

/** Settled once the view has nothing under way. */
function struck() {
  return new Promise((resolve) => {
    const settled = () => {
      if (view.state === 'minting') return;
      view.removeEventListener('statechange', settled);
      resolve();
    };
    view.addEventListener('statechange', settled);
    // A property set a moment ago is taken up after this turn.
    setTimeout(settled);
  });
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
