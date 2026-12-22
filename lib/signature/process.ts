/**
 * Saved-signature image processing (FR-52), run in the browser.
 *
 * Takes a drawn canvas or an uploaded photo and returns a PNG data URL that:
 *  - is cropped to the ink, so the signature fills the box when printed;
 *  - is a fixed 3:1 shape, centred on white;
 *  - is greyscale with 16 levels, which PNG compresses well;
 *  - fits the 350 000-character limit shared with request signatures
 *    (target 300 000, shrinking until it fits);
 *  - has a white background: grey or uneven paper in a photo is lifted to
 *    white and the ink darkened (`whitenBackground`). This reverses the
 *    2026-10-07 "keep the paper tone" rule (owner, 2026-12-14: grey photos
 *    made signatures hard to read).
 *
 * The pixel maths are pure functions on plain arrays and are unit-tested; only
 * `processSignature` touches the DOM.
 */

import { isValidSignatureData } from '@/lib/leave/signature';

export const OUTPUT_WIDTH = 900;
export const OUTPUT_HEIGHT = 300;
export const TARGET_MAX_LENGTH = 300_000;
const MIN_OUTPUT_WIDTH = 300;
const MAX_SOURCE_SIDE = 1600;

/** RGBA → one luminance byte per pixel, transparent pixels read as white paper. */
export function toGray(rgba: ArrayLike<number>, pixelCount: number): Uint8ClampedArray {
  const gray = new Uint8ClampedArray(pixelCount);
  for (let i = 0; i < pixelCount; i++) {
    const r = rgba[i * 4];
    const g = rgba[i * 4 + 1];
    const b = rgba[i * 4 + 2];
    const a = rgba[i * 4 + 3] / 255;
    const lum = 0.299 * r + 0.587 * g + 0.114 * b;
    gray[i] = Math.round(lum * a + 255 * (1 - a));
  }
  return gray;
}

/** Brightness at the given percentile (0..1): the paper level of a photo. */
export function percentile(gray: ArrayLike<number>, p: number): number {
  const hist = new Array<number>(256).fill(0);
  for (let i = 0; i < gray.length; i++) hist[gray[i]]++;
  const target = Math.max(1, Math.ceil(gray.length * p));
  let seen = 0;
  for (let v = 0; v < 256; v++) {
    seen += hist[v];
    if (seen >= target) return v;
  }
  return 255;
}

export type Box = { x: number; y: number; width: number; height: number };

/**
 * Bounding box of the signature in a photo or scan.
 *
 * "Ink" is any pixel clearly darker than the paper (the 90th-percentile
 * brightness, so grey or shadowed paper still works). A scan also carries dust
 * specks, smudges and dark marks along the scanner edge, so the box is not
 * simply every ink pixel: ink is binned into small cells, cells close enough to
 * belong to one signature are merged (a dilation of ~3% of the image), and the
 * cluster holding the most ink wins. Clusters touching the image border (scanner
 * edges) only win when nothing else has ink. Returns null when nothing looks
 * like ink.
 */
