import { describe, expect, it, vi } from 'vitest';
import { encodeToLimit, fitArea, MAX_PICKED_BYTES, MAX_STORED_BYTES, prepareScreenshot, sniffImage } from '@/lib/feedback/image';

const bytes = (...parts: (string | number[])[]) =>
  Uint8Array.from(parts.flatMap((p) => (typeof p === 'string' ? [...p].map((c) => c.charCodeAt(0)) : p)));

describe('sniffImage', () => {
  it('knows PNG, JPEG and WebP by their first bytes', () => {
    expect(sniffImage(bytes([0x89], 'PNG', [0x0d, 0x0a, 0x1a, 0x0a], [0, 0, 0, 13]))).toBe('png');
    expect(sniffImage(bytes([0xff, 0xd8, 0xff, 0xe0], [0, 16], 'JFIF'))).toBe('jpeg');
    expect(sniffImage(bytes('RIFF', [1, 2, 3, 4], 'WEBPVP8 '))).toBe('webp');
  });
  it.each([
    ['GIF', bytes('GIF89a', [1, 0, 1, 0, 0, 0])],
    ['SVG', bytes('<svg xmlns="http://www.w3.org/2000/svg">')],
    ['PDF', bytes('%PDF-1.7 aaaaaa')],
    ['HEIC', bytes([0, 0, 0, 24], 'ftypheic', [0, 0, 0, 0])],
    ['WAV', bytes('RIFF', [1, 2, 3, 4], 'WAVEfmt ')],
    ['empty', new Uint8Array()],
  ])('refuses %s', (_name, head) => expect(sniffImage(head)).toBeNull());
});

describe('fitArea', () => {
  it('limits the area, so a tall screenshot keeps readable text', () => {
    const { width, height } = fitArea(1080, 8000, 4_000_000);
    expect(width).toBe(734);
    expect(height).toBe(5443);
    expect(width * height).toBeLessThanOrEqual(4_000_000);
  });
  it('never enlarges and never reaches 0', () => {
    expect(fitArea(800, 600, 4_000_000)).toEqual({ width: 800, height: 600 });
    expect(fitArea(1, 9_000_000, 4_000_000).width).toBe(1);
  });
});

describe('encodeToLimit', () => {
  const blob = (size: number, type = 'image/jpeg') => ({ size, type }) as Blob;
  it('lowers the quality first, then the size, and stops at the first fit', async () => {
    const encode = vi.fn(async (px: number, q: number) => blob(px === 3_000_000 && q === 0.65 ? MAX_STORED_BYTES : MAX_STORED_BYTES + 1));
    expect((await encodeToLimit(encode))?.size).toBe(MAX_STORED_BYTES);
    expect(encode.mock.calls).toEqual([
      [4_000_000, 0.85], [4_000_000, 0.75], [4_000_000, 0.65], [4_000_000, 0.55],
      [3_000_000, 0.85], [3_000_000, 0.75], [3_000_000, 0.65],
    ]);
  });
  it('gives up after the smallest size', async () => {
    const encode = vi.fn(async () => blob(MAX_STORED_BYTES + 1));
    expect(await encodeToLimit(encode)).toBeNull();
    expect(encode).toHaveBeenCalledTimes(16);
    expect(encode).toHaveBeenLastCalledWith(1_200_000, 0.55);
  });
  it('refuses a browser that answers with another type', async () => {
    expect(await encodeToLimit(async () => blob(10, 'image/png'))).toBeNull();
  });
});

describe('prepareScreenshot', () => {
  it('refuses by size before reading, and by content whatever the name says', async () => {
    const big = { size: MAX_PICKED_BYTES + 1, slice: vi.fn() } as unknown as File;
    expect(await prepareScreenshot(big)).toEqual({ ok: false, reason: 'tooBig' });
    expect(big.slice).not.toHaveBeenCalled();
    const fake = new File(['<svg onload="x">'], 'photo.png', { type: 'image/png' });
    expect(await prepareScreenshot(fake)).toEqual({ ok: false, reason: 'unsupported' });
  });
});
