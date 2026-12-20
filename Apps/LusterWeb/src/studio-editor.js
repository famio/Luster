// The custom studio: Lighting's third choice, and its editor. Editing swaps
// the sidebar for the studio's lights, docks a map of the room under the
// badge, and relights the badge on stage as anything changes.
//
// A prototype for trying the layout: its words are the API's, in English.
import { Luster } from '@famio/luster';

const $ = (id) => document.getElementById(id);
const STORE = 'luster.customStudio';
const MAX_PANELS = 32;
const MAX_LAMPS = 8;
const MAX_STOPS = 8;
/** Map pixels a degree. */
const K = 1.6;
/** Where in the room the face of a badge turned to `tilt` and `spin`
 *  (radians) mirrors the camera's view to: the part of the room it shows.
 *  The face looks down +z when unturned, toward the camera. */
function faceAt(tilt, spin) {
  const n = [Math.sin(spin), -Math.sin(tilt) * Math.cos(spin), Math.cos(tilt) * Math.cos(spin)];
  // The view down -z, reflected in the face.
  const r = [2 * n[2] * n[0], 2 * n[2] * n[1], -1 + 2 * n[2] * n[2]];
  return { az: deg(Math.atan2(r[0], r[2])), el: deg(Math.asin(clamp(r[1], -1, 1))) };
}
/** A panel's outline on the map, in its pixels: its edge on its own plane,
 *  as the painter lays it out, turned into azimuth and elevation and kept
 *  unwrapped about its centre, so one across the back runs past an edge. */
function outline(p, turn) {
  const az = p.azimuth + turn;
  const el = p.elevation;
  const c = [Math.cos(el) * Math.sin(az), Math.sin(el), Math.cos(el) * Math.cos(az)];
  const across0 = [Math.cos(az), 0, -Math.sin(az)];
  const up0 = [-Math.sin(el) * Math.sin(az), Math.cos(el), -Math.sin(el) * Math.cos(az)];
  const [s, co] = [Math.sin(p.roll), Math.cos(p.roll)];
  const across = across0.map((v, k) => v * co + up0[k] * s);
  const up = across0.map((v, k) => -v * s + up0[k] * co);
  const half = [Math.tan(Math.min(p.width, 3) / 2), Math.tan(Math.min(p.height, 3) / 2)];
  const power = p.shape === 'ellipse' ? 2 : p.shape === 'rounded' ? 4 : 8;
  const points = [];
  let last = deg(az);
  for (let k = 0; k < 64; k++) {
    const a = (k / 64) * 2 * Math.PI;
    const x = Math.sign(Math.cos(a)) * Math.abs(Math.cos(a)) ** (2 / power) * half[0];
    const y = Math.sign(Math.sin(a)) * Math.abs(Math.sin(a)) ** (2 / power) * half[1];
    const d = c.map((v, i) => v + x * across[i] + y * up[i]);
    let pointAz = deg(Math.atan2(d[0], d[2]));
    // Kept beside the last point, past ±180 if need be.
    pointAz += 360 * Math.round((last - pointAz) / 360);
    last = pointAz;
    const pointEl = deg(Math.asin(clamp(d[1] / Math.hypot(...d), -1, 1)));
    points.push([(pointAz + 180) * K, (90 - pointEl) * K]);
  }
  // A panel over the zenith or the nadir goes round the whole room: its
  // edge comes back a turn away, and it covers the map to the top or the
  // bottom edge, all the way across.
  if (Math.abs(points[points.length - 1][0] - points[0][0]) > 180 * K) {
    // Started where the edge crosses the back, so the seam lies along the
    // map's own edge.
    const turn = 360 * K;
    const atBack = (x) => Math.abs((((x % turn) + turn) % turn) - turn / 2);
    let j = 0;
    points.forEach(([x], k) => atBack(x) > atBack(points[j][0]) && (j = k));
    const round = [...points.slice(j), ...points.slice(0, j)];
    for (let k = 1; k < round.length; k++) {
      const [x, y] = round[k];
      round[k] = [x + turn * Math.round((round[k - 1][0] - x) / turn), y];
    }
    const first = round[0][0];
    const back = first + Math.sign(round[round.length - 1][0] - first) * turn;
    const pole = c[1] > 0 ? 0 : 180 * K;
    round.push([back, round[0][1]], [back, pole], [first, pole]);
    return round;
  }
  return points;
}
/** The least time between panoramas sent to be painted, in ms. */
const PAINT_EVERY = 120;

const rad = (d) => (d * Math.PI) / 180;
const deg = (r) => (r * 180) / Math.PI;
const wrap = (d) => ((((d + 180) % 360) + 360) % 360) - 180;
const signedDeg = (v) => `${v > 0 ? '+' : v < 0 ? '\u2212' : ''}${Math.abs(Math.round(v))}°`;
const count = (n, word) => `${n} ${word}${n === 1 ? '' : 's'}`;
const clamp = (v, lo, hi) => Math.min(hi, Math.max(lo, v));

