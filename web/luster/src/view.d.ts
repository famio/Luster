import type { LusterArrangement, LusterBadge, LusterError, LusterLighting, LusterSource, Rgba } from './index.js';

export type LusterViewState = 'idle' | 'minting' | 'ready' | 'failed';

export interface LusterStateChange {
  readonly state: LusterViewState;
  /** The badge on screen, once `ready`. */
  readonly badge: LusterBadge | null;
  /** Why it `failed`. */
  readonly error: LusterError | Error | null;
}

/**
 * `<luster-view>`: a badge minted from an SVG, lit in the studio, drawn by
 * three.js. Drag to turn it; it keeps spinning briefly with momentum, unless
 * the system asks for reduced motion. Pinch to bring it closer and slide two
 * fingers to look about it; a double tap puts it back.
 *
 * Its children are a placeholder, shown in the middle while a source is set
 * and no badge is on screen; the element's `state` attribute says why. A
 * badge struck later takes the place of the one on screen without it.
 *
 * Attributes: `src`, `metal`, `lighting`, `lighting-exposure` (EV) and
 * `lighting-rotation` (radians), `grayscale` (0 to 1), `metal-lines`,
 * `without-hidden-faces`, `reverse-logo` (a URL) and `reverse-text`, engraved
 * on the badge's back, `reverse-logo-scale`, `reverse-text-scale` and
 * `reverse-arrangement` (`automatic`, `vertical` or `horizontal`), `resting-tilt` and `resting-spin` (radians),
 * `auto-rotate`, which is off unless there, `auto-rotate-speed` (radians a
 * second), `entrance` (`none`,
 * `spin-left`, `spin-right`, `flip-up` or `flip-down`) and `entrance-duration`
 * (seconds), and `momentum`, `zoomable` and `rotatable`, which are on unless set to
 * `"false"`. Fires `statechange` each time it reports a state.
 */
export class LusterView extends HTMLElement {
  /** SVG text, its bytes, or a URL; over `src` once set. Null shows nothing. */
  source: LusterSource | null;
  /** The SVG's URL, resolved against the document when it is fetched. */
  src: string;
  /** `gold`, `silver`, `copper`, a `#rrggbb` colour, or a colour in sRGB
   *  from 0 to 1. The engine's pale gold unless given. */
  metal: 'gold' | 'silver' | 'copper' | string | Omit<Rgba, 'a'> | null;
  /** `showcase`, the studio the badge is made for, `off`, lamps alone, for
   *  looking at its shape, or a lighting of the page's own. A name is the
   *  `lighting` attribute; an object is copied as it is set, and given back
   *  as it was. Its panorama is painted in a worker the first time, the
   *  badge keeping the lighting it had meanwhile. One that cannot be read
   *  leaves the last that could, and is told on the console. */
  get lighting(): 'showcase' | 'off' | LusterLighting;
  set lighting(value: 'showcase' | 'off' | LusterLighting | null);
  /** EV the lighting is brought up by, or down below zero, on top of its
   *  own exposure: 0 unless given. */
  lightingExposure: number;
  /** Radians the lighting is turned by about the vertical, on top of its
   *  own rotation: 0 unless given. */
  lightingRotation: number;
  /** How much of the badge's colour is taken out, 0 to 1, its gloss left as
   *  it is: 1 for a badge not earned yet, brought back to 0 as it is. It
   *  lights and plates nothing again, so it can change every frame. 0
   *  unless given. */
  grayscale: number;
  /** Leave the lines and the edge's top in the metal. */
  metalLines: boolean;
  /** Leave out the triangles no view can see. */
  withoutHiddenFaces: boolean;
  /** The logo engraved on the badge's back, as SVG text, its bytes or a URL;
   *  null for none. The `reverse-logo` attribute names it by its URL, and
   *  whichever of the two was set last is the one engraved. */
  get reverseLogo(): LusterSource | null;
  set reverseLogo(value: LusterSource | null);
  /** The text engraved on the badge's back: the date it was
   *  earned, say. See `LusterReverse` for what it can hold. */
  reverseText: string;
  /** How many times its usual size each is, and how the two are set: see
   *  `LusterReverse`. */
  reverseLogoScale: number;
  reverseTextScale: number;
  reverseArrangement: LusterArrangement;
  /** Whether a flick keeps the badge turning; never while the system asks
   *  for reduced motion. */
  momentum: boolean;
  /** Whether a pinch brings the badge closer. Off, the badge is put back at
   *  its size and a pinch is the page's. */
  zoomable: boolean;
  /** Whether a drag turns the badge. Off, the badge stops where it is and a
   *  drag is the page's, so that it scrolls under a finger on the badge. A
   *  pinch still brings it closer, and it still turns on its own and plays
   *  its entrance, which only a pinch then interrupts. */
  rotatable: boolean;
  /** The tilt the badge opens on, about x, radians: slightly off-axis
   *  unless given. A new one turns the badge to it; it is kept within the
   *  limit a drag has. */
  restingTilt: number;
  /** The spin the badge opens on, about y, radians. A new one turns the
   *  badge to it. */
  restingSpin: number;
  /** Whether the badge keeps turning on its own while it can be seen. A
   *  touch stops it until this is turned on again; never while the system
   *  asks for reduced motion. Off unless set. */
  autoRotate: boolean;
  /** How fast the badge turns on its own, radians a second: about once in
   *  twelve seconds unless given. Above zero it turns
   *  counterclockwise seen from above, its face moving right, as a drag to
   *  the right turns it; below zero the other way. A flick turns it the way
   *  it was flicked. */
  autoRotateSpeed: number;
  /** How a new badge is brought on: `none`, at its pose at once (unless
   *  given), `spin-left` or `spin-right`, turning in about its own vertical
   *  axis, or `flip-up` or `flip-down`, turning over from its back as a coin
   *  does; each named for the way its face moves, as a drag that way would
   *  move it. A new one plays at once on the badge on screen, and waits while
   *  the element is off the screen. A touch ends a spin where it is, and a
   *  flip runs on to its end. None plays while the system asks for reduced
   *  motion. */
  entrance: 'none' | 'spin-left' | 'spin-right' | 'flip-up' | 'flip-down';
  /** How long an entrance takes, seconds: a second unless given. */
  entranceDuration: number;
  readonly state: LusterViewState;
  /** The badge on screen once `ready`. */
  readonly badge: LusterBadge | null;
  /** Why it `failed`. */
  readonly error: LusterError | Error | null;

  addEventListener<K extends keyof LusterViewEventMap>(
    type: K,
    listener: (this: LusterView, event: LusterViewEventMap[K]) => unknown,
    options?: boolean | AddEventListenerOptions,
  ): void;
  addEventListener(
    type: string,
    listener: EventListenerOrEventListenerObject,
    options?: boolean | AddEventListenerOptions,
  ): void;
  removeEventListener<K extends keyof LusterViewEventMap>(
    type: K,
    listener: (this: LusterView, event: LusterViewEventMap[K]) => unknown,
    options?: boolean | EventListenerOptions,
  ): void;
  removeEventListener(
    type: string,
    listener: EventListenerOrEventListenerObject,
    options?: boolean | EventListenerOptions,
  ): void;
}

export interface LusterViewEventMap extends HTMLElementEventMap {
  statechange: CustomEvent<LusterStateChange>;
}

declare global {
  interface HTMLElementTagNameMap {
    'luster-view': LusterView;
  }
}
