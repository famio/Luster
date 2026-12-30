// <luster-view>: a badge minted from an SVG, lit in the studio. Drag to turn
// it; it keeps spinning briefly with momentum, unless the system asks for
// reduced motion. Pinch to bring it closer and slide two fingers to look
// about it; a double tap puts it back.
import { Luster } from './index.js';
import { LusterError } from './errors.js';
import { Stage, grayscaleAmount, lightingSource, metalColor, studio as setUpStudio } from './stage.js';

const TEMPLATE = `
<style>
  :host {
    display: inline-block;
    position: relative;
    width: 300px;
    height: 300px;
    touch-action: none;
    user-select: none;
    -webkit-user-select: none;
    contain: content;
  }
  /* Not zoomable, a pinch is the page's; a drag still turns the badge. */
  :host([zoomable="false"]) { touch-action: pinch-zoom; }
  /* Not rotatable, a drag is the page's; a pinch is still the badge's. */
  :host([rotatable="false"]) { touch-action: pan-x pan-y; }
  :host([rotatable="false"][zoomable="false"]) { touch-action: auto; }
  :host([hidden]) { display: none; }
  canvas { display: block; width: 100%; height: 100%; }
  .placeholder {
    position: absolute;
    inset: 0;
    display: grid;
    place-items: center;
    pointer-events: none;
  }
  .placeholder.gone {
    opacity: 0;
    transition: opacity 200ms ease-out;
  }
  ::slotted(*) { pointer-events: auto; }
  .placeholder.gone ::slotted(*) { pointer-events: none; }
</style>
<canvas part="canvas"></canvas>
<div class="placeholder" part="placeholder"><slot></slot></div>
`;

/** How a view can set the reverse's logo and text; any other is automatic. */
const ARRANGEMENTS = ['vertical', 'horizontal'];

/** The entrances a view knows; any other is none. */
const ENTRANCES = ['spin-left', 'spin-right', 'flip-up', 'flip-down'];

/** The slowest a frame may take while the badge turns before it is drawn
 *  coarser: 45 frames a second. */
const SLOW_FRAME = 1 / 45;

/** The coarsest the badge is drawn while turning. */
const COARSEST = 0.4;

/** Frames read together to judge the pace, by their median: one held up by
 *  the page, by a collection or a mint landing, is not the drawing's cost. */
const PACE_FRAMES = 9;

/** Two taps within this many milliseconds and CSS pixels of each other are a
 *  double tap. */
const DOUBLE_TAP_TIME = 300;
const TAP_SLOP = 10;

/** How far back a flick's speed is read from, and how long a finger may rest
 *  before letting go for the flick to count, in milliseconds. */
const FLICK_WINDOW = 100;
const FLICK_REST = 40;

/** A flick slower than this is no flick, and none is taken faster, in points
 *  a second: Flutter's bounds, which the other platforms' gestures keep
 *  near. */
const FLICK_SLOWEST = 50;
const FLICK_FASTEST = 8000;

const reducedMotion = globalThis.matchMedia?.('(prefers-reduced-motion: reduce)');

/**
 * Shows the badge minted from `src` (a URL) or `source` (SVG text, its bytes,
 * or a URL), plated in `metal` and lit by `lighting`.
 *
 * Its children are a placeholder, shown in the middle while a source is set
 * and no badge is on screen; the element's `state` attribute says why:
 * `minting`, or `failed`. A badge struck later takes the place of the one on
 * screen without it.
 *
 * Fires `statechange` each time it reports a state, a second mint's
 * `minting` too: minting, ready with a badge, failed, or idle without a
 * source.
 */
export class LusterView extends HTMLElement {
  static observedAttributes = [
    'src',
    'metal',
    'lighting',
    'lighting-exposure',
    'lighting-rotation',
    'grayscale',
    'metal-lines',
    'without-hidden-faces',
    'reverse-logo',
    'reverse-text',
    'reverse-logo-scale',
    'reverse-text-scale',
    'reverse-arrangement',
    'zoomable',
    'rotatable',
    'resting-tilt',
    'resting-spin',
    'auto-rotate',
    'auto-rotate-speed',
    'entrance',
    'entrance-duration',
  ];

  #canvas;
  #context;
  #placeholder;
  /** The source given as a property, over `src`. */
  #source = null;
  #sourceSet = false;
  /** The reverse's logo given as a property, over `reverse-logo`. */
  #reverseLogo = null;
  /** @type {Stage | null} */
  #stage = null;
  #studio = null;
  /** Why the studio would not set up, if it would not. */
  #broken = null;
  /** The badge shown, or about to be. */
  #badge = null;
  #state = 'idle';
  #error = null;
  /** Gives up the mint in flight. */
  #minting = null;
  #generation = 0;
  /** What the badge, or the mint in flight, was asked for (`#currentKey`). */
  #key = null;
  /** Whether the element is set up: connected, or moving within the page. */
  #live = false;
  /** Resolves to whether the studio set up. */
  #studioReady = null;
  #settled = false;
  /** Moves on whenever the stage is emptied, giving up a wait for a badge
   *  shown before to be drawn. */
  #emptied = 0;
  #posed = false;
  #width = 0;
  #height = 0;
  #visible = true;
  #dirty = false;
  #resize;
  #intersect;