export function inkBoundingBox(gray: ArrayLike<number>, width: number, height: number): Box | null {
  const paper = percentile(gray, 0.9);
  const threshold = paper - Math.max(40, paper * 0.25);
  if (threshold <= 0) return null;

  // 1. Bin ink into cells.
  const cell = Math.max(2, Math.round(Math.max(width, height) / 200));
  const gw = Math.ceil(width / cell);
  const gh = Math.ceil(height / cell);
  const counts = new Uint32Array(gw * gh);
  for (let y = 0; y < height; y++) {
    const row = Math.floor(y / cell) * gw;
    for (let x = 0; x < width; x++) {
      if (gray[y * width + x] < threshold) counts[row + Math.floor(x / cell)]++;
    }
  }
  // A cell is ink when a stroke crosses it; one or two dark pixels are dust.
  const minCount = Math.max(2, Math.ceil(cell * cell * 0.1));
  const inkCell = new Uint8Array(gw * gh);
  let any = false;
  for (let i = 0; i < counts.length; i++) {
    if (counts[i] >= minCount) {
      inkCell[i] = 1;
      any = true;
    }
  }
  if (!any) return null;

  // 2. Merge nearby ink cells: label connected regions of the dilated mask.
  const radius = Math.max(1, Math.ceil(Math.max(gw, gh) * 0.03));
  const dilated = new Uint8Array(gw * gh);
  for (let cy = 0; cy < gh; cy++) {
    for (let cx = 0; cx < gw; cx++) {
      if (!inkCell[cy * gw + cx]) continue;
      for (let dy = -radius; dy <= radius; dy++) {
        const ny = cy + dy;
        if (ny < 0 || ny >= gh) continue;
        for (let dx = -radius; dx <= radius; dx++) {
          const nx = cx + dx;
          if (nx >= 0 && nx < gw) dilated[ny * gw + nx] = 1;
        }
      }
    }
  }
  const label = new Int32Array(gw * gh).fill(-1);
  type Cluster = { mass: number; border: boolean; x0: number; y0: number; x1: number; y1: number };
  const clusters: Cluster[] = [];
  const stack: number[] = [];
  for (let start = 0; start < dilated.length; start++) {
    if (!dilated[start] || label[start] !== -1) continue;
    const id = clusters.length;
    const c: Cluster = { mass: 0, border: false, x0: gw, y0: gh, x1: -1, y1: -1 };
    clusters.push(c);
    label[start] = id;
    stack.push(start);
    while (stack.length) {
      const i = stack.pop()!;
      const cx = i % gw;
      const cy = (i - cx) / gw;
      if (inkCell[i]) {
        c.mass += counts[i];
        c.x0 = Math.min(c.x0, cx);
        c.y0 = Math.min(c.y0, cy);
        c.x1 = Math.max(c.x1, cx);
        c.y1 = Math.max(c.y1, cy);
        if (cx === 0 || cy === 0 || cx === gw - 1 || cy === gh - 1) c.border = true;
      }
      for (const [dx, dy] of [[1, 0], [-1, 0], [0, 1], [0, -1]]) {
        const nx = cx + dx;
        const ny = cy + dy;
        if (nx < 0 || ny < 0 || nx >= gw || ny >= gh) continue;
        const j = ny * gw + nx;
        if (dilated[j] && label[j] === -1) {
          label[j] = id;
          stack.push(j);
        }
      }
    }
  }

  // 3. The cluster with the most ink, preferring ones off the scanner edge.
  const inner = clusters.filter((c) => !c.border && c.mass > 0);
  const pool = inner.length ? inner : clusters.filter((c) => c.mass > 0);
  const best = pool.reduce((a, b) => (b.mass > a.mass ? b : a));

  // 4. Pixel-exact box of the ink inside that cluster's cells.
  let left = width;
  let top = height;
  let right = -1;
  let bottom = -1;
  const id = clusters.indexOf(best);
  for (let y = best.y0 * cell; y < Math.min(height, (best.y1 + 1) * cell); y++) {
    for (let x = best.x0 * cell; x < Math.min(width, (best.x1 + 1) * cell); x++) {
      const ci = Math.floor(y / cell) * gw + Math.floor(x / cell);
      if (!inkCell[ci] || label[ci] !== id || gray[y * width + x] >= threshold) continue;
      if (x < left) left = x;
      if (x > right) right = x;
      if (y < top) top = y;
      if (y > bottom) bottom = y;
    }
  }
  if (right < 0) return null;
  return { x: left, y: top, width: right - left + 1, height: bottom - top + 1 };
}

/** Grows a box by `ratio` of its larger side on every edge, clamped to the image. */
export function padBox(box: Box, ratio: number, width: number, height: number): Box {
  const pad = Math.round(Math.max(box.width, box.height) * ratio);
  const x = Math.max(0, box.x - pad);
  const y = Math.max(0, box.y - pad);
  return {
    x,
    y,
    width: Math.min(width, box.x + box.width + pad) - x,
    height: Math.min(height, box.y + box.height + pad) - y,
  };
}

/** Where a `w×h` crop lands, aspect kept, scaled to fill and centred in `outW×outH`. */
export function fitRect(w: number, h: number, outW: number, outH: number): Box {
  const scale = Math.min(outW / w, outH / h);
  const width = Math.round(w * scale);
  const height = Math.round(h * scale);
  return { x: Math.round((outW - width) / 2), y: Math.round((outH - height) / 2), width, height };
}

/** Snaps every grey value to one of `levels` evenly spaced steps (keeps pure white white). */
export function quantize(gray: Uint8ClampedArray, levels = 16): Uint8ClampedArray {
  const step = 255 / (levels - 1);
  const out = new Uint8ClampedArray(gray.length);
  for (let i = 0; i < gray.length; i++) out[i] = Math.round(Math.round(gray[i] / step) * step);
  return out;
}

