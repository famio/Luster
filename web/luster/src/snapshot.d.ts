import type { LusterBadge, LusterLighting, LusterSource, MintOptions, Rgba } from './index.js';

export interface LusterStillOptions {
  /** `gold`, `silver`, `copper`, a `#rrggbb` colour, or a colour in sRGB
   *  from 0 to 1. The engine's pale gold unless given. */
  metal?: 'gold' | 'silver' | 'copper' | string | Omit<Rgba, 'a'> | null;
  /** `showcase`, the studio the badge is made for, `off`, lamps alone, or
   *  a lighting of the page's own. Fails with a `LusterError` of kind
   *  `invalidLighting` for one that cannot be read. */
  lighting?: 'showcase' | 'off' | LusterLighting;
  /** EV brighter, and radians turned, on top of the lighting's own. */
  lightingExposure?: number;
  lightingRotation?: number;
  /** How much of the badge's colour is taken out, 0 to 1, its gloss left as
   *  it is: for one not earned yet. The background keeps its colour. */
  grayscale?: number;
  /** About x and about y, radians; the resting pose unless given. */
  tilt?: number;
  spin?: number;
  /** Across and down, the still being square. 768 unless given. */
  pixelSize?: number;
  /** A `#rrggbb` colour or one in sRGB from 0 to 1 behind the badge;
   *  nothing behind it unless given, the alpha being the badge's coverage. */
  background?: string | Omit<Rgba, 'a'> | null;
}

/**
 * A badge drawn as `<luster-view>` draws it, into a still image, without an
 * element: for thumbnails in a list, where a live view of each badge would
 * cost far more than the picture is worth. Each takes a badge, or a source to
 * strike one from with the mint's options.
 */
export declare const LusterSnapshot: {
  /** A square still as an `ImageBitmap`: the picture itself, written into no
   *  file, for a canvas to draw (`bitmaprenderer` takes it without a copy). */
  image(of: LusterBadge | LusterSource, options?: LusterStillOptions & MintOptions): Promise<ImageBitmap>;
  /** The same still as a file: a PNG, or `type` with its `quality` where the
   *  browser writes it (`image/webp` in Chrome and Firefox; Safari writes
   *  PNG). The blob's `type` says which it is. */
  blob(
    of: LusterBadge | LusterSource,
    options?: LusterStillOptions & MintOptions & { type?: string; quality?: number },
  ): Promise<Blob>;
};
