import { describe, expect, it } from 'vitest';
import {
  fitRect,
  hasGreyBackground,
  inkBoundingBox,
  padBox,
  percentile,
  quantize,
  toGray,
  whitenBackground,
  whitenSavedSignature,
} from '@/lib/signature/process';

/** A w×h grey image filled with `paper`, with ink pixels set to `ink`. */
function image(w: number, h: number, paper: number, inkPixels: [number, number][], ink = 30) {
  const gray = new Uint8ClampedArray(w * h).fill(paper);
  for (const [x, y] of inkPixels) gray[y * w + x] = ink;
  return gray;
}

describe('toGray', () => {
  it('reads transparent pixels as white paper', () => {
    const rgba = [0, 0, 0, 0, 0, 0, 0, 255, 255, 255, 255, 255];
    expect(Array.from(toGray(rgba, 3))).toEqual([255, 0, 255]);
  });
});

describe('percentile', () => {
  it('finds the paper level', () => {
    const gray = image(10, 10, 200, [[1, 1], [2, 2]]);
    expect(percentile(gray, 0.9)).toBe(200);
  });
});

/** Paints a filled rectangle of ink (a stroke) into a grey image. */
function stroke(gray: Uint8ClampedArray, w: number, x0: number, y0: number, x1: number, y1: number, ink = 30) {
  for (let y = y0; y <= y1; y++) for (let x = x0; x <= x1; x++) gray[y * w + x] = ink;
}

describe('inkBoundingBox', () => {
  it('crops white paper to the strokes', () => {
    const gray = image(200, 100, 255, []);
    stroke(gray, 200, 40, 30, 120, 33);
    stroke(gray, 200, 60, 34, 63, 70);
    expect(inkBoundingBox(gray, 200, 100)).toEqual({ x: 40, y: 30, width: 81, height: 41 });
  });

  it('still crops grey, shadowed paper', () => {
    const gray = image(200, 100, 170, [], 60);
    stroke(gray, 200, 50, 40, 140, 43, 60);
    // A shadow band slightly darker than the paper must not count as ink.
    for (let y = 0; y < 100; y++) gray[y * 200 + 190] = 150;
    expect(inkBoundingBox(gray, 200, 100)).toEqual({ x: 50, y: 40, width: 91, height: 4 });
  });

  it('ignores dust specks and scanner-edge marks on a scan', () => {
    // 800×600 scan: a signature in the middle, specks everywhere, a dark smear
    // on the top edge (the case Amir uploaded on 2026-10-07).
    const w = 800;
    const h = 600;
    const gray = image(w, h, 250, []);
    stroke(gray, w, 480, 270, 620, 273);
    stroke(gray, w, 480, 274, 483, 350);
    stroke(gray, w, 484, 347, 600, 350);
    for (let i = 0; i < 300; i++) {
      const x = (i * 97) % w;
      const y = (i * 61) % h;
      gray[y * w + x] = 20; // one-pixel dust
    }
    stroke(gray, w, 400, 0, 560, 15, 120); // scanner edge smear, more ink than the signature
    expect(inkBoundingBox(gray, w, h)).toEqual({ x: 480, y: 270, width: 141, height: 81 });
  });

  it('returns null for a blank image or dust only', () => {
    expect(inkBoundingBox(image(20, 20, 255, []), 20, 20)).toBeNull();
    expect(inkBoundingBox(image(400, 400, 255, [[10, 10], [200, 300]]), 400, 400)).toBeNull();
  });
});

describe('padBox / fitRect', () => {
  it('pads and clamps to the image', () => {
    expect(padBox({ x: 2, y: 2, width: 50, height: 10 }, 0.1, 100, 20)).toEqual({ x: 0, y: 0, width: 57, height: 17 });
  });

  it('scales a crop up to fill the 3:1 box, centred', () => {
    expect(fitRect(100, 50, 900, 300)).toEqual({ x: 150, y: 0, width: 600, height: 300 });
    expect(fitRect(600, 100, 900, 300)).toEqual({ x: 0, y: 75, width: 900, height: 150 });
  });
});

describe('quantize', () => {
  it('snaps to 16 levels and keeps white and black exact', () => {
    const out = quantize(new Uint8ClampedArray([0, 255, 128, 9]));
    expect(out[0]).toBe(0);
    expect(out[1]).toBe(255);
    expect(new Set(Array.from(quantize(new Uint8ClampedArray(256).map((_, i) => i)))).size).toBe(16);
  });
});