  #tilt = 0;
  #spin = 0;
  /** The entrance under way, `{ kind, elapsed }`, elapsed in seconds. */
  #entering = null;
  /** The resting pose the badge was last turned to, `{ tilt, spin }`. */
  #rested = null;
  #velocity = 0;
  /** A touch has stopped the badge turning on its own, until it is turned
   *  on again: whoever touched it wants to look. */
  #halted = false;
  /** Which way the badge turns on its own: the speed's, or the way it was
   *  last flicked since. */
  #direction = 1;
  #motionChanged = () => {
    // Asked for reduced motion midway, the entrance ends where it was going.
    if (reducedMotion?.matches && this.#entering) {
      this.#entering = null;
      this.#pose();
      this.#draw();
    }
    this.#turnOn();
  };
  #pointer = null;
  #samples = [];
  /** The press under way, for a tap: where it began, and when. */
  #press = null;
  #frame = 0;
  #lastFrame = 0;
  #turningScale = 1;
  #turned = 0;
  #intervals = [];
  /** The scale and pace before the badge was last drawn coarser, until the
   *  frames after show whether that helped. */
  #tried = null;
  /** Coarser did not help in this turn: it is not tried again until the next. */
  #held = false;

  #zoom = 1;
  /** The middle of what is seen, in fractions of the frame the badge fits,
   *  from its middle. */
  #look = { x: 0, y: 0 };
  #zoomFrame = 0;
  /** The fingers down, for a pinch. */
  #touches = new Map();
  /** The fingers' spread, the zoom and the point of the badge between them
   *  as a pinch began. */
  #pinch = null;
  /** The same for Safari's trackpad gesture. */
  #gesture = null;
  #lastTap = null;

  constructor() {
    super();
    const shadow = this.attachShadow({ mode: 'open' });
    shadow.innerHTML = TEMPLATE;
    this.#canvas = shadow.querySelector('canvas');
    this.#placeholder = shadow.querySelector('.placeholder');
    this.addEventListener('pointerdown', (e) => this.#down(e));
    this.addEventListener('pointermove', (e) => this.#move(e));
    this.addEventListener('pointerup', (e) => this.#up(e));
    this.addEventListener('pointercancel', (e) => this.#up(e, true));
    this.addEventListener('lostpointercapture', (e) => this.#up(e, true));
    // Not rotatable, the page scrolls under one finger; two are the badge's,
    // and the page is kept from scrolling with them.
    for (const type of ['touchstart', 'touchmove']) {
      this.addEventListener(
        type,
        (e) => {
          if (this.#pinch && !this.rotatable && e.cancelable) e.preventDefault();
        },
        { passive: false },
      );
    }
    // A trackpad's pinch: a wheel with Control held, and in Safari a gesture.
    this.addEventListener('wheel', (e) => this.#wheel(e), { passive: false });
    this.addEventListener('gesturestart', (e) => this.#gestureStart(e));
    this.addEventListener('gesturechange', (e) => this.#gestureChange(e));
    this.addEventListener('gestureend', (e) => this.#gestureEnd(e));
  }

  // MARK: Properties

  /** SVG text, its bytes, or a URL; over `src` once set. Null shows nothing. */
  get source() {
    return this.#sourceSet ? this.#source : this.#url('src');
  }

  set source(value) {
    this.#source = value ?? null;
    this.#sourceSet = true;
    this.#load();
  }

  get src() {
    return this.getAttribute('src') ?? '';
  }

  set src(value) {
    this.setAttribute('src', value);
  }

  /** `gold`, `silver`, `copper`, a `#rrggbb` colour, or an `{ r, g, b }`
   *  in sRGB from 0 to 1. The engine's pale gold unless given. */
  get metal() {
    return this.#metal ?? this.getAttribute('metal') ?? 'gold';
  }

  set metal(value) {
    if (value === null || value === undefined) {
      this.#metal = null;
      this.removeAttribute('metal');
      this.#appear();
    } else if (typeof value === 'string') {
      this.#metal = null;
      this.setAttribute('metal', value);
      // The same string as before changes no attribute, but may replace a
      // colour given as an object.
      this.#appear();
    } else {
      this.#metal = value;
      this.#appear();
    }
  }

  #metal = null;

  /** `showcase`, the studio the badge is made for, `off`, lamps alone, for
   *  looking at its shape, or a lighting of the page's own, an object in the
   *  JSON every platform reads. A name is the `lighting` attribute; an
   *  object is copied as it is set, and given back as it was. */
  get lighting() {
    if (this.#lighting !== null) return JSON.parse(this.#lighting);
    return this.getAttribute('lighting') === 'off' ? 'off' : 'showcase';
  }

  set lighting(value) {
    if (value && typeof value === 'object') {
      this.#lighting = JSON.stringify(value);
      this.#appear();
    } else {
      this.#lighting = null;
      if (value === null || value === undefined) this.removeAttribute('lighting');
      else this.setAttribute('lighting', value);
      // The same name as before changes no attribute, but may replace an
      // object.
      this.#appear();
    }
  }

  /** A lighting given as an object, as JSON. */
  #lighting = null;

  /** EV the lighting is brought up by, or down below zero, on top of its
   *  own exposure: 0 unless given. */
  get lightingExposure() {
    return this.#number('lighting-exposure') ?? 0;
  }

  set lightingExposure(value) {
    this.#setNumber('lighting-exposure', value);
  }

  /** Radians the lighting is turned by about the vertical, on top of its
   *  own rotation, its panorama and the lamps that do not follow the
   *  camera: 0 unless given. */
  get lightingRotation() {
    return this.#number('lighting-rotation') ?? 0;
  }

  set lightingRotation(value) {
    this.#setNumber('lighting-rotation', value);
  }

  /** How much of the badge's colour is taken out, 0 to 1, its gloss left as
   *  it is: for one not earned yet. 0 unless given. */
  get grayscale() {
    return this.#number('grayscale') ?? 0;
  }

  set grayscale(value) {
    this.#setNumber('grayscale', value);
  }

  get metalLines() {
    return this.hasAttribute('metal-lines');
  }

  set metalLines(value) {
    this.toggleAttribute('metal-lines', Boolean(value));
  }

  get withoutHiddenFaces() {
    return this.hasAttribute('without-hidden-faces');
  }

  set withoutHiddenFaces(value) {
    this.toggleAttribute('without-hidden-faces', Boolean(value));
  }

  /** The SVG engraved on the badge's back: the source set here, or the URL
   *  in `reverse-logo`; null for none. */
  get reverseLogo() {
    return this.#reverseLogo ?? this.#url('reverse-logo');
  }

  set reverseLogo(value) {
    const logo = value || null;
    if (logo === this.#reverseLogo && (logo || !this.hasAttribute('reverse-logo'))) return;
    this.#reverseLogo = logo;
    // Either way what the attribute named is no longer it; taking it off
    // loads the badge again, as setting a new source here has to.
    if (this.hasAttribute('reverse-logo')) this.removeAttribute('reverse-logo');
    else this.#load();
  }

  /** The text engraved on the badge's back. */
  get reverseText() {
    return this.getAttribute('reverse-text') ?? '';
  }

  set reverseText(value) {
    if (value === null || value === undefined || value === '') this.removeAttribute('reverse-text');
    else this.setAttribute('reverse-text', value);
  }

  /** How many times its usual size the logo is. */
  get reverseLogoScale() {
    return this.#number('reverse-logo-scale') ?? 1;
  }

  set reverseLogoScale(value) {
    this.#setNumber('reverse-logo-scale', value);
  }

  /** How many times its usual size the text is. */
  get reverseTextScale() {
    return this.#number('reverse-text-scale') ?? 1;
  }

  set reverseTextScale(value) {
    this.#setNumber('reverse-text-scale', value);
  }

  /** How the two are set: `vertical`, the logo over the text; `horizontal`,
   *  to the left of it; or `automatic`, as the badge has room. */
  get reverseArrangement() {
    const value = this.getAttribute('reverse-arrangement');
    return ARRANGEMENTS.includes(value) ? value : 'automatic';
  }

  set reverseArrangement(value) {
    this.setAttribute('reverse-arrangement', value);
  }

  // On unless the attribute says "false", as `draggable` and `spellcheck`
  // are: an attribute that is there or not can only turn a thing on.

  /** Whether a flick keeps the badge turning; never while the system asks
   *  for reduced motion. */
  get momentum() {
    return this.getAttribute('momentum') !== 'false';
  }

  set momentum(value) {
    this.setAttribute('momentum', String(Boolean(value)));
  }

  /** Whether a pinch brings the badge closer. Off, the badge is put back at
   *  its size and a pinch is the page's. */
  get zoomable() {
    return this.getAttribute('zoomable') !== 'false';
  }

  set zoomable(value) {
    this.setAttribute('zoomable', String(Boolean(value)));
  }

  /** Whether a drag turns the badge. Off, the badge stops where it is and a
   *  drag is the page's, so that it scrolls under a finger on the badge. A
   *  pinch still brings it closer, and it still turns on its own and plays
   *  its entrance, which only a pinch then interrupts. */
  get rotatable() {
    return this.getAttribute('rotatable') !== 'false';
  }

  set rotatable(value) {
    this.setAttribute('rotatable', String(Boolean(value)));
  }

  /** The tilt the badge opens on, about x, radians: the engine's, slightly
   *  off-axis, unless given. A new one turns the badge to it. */
  get restingTilt() {
    return this.#number('resting-tilt') ?? this.#studio?.handling.restingTilt ?? 0;
  }

  set restingTilt(value) {
    this.#setNumber('resting-tilt', value);
  }

  /** The spin the badge opens on, about y, radians. */
  get restingSpin() {
    return this.#number('resting-spin') ?? this.#studio?.handling.restingSpin ?? 0;
  }

  set restingSpin(value) {
    this.#setNumber('resting-spin', value);
  }

  /** How the badge is turned this moment, radians: its tilt about x and its
   *  spin about y, as a drag, its coasting, turning on its own or an
   *  entrance leave it. Read only, and new on each read.
   *
   *  Not part of the API: for the studio editor on the site, and it may
   *  change. Left out of the type declarations and the README. */
  get pose() {
    return { tilt: this.#tilt, spin: this.#spin + this.#entranceLeft()[1] };
  }

  /** The attribute `name` as a number, or null if it is not one. */
  #number(name) {
    const text = this.getAttribute(name);
    if (text === null || text.trim() === '') return null;
    const value = Number(text);
    return Number.isFinite(value) ? value : null;
  }

  #setNumber(name, value) {
    if (value === null || value === undefined) this.removeAttribute(name);
    else this.setAttribute(name, String(value));
  }

  /** Whether the badge keeps turning on its own. A touch stops it until
   *  this is turned on again; never while the system asks for reduced
   *  motion. Off unless set. */
  get autoRotate() {
    return this.hasAttribute('auto-rotate') && this.getAttribute('auto-rotate') !== 'false';
  }

  set autoRotate(value) {
    this.toggleAttribute('auto-rotate', Boolean(value));
  }

  /** How fast the badge turns on its own, radians a second: the engine's,
   *  about once in twelve seconds, unless given. Above zero it turns
   *  counterclockwise seen from above, its face moving right, as a drag to
   *  the right turns it; below zero the other way. A flick turns it the way
   *  it was flicked. */
  get autoRotateSpeed() {
    return this.#number('auto-rotate-speed') ?? this.#studio?.handling.autoRotationSpeed ?? 0;
  }

  set autoRotateSpeed(value) {
    this.#setNumber('auto-rotate-speed', value);
  }

  /** How a new badge is brought on: `none`, at its pose at once (unless
   *  given), `spin-left` or `spin-right`, turning in about its own vertical
   *  axis, or `flip-up` or `flip-down`, turning over from its back as a coin
   *  does; each named for the way its face moves, as a drag that way would
   *  move it. A new one plays at once on the badge on screen, and waits while
   *  the element is off the screen. A touch ends a spin where it is, and a
   *  flip runs on to its end. None plays while the system asks for reduced
   *  motion. */
  get entrance() {
    const value = this.getAttribute('entrance');
    return ENTRANCES.includes(value) ? value : 'none';
  }

  set entrance(value) {
    this.setAttribute('entrance', value);
  }

  /** How long an entrance takes, seconds: the engine's, a second, unless
   *  given. */
  get entranceDuration() {
    return this.#number('entrance-duration') ?? this.#studio?.handling.entranceDuration ?? 1;
  }

  set entranceDuration(value) {
    this.#setNumber('entrance-duration', value);
  }

  /** `idle`, `minting`, `ready` or `failed`. */
  get state() {
    return this.#state;
  }

  /** The badge on screen once `ready`. */
  get badge() {
    return this.#state === 'ready' ? this.#badge : null;
  }

  /** Why it `failed`. */
  get error() {
    return this.#state === 'failed' ? this.#error : null;
  }

  attributeChangedCallback(name, old, value) {
    if (old === value) return;
    if (name === 'src') {
      if (!this.#sourceSet) this.#load();
    } else if (name === 'reverse-logo') {
      // The attribute set over a logo given as a source takes its place.
      if (value !== null) this.#reverseLogo = null;
      this.#load();
    } else if (name === 'metal-lines' || name === 'without-hidden-faces' || name.startsWith('reverse-')) {
      this.#load();
    } else if (name === 'metal') {
      // The attribute set over a colour given as an object takes its place.
      if (value !== null) this.#metal = null;
      this.#appear();
    } else if (name === 'lighting') {
      // The attribute set over a lighting given as an object takes its place.
      if (value !== null) this.#lighting = null;
      this.#appear();
    } else if (name === 'grayscale') {
      // Neither lit nor plated again: only drawn.
      this.#draw();
    } else if (name === 'zoomable') {
      if (!this.zoomable) {
        this.#pinch = null;
        this.#gesture = null;
        this.#see(1, { x: 0, y: 0 }, { x: 0, y: 0 });
      }
    } else if (name === 'rotatable') {
      if (!this.rotatable) {
        this.#pointer = null;
        this.#velocity = 0;
        // It may turn on its own again.
        this.#turnOn();
      }
    } else if (name === 'resting-tilt' || name === 'resting-spin') {
      this.#rest();
    } else if (name === 'auto-rotate') {
      // Turned on again, it turns again after a touch.
      if (this.autoRotate) this.#halted = false;
      this.#turnOn();
    } else if (name === 'entrance') {
      // A new one plays at once on the badge on screen.
      if (this.#badge && this.#stage) this.#enter();
    } else if (name === 'entrance-duration') {
      // Read as the entrance plays.
    } else if (name === 'auto-rotate-speed') {
      // A new speed sets which way it turns, until a flick, and starts it
      // again after a touch.
      this.#halted = false;
      const speed = this.autoRotateSpeed;
      if (speed !== 0) this.#direction = Math.sign(speed);
      this.#turnOn();
    } else {
      this.#appear();
    }
  }

  // MARK: Life

  connectedCallback() {
    // Set on the element before it was defined, they are its own and hide
    // the class's: set them again through it.
    for (const name of [
      'source',
      'src',
      'metal',
      'lighting',
      'lightingExposure',
      'lightingRotation',
      'grayscale',
      'metalLines',
      'withoutHiddenFaces',
      'reverseLogo',
      'reverseText',
      'reverseLogoScale',
      'reverseTextScale',
      'reverseArrangement',
      'momentum',
      'zoomable',
      'rotatable',
      'restingTilt',
      'restingSpin',
      'autoRotate',
      'autoRotateSpeed',
      'entrance',
      'entranceDuration',
    ]) {
      if (Object.hasOwn(this, name)) {
        const value = this[name];
        delete this[name];
        this[name] = value;
      }
    }
    // Moved within the page: it is still set up.
    if (this.#live) return;
    this.#live = true;
    // A studio that would not set up is tried again.
    this.#broken = null;
    this.#resize = new ResizeObserver((entries) => this.#resized(entries[0]));
    try {
      this.#resize.observe(this, { box: 'device-pixel-content-box' });
    } catch {
      this.#resize.observe(this);
    }
    this.#intersect = new IntersectionObserver((entries) => {
      this.#visible = entries[entries.length - 1].isIntersecting;
      if (this.#visible && this.#dirty) this.#draw();
      // Turning on its own only while it can be seen.
      if (this.#visible) this.#turnOn();
    });
    reducedMotion?.addEventListener?.('change', this.#motionChanged);
    this.#intersect.observe(this);
    this.#placeholder.classList.toggle('gone', this.#placeholderGone());
    this.#studioReady = this.#setUp();
    // The badge it had when it went is shown again if it is still the one
    // asked for; anything else is minted.
    if (!(this.#state === 'ready' && this.#badge && sameKey(this.#key, this.#currentKey()))) this.#load();
  }

  disconnectedCallback() {
    // Moved within the page, it is connected again before this runs.
    queueMicrotask(() => {
      if (!this.isConnected && this.#live) this.#tearDown();
    });
  }

  #tearDown() {
    this.#live = false;
    this.#resize.disconnect();
    this.#intersect.disconnect();
    reducedMotion?.removeEventListener?.('change', this.#motionChanged);
    if (this.#minting) {
      // Given up, not failed: minted again if the element comes back.
      this.#generation++;
      this.#giveUp();
      this.#key = null;
    }
    cancelAnimationFrame(this.#frame);
    this.#frame = 0;
    cancelAnimationFrame(this.#zoomFrame);
    this.#zoomFrame = 0;
    this.#pointer = null;
    this.#touches.clear();
    this.#press = null;
    this.#pinch = null;
    this.#gesture = null;
    this.#velocity = 0;
    this.#entering = null;
    // The GPU's copy goes; the badge stays, to show again if the element
    // comes back.
    this.#stage?.dispose();
    this.#stage = null;
  }

  /** Sets up the studio and the element's stage in it, and shows the badge
   *  it has. False if the studio would not set up, or the element has gone. */
  async #setUp() {
    try {
      const studio = (this.#studio = await setUpStudio());
      if (!this.#live) return false;
      if (this.#stage) return true;
      this.#context ??= this.#canvas.getContext('2d');
      const stage = (this.#stage = new Stage(studio));
      stage.onRestored = () => this.#draw();
      if (!this.#posed) {
        this.#posed = true;
        this.#rested = null;
        this.#rest();
      }
      this.#pose();
      if (this.#badge) {
        this.#show(this.#badge);
        this.#draw();
        if (!this.#settled) this.#settle();
        this.#turnOn();
      }
      return true;
    } catch (e) {
      if (!this.#live) return false;
      this.#generation++;
      this.#giveUp();
      this.#broken =
        e instanceof LusterError ? e : new LusterError('engineFailure', `the view could not start: ${e?.message ?? e}`);
      this.#report('failed', null, this.#broken);
      return false;
    }
  }

  // MARK: The badge

  /** What the element is asked to show: the badge it has is for this. */
  #currentKey() {
    return [
      this.#asked(),
      this.metalLines,
      this.withoutHiddenFaces,
      this.#reverseLogo ?? this.getAttribute('reverse-logo'),
      this.reverseText,
      this.reverseLogoScale,
      this.reverseTextScale,
      this.reverseArrangement,
    ];
  }

  /** `source` once set, `src` until then. */
  #asked() {
    return this.#sourceSet ? this.#source : this.getAttribute('src');
  }

  /** The URL an attribute names; null for none, or for what is no URL. */
  #url(attribute) {
    const named = this.getAttribute(attribute);
    if (!named) return null;
    try {
      return new URL(named, this.ownerDocument.baseURI);
    } catch {
      return null;
    }
  }

  /** Whether there is no source to show. */
  #empty() {
    const source = this.#asked();
    return source === null || source === undefined || source === '';
  }

  #options() {
    return {
      metalLines: this.metalLines,
      withoutHiddenFaces: this.withoutHiddenFaces,
      reverse: {
        logo: this.reverseLogo,
        text: this.reverseText,
        logoScale: this.reverseLogoScale,
        textScale: this.reverseTextScale,
        arrangement: this.reverseArrangement,
      },
    };
  }

  #giveUp() {
    this.#minting?.abort();
    this.#minting = null;
  }

  async #load() {
    if (!this.#live) return;
    // A studio that would not set up is tried again for what is asked next,
    // and fails it if it still will not.
    if (this.#broken) {
      this.#broken = null;
      this.#studioReady = this.#setUp();
    }
    this.#giveUp();
    const mine = ++this.#generation;
    this.#key = this.#currentKey();
    if (this.#empty()) {
      this.#badge = null;
      this.#entering = null;
      if (this.#stage) this.#show(null);
      this.#settled = false;
      this.#emptied++;
      this.#draw();
      this.#report('idle', null, null);
      return;
    }
    const source = this.source;
    if (source === null) {
      const src = this.getAttribute('src');
      this.#report('failed', null, new LusterError('unreadableSource', `${src} is not a URL`));
      return;
    }
    if (!this.reverseLogo && this.getAttribute('reverse-logo')) {
      const logo = this.getAttribute('reverse-logo');
      this.#report('failed', null, new LusterError('unreadableSource', `${logo} is not a URL`));
      return;
    }
    this.#report('minting', null, null);
    const minting = (this.#minting = new AbortController());
    try {
      // Struck while the studio sets up; shown once both are done.
      const badge = await Luster.mint(source, { ...this.#options(), signal: minting.signal });
      if (mine !== this.#generation) return;
      this.#minting = null;
      // A studio that would not set up is the element's failure, told once.
      if (!(await this.#studioReady) || mine !== this.#generation) return;
      this.#badge = badge;
      // A new badge costs more to draw, or less: its turns find their pace
      // again.
      this.#turningScale = 1;
      this.#tried = null;
      if (this.#stage) this.#show(badge);
      this.#enter();
      this.#report('ready', badge, null);
      if (!this.#settled) this.#settle();
    } catch (e) {
      if (mine !== this.#generation) return;
      this.#minting = null;
      if (!(await this.#studioReady) || mine !== this.#generation) return;
      this.#report('failed', null, e);
    }
  }

  #report(state, badge, error) {
    this.#state = state;
    this.#error = error;
    this.setAttribute('state', state);
    this.#placeholder.classList.toggle('gone', this.#placeholderGone());
    this.dispatchEvent(new CustomEvent('statechange', { detail: { state, badge, error } }));
  }

  /** Gone while there is nothing to wait for, and once a badge is on
   *  screen: a later source's mint or failure leaves it there. */
  #placeholderGone() {
    return this.#empty() || (this.#settled && this.#badge !== null);
  }

  /** Lets the placeholder go once the badge has reached the screen: two
   *  frames on, as the first frame that draws it can be slow to show. A
   *  newer source does not stop it: the badge stays on screen while the next
   *  is struck. */
  #settle() {
    const emptied = this.#emptied;
    requestAnimationFrame(() =>
      requestAnimationFrame(() => {
        if (emptied !== this.#emptied || !this.#badge || !this.#stage) return;
        this.#settled = true;
        this.#placeholder.classList.toggle('gone', this.#placeholderGone());
      }),
    );
  }

  #appearance() {
    const metals = this.#studio?.metals;
    return { metal: metalColor(this.#metal ?? this.getAttribute('metal'), metals), lighting: this.#lit() };
  }

  /** The lighting the studio builds of what is set; one it cannot read
   *  leaves the last it could, and is told on the console. */
  #lit() {
    const source = this.#lighting ?? lightingSource(this.getAttribute('lighting'));
    try {
      this.#litBy = this.#studio.lighting(source, this.lightingExposure, this.lightingRotation);
    } catch (e) {
      console.error('luster: the lighting could not be read', e);
      this.#litBy ??= this.#studio.lighting('showcase');
    }
    return this.#litBy;
  }

  #litBy = null;

  /** Puts `badge` on stage, and draws again once a lighting still being
   *  painted has come. */
  #show(badge) {
    const stage = this.#stage;
    stage.show(badge, this.#appearance()).then(() => {
      if (stage === this.#stage) this.#draw();
    }, (e) => console.error('luster: the lighting could not be painted', e));
  }

  #appear() {
    const stage = this.#stage;
    if (!stage) return;
    stage.plate(this.#appearance()).then(() => {
      if (stage === this.#stage) this.#draw();
    }, (e) => console.error('luster: the lighting could not be painted', e));
    this.#draw();
  }

  // MARK: Drawing

  #resized(entry) {
    const device = entry.devicePixelContentBoxSize?.[0];
    const ratio = globalThis.devicePixelRatio || 1;
    const width = device ? device.inlineSize : Math.round(entry.contentRect.width * ratio);
    const height = device ? device.blockSize : Math.round(entry.contentRect.height * ratio);
    if (width === this.#width && height === this.#height) return;
    this.#width = width;
    this.#height = height;
    this.#turningScale = 1;
    this.#tried = null;
    // Drawn now, before the page is painted, so that it never shows
    // stretched.
    this.#draw();
  }

  #draw() {
    const stage = this.#stage;
    if (!stage || !this.#context || this.#width === 0 || this.#height === 0) return;
    if (!this.#visible) {
      this.#dirty = true;
      return;
    }
    this.#dirty = false;
    stage.grayscale = grayscaleAmount(this.grayscale);
    const scale = this.#moving ? this.#turningScale : 1;
    const width = Math.max(1, Math.round(this.#width * scale));
    const height = Math.max(1, Math.round(this.#height * scale));
    if (this.#canvas.width !== width || this.#canvas.height !== height) {
      this.#canvas.width = width;
      this.#canvas.height = height;
    }
    stage.draw(this.#context, width, height, this.#zoom, this.#look);
  }

  // MARK: Turning it

  get #moving() {
    return this.#pointer !== null || this.#velocity !== 0 || this.#entranceRunning || this.#turningOnItsOwn;
  }

  /** Whether the entrance moves on: only while it can be seen, so that it
   *  is not played out off the screen. */
  get #entranceRunning() {
    return this.#entering !== null && this.#visible;
  }

  /** What is left of the entrance under way: a flip about the badge's own
   *  x, turned after the pose, and a spin to add to the pose's. */
  #entranceLeft() {
    const entering = this.#entering;
    const engine = this.#studio?.engine;
    if (!entering || !engine) return [0, 0];
    const left = engine.entrance(entering.kind, entering.elapsed / Math.max(this.entranceDuration, 0.001));
    return [left[0], left[1]];
  }

  /** Turns the badge on the stage to its pose, and what is left of the
   *  entrance. */
  #pose() {
    const [flip, spin] = this.#entranceLeft();
    this.#stage?.pose(this.#tilt, this.#spin + spin, flip);
  }

  /** Starts the entrance on the badge on screen, unless it has none. */
  #enter() {
    const kind = this.entrance;
    this.#entering = kind === 'none' || reducedMotion?.matches || !(this.entranceDuration > 0) ? null : { kind, elapsed: 0 };
    this.#pose();
    this.#draw();
    this.#turnOn();
  }

  /** A touch ends a spin entrance where it is, the spin kept in the pose.
   *  A flip, which no tilt and spin can hold, runs on to its end under the
   *  finger. */
  #settleEntrance() {
    const kind = this.#entering?.kind;
    if (kind !== 'spin-left' && kind !== 'spin-right') return;
    this.#spin += this.#entranceLeft()[1];
    this.#entering = null;
    this.#pose();
  }

  /** Whether the badge turns on its own now: asked to, with a badge on
   *  screen and nothing holding it. */
  get #turningOnItsOwn() {
    return (
      this.autoRotate &&
      !this.#halted &&
      this.autoRotateSpeed !== 0 &&
      !reducedMotion?.matches &&
      this.#visible &&
      this.#badge !== null &&
      this.#pointer === null &&
      this.#pinch === null &&
      this.#gesture === null
    );
  }

  /** Turns the badge to its resting pose, if that is not the one it was last
   *  turned to. Before the studio is set up, it is turned there as it is. */
  #rest() {
    const handling = this.#studio?.handling;
    if (!handling || !this.#posed) return;
    const tilt = Math.min(handling.tiltLimit, Math.max(-handling.tiltLimit, this.restingTilt));
    const spin = this.restingSpin;
    if (this.#rested && this.#rested.tilt === tilt && this.#rested.spin === spin) return;
    this.#rested = { tilt, spin };
    this.#velocity = 0;
    this.#tilt = tilt;
    this.#spin = spin;
    this.#pose();
    if (this.#badge) this.#draw();
  }

  #down(e) {
    if (e.pointerType === 'mouse' && e.button !== 0) return;
    if (!this.#badge) return;
    if (e.pointerType === 'touch') this.#touches.set(e.pointerId, { x: e.clientX, y: e.clientY });
    const pinches = this.#touches.size === 2 && this.zoomable;
    if (pinches || this.rotatable) {
      this.#halted = true;
      this.#settleEntrance();
    }
    if (pinches) {
      // A second finger: the drag gives way to a pinch, without a flick.
      this.#pointer = null;
      this.#press = null;
      this.#velocity = 0;
      this.#lastTap = null;
      const at = this.#between();
      this.#pinch = { spread: this.#spread(), zoom: this.#zoom, point: this.#under(at) };
      return;
    }
    if (this.#pointer !== null || this.#pinch || !e.isPrimary) return;
    this.#press = { id: e.pointerId, t: e.timeStamp, x: e.clientX, y: e.clientY };
    if (!this.rotatable) return;
    this.#pointer = { id: e.pointerId, x: e.clientX, y: e.clientY };
    try {
      this.setPointerCapture(e.pointerId);
    } catch {
      // A pointer no longer down; its drag ends with its up.
    }
    this.#velocity = 0;
    this.#samples = [{ t: e.timeStamp, x: e.clientX }];
    this.#turnOn();
  }

  #move(e) {
    const touch = this.#touches.get(e.pointerId);
    if (touch) {
      touch.x = e.clientX;
      touch.y = e.clientY;
    }
    if (this.#pinch) {
      // The point of the badge between the fingers stays between them.
      const pinch = this.#pinch;
      if (touch && this.#touches.size >= 2) this.#see((pinch.zoom * this.#spread()) / pinch.spread, pinch.point, this.#between());
      return;
    }
    const pointer = this.#pointer;
    if (!pointer || e.pointerId !== pointer.id) return;
    const handling = this.#studio.handling;
    const dx = e.clientX - pointer.x;
    const dy = e.clientY - pointer.y;
    pointer.x = e.clientX;
    pointer.y = e.clientY;
    this.#spin += dx * handling.spinPerPoint;
    this.#tilt = Math.min(handling.tiltLimit, Math.max(-handling.tiltLimit, this.#tilt + dy * handling.tiltPerPoint));
    this.#pose();
    this.#samples.push({ t: e.timeStamp, x: e.clientX });
    while (this.#samples.length > 2 && e.timeStamp - this.#samples[0].t > FLICK_WINDOW) this.#samples.shift();
  }

  #up(e, cancelled = false) {
    this.#touches.delete(e.pointerId);
    // A pinch ends with its fingers; one left behind does not drag. Two
    // still down carry it on from where they are.
    if (this.#pinch) {
      this.#pinch = this.#touches.size < 2 ? null : { spread: this.#spread(), zoom: this.#zoom, point: this.#under(this.#between()) };
      if (!this.#pinch) this.#turnOn();
      return;
    }
    const press = this.#press;
    if (press?.id === e.pointerId) {
      this.#press = null;
      if (!cancelled) this.#tapped(press, e);
    }
    const pointer = this.#pointer;
    if (!pointer || e.pointerId !== pointer.id) return;
    this.#pointer = null;
    const still = reducedMotion?.matches || !this.momentum;
    this.#velocity = cancelled || still ? 0 : this.#flick(e.timeStamp) * this.#studio.handling.spinPerPoint;
    if (this.#velocity !== 0) this.#direction = Math.sign(this.#velocity);
    this.#turnOn();
  }

  // MARK: Bringing it closer

  /** The distance between the first two fingers down, CSS pixels. */
  #spread() {
    const [a, b] = this.#touches.values();
    return Math.max(1, Math.hypot(a.x - b.x, a.y - b.y));
  }

  /** The point halfway between the first two fingers down. */
  #between() {
    const [a, b] = this.#touches.values();
    return this.#at((a.x + b.x) / 2, (a.y + b.y) / 2);
  }

  /** A point in the view, in fractions of it from its middle. */
  #at(clientX, clientY) {
    // The canvas's box: the element's, less any border and padding.
    const box = this.#canvas.getBoundingClientRect();
    return {
      x: (clientX - box.left) / Math.max(box.width, 1) - 0.5,
      y: (clientY - box.top) / Math.max(box.height, 1) - 0.5,
    };
  }

  /** The point of the badge's frame seen at `at`. */
  #under(at) {
    return { x: this.#look.x + at.x / this.#zoom, y: this.#look.y + at.y / this.#zoom };
  }

  /** Brings the badge `zoom` times closer with `point` of its frame seen at
   *  `at` in the view, as near as the engine's frame lets it. */
  #see(zoom, point, at) {
    const engine = this.#studio?.engine;
    if (!engine) return;
    const look = engine.look(zoom, point.x, point.y, at.x, at.y);
    ({ zoom } = look);
    const { x, y } = look;
    look.free();
    if (zoom === this.#zoom && x === this.#look.x && y === this.#look.y) return;
    this.#zoom = zoom;
    this.#look = { x, y };
    // Once a frame, however often the fingers move.
    this.#zoomFrame ||= requestAnimationFrame(() => {
      this.#zoomFrame = 0;
      this.#draw();
    });
  }

  /** A press let go where it began, soon: a second one soon after puts the
   *  badge back at its size. */
  #tapped(from, e) {
    const near = (a) => Math.hypot(e.clientX - a.x, e.clientY - a.y) <= TAP_SLOP;
    if (e.timeStamp - from.t > DOUBLE_TAP_TIME || !near(from)) return;
    const last = this.#lastTap;
    if (last && e.timeStamp - last.t <= DOUBLE_TAP_TIME && near(last)) {
      this.#lastTap = null;
      this.#see(1, { x: 0, y: 0 }, { x: 0, y: 0 });
    } else {
      this.#lastTap = { t: e.timeStamp, x: e.clientX, y: e.clientY };
    }
  }

  #wheel(e) {
    if (!this.#badge || !this.zoomable) return;
    const unit = e.deltaMode === 1 ? 16 : e.deltaMode === 2 ? this.clientHeight : 1;
    if (e.ctrlKey) {
      e.preventDefault();
      this.#halted = true;
      if (this.#gesture) return;
      const at = this.#at(e.clientX, e.clientY);
      this.#see(this.#zoom * Math.exp((-e.deltaY * unit) / 100), this.#under(at), at);
      return;
    }
    // At its size the page scrolls; closer, a slide looks about the badge.
    if (this.#zoom === 1) return;
    e.preventDefault();
    const frame = { width: this.#canvas.clientWidth * this.#zoom, height: this.#canvas.clientHeight * this.#zoom };
    const look = this.#look;
    const to = { x: look.x + (e.deltaX * unit) / frame.width, y: look.y + (e.deltaY * unit) / frame.height };
    this.#see(this.#zoom, to, { x: 0, y: 0 });
  }

  // Safari's own, for a trackpad; on a phone the fingers are pointers. While
  // it zooms, the page is kept from zooming.
  #gestureStart(e) {
    if (!this.zoomable) return;
    e.preventDefault();
    if (!this.#badge || this.#touches.size > 0) return;
    this.#halted = true;
    const at = this.#at(e.clientX, e.clientY);
    this.#gesture = { zoom: this.#zoom, point: this.#under(at), at };
  }

  #gestureChange(e) {
    if (!this.zoomable) return;
    e.preventDefault();
    const gesture = this.#gesture;
    if (gesture) this.#see(gesture.zoom * e.scale, gesture.point, gesture.at);
  }

  #gestureEnd(e) {
    if (!this.zoomable) return;
    e.preventDefault();
    this.#gesture = null;
    this.#turnOn();
  }

  /** The finger's speed across as it let go, points a second: none if it
   *  had come to rest. */
  #flick(now) {
    const samples = this.#samples.filter((s) => now - s.t <= FLICK_WINDOW);
    if (samples.length < 2) return 0;
    const first = samples[0];
    const last = samples[samples.length - 1];
    if (now - last.t > FLICK_REST || last.t <= first.t) return 0;
    const speed = ((last.x - first.x) / (last.t - first.t)) * 1000;
    if (Math.abs(speed) < FLICK_SLOWEST) return 0;
    return Math.max(-FLICK_FASTEST, Math.min(FLICK_FASTEST, speed));
  }

  /** Draws every frame while the badge turns. */
  #turnOn() {
    if (this.#frame) return;
    this.#lastFrame = 0;
    this.#frame = requestAnimationFrame((t) => this.#tick(t));
  }

  #tick(now) {
    const dt = this.#lastFrame ? (now - this.#lastFrame) / 1000 : 0;
    this.#lastFrame = now;
    this.#frame = 0;
    if (!this.#stage) return;
    this.#pace(dt);
    if (this.#entranceRunning) {
      this.#entering.elapsed += dt;
      if (this.#entering.elapsed >= this.entranceDuration) this.#entering = null;
      this.#pose();
    }
    const speed = Math.abs(this.autoRotateSpeed);
    if (this.#turningOnItsOwn && Math.abs(this.#velocity) <= speed) {
      // A flick slower than the turn on its own gives way to it.
      this.#velocity = 0;
      this.#spin += this.#direction * speed * dt;
      this.#pose();
    } else if (this.#pointer === null && this.#velocity !== 0) {
      const coast = this.#studio.engine.coast(this.#velocity, dt);
      this.#spin += coast.turn;
      this.#velocity = coast.velocity;
      coast.free();
      this.#pose();
    }
    if (this.#moving) {
      this.#draw();
      this.#frame = requestAnimationFrame((t) => this.#tick(t));
    } else {
      // At rest: drawn once more, at full resolution.
      this.#turned = 0;
      this.#intervals = [];
      this.#held = false;
      this.#draw();
    }
  }

  /** Draws the badge coarser while it turns if frames come too slowly, and
   *  keeps the resolution it settles on for the next turn; at rest it is
   *  drawn in full. */
  #pace(dt) {
    if (++this.#turned <= 3 || dt === 0) return;
    this.#intervals.push(dt);
    if (this.#intervals.length < PACE_FRAMES) return;
    const pace = median(this.#intervals);
    this.#intervals = [];
    const tried = this.#tried;
    this.#tried = null;
    if (tried && pace > tried.pace * 0.85) {
      // Coarser came no sooner: the frames wait on something else.
      this.#turningScale = tried.scale;
      this.#held = true;
      return;
    }
    if (pace > SLOW_FRAME && this.#turningScale > COARSEST && !this.#held) {
      // A frame's cost goes with its pixels, the square of the scale.
      const keepsUp = this.#turningScale * Math.sqrt(SLOW_FRAME / pace) * 0.95;
      this.#tried = { scale: this.#turningScale, pace };
      this.#turningScale = Math.max(COARSEST, Math.min(keepsUp, this.#turningScale * 0.9));
    }
  }
}

function sameKey(a, b) {
  return a !== null && a.length === b.length && a.every((x, i) => x === b[i]);
}

function median(values) {
  const sorted = [...values].sort((a, b) => a - b);
  return sorted[sorted.length >> 1];
}

if (!customElements.get('luster-view')) customElements.define('luster-view', LusterView);