/**
 * Lifts the paper of a photo or scan to white, evenly, and darkens the ink.
 *
 * Paper brightness is estimated per cell of a coarse grid (the 90th percentile,
 * as in `inkBoundingBox`), so shadowed or mottled paper is handled patch by
 * patch. Each cell takes the darkest estimate of its 3×3 neighbourhood: a grey
 * photo next to a white margin (a saved signature run through again) still
 * counts as grey paper at the seam. The white point of a pixel is a bilinear
 * blend of the cell estimates, set at 88% of the paper level: paper and its
 * texture go to 255 while ink (below the `inkBoundingBox` threshold, ≤ 75% of
 * paper) stays dark. The black point is the darkest 1% of the image, so faint
 * pen ink is stretched to black. An image on white paper with black ink (a
 * drawn signature) comes back unchanged.
 */
export function whitenBackground(gray: ArrayLike<number>, width: number, height: number): Uint8ClampedArray {
  const out = new Uint8ClampedArray(width * height);
  if (!width || !height) return out;

  // 1. Paper level per cell.
  const cell = Math.max(8, Math.round(Math.max(width, height) / 10));
  const gw = Math.ceil(width / cell);
  const gh = Math.ceil(height / cell);
  const paper = new Float64Array(gw * gh);
  const hist = new Uint32Array(256);
  for (let cy = 0; cy < gh; cy++) {
    for (let cx = 0; cx < gw; cx++) {
      hist.fill(0);
      const x1 = Math.min(width, (cx + 1) * cell);
      const y1 = Math.min(height, (cy + 1) * cell);
      let n = 0;
      for (let y = cy * cell; y < y1; y++) {
        for (let x = cx * cell; x < x1; x++) {
          hist[gray[y * width + x]]++;
          n++;
        }
      }
      const target = Math.max(1, Math.ceil(n * 0.9));
      let seen = 0;
      let v = 0;
      for (; v < 255; v++) {
        seen += hist[v];
        if (seen >= target) break;
      }
      paper[cy * gw + cx] = v;
    }
  }
  // A cell can only be ink-filled when a stroke covers 90% of it; such a dark
  // estimate would erase that ink (and, through step 2, the strokes in the
  // cells around it), so it borrows the typical paper level. "Dark" is below
  // 96, or below 70% of the median tinted cell (white cells are the margin of
  // a saved signature run again, or a drawn one): a shadow across the paper
  // is lighter than that, so it is still whitened.
  const tinted = Array.from(paper).filter((v) => v < 250).sort((a, b) => a - b);
  const median = tinted.length ? tinted[Math.floor(tinted.length / 2)] : 255;
  const inkCell = (v: number) => v < 96 || v < median * 0.7;
  const valid = Array.from(paper).filter((v) => !inkCell(v)).sort((a, b) => a - b);
  const typical = valid.length ? valid[Math.floor(valid.length / 2)] : 255;
  for (let i = 0; i < paper.length; i++) if (inkCell(paper[i])) paper[i] = typical;

  // 2. Darkest estimate around each cell.
  const level = new Float64Array(gw * gh);
  for (let cy = 0; cy < gh; cy++) {
    for (let cx = 0; cx < gw; cx++) {
      let m = 255;
      for (let dy = -1; dy <= 1; dy++) {
        for (let dx = -1; dx <= 1; dx++) {
          const nx = cx + dx;
          const ny = cy + dy;
          if (nx >= 0 && ny >= 0 && nx < gw && ny < gh) m = Math.min(m, paper[ny * gw + nx]);
        }
      }
      level[cy * gw + cx] = m;
    }
  }

  // 3. Black point: the darkest 1%, never above half the paper level.
  const black = Math.min(percentile(gray, 0.01), typical * 0.5);

  // 4. Stretch [black, white point] to [0, 255], white point blended between cell centres.
  for (let y = 0; y < height; y++) {
    const fy = Math.min(gh - 1, Math.max(0, (y + 0.5) / cell - 0.5));
    const y0 = Math.floor(fy);
    const y1 = Math.min(gh - 1, y0 + 1);
    const ty = fy - y0;
    for (let x = 0; x < width; x++) {
      const fx = Math.min(gw - 1, Math.max(0, (x + 0.5) / cell - 0.5));
      const x0 = Math.floor(fx);
      const x1 = Math.min(gw - 1, x0 + 1);
      const tx = fx - x0;
      const top = level[y0 * gw + x0] * (1 - tx) + level[y0 * gw + x1] * tx;
      const bottom = level[y1 * gw + x0] * (1 - tx) + level[y1 * gw + x1] * tx;
      const white = Math.max(black + 1, (top * (1 - ty) + bottom * ty) * 0.88);
      out[y * width + x] = ((gray[y * width + x] - black) * 255) / (white - black);
    }
  }
  return out;
}

