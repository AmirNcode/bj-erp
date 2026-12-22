import { renderHook, waitFor, cleanup } from '@testing-library/react';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';

const getMySavedSignature = vi.fn();
const saveWhitenedSignature = vi.fn();
const signatureIsGrey = vi.fn();
const whitenSavedImage = vi.fn();
vi.mock('@/lib/actions/signature', () => ({
  getMySavedSignature: (...args: unknown[]) => getMySavedSignature(...args),
  saveWhitenedSignature: (...args: unknown[]) => saveWhitenedSignature(...args),
}));
// jsdom does not decode images: the grey check and the cleaning are stubbed.
vi.mock('@/lib/signature/useGreySignature', () => ({ signatureIsGrey: () => signatureIsGrey() }));
vi.mock('@/lib/signature/process', () => ({
  loadDataUrl: async () => ({}),
  whitenSavedImage: () => whitenSavedImage(),
}));

const PNG = 'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAFgwJ/lwQG8QAAAABJRU5ErkJggg==';
// Saved before backgrounds were made white on save.
const OLD = '2026-12-01T08:00:00.123456+00:00';
const saved = { ok: true, signature: { signatureData: PNG, source: 'upload', updatedAt: OLD } };

// The cache is module-level: a fresh module per test.
async function load() {
  vi.resetModules();
  return import('@/lib/signature/useSavedSignature');
}

beforeEach(() => {
  getMySavedSignature.mockReset();
  saveWhitenedSignature.mockReset().mockResolvedValue({ ok: true });
  signatureIsGrey.mockReset().mockResolvedValue(false);
  whitenSavedImage.mockReset().mockReturnValue('white');
});
afterEach(cleanup);

describe('useSavedSignature cache', () => {
  it('an ok:false result resolves null, and the next signature box asks again', async () => {
    const { useSavedSignature } = await load();
    getMySavedSignature.mockResolvedValueOnce({ ok: false, error: 'nope' }).mockResolvedValueOnce(saved);

    const first = renderHook(() => useSavedSignature());
    await waitFor(() => expect(first.result.current).toBeNull());
    expect(getMySavedSignature).toHaveBeenCalledTimes(1);

    const second = renderHook(() => useSavedSignature());
    await waitFor(() => expect(second.result.current).toBe(PNG));
    expect(getMySavedSignature).toHaveBeenCalledTimes(2);
  });

  it('a thrown call (a stale Server Action) also resolves null and is not cached', async () => {
    const { useSavedSignature } = await load();
    getMySavedSignature.mockRejectedValueOnce(new Error('Failed to find Server Action')).mockResolvedValueOnce(saved);

    const first = renderHook(() => useSavedSignature());
    await waitFor(() => expect(first.result.current).toBeNull());

    const second = renderHook(() => useSavedSignature());
    await waitFor(() => expect(second.result.current).toBe(PNG));
    expect(getMySavedSignature).toHaveBeenCalledTimes(2);
  });

  it('a successful answer is cached: one call for several boxes', async () => {
    const { useSavedSignature } = await load();
    getMySavedSignature.mockResolvedValue(saved);

    const a = renderHook(() => useSavedSignature());
    const b = renderHook(() => useSavedSignature());
    await waitFor(() => expect(a.result.current).toBe(PNG));
    await waitFor(() => expect(b.result.current).toBe(PNG));
    const c = renderHook(() => useSavedSignature());
    await waitFor(() => expect(c.result.current).toBe(PNG));
    expect(getMySavedSignature).toHaveBeenCalledTimes(1);
  });

  it('"no saved signature" is an answer too and is cached', async () => {
    const { useSavedSignature } = await load();
    getMySavedSignature.mockResolvedValue({ ok: true, signature: null });

    const a = renderHook(() => useSavedSignature());
    await waitFor(() => expect(a.result.current).toBeNull());
    const b = renderHook(() => useSavedSignature());
    await waitFor(() => expect(b.result.current).toBeNull());
    expect(getMySavedSignature).toHaveBeenCalledTimes(1);
  });

  it('clearSavedSignatureCache forces a refetch', async () => {
    const { useSavedSignature, clearSavedSignatureCache } = await load();
    getMySavedSignature.mockResolvedValueOnce({ ok: true, signature: null }).mockResolvedValueOnce(saved);

    const a = renderHook(() => useSavedSignature());
    await waitFor(() => expect(a.result.current).toBeNull());
    clearSavedSignatureCache();
    const b = renderHook(() => useSavedSignature());
    await waitFor(() => expect(b.result.current).toBe(PNG));
    expect(getMySavedSignature).toHaveBeenCalledTimes(2);
  });

  it('a disabled hook does not fetch', async () => {
    const { useSavedSignature } = await load();
    const a = renderHook(() => useSavedSignature(false));
    expect(a.result.current).toBeNull();
    expect(getMySavedSignature).not.toHaveBeenCalled();
  });
});

describe('a signature saved grey is cleaned by itself', () => {
  beforeEach(() => getMySavedSignature.mockResolvedValue(saved));

  it('fills the box with the white one and stores it against the version it read', async () => {
    signatureIsGrey.mockResolvedValue(true);
    const { loadSavedSignature } = await load();
    expect(await loadSavedSignature()).toEqual({ data: 'white', clean: false });
    expect(saveWhitenedSignature).toHaveBeenCalledExactlyOnceWith({ signatureData: 'white', updatedAt: OLD });
  });

  it('still fills the box when storing fails', async () => {
    signatureIsGrey.mockResolvedValue(true);
    saveWhitenedSignature.mockRejectedValue(new Error('offline'));
    const { loadSavedSignature } = await load();
    expect(await loadSavedSignature()).toEqual({ data: 'white', clean: false });
  });

  it('leaves a signature it cannot clean safely alone', async () => {
    signatureIsGrey.mockResolvedValue(true);
    whitenSavedImage.mockReturnValue(null);
    const { loadSavedSignature } = await load();
    expect(await loadSavedSignature()).toEqual({ data: PNG, clean: false });
    expect(saveWhitenedSignature).not.toHaveBeenCalled();
  });

  it('never stores a white one again, and an undecodable one is not called clean', async () => {
    let mod = await load();
    expect(await mod.loadSavedSignature()).toEqual({ data: PNG, clean: true });
    signatureIsGrey.mockResolvedValue(null);
    mod = await load();
    expect(await mod.loadSavedSignature()).toEqual({ data: PNG, clean: false });
    expect(saveWhitenedSignature).not.toHaveBeenCalled();
  });

  it.each([
    ['a drawn one', { source: 'drawn', updatedAt: OLD }],
    ['an upload saved since backgrounds are made white on save', { source: 'upload', updatedAt: '2026-12-15T00:25:00+00:00' }],
  ])('never rewrites %s, even if it looks grey', async (_name, row) => {
    getMySavedSignature.mockResolvedValue({ ok: true, signature: { signatureData: PNG, ...row } });
    signatureIsGrey.mockResolvedValue(true);
    const { loadSavedSignature } = await load();
    expect(await loadSavedSignature()).toEqual({ data: PNG, clean: true });
    expect(saveWhitenedSignature).not.toHaveBeenCalled();
  });
});