// Studio colours are linear; a colour well is sRGB.
const toSrgb = (v) => (v <= 0.0031308 ? 12.92 * v : 1.055 * Math.pow(v, 1 / 2.4) - 0.055);
const toLinear = (v) => (v <= 0.04045 ? v / 12.92 : Math.pow((v + 0.055) / 1.055, 2.4));
const hex = (c) => '#' + c.map((v) => Math.round(clamp(toSrgb(v), 0, 1) * 255).toString(16).padStart(2, '0')).join('');
const fromHex = (h) => [1, 3, 5].map((k) => Math.round(toLinear(parseInt(h.slice(k, k + 2), 16) / 255) * 1000) / 1000);
const css = (c, a = 1) => `rgb(${c.map((v) => Math.round(clamp(toSrgb(v), 0, 1) * 255)).join(' ')} / ${a})`;

// Intensity runs 0 to 1000: its slider covers 0.01 to 1000 over five
// decades, the far left 0, and the number beside it takes a typed value.
const toSlider = (v) => (v <= 0.01 ? 0 : Math.log10(v / 0.01) / 5);
const fromSlider = (t) => (t <= 0 ? 0 : Number((0.01 * Math.pow(10, 5 * t)).toPrecision(3)));

/** A light goes by its place in its list, as the JSON keeps it. */
const label = (list, i) => `${list === 'panels' ? 'Panel' : 'Lamp'} ${i + 1}`;

// As the core reads a lamp: a cone counts only with a distance.
const kindOf = (lamp) => (lamp.distance == null ? 'Directional' : lamp.cone == null ? 'Point' : 'Spot');
const KIND_NOTES = {
  Directional: 'Parallel light from far away, like the sun.',
  Point: 'A bulb at a distance: the near side of the badge is brighter.',
  Spot: 'A bulb aimed at the badge, its light kept to a cone.',
};