/** Brightest (or darkest) value within `r` pixels of each pixel, in a square window. */
function slidingExtreme(src: ArrayLike<number>, width: number, height: number, r: number, brightest: boolean): Uint8ClampedArray {
  const pass = (from: ArrayLike<number>, n: number, lines: number, step: number, lineStep: number) => {
    const out = new Uint8ClampedArray(from.length);
    for (let l = 0; l < lines; l++) {
      for (let i = 0; i < n; i++) {
        let v = from[l * lineStep + i * step];
        for (let k = Math.max(0, i - r); k <= Math.min(n - 1, i + r); k++) {
          const c = from[l * lineStep + k * step];
          if (brightest ? c > v : c < v) v = c;
        }
        out[l * lineStep + i * step] = v;
      }
    }
    return out;
  };
  return pass(pass(src, width, height, 1, width), height, width, width, 1);
}

/** The paper under the ink: strokes narrower than the window vanish, shadows and photo edges stay. */
function paperUnderInk(gray: ArrayLike<number>, width: number, height: number, r: number): Uint8ClampedArray {
  return slidingExtreme(slidingExtreme(gray, width, height, r, true), width, height, r, false);
}

/** Paper this bright or brighter counts as white (saved images have 16 grey levels: 238, then 255). */
const WHITE = 250;
/** Wider than any pen stroke in a saved signature, narrower than a shadow. */
const inkWindow = (width: number) => Math.max(4, Math.round(width / 64));

/**
 * True when a saved signature still has a grey background (saved before
 * 2026-12-14). The photo sits centred in the 3:1 box, with white margins
 * either side when the signature is narrow, so only the middle of the box is
 * read, and only its paper: however dense the ink, a white one is not grey.
 * Strokes wider than `inkWindow` survive the closing and look like dark paper,
 * so a middle that is a fifth white or more is not grey either (real grey ones: ≤ 14%).
 */
export function hasGreyBackground(gray: ArrayLike<number>, width: number, height: number): boolean {
  if (!width || !height || gray.length < width * height) return false;
  const x0 = Math.floor(width * 0.4);
  const x1 = Math.max(x0 + 1, Math.ceil(width * 0.6));
  const y0 = Math.floor(height * 0.4);
  const y1 = Math.max(y0 + 1, Math.ceil(height * 0.6));
  const middle = new Uint8ClampedArray((x1 - x0) * (y1 - y0));
  let n = 0;
  for (let y = y0; y < y1; y++) for (let x = x0; x < x1; x++) middle[n++] = gray[y * width + x];
  if (percentile(middle, 0.8) >= WHITE) return false;
  const paper = paperUnderInk(middle, x1 - x0, y1 - y0, inkWindow(width));
  return paper.filter((v) => v < WHITE).length > paper.length * 0.4;
}

/**
 * Cleans a signature that was saved grey, with nobody checking the result
 * (owner, 2026-12-22). `processSignature` is wrong for this: it looks for the
 * ink again in an image that already has white margins, which emptied one real
 * signature and turned shadows into black patches in others.
 *
 * Works inside the photo only (its white margins are left out), takes the paper
 * level around every pixel, and keeps what is darker than that paper by more
 * than one grey level, stretched to black. Specks are dropped. Returns null when the
 * result does not look like a signature on white; the caller then leaves the
 * saved one alone.
 */