describe('whitenBackground', () => {
  /** Grey, mottled paper (a phone photo) with a dark-grey pen stroke across it. */
  function photo(w: number, h: number) {
    const gray = new Uint8ClampedArray(w * h);
    for (let y = 0; y < h; y++) {
      for (let x = 0; x < w; x++) {
        // Shadow from left (150) to right (190), plus ±12 texture.
        const base = 150 + (40 * x) / w;
        gray[y * w + x] = base + (((x * 7 + y * 13) % 25) - 12);
      }
    }
    stroke(gray, w, 20, 45, 180, 49, 90);
    return gray;
  }

  it('turns grey, uneven paper white and keeps the ink dark', () => {
    const w = 200;
    const h = 100;
    const out = whitenBackground(photo(w, h), w, h);
    const paperPixels = [out[10 * w + 5], out[10 * w + 100], out[90 * w + 195], out[60 * w + 50]];
    for (const v of paperPixels) expect(v).toBeGreaterThanOrEqual(245);
    expect(out[47 * w + 30]).toBeLessThanOrEqual(30);
    expect(out[47 * w + 170]).toBeLessThanOrEqual(30);
    expect(hasGreyBackground(photo(w, h), w, h)).toBe(true);
    expect(hasGreyBackground(out, w, h)).toBe(false);
  });

  it('leaves black ink on white paper as it is (a drawn signature)', () => {
    const w = 120;
    const h = 40;
    const gray = image(w, h, 255, []);
    stroke(gray, w, 10, 18, 110, 20, 0);
    const out = whitenBackground(gray, w, h);
    expect(Array.from(out)).toEqual(Array.from(gray));
    expect(hasGreyBackground(gray, w, h)).toBe(false);
  });

  it('keeps ink that fills a whole grid cell, and the strokes beside it (no erased ink)', () => {
    // Small photo (cell = 40 px): a solid blob of ink covers a full cell. Its
    // 90th percentile is ink, not paper, and must not become the white point
    // of that cell or its neighbours.
    for (const [paper, ink] of [
      [150, 100],
      [200, 135],
      [230, 140],
    ]) {
      const w = 400;
      const h = 150;
      const gray = image(w, h, paper, []);
      for (let y = 40; y < 90; y++) for (let x = 40; x < 90; x++) gray[y * w + x] = ink;
      stroke(gray, w, 100, 60, 300, 66, ink);
      const out = whitenBackground(gray, w, h);
      expect(out[60 * w + 60]).toBeLessThanOrEqual(210);
      expect(out[62 * w + 110]).toBeLessThanOrEqual(210);
      expect(out[62 * w + 290]).toBeLessThanOrEqual(210);
      expect(out[120 * w + 350]).toBeGreaterThanOrEqual(245);
    }
  });

  it('whitens a hard shadow across the paper (a hand or phone shadow)', () => {
    for (const [w, h, split] of [
      [1600, 600, 800],
      [400, 150, 200],
      [1600, 600, 1200],
    ]) {
      const gray = new Uint8ClampedArray(w * h);
      for (let y = 0; y < h; y++) for (let x = 0; x < w; x++) gray[y * w + x] = (x < split ? 200 : 150) + (((x * 7 + y * 13) % 11) - 5);
      stroke(gray, w, Math.round(w * 0.1), h / 2, Math.round(w * 0.9), h / 2 + 5, 60);
      const out = whitenBackground(gray, w, h);
      expect(out[20 * w + 20]).toBeGreaterThanOrEqual(245);
      expect(out[20 * w + (w - 20)]).toBeGreaterThanOrEqual(245);
      expect(out[20 * w + Math.round((split + w) / 2)]).toBeGreaterThanOrEqual(245);
      expect(out[(h / 2 + 2) * w + Math.round(w * 0.2)]).toBeLessThanOrEqual(30);
      expect(out[(h / 2 + 2) * w + Math.round(w * 0.85)]).toBeLessThanOrEqual(30);
    }
  });

  it('whitens a grey photo framed by a white margin (a saved signature run again)', () => {
    const w = 300;
    const h = 100;
    const inner = photo(200, 100);
    const gray = new Uint8ClampedArray(w * h).fill(255);
    for (let y = 0; y < 100; y++) for (let x = 0; x < 200; x++) gray[y * w + 50 + x] = inner[y * 200 + x];
    const out = whitenBackground(gray, w, h);
    // Paper right at the seam with the margin, and deep inside.
    expect(out[10 * w + 51]).toBeGreaterThanOrEqual(245);
    expect(out[10 * w + 248]).toBeGreaterThanOrEqual(245);
    expect(out[10 * w + 150]).toBeGreaterThanOrEqual(245);
    expect(out[10 * w + 10]).toBe(255);
    expect(out[47 * w + 100]).toBeLessThanOrEqual(30);
  });
});

