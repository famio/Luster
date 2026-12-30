/** sRGB, straight alpha, each 0 to 1. */
export interface Rgba {
  r: number;
  g: number;
  b: number;
  a: number;
}

export type LusterErrorKind =
  /** The data is not an SVG document. */
  | 'invalidSvg'
  /** The SVG exceeds the engine's limits (shapes, path segments, …). */
  | 'inputTooComplex'
  /** The SVG draws nothing a badge can be made of. */
  | 'nothingToMint'
  /** The reverse's text has characters the engine has no outlines for. */
  | 'unsupportedText'
  /** The source is larger than `Luster.maximumBytes`. */
  | 'tooLarge'
  /** The URL could not be fetched. */
  | 'unreadableSource'
  /** The engine itself went wrong: a bug, not the document's doing. */
  | 'engineFailure'
  /** A lighting that is none, or of a newer version than this engine reads. */
  | 'invalidLighting';

/** Why a badge could not be made: the document, its source, or the engine. */
export class LusterError extends Error {
  constructor(kind: LusterErrorKind, message: string);
  readonly name: 'LusterError';
  readonly kind: LusterErrorKind;
}

/** What is engraved on a badge's back: cut into the metal, its floor polished
 *  where the back is satin. */
export interface LusterReverse {
  /** In the order they are set: from the top, or from the left. At most 8,
   *  with 100 characters in all; more fail with `inputTooComplex`. */
  parts: LusterReversePart[];
  /** `vertical`, one under another; `horizontal`, side by side from the left;
   *  or `automatic`, unless given: `vertical`, but `horizontal` on a badge so
   *  low that they are much larger that way. */
  arrangement?: LusterArrangement;
}

/** A logo or a text on a badge's back. Its `scale` is how many times its usual
 *  size it is, 0.1 to 10; where the badge has no room for that, all the parts
 *  are made smaller together. */
export type LusterReversePart =
  /** An SVG, a source as the badge's own is. It is engraved wherever it
   *  paints, whatever the colour, and what it leaves clear stays standing. */
  | { logo: LusterSource; text?: undefined; scale?: number }
  /** The date the badge was earned, say. Printable ASCII, spaces, line breaks
   *  and 年月日: any other character fails with `unsupportedText`. */
  | { text: string; logo?: undefined; scale?: number };

export type LusterArrangement = 'automatic' | 'vertical' | 'horizontal';

export interface MintOptions {
  /** Leave out the triangles no view can see: a smaller badge to send on, at
   *  the cost of the work to find them. */
  withoutHiddenFaces?: boolean;
  /** Leave the lines and the edge's top in the metal, rather than plate them
   *  in the colours the document paints on them. */
  metalLines?: boolean;
  /** What is engraved on the back: nothing unless given. */
  reverse?: LusterReverse | null;
  /** Gives the badge up: the promise rejects with the signal's reason, and the
   *  mint stops once no one else is waiting for it. */
  signal?: AbortSignal;
}

/** One submesh, in glTF's and three.js's space: right-handed, y up, the
 *  badge's face turned towards +z. */
export interface Submesh {
  readonly name: string;
  /** Indexes the badge's materials. */
  readonly material: number;
  /** Interleaved, twelve floats a vertex: position (3), normal (3), texture
   *  coordinates (2, v running down the image, as glTF's) and tangent (4, w
   *  the handedness). */
  readonly vertices: Float32Array;
  /** Three a triangle, wound counter-clockwise seen from outside. */
  readonly indices: Uint32Array;
  readonly vertexCount: number;
  /** The lowest corner of the submesh's bounds, x, y and z. */
  readonly min: Float32Array;
  readonly max: Float32Array;
}

export type MaterialRole = 'plated' | 'goldBack' | 'field' | 'art' | 'glaze';

export interface Material {
  readonly name: string;
  readonly role: MaterialRole;
  readonly color: Readonly<Rgba>;
  readonly metallic: number;
  readonly roughness: number;
  /** A texture for the front face, where the document's colour changes across
   *  it; indexes the badge's textures. */
  readonly texture: number | undefined;
}

/** A texture with its mip chain, made by the engine so that every renderer
 *  filters the same levels: RGBA8, sRGB-encoded, rows top to bottom; each level
 *  `max(1, width >> i)` by `max(1, height >> i)`, to one texel. */
export interface Sheet {
  readonly width: number;
  readonly height: number;
  readonly levels: readonly Uint8Array[];
}

/** A struck badge: what a view shows, and the bytes to send one somewhere
 *  else. Its meshes are shared with everyone given the same badge: read them,
 *  change none. */