export function setUpStudioEditor({ view, stage, t }) {
  const sidebar = document.querySelector('.sidebar');
  const editor = $('studio-editor');
  const room = $('room');
  const tag = $('editing-tag');

  /** The studio being edited, in the JSON's own units, with a shown flag
   *  on each light that only this page keeps. */
  let studio = null;
  let choice = 'showcase';
  let editing = false;
  /** What the sidebar shows: null for the list, or the light picked. */
  let picked = null;
  let mapOpen = true;
  let comparing = false;
  const history = [];
  let future = [];

  // Lighting: Showcase, Off or Custom.

  for (const radio of document.querySelectorAll('input[name="lighting"]')) {
    radio.onchange = () => {
      choice = radio.value;
      showChoice();
      relight();
    };
  }
  $('edit-studio').onclick = () => setEditing(true);

  function showChoice() {
    $('lighting-note').textContent = t[`${choice}Note`];
    $('custom-card').hidden = choice !== 'custom';
    if (studio) $('custom-summary').textContent = `${count(studio.panels.length, 'panel')} · ${count(studio.lamps.length, 'lamp')} · ${studio.surfaces}`;
  }

  function setEditing(on) {
    editing = on;
    picked = null;
    sidebar.classList.toggle('editing', on);
    document.body.classList.toggle('editing', on);
    stage.classList.toggle('editing', on && mapOpen);
    editor.hidden = !on;
    room.hidden = !on;
    tag.hidden = !on;
    render();
    showChoice();
    if (on && !watching) (watching = true), requestAnimationFrame(watchPose);
  }

  // Comparing: Showcase for as long as the button is held.

  const compare = $('compare');
  const startCompare = (e) => {
    e.preventDefault();
    comparing = true;
    compare.classList.add('on');
    relight();
  };
  const endCompare = () => {
    if (!comparing) return;
    comparing = false;
    compare.classList.remove('on');
    relight();
  };
  compare.addEventListener('pointerdown', startCompare);
  for (const type of ['pointerup', 'pointerleave', 'pointercancel']) compare.addEventListener(type, endCompare);
  compare.addEventListener('keydown', (e) => (e.key === ' ' || e.key === 'Enter') && !e.repeat && startCompare(e));
  compare.addEventListener('keyup', endCompare);

  // The badge, lit. The panorama is painted again only when the panels or
  // the surround change; exposure and rotation ride on top of it.

  let queued = false;
  let lastJson = '';
  let lastSent = -Infinity;
  let trailing = 0;
  function relight() {
    if (queued) return;
    queued = true;
    requestAnimationFrame(() => {
      queued = false;
      if (comparing || choice !== 'custom' || !studio) {
        view.lighting = comparing ? 'showcase' : choice;
        view.lightingExposure = 0;
        view.lightingRotation = 0;
        lastJson = '';
        return;
      }
      const json = JSON.stringify(lightingOf(studio));
      if (json !== lastJson) {
        // A new panorama takes the helper about a tenth of a second to paint,
        // and each is painted: while a drag runs, one is sent at a time.
        const wait = lastSent + PAINT_EVERY - performance.now();
        if (wait > 0) {
          clearTimeout(trailing);
          trailing = setTimeout(relight, wait);
        } else {
          view.lighting = JSON.parse(json);
          lastJson = json;
          lastSent = performance.now();
        }
      }
      view.lightingExposure = studio.exposure;
      view.lightingRotation = studio.rotation;
    });
  }

  /** The studio as the API takes it: the page's own field left out, and
   *  the lights hidden for now with it. A name from an older copy kept in
   *  this browser is left out too. */
  function lightingOf(s) {
    const strip = ({ name, shown, ...light }) => light;
    return {
      panels: s.panels.filter((p) => p.shown).map(strip),
      lamps: s.lamps.filter((l) => l.shown).map(strip),
      surround: s.surround,
      surfaces: s.surfaces,
      exposure: 0,
      rotation: 0,
    };
  }

  // Keeping: in this browser, with undo.

  function commit() {
    history.push(JSON.stringify(studio));
    if (history.length > 200) history.shift();
    future = [];
    try {
      localStorage.setItem(STORE, JSON.stringify(studio));
    } catch {}
    showChoice();
  }

  function undo(back) {
    const from = back ? history : future;
    const to = back ? future : history;
    if (back ? from.length < 2 : !from.length) return;
    to.push(from.pop());
    studio = JSON.parse(back ? from[from.length - 1] : to[to.length - 1]);
    if (picked && !studio[picked.list][picked.i]) picked = null;
    try {
      localStorage.setItem(STORE, JSON.stringify(studio));
    } catch {}
    render();
    relight();
    showChoice();
  }

  window.addEventListener('keydown', (e) => {
    if (!editing || !(e.metaKey || e.ctrlKey) || e.code !== 'KeyZ') return;
    if (e.target instanceof HTMLInputElement && (e.target.type === 'number' || e.target.type === 'text')) return;
    e.preventDefault();
    undo(!e.shiftKey);
  });

  /** A studio kept by an older page may lack a field or hold one out of
   *  range: read as the core reads one, with the shown flags put back. */
  async function readKept(kept) {
    const read = fromJson(await Luster.lighting(lightingOf({ ...kept, panels: kept.panels.map((p) => ({ ...p, shown: true })), lamps: kept.lamps.map((l) => ({ ...l, shown: true })) })));
    read.panels.forEach((p, i) => (p.shown = kept.panels[i]?.shown !== false));
    read.lamps.forEach((l, i) => (l.shown = kept.lamps[i]?.shown !== false));
    read.exposure = clamp(Number(kept.exposure) || 0, -5, 5);
    read.rotation = Number(kept.rotation) || 0;
    return read;
  }

  async function startFrom(name) {
    return fromJson(await Luster.lighting(name));
  }

  function fromJson(read) {
    return {
      panels: (read.panels ?? []).map((p) => ({ shown: true, ...p })),
      lamps: (read.lamps ?? []).map((l) => ({ shown: true, ...l })),
      surround: read.surround ?? [],
      surfaces: read.surfaces ?? 'polished',
      exposure: read.exposure ?? 0,
      rotation: read.rotation ?? 0,
    };
  }

  // Rendering. The sidebar is drawn again when what it shows changes; a
  // slider being dragged only updates its value, the map and the badge.

  function render() {
    renderMap();
    if (!editing) return;
    const item = picked && studio[picked.list][picked.i];
    editor.innerHTML = `
      <div class="editor-head">
        <button class="back" data-act="back">‹ ${item ? 'Lights' : 'Done'}</button>
        <span class="editor-title">${item ? label(picked.list, picked.i) : t.customStudio}</span>
        <select data-act="file" aria-label="Studio file">
          <option value="">File</option>
          <option value="open">Open JSON…</option>
          <option value="save">Save JSON…</option>
          <option value="copy">Copy JSON</option>
          <option value="showcase">Start again from Showcase</option>
          <option value="off">Start again from Off</option>
          <option value="empty">Start again from an empty room</option>
        </select>
      </div>
      ${item ? (picked.list === 'panels' ? panelHtml(item) : lampHtml(item)) : listHtml()}`;
  }

  const slider = (key, label, value, min, max, step, shown) => `
    <label class="slider"><span>${label}</span><output data-out="${key}">${shown}</output></label>
    <input type="range" data-key="${key}" min="${min}" max="${max}" step="${step}" value="${value}">`;

  const intensity = (value) => `
    <label class="slider"><span>intensity</span>
      <input class="number" type="number" data-key="intensity-typed" min="0" max="1000" step="any" value="${value}" aria-label="intensity, typed"></label>
    <input type="range" data-key="intensity" min="0" max="1" step="0.002" value="${toSlider(value)}" aria-label="intensity">`;

  const segments = (key, options, current) => `
    <div class="segments" style="grid-template-columns: repeat(${options.length}, 1fr)" role="radiogroup">
      ${options.map((o) => `<label><input type="radio" name="${key}" data-key="${key}" value="${o}" ${o === current ? 'checked' : ''}><span>${o}</span></label>`).join('')}
    </div>`;

  function listHtml() {
    const s = studio;
    const eye = (shown) => `<svg width="16" height="12" viewBox="0 0 16 12" fill="none" stroke="currentColor" stroke-width="1.3" aria-hidden="true"><path d="M1 6s2.6-4.5 7-4.5S15 6 15 6s-2.6 4.5-7 4.5S1 6 1 6z"/><circle cx="8" cy="6" r="2"/>${shown ? '' : '<path d="M2 11L14 1"/>'}</svg>`;
    const row = (list, l, i) => `
      <div class="light-row ${l.shown ? '' : 'hidden-light'}">
        <button class="pick" data-act="pick" data-list="${list}" data-i="${i}">
          <span class="swatch ${list === 'lamps' ? 'round' : ''}" style="background: ${css(l.color)}"></span>
          <span class="light-name">${label(list, i)}</span>
          <span class="light-kind">${list === 'lamps' ? (l.followsCamera ? 'camera' : kindOf(l)) : l.intensity}</span>
        </button>
        <button class="eye" data-act="shown" data-list="${list}" data-i="${i}" aria-pressed="${!l.shown}" aria-label="${l.shown ? 'Hide' : 'Show'} ${label(list, i)}">${eye(l.shown)}</button>
      </div>`;
    return `
      <div class="editor-group">
        <h2>Whole studio</h2>
        ${segments('surfaces', ['polished', 'matte'], s.surfaces)}
        ${slider('exposure', 'exposure', s.exposure, -5, 5, 0.1, `${s.exposure > 0 ? '+' : ''}${s.exposure.toFixed(1)} EV`)}
        ${slider('rotation', 'rotation', Math.round(deg(s.rotation)), -180, 180, 1, signedDeg(deg(s.rotation)))}
        <details class="surround"${surroundOpen ? ' open' : ''}>
          <summary><span>surround</span><span class="bar" style="background: linear-gradient(to right, ${surroundStops()})"></span></summary>
          ${s.surround.map((stop, i) => `
            <div class="stop">
              <input type="color" data-key="stop-color" data-i="${i}" value="${hex(stop.color.map((v) => Math.min(1, v * 20)))}" aria-label="stop ${i + 1} colour, shown twenty times brighter">
              <input type="range" data-key="stop-elevation" data-i="${i}" min="-90" max="90" step="1" value="${Math.round(deg(stop.elevation))}" aria-label="stop ${i + 1} elevation">
              <output>${signedDeg(deg(stop.elevation))}</output>
              <button class="remove" data-act="remove-stop" data-i="${i}" aria-label="Remove stop ${i + 1}">×</button>
            </div>`).join('')}
          <button class="add-stop" data-act="add-stop" ${s.surround.length >= MAX_STOPS ? 'disabled' : ''}>Add a stop</button>
          <p class="note">Colours shown twenty times brighter than they light.</p>
        </details>
      </div>
      <div class="list-head"><h2>Panels · reflected ${s.panels.length}/${MAX_PANELS}</h2><button class="add" data-act="add-panel" aria-label="Add a panel" ${s.panels.length >= MAX_PANELS ? 'disabled' : ''}>+</button></div>
      <div class="lights">${s.panels.map((p, i) => row('panels', p, i)).join('')}</div>
      <div class="list-head"><h2>Lamps · shade ${s.lamps.length}/${MAX_LAMPS}</h2><button class="add" data-act="add-lamp" aria-label="Add a lamp" ${s.lamps.length >= MAX_LAMPS ? 'disabled' : ''}>+</button></div>
      <div class="lights">${s.lamps.map((l, i) => row('lamps', l, i)).join('')}</div>`;
  }

  let surroundOpen = false;
  function surroundStops() {
    const stops = [...studio.surround].sort((a, b) => a.elevation - b.elevation);
    if (!stops.length) return '#000, #000';
    return stops.map((s) => `${css(s.color.map((v) => Math.min(1, v * 20)))} ${((deg(s.elevation) + 90) / 180) * 100}%`).join(', ');
  }

  function panelHtml(p) {
    return `
      <div class="editor-group">
        <h2>Place and size</h2>
        ${slider('azimuth', 'azimuth', Math.round(deg(p.azimuth)), -180, 180, 1, signedDeg(deg(p.azimuth)))}
        ${slider('elevation', 'elevation', Math.round(deg(p.elevation)), -90, 90, 1, signedDeg(deg(p.elevation)))}
        ${slider('width', 'width', deg(p.width).toFixed(1), 0.6, 171, 0.5, `${Math.round(deg(p.width))}°`)}
        ${slider('height', 'height', deg(p.height).toFixed(1), 0.6, 171, 0.5, `${Math.round(deg(p.height))}°`)}
        ${slider('roll', 'roll', Math.round(deg(p.roll)), -90, 90, 1, signedDeg(deg(p.roll)))}
        ${segments('shape', ['ellipse', 'rounded', 'rectangle'], p.shape)}
      </div>
      <div class="editor-group">
        <h2>Light</h2>
        <label class="colour"><span>color</span><input type="color" data-key="color" value="${hex(p.color)}"></label>
        ${intensity(p.intensity)}
        ${slider('softness', 'softness', p.softness, 0, 1, 0.01, p.softness.toFixed(2))}
        ${slider('falloff-top', 'falloff top', p.falloff[0], 0, 4, 0.05, `×${p.falloff[0].toFixed(2)}`)}
        ${slider('falloff-bottom', 'falloff bottom', p.falloff[1], 0, 4, 0.05, `×${p.falloff[1].toFixed(2)}`)}
      </div>
      ${itemButtons()}`;
  }

  function lampHtml(l) {
    const kind = kindOf(l);
    return `
      <div class="editor-group">
        ${segments('kind', ['Directional', 'Point', 'Spot'], kind)}
        <p class="note">${KIND_NOTES[kind]}</p>
        ${slider('azimuth', 'azimuth', Math.round(deg(l.azimuth)), -180, 180, 1, signedDeg(deg(l.azimuth)))}
        ${slider('elevation', 'elevation', Math.round(deg(l.elevation)), -90, 90, 1, signedDeg(deg(l.elevation)))}
        ${intensity(l.intensity)}
        ${kind !== 'Directional' ? slider('distance', 'distance', l.distance, 0.6, 50, 0.1, `${l.distance.toFixed(1)} × badge`) : ''}
        ${kind === 'Spot' ? slider('cone', 'cone', Math.round(deg(l.cone)), 2, 85, 1, `${Math.round(deg(l.cone))}°`) : ''}
        ${kind === 'Spot' ? slider('coneSoftness', 'cone softness', l.coneSoftness, 0, 1, 0.01, l.coneSoftness.toFixed(2)) : ''}
        <label class="colour"><span>color</span><input type="color" data-key="color" value="${hex(l.color)}"></label>
        <label class="check"><input type="checkbox" switch data-key="followsCamera" ${l.followsCamera ? 'checked' : ''}><span>followsCamera<span class="note">Rides on the camera; not turned by rotation.</span></span></label>
      </div>
      ${itemButtons()}`;
  }

  const itemButtons = () => `
    <div class="editor-group item-buttons">
      <button data-act="duplicate" ${studio[picked.list].length >= (picked.list === 'panels' ? MAX_PANELS : MAX_LAMPS) ? 'disabled' : ''}>Duplicate</button>
      <button class="danger" data-act="delete">Delete</button>
    </div>`;

  // The map: the panorama laid flat, round the badge across and floor to
  // ceiling down, with the panels drawn as the badge sees them.

  function renderMap() {
    if (!editing || !studio) return;
    const rot = deg(studio.rotation);
    const pose = view.pose;
    const face = faceAt(pose.tilt, pose.spin);
    facePose = `${pose.tilt},${pose.spin}`;
    // Largest first, so the small ones lie on top; each drawn a turn to
    // either side as well, for those across the back.
    const order = studio.panels.map((p, i) => i).sort((a, b) => studio.panels[b].width * studio.panels[b].height - studio.panels[a].width * studio.panels[a].height);
    const defs = [];
    const panels = [];
    for (const i of order) {
      const p = studio.panels[i];
      const points = outline(p, studio.rotation);
      const a = p.shown ? Math.min(0.92, 0.18 + 0.32 * Math.log10(1 + p.intensity * 3)) * Math.pow(2, studio.exposure / 2) : 0;
      // Falloff grades it top to bottom, along its own up as it rolls.
      defs.push(`<linearGradient id="fall${i}" x1="0.5" y1="0" x2="0.5" y2="1" gradientTransform="rotate(${-deg(p.roll)} 0.5 0.5)">
        <stop offset="0" stop-color="${hex(p.color)}" stop-opacity="${Math.min(1, a * p.falloff[0]).toFixed(2)}"/>
        <stop offset="1" stop-color="${hex(p.color)}" stop-opacity="${Math.min(1, a * p.falloff[1]).toFixed(2)}"/></linearGradient>`);
      const sel = picked?.list === 'panels' && picked.i === i;
      for (const offset of [-360 * K, 0, 360 * K]) {
        const d = points.map(([x, y], k) => `${k ? 'L' : 'M'}${(x + offset).toFixed(1)} ${y.toFixed(1)}`).join('') + 'Z';
        if (p.shown) panels.push(`<path d="${d}" fill="url(#fall${i})" filter="url(#soft${Math.round(p.softness * 10)})"/>`);
        panels.push(`<path d="${d}" class="hit ${sel ? 'selected' : ''} ${p.shown ? '' : 'hidden-light'}" data-list="panels" data-i="${i}"/>`);
      }
    }
    for (let k = 0; k <= 10; k++) defs.push(`<filter id="soft${k}" x="-50%" y="-50%" width="200%" height="200%"><feGaussianBlur stdDeviation="${(k * 0.72).toFixed(2)}"/></filter>`);
    const icons = {
      Directional: 'M7 1v1.6M7 11.4V13M1 7h1.6M11.4 7H13M2.8 2.8l1.1 1.1M10.1 10.1l1.1 1.1M2.8 11.2l1.1-1.1M10.1 3.9l1.1-1.1',
      Point: 'M7 3.2v-1M7 11.8v-1M3.2 7h-1M11.8 7h-1',
      Spot: 'M4.6 9.4L2 13M9.4 9.4L12 13',
    };
    const lamps = studio.lamps.map((l, i) => {
      const az = l.followsCamera ? deg(l.azimuth) : wrap(deg(l.azimuth) + rot);
      const sel = picked?.list === 'lamps' && picked.i === i;
      return `<button class="lamp ${sel ? 'selected' : ''} ${l.shown ? '' : 'hidden-light'}" data-list="lamps" data-i="${i}" aria-label="${label('lamps', i)}" style="left:${(wrap(az) + 180) * K}px;top:${(90 - deg(l.elevation)) * K}px;background:${css(l.color)}">
        ${kindOf(l) === 'Spot' ? `<span class="cone" style="--r:${clamp(deg(l.cone) * K * 0.6, 10, 90).toFixed(1)}px"></span>` : ''}
        <svg width="14" height="14" viewBox="0 0 14 14" fill="none" stroke="#0b0b0c" stroke-width="1.6" stroke-linecap="round" aria-hidden="true"><circle cx="7" cy="7" r="2.4"/><path d="${icons[kindOf(l)]}"/></svg></button>`;
    });
    const scrolled = room.querySelector('.room-body')?.scrollLeft;
    room.innerHTML = `
      <div class="room-head">
        <button class="fold" data-act="fold" aria-expanded="${mapOpen}">${mapOpen ? '▾' : '▸'} The room, as the badge sees it</button>
        <span class="note">Drag a light to move it · click to pick · ⌘Z to undo</span>
      </div>
      ${mapOpen ? `
      <div class="room-body">
        <div class="axis-y"><span style="top:-6px">Ceiling</span><span style="top:138px">Eye level</span><span style="top:276px">Floor</span></div>
        <div>
          <div class="map" id="map">
            <svg class="panels" width="${360 * K}" height="${180 * K}" aria-hidden="true"><defs>${defs.join('')}</defs>${panels.join('')}</svg>
            <div class="face" style="left:${(face.az + 180) * K}px;top:${(90 - face.el) * K}px"></div>
            <span class="face-label" style="left:${(face.az + 180) * K - 34}px;top:${(90 - face.el) * K + 16}px">face reflects</span>
            ${lamps.join('')}
          </div>
          <div class="axis-x"><span style="left:0">Back</span><span style="left:144px">Left</span><span style="left:288px" class="front">Front · camera</span><span style="left:432px">Right</span><span style="right:0">Back</span></div>
        </div>
      </div>` : ''}`;
    // On a narrow screen the map scrolls: it keeps its place as it is drawn
    // anew, and opens on the front.
    const body = room.querySelector('.room-body');
    if (body) body.scrollLeft = scrolled ?? ($('map').offsetLeft + 288 - body.clientWidth / 2);
  }

  // The face's ring follows the badge as it turns: dragged, coasting, on
  // its own, or put to a new resting pose.
  let facePose = '';
  let watching = false;
  /** Moves the ring alone, leaving the rest of the map as it is. */
  function moveFace(pose) {
    facePose = `${pose.tilt},${pose.spin}`;
    const ring = room.querySelector('.face');
    const words = room.querySelector('.face-label');
    if (!ring || !words) return;
    const face = faceAt(pose.tilt, pose.spin);
    ring.style.left = `${(face.az + 180) * K}px`;
    ring.style.top = `${(90 - face.el) * K}px`;
    words.style.left = `${(face.az + 180) * K - 34}px`;
    words.style.top = `${(90 - face.el) * K + 16}px`;
  }

  function watchPose() {
    if (!editing || !mapOpen) return (watching = false);
    watching = true;
    const pose = view.pose;
    if (studio && `${pose.tilt},${pose.spin}` !== facePose) moveFace(pose);
    requestAnimationFrame(watchPose);
  }

  // Edits from the sidebar.

  function current() {
    return picked && studio[picked.list][picked.i];
  }

  function setField(key, raw, target) {
    const item = current();
    const v = Number(raw);
    let shown = null;
    switch (key) {
      case 'exposure': studio.exposure = v; shown = `${v > 0 ? '+' : ''}${v.toFixed(1)} EV`; break;
      case 'rotation': studio.rotation = rad(v); shown = signedDeg(v); break;
      case 'surfaces': studio.surfaces = raw; break;
      case 'stop-elevation': studio.surround[+target.dataset.i].elevation = rad(v); target.nextElementSibling.textContent = signedDeg(v); break;
      case 'stop-color': studio.surround[+target.dataset.i].color = fromHex(raw).map((c) => c / 20); break;
      case 'azimuth': case 'elevation': case 'roll': case 'width': case 'height': case 'cone':
        item[key] = rad(v); shown = key === 'width' || key === 'height' || key === 'cone' ? `${Math.round(v)}°` : signedDeg(v); break;
      case 'intensity': item.intensity = fromSlider(v); editor.querySelector('[data-key="intensity-typed"]').value = item.intensity; break;
      case 'intensity-typed': if (raw === '' || !Number.isFinite(v)) return; item.intensity = clamp(v, 0, 1000); editor.querySelector('[data-key="intensity"]').value = toSlider(item.intensity); break;
      case 'softness': case 'coneSoftness': item[key] = v; shown = v.toFixed(2); break;
      case 'falloff-top': item.falloff = [v, item.falloff[1]]; shown = `×${v.toFixed(2)}`; break;
      case 'falloff-bottom': item.falloff = [item.falloff[0], v]; shown = `×${v.toFixed(2)}`; break;
      case 'distance': item.distance = v; shown = `${v.toFixed(1)} × badge`; break;
      case 'shape': item.shape = raw; break;
      case 'color': item.color = fromHex(raw); break;
      case 'followsCamera': item.followsCamera = target.checked; break;
      case 'kind':
        if (raw === 'Directional') { delete item.distance; delete item.cone; }
        else { item.distance ??= 3; if (raw === 'Spot') { item.cone ??= 0.5; item.coneSoftness ??= 0.2; } else delete item.cone; }
        break;
      default: return;
    }
    if (shown != null) {
      const out = editor.querySelector(`[data-out="${key}"]`);
      if (out) out.textContent = shown;
    }
    if (key === 'stop-elevation' || key === 'stop-color') editor.querySelector('.surround .bar').style.background = `linear-gradient(to right, ${surroundStops()})`;
    renderMap();
    relight();
  }

  editor.addEventListener('input', (e) => {
    const key = e.target.dataset.key;
    if (key && e.target.type !== 'radio' && e.target.type !== 'checkbox') setField(key, e.target.value, e.target);
  });
  editor.addEventListener('change', (e) => {
    const key = e.target.dataset.key;
    if (e.target.dataset.act === 'file') return file(e.target);
    if (!key) return;
    if (e.target.type === 'radio' || e.target.type === 'checkbox') setField(key, e.target.value, e.target);
    commit();
    // A choice that changes what the sidebar holds draws it again.
    if (key === 'kind') render();
  });
  editor.addEventListener('toggle', (e) => e.target.classList?.contains('surround') && (surroundOpen = e.target.open), true);

  editor.addEventListener('click', (e) => {
    const button = e.target.closest('[data-act]');
    if (!button || button.tagName === 'SELECT') return;
    const act = button.dataset.act;
    const list = button.dataset.list;
    const i = Number(button.dataset.i);
    if (act === 'back') {
      if (picked) picked = null;
      else return setEditing(false);
    } else if (act === 'pick') picked = { list, i };
    else if (act === 'shown') {
      studio[list][i].shown = !studio[list][i].shown;
      commit();
      relight();
    } else if (act === 'add-stop' && studio.surround.length < MAX_STOPS) {
      studio.surround.push({ elevation: 0, color: [0.02, 0.02, 0.02] });
      surroundOpen = true;
      commit();
      relight();
    } else if (act === 'remove-stop') {
      studio.surround.splice(i, 1);
      commit();
      relight();
    } else if (act === 'add-panel' && studio.panels.length < MAX_PANELS) {
      studio.panels.push({ shown: true, azimuth: 0, elevation: 0, width: rad(30), height: rad(30), roll: 0, shape: 'rectangle', softness: 0.4, color: [1, 1, 1], intensity: 3.5, falloff: [1, 1] });
      picked = { list: 'panels', i: studio.panels.length - 1 };
      commit();
      relight();
    } else if (act === 'add-lamp' && studio.lamps.length < MAX_LAMPS) {
      studio.lamps.push({ shown: true, azimuth: 0, elevation: rad(30), color: [1, 1, 1], intensity: 110, coneSoftness: 0.2, followsCamera: false });
      picked = { list: 'lamps', i: studio.lamps.length - 1 };
      commit();
      relight();
    } else if (act === 'duplicate') {
      const item = current();
      const max = picked.list === 'panels' ? MAX_PANELS : MAX_LAMPS;
      if (studio[picked.list].length >= max) return;
      studio[picked.list].push({ ...structuredClone(item), azimuth: rad(wrap(deg(item.azimuth) + 10)) });
      picked = { list: picked.list, i: studio[picked.list].length - 1 };
      commit();
      relight();
    } else if (act === 'delete') {
      studio[picked.list].splice(picked.i, 1);
      picked = null;
      commit();
      relight();
    } else return;
    render();
  });

  async function file(select) {
    const what = select.value;
    select.value = '';
    if (what === 'save' || what === 'copy') {
      const json = JSON.stringify({ ...lightingOf({ ...studio, panels: studio.panels, lamps: studio.lamps }), exposure: studio.exposure, rotation: studio.rotation }, null, 2);
      if (what === 'copy') return navigator.clipboard?.writeText(json);
      const link = document.createElement('a');
      link.href = URL.createObjectURL(new Blob([json], { type: 'application/json' }));
      link.download = 'studio.json';
      link.click();
      setTimeout(() => URL.revokeObjectURL(link.href), 60_000);
    } else if (what === 'open') {
      const input = document.createElement('input');
      input.type = 'file';
      input.accept = '.json,application/json';
      input.onchange = async () => {
        try {
          studio = fromJson(await Luster.lighting(await input.files[0].text()));
        } catch (e) {
          return window.alert(e.message ?? String(e));
        }
        picked = null;
        commit();
        render();
        relight();
      };
      input.click();
    } else if (what) {
      studio = what === 'empty' ? fromJson({ surfaces: 'polished' }) : await startFrom(what);
      picked = null;
      commit();
      render();
      relight();
    }
  }

  // Edits on the map: a click picks, a drag moves.

  let drag = null;
  room.addEventListener('click', (e) => {
    // A lamp's marker picked from the keyboard: a pointer picks on its down.
    const lamp = e.detail === 0 && e.target.closest('.lamp');
    if (lamp) {
      picked = { list: 'lamps', i: Number(lamp.dataset.i) };
      return render();
    }
    if (e.target.closest('[data-act="fold"]')) {
      mapOpen = !mapOpen;
      stage.classList.toggle('editing', mapOpen);
      renderMap();
      if (mapOpen && !watching) (watching = true), requestAnimationFrame(watchPose);
    }
  });
  room.addEventListener('pointerdown', (e) => {
    const hit = e.target.closest('[data-list]');
    if (!hit) return;
    e.preventDefault();
    const list = hit.dataset.list;
    const i = Number(hit.dataset.i);
    const light = studio[list][i];
    const map = $('map').getBoundingClientRect();
    const rot = list === 'lamps' && light.followsCamera ? 0 : deg(studio.rotation);
    const at = (ev) => ({ az: (ev.clientX - map.left) / K - 180 - rot, el: 90 - (ev.clientY - map.top) / K });
    const start = at(e);
    drag = { list, i, rot, at, from: { az: deg(light.azimuth), el: deg(light.elevation) }, start, moved: false };
    const changed = !picked || picked.list !== list || picked.i !== i;
    picked = { list, i };
    if (changed) render();
    // The map is drawn anew as the light moves: the room keeps the pointer.
    room.setPointerCapture(e.pointerId);
  });
  room.addEventListener('pointermove', (e) => {
    if (!drag) return;
    if (!e.buttons) return endDrag();
    const now = drag.at(e);
    const light = studio[drag.list][drag.i];
    const az = wrap(drag.from.az + now.az - drag.start.az);
    const el = clamp(drag.from.el + now.el - drag.start.el, -90, 90);
    light.azimuth = rad(Math.round(az));
    light.elevation = rad(Math.round(el));
    drag.moved = true;
    for (const [key, v] of [['azimuth', az], ['elevation', el]]) {
      const input = editor.querySelector(`[data-key="${key}"]`);
      if (input) input.value = Math.round(v);
      const out = editor.querySelector(`[data-out="${key}"]`);
      if (out) out.textContent = signedDeg(v);
    }
    if (!mapQueued) {
      mapQueued = true;
      requestAnimationFrame(() => {
        mapQueued = false;
        renderMap();
      });
    }
    relight();
  });
  let mapQueued = false;
  function endDrag() {
    if (drag?.moved) commit();
    drag = null;
  }
  room.addEventListener('pointerup', endDrag);
  room.addEventListener('pointercancel', endDrag);

  // Start: the custom studio kept in this browser, else the showcase's.

  (async () => {
    try {
      const kept = localStorage.getItem(STORE);
      studio = kept ? await readKept(JSON.parse(kept)) : await startFrom('showcase');
    } catch {
      studio = await startFrom('showcase');
    }
    history.push(JSON.stringify(studio));
    showChoice();
    if (new URLSearchParams(location.search).has('studio')) {
      document.querySelector('input[name="lighting"][value="custom"]').checked = true;
      choice = 'custom';
      setEditing(true);
      relight();
    }
  })();
  showChoice();
}