describe('hasGreyBackground', () => {
  it('finds a narrow grey photo centred between white margins', () => {
    const gray = image(300, 100, 255, []);
    for (let y = 0; y < 100; y++) for (let x = 90; x < 210; x++) gray[y * 300 + x] = 150;
    expect(hasGreyBackground(gray, 300, 100)).toBe(true);
  });

  it('does not flag a clean signature whose ink crosses the middle', () => {
    const gray = image(300, 100, 255, []);
    stroke(gray, 300, 100, 30, 200, 70, 20);
    for (let y = 30; y <= 70; y += 3) for (let x = 100; x <= 200; x++) gray[y * 300 + x] = 255;
    expect(hasGreyBackground(gray, 300, 100)).toBe(false);
  });

  it('does not flag thick strokes on white (a small signature scaled up)', () => {
    const gray = image(900, 300, 255, []);
    for (const y of [60, 130, 200]) stroke(gray, 900, 330, y, 570, y + 40, 20);
    expect(hasGreyBackground(gray, 900, 300)).toBe(false);
  });
});

describe('whitenSavedSignature', () => {
  const W = 900;
  const H = 300;
  /** A saved 3:1 image: a photo between white margins, a wavy stroke across it. */
  function savedPhoto(paperAt: (x: number, y: number) => number, inkDrop: number) {
    const gray = new Uint8ClampedArray(W * H).fill(255);
    for (let y = 0; y < H; y++) for (let x = 300; x < 600; x++) gray[y * W + x] = paperAt(x, y);
    const ink: number[] = [];
    for (let x = 330; x < 570; x++) {
      const mid = Math.round(150 + 60 * Math.sin(x / 25));
      for (let y = mid - 3; y <= mid + 3; y++) {
        ink.push(y * W + x);
        gray[y * W + x] -= inkDrop;
      }
    }
    return { gray, ink };
  }
  const expectClean = (gray: Uint8ClampedArray, ink: number[]) => {
    expect(hasGreyBackground(gray, W, H)).toBe(true);
    const out = whitenSavedSignature(gray, W, H)!;
    expect(out).not.toBeNull();
    // A few pixels where a stroke crosses a hard shadow edge may go.
    expect(ink.filter((i) => out[i] < 60).length / ink.length).toBeGreaterThan(0.97);
    const inkSet = new Set(ink);
    // Stray marks: under 0.1% of the image, even along a hard shadow edge.
    expect(out.filter((v, i) => !inkSet.has(i) && v < 255).length).toBeLessThan((W * H) / 1000);
    expect(hasGreyBackground(out, W, H)).toBe(false);
  };

  it('keeps faint ink on evenly grey paper (the old steps emptied one)', () => {
    const { gray, ink } = savedPhoto(() => 204, 85);
    expectClean(gray, ink);
  });

  it('turns a dark shadow white, not black', () => {
    const { gray, ink } = savedPhoto((x, y) => (x + y < 560 ? 85 : 187), 68);
    expectClean(gray, ink);
  });

  it('finds and cleans lightly tinted paper', () => {
    const { gray, ink } = savedPhoto(() => 238, 119);
    expectClean(gray, ink);
  });

  it('does not call a dense drawing on white grey', () => {
    const gray = new Uint8ClampedArray(W * H).fill(255);
    for (let y = 0; y < H; y++) for (let x = 200; x < 700; x++) if ((x + y) % 24 < 11) gray[y * W + x] = 17;
    expect(hasGreyBackground(gray, W, H)).toBe(false);
  });

  it('refuses paper without a signature', () => {
    const { gray } = savedPhoto(() => 187, 0);
    expect(whitenSavedSignature(gray, W, H)).toBeNull();
    expect(whitenSavedSignature(new Uint8ClampedArray(W * H).fill(255), W, H)).toBeNull();
  });
});