export class LusterBadge {
  private constructor();
  /** Identifies the badge: the document and the options it was struck with.
   *  Equal keys mean the same badge. */
  readonly designKey: string;
  readonly submeshes: readonly Submesh[];
  readonly materials: readonly Material[];
  /** In the order `Material.texture` indexes them. */
  readonly textures: readonly Sheet[];
  /** The badge as a glTF binary: meshes, materials and textures in one file,
   *  its metal plated in `metal` (the engine's pale gold unless given),
   *  `scale` units (metres, in glTF) across. The same badge always writes the
   *  same bytes. An aborted `signal` rejects with its reason. */
  glb(options?: { scale?: number; metal?: Rgba; signal?: AbortSignal }): Promise<Uint8Array>;
}

/** Linear RGB, each 0 to 1. */
export type LusterLightingColor = [number, number, number];

/** A light the badge reflects, painted into the panorama around it. Angles
 *  are radians: azimuth from the camera's side (0) towards +x, elevation
 *  up from the horizon. Left out, it is a white softbox 0.5 across straight
 *  ahead, at intensity 3.5. */
export interface LusterPanel {
  azimuth?: number;
  elevation?: number;
  /** Angular size, radians, 0.01 to 3. */
  width?: number;
  height?: number;
  roll?: number;
  shape?: 'ellipse' | 'rounded' | 'rectangle';
  /** How soft its edge is, 0 to 1. */
  softness?: number;
  color?: LusterLightingColor;
  intensity?: number;
  /** How it fades towards its top and its bottom. */
  falloff?: [number, number];
}

/** A light that shines on the badge: from far away unless it has a
 *  `distance` (in the badge's longer side), and a spot if it also has a
 *  `cone` (half-angle, radians). `intensity` is its brightness at the
 *  badge's centre: 110 unless given, the lamps' lighting's key. */
export interface LusterLamp {
  azimuth?: number;
  elevation?: number;
  color?: LusterLightingColor;
  intensity?: number;
  distance?: number | null;
  cone?: number | null;
  coneSoftness?: number;
  /** Rides on the camera rather than standing in the studio. */
  followsCamera?: boolean;
}

/** A lighting: the studio a badge is lit in, in the JSON every platform
 *  reads. What it leaves out takes its default; at most 32 panels, 8 lamps
 *  and 8 surround stops. */
export interface LusterLighting {
  version?: number;
  panels?: LusterPanel[];
  lamps?: LusterLamp[];
  /** The colour around the badge, graded by elevation. */
  surround?: { elevation: number; color: LusterLightingColor }[];
  /** `polished` metal and glassy enamel, or `matte`, for a badge's shape. */
  surfaces?: 'polished' | 'matte';
  /** EV, -5 to 5. */
  exposure?: number;
  /** Radians about the vertical. */
  rotation?: number;
}

/** An SVG: its text, its bytes, or an http(s) URL fetched with
 *  `Luster.loader`. */
export type LusterSource = string | URL | Uint8Array | ArrayBuffer;

export declare const Luster: {
  /** Larger documents are refused: before they are fetched in full when the
   *  server says how large they are. */
  readonly maximumBytes: number;
  /** What a URL source is fetched with: `fetch` unless the page sets another. */
  loader: (url: URL, signal?: AbortSignal) => Promise<Uint8Array | ArrayBuffer>;
  /** Fetches and compiles the engine. A mint does it itself; calling it early
   *  gets it done before the first badge is wanted. It is done once, and
   *  tried again after a failure. */
  init(): Promise<void>;
  /** The engine's version. */
  version(): Promise<string>;
  /** The engine's metals. */
  metals(): Promise<{ gold: Rgba; silver: Rgba; copper: Rgba }>;
  /** A lighting with every field written, as views read it: `showcase`,
   *  `off`, or one of the page's own, kept to what it can hold. A starting
   *  point for one's own studio. Fails with a `LusterError` of kind
   *  `invalidLighting`. */
  lighting(lighting: 'showcase' | 'off' | LusterLighting | string): Promise<Required<LusterLighting>>;
  /** Mints a badge in a worker, off the thread that draws. At most two mints
   *  run at once across the page; the rest wait their turn. Recent badges are
   *  kept by their bytes and options, so asking again is immediate, and asking
   *  for one already being minted waits for that mint rather than starting
   *  another. Fails with a `LusterError`; an aborted `signal` rejects with
   *  its reason, and `Luster.close()` with an `AbortError`. */
  mint(source: LusterSource, options?: MintOptions): Promise<LusterBadge>;
  /** Ends the workers, letting go of their memory, which a module never gives
   *  back while it lives. Mints under way reject; badges already made keep
   *  their meshes, and their GLB mints them again. */
  close(): void;
};
