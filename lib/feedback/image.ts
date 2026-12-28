/**
 * Feedback screenshots (FR-106), browser only except for the limits.
 *
 * A picked PNG, JPEG or WebP is redrawn as a JPEG of at most 4 million pixels and 400 KB. The limit
 * is on the area, not the long side: a tall scrolling screenshot must stay readable. Redrawing also
 * drops hidden data such as the location.
 */

export const MAX_SCREENSHOTS = 3;
export const MAX_PICKED_BYTES = 10_485_760;
export const MAX_STORED_BYTES = 409_600;

const PIXEL_STEPS = [4_000_000, 3_000_000, 2_000_000, 1_200_000];
const QUALITY_STEPS = [0.85, 0.75, 0.65, 0.55];

export type Screenshot = { base64: string; previewUrl: string };
export type ScreenshotResult = { ok: true; value: Screenshot } | { ok: false; reason: 'unsupported' | 'tooBig' };

/** The file's type by its first 12 bytes; the name and the browser's type prove nothing. */
export function sniffImage(head: Uint8Array): 'png' | 'jpeg' | 'webp' | null {
  const text = String.fromCharCode(...head.slice(0, 12));
  if (text.startsWith('\x89PNG\r\n\x1a\n')) return 'png';
  if (text.startsWith('\xff\xd8\xff')) return 'jpeg';
  if (text.startsWith('RIFF') && text.slice(8) === 'WEBP') return 'webp';
  return null;
}

/** The size with the same shape and at most `maxPixels` pixels, never enlarged. */
export function fitArea(w: number, h: number, maxPixels: number): { width: number; height: number } {
  const scale = Math.min(1, Math.sqrt(maxPixels / (w * h)));
  return { width: Math.max(1, Math.floor(w * scale)), height: Math.max(1, Math.floor(h * scale)) };
}

/** Lowers the quality, then the size, until the JPEG fits. Null when nothing does. */
export async function encodeToLimit(
  encode: (maxPixels: number, quality: number) => Promise<Blob>
): Promise<Blob | null> {
  for (const maxPixels of PIXEL_STEPS) {
    for (const quality of QUALITY_STEPS) {
      const blob = await encode(maxPixels, quality);
      if (blob.type !== 'image/jpeg') return null; // the browser cannot write JPEG
      if (blob.size <= MAX_STORED_BYTES) return blob;
    }
  }
  return null;
}

function decode(src: string): Promise<HTMLImageElement> {
  return new Promise((resolve, reject) => {
    const image = new Image();
    image.decoding = 'async';
    image.onload = () => resolve(image);
    image.onerror = () => reject(new Error('unsupported image'));
    image.src = src;
  });
}

function toBase64(blob: Blob): Promise<string> {
  return new Promise((resolve, reject) => {
    const reader = new FileReader();
    reader.onload = () => resolve(String(reader.result).split(',')[1]);
    reader.onerror = () => reject(new Error('read failed'));
    reader.readAsDataURL(blob);
  });
}

/** Checks, redraws and encodes one picked file. The caller revokes `previewUrl`. */
export async function prepareScreenshot(file: File): Promise<ScreenshotResult> {
  if (file.size > MAX_PICKED_BYTES) return { ok: false, reason: 'tooBig' };
  const canvas = typeof document === 'undefined' ? null : document.createElement('canvas');
  let original: string | null = null;
  try {
    if (!sniffImage(new Uint8Array(await file.slice(0, 12).arrayBuffer()))) return { ok: false, reason: 'unsupported' };
    const ctx = canvas?.getContext('2d');
    if (!canvas || !ctx) return { ok: false, reason: 'unsupported' };
    original = URL.createObjectURL(file);
    const image = await decode(original);
    let drawn = 0;
    const blob = await encodeToLimit((maxPixels, quality) => {
      if (drawn !== maxPixels) {
        drawn = maxPixels;
        const { width, height } = fitArea(image.naturalWidth, image.naturalHeight, maxPixels);
        canvas.width = width;
        canvas.height = height;
        // JPEG has no transparency: white first, so a transparent PNG does not turn black.
        ctx.fillStyle = '#ffffff';
        ctx.fillRect(0, 0, width, height);
        ctx.imageSmoothingQuality = 'high';
        ctx.drawImage(image, 0, 0, width, height);
      }
      return new Promise((resolve, reject) =>
        canvas.toBlob((b) => (b ? resolve(b) : reject(new Error('encode failed'))), 'image/jpeg', quality)
      );
    });
    if (!blob) return { ok: false, reason: 'unsupported' };
    return { ok: true, value: { base64: await toBase64(blob), previewUrl: URL.createObjectURL(blob) } };
  } catch {
    return { ok: false, reason: 'unsupported' };
  } finally {
    if (original) URL.revokeObjectURL(original);
    // iOS keeps the pixels until garbage collection otherwise.
    if (canvas) canvas.width = canvas.height = 0;
  }
}