export function whitenSavedSignature(gray: ArrayLike<number>, width: number, height: number): Uint8ClampedArray | null {
  // 1. The photo inside its white margins, minus the blended seam.
  const blank = (from: number, count: number, step: number) => {
    for (let i = 0; i < count; i++) if (gray[from + i * step] < WHITE) return false;
    return true;
  };
  let x0 = 0;
  let x1 = width;
  let y0 = 0;
  let y1 = height;
  while (x0 < x1 && blank(x0, height, width)) x0++;
  while (x1 > x0 && blank(x1 - 1, height, width)) x1--;
  while (y0 < y1 && blank(y0 * width, width, 1)) y0++;
  while (y1 > y0 && blank((y1 - 1) * width, width, 1)) y1--;
  const SEAM = 2;
  if (x0 > 0) x0 += SEAM;
  if (x1 < width) x1 -= SEAM;
  if (y0 > 0) y0 += SEAM;
  if (y1 < height) y1 -= SEAM;
  const w = x1 - x0;
  const h = y1 - y0;
  if (w < 1 || h < 1) return null;
  const photo = new Uint8ClampedArray(w * h);
  for (let y = 0; y < h; y++) for (let x = 0; x < w; x++) photo[y * w + x] = gray[(y + y0) * width + x + x0];

  // 2. How much darker than its paper each pixel is.
  const paper = paperUnderInk(photo, w, h, inkWindow(width));
  const depth = photo.map((v, i) => paper[i] - v);
  const NOISE = 18; // one of the 16 grey levels
  const strong = depth.filter((d) => d > 30);
  if (!strong.length) return null;
  const black = Math.max(40, percentile(strong, 0.5));

  // 3. Keep connected strokes, drop specks and faint texture.
  const out = new Uint8ClampedArray(width * height).fill(255);
  const seen = new Uint8Array(w * h);
  const minPixels = Math.max(6, Math.round((width * height) / 9000));
  let ink = 0;
  for (let start = 0; start < depth.length; start++) {
    if (seen[start] || depth[start] <= NOISE) continue;
    seen[start] = 1;
    const stroke = [start];
    let peak = 0;
    for (let k = 0; k < stroke.length; k++) {
      const i = stroke[k];
      peak = Math.max(peak, depth[i]);
      const cx = i % w;
      const cy = (i - cx) / w;
      for (let ny = Math.max(0, cy - 1); ny <= Math.min(h - 1, cy + 1); ny++) {
        for (let nx = Math.max(0, cx - 1); nx <= Math.min(w - 1, cx + 1); nx++) {
          const j = ny * w + nx;
          if (seen[j] || depth[j] <= NOISE) continue;
          seen[j] = 1;
          stroke.push(j);
        }
      }
    }
    if (stroke.length < minPixels || peak < black * 0.6) continue;
    for (const i of stroke) {
      const x = i % w;
      const v = 255 * (1 - Math.min(1, (depth[i] - NOISE) / (black - NOISE)));
      out[((i - x) / w + y0) * width + x + x0] = v;
      if (v < 128) ink++;
    }
  }

  // 4. Nobody previews this: refuse anything nearly empty, mostly ink, or still grey.
  const share = ink / (width * height);
  if (share < 0.001 || share > 0.25) return null;
  const result = quantize(out);
  return hasGreyBackground(result, width, height) ? null : result;
}

export type ProcessResult =
  | { ok: true; dataUrl: string }
  | { ok: false; reason: 'empty' | 'tooLarge' | 'unsupported' };

function canvas2d(width: number, height: number) {
  const canvas = document.createElement('canvas');
  canvas.width = width;
  canvas.height = height;
  const context = canvas.getContext('2d', { willReadFrequently: true });
  return { canvas, context };
}

/**
 * Crops, fits, greys and compresses a signature image. `source` is a drawn canvas
 * or a decoded upload; `width`/`height` are its natural size.
 */
export function processSignature(source: CanvasImageSource, width: number, height: number): ProcessResult {
  if (!width || !height) return { ok: false, reason: 'unsupported' };

  // 1. Work copy, long side ≤ 1600 px, on white (a drawn canvas is transparent).
  const scale = Math.min(1, MAX_SOURCE_SIDE / Math.max(width, height));
  const w = Math.max(1, Math.round(width * scale));
  const h = Math.max(1, Math.round(height * scale));
  const work = canvas2d(w, h);
  if (!work.context) return { ok: false, reason: 'unsupported' };
  work.context.fillStyle = '#ffffff';
  work.context.fillRect(0, 0, w, h);
  work.context.drawImage(source, 0, 0, w, h);
  const gray = toGray(work.context.getImageData(0, 0, w, h).data, w * h);

  // 2. Crop to the ink.
  const ink = inkBoundingBox(gray, w, h);
  if (!ink) return { ok: false, reason: 'empty' };
  const crop = padBox(ink, 0.04, w, h);

  // 2b. White background: estimated on the whole work copy, before any padding.
  const white = whitenBackground(gray, w, h);
  const workImage = work.context.getImageData(0, 0, w, h);
  for (let i = 0; i < white.length; i++) {
    workImage.data[i * 4] = workImage.data[i * 4 + 1] = workImage.data[i * 4 + 2] = white[i];
    workImage.data[i * 4 + 3] = 255;
  }
  work.context.putImageData(workImage, 0, 0);

  // 3–4. Fit into the 3:1 box, grey + quantise, shrink until the PNG fits.
  for (let outW = OUTPUT_WIDTH; outW >= MIN_OUTPUT_WIDTH; outW = Math.round(outW * 0.8)) {
    const outH = Math.round(outW / 3);
    const out = canvas2d(outW, outH);
    if (!out.context) return { ok: false, reason: 'unsupported' };
    out.context.fillStyle = '#ffffff';
    out.context.fillRect(0, 0, outW, outH);
    out.context.imageSmoothingQuality = 'high';
    const dest = fitRect(crop.width, crop.height, outW, outH);
    out.context.drawImage(work.canvas, crop.x, crop.y, crop.width, crop.height, dest.x, dest.y, dest.width, dest.height);

    const image = out.context.getImageData(0, 0, outW, outH);
    const q = quantize(toGray(image.data, outW * outH));
    for (let i = 0; i < q.length; i++) {
      image.data[i * 4] = image.data[i * 4 + 1] = image.data[i * 4 + 2] = q[i];
      image.data[i * 4 + 3] = 255;
    }
    out.context.putImageData(image, 0, 0);
    const dataUrl = out.canvas.toDataURL('image/png');
    if (dataUrl.length <= TARGET_MAX_LENGTH && isValidSignatureData(dataUrl)) return { ok: true, dataUrl };
  }
  return { ok: false, reason: 'tooLarge' };
}

function readImage(image: HTMLImageElement) {
  const w = image.naturalWidth;
  const h = image.naturalHeight;
  if (!w || !h) return null;
  const { canvas, context } = canvas2d(w, h);
  if (!context) return null;
  context.fillStyle = '#ffffff';
  context.fillRect(0, 0, w, h);
  context.drawImage(image, 0, 0);
  const pixels = context.getImageData(0, 0, w, h);
  return { canvas, context, pixels, gray: toGray(pixels.data, w * h), w, h };
}

/** Whether a decoded saved signature still has a grey background (see `hasGreyBackground`). */
export function imageHasGreyBackground(image: HTMLImageElement): boolean | null {
  const read = readImage(image);
  return read && hasGreyBackground(read.gray, read.w, read.h);
}

/** `whitenSavedSignature` on a decoded image, as a PNG data URL; null = leave the saved one alone. */
export function whitenSavedImage(image: HTMLImageElement): string | null {
  const read = readImage(image);
  const white = read && whitenSavedSignature(read.gray, read.w, read.h);
  if (!read || !white) return null;
  const { data } = read.pixels;
  for (let i = 0; i < white.length; i++) {
    data[i * 4] = data[i * 4 + 1] = data[i * 4 + 2] = white[i];
    data[i * 4 + 3] = 255;
  }
  read.context.putImageData(read.pixels, 0, 0);
  const dataUrl = read.canvas.toDataURL('image/png');
  return isValidSignatureData(dataUrl) ? dataUrl : null;
}

/** Decodes an image already held as a data URL. */
export function loadDataUrl(src: string): Promise<HTMLImageElement> {
  return new Promise((resolve, reject) => {
    const image = new Image();
    image.onload = () => resolve(image);
    image.onerror = () => reject(new Error('unsupported image'));
    image.src = src;
  });
}

/** Decodes an uploaded image file (any format the browser can show). */
export function loadImageFile(file: File): Promise<HTMLImageElement> {
  return new Promise((resolve, reject) => {
    const url = URL.createObjectURL(file);
    const image = new Image();
    image.onload = () => {
      URL.revokeObjectURL(url);
      resolve(image);
    };
    image.onerror = () => {
      URL.revokeObjectURL(url);
      reject(new Error('unsupported image'));
    };
    image.src = url;
  });
}
