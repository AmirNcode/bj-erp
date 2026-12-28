'use client';

import { useEffect, useRef, useState } from 'react';
import { ImagePlus, XIcon } from 'lucide-react';
import { useLocale, useTranslations } from 'next-intl';
import { toast } from 'sonner';
import { Button } from '@/components/ui/button';
import { Dialog, DialogContent, DialogDescription, DialogFooter, DialogHeader, DialogTitle } from '@/components/ui/dialog';
import { Label } from '@/components/ui/label';
import { Textarea } from '@/components/ui/textarea';
import { submitFeedback } from '@/lib/actions/feedback';
import { newId } from '@/lib/erp/uuid';
import { MAX_SCREENSHOTS, prepareScreenshot, type Screenshot } from '@/lib/feedback/image';
import { bodyLength, cleanBody, feedbackPage, MAX_BODY } from '@/lib/feedback/meta';
import { formatNumber } from '@/lib/i18n/format';

/** A send over a bad connection can hang for minutes; after this the dialog can be left. */
const SLOW_MS = 30_000;

/** One text box and up to 3 screenshots (FR-106). A failed send keeps both. */
export function FeedbackDialog({ onClose }: { onClose: () => void }) {
  const t = useTranslations('feedback');
  const locale = useLocale();
  const [body, setBody] = useState('');
  const [shots, setShots] = useState<Screenshot[]>([]);
  const [preparing, setPreparing] = useState(false);
  const [sending, setSending] = useState(false);
  const [slow, setSlow] = useState(false);
  const [error, setError] = useState('');
  const fileInput = useRef<HTMLInputElement>(null);
  // The page the report is about, before anything else can change the address.
  const [page] = useState(() => feedbackPage(window.location.pathname, window.location.search));

  // The same id sends the same report again safely. An edit after a failed send needs a new one:
  // the first try may have been stored, and the database keeps the first text for an id.
  const id = useRef<string | null>(null);
  const tried = useRef(false);
  function edited() {
    if (tried.current) id.current = null;
    tried.current = false;
    setError('');
  }

  // Preview addresses hold the image in memory until revoked.
  const previews = useRef(new Set<string>());
  const open = useRef(true);
  useEffect(() => {
    open.current = true;
    const urls = previews.current;
    return () => {
      open.current = false;
      urls.forEach((url) => URL.revokeObjectURL(url));
      urls.clear();
    };
  }, []);

  async function addFiles(files: File[]) {
    setError('');
    const room = MAX_SCREENSHOTS - shots.length;
    let problem = files.length > room ? t('tooMany') : '';
    setPreparing(true);
    // One at a time: a phone may not have the memory to decode three at once.
    for (const file of files.slice(0, room)) {
      const result = await prepareScreenshot(file);
      if (!result.ok) {
        problem = t(result.reason);
      } else if (!open.current) {
        URL.revokeObjectURL(result.value.previewUrl);
      } else {
        edited();
        previews.current.add(result.value.previewUrl);
        setShots((list) => [...list, result.value]);
      }
      if (!open.current) return;
    }
    setPreparing(false);
    setError(problem);
  }

  function remove(shot: Screenshot) {
    edited();
    URL.revokeObjectURL(shot.previewUrl);
    previews.current.delete(shot.previewUrl);
    setShots((list) => list.filter((s) => s !== shot));
  }

  function fail(message: string) {
    if (open.current) setError(message);
    else toast.error(message);
  }

  async function send() {
    setSending(true);
    setError('');
    id.current ??= newId();
    tried.current = true;
    const timer = setTimeout(() => setSlow(true), SLOW_MS);
    try {
      const result = await submitFeedback({
        id: id.current,
        body,
        images: shots.map((s) => ({ base64: s.base64 })),
        client: {
          page,
          locale,
          screen: `${window.screen.width}x${window.screen.height}`,
          window: `${window.innerWidth}x${window.innerHeight}`,
          display: window.matchMedia?.('(display-mode: standalone)').matches ? 'standalone' : 'browser',
        },
      });
      if (result.ok) {
        toast.success(t('sent'));
        if (open.current) onClose(); // else a new report may be open by now
        return;
      }
      fail(result.error);
    } catch {
      fail(t('offline'));
    } finally {
      clearTimeout(timer);
    }
    setSlow(false);
    setSending(false);
  }

  const length = bodyLength(cleanBody(body));
  const dirty = length > 0 || shots.length > 0;

  return (
    <Dialog open onOpenChange={(next) => !next && (!sending || slow) && onClose()}>
      <DialogContent
        closeLabel={t('close')}
        className="max-h-[calc(100dvh-2rem)] overflow-y-auto"
        // A stray tap beside the dialog must not throw a written report away.
        onInteractOutside={(e) => dirty && e.preventDefault()}
      >
        <DialogHeader>
          <DialogTitle>{t('open')}</DialogTitle>
          <DialogDescription>{t('notice')}</DialogDescription>
        </DialogHeader>
        <form
          className="grid gap-4"
          onSubmit={(e) => {
            e.preventDefault();
            void send();
          }}
        >
          <div className="grid gap-2">
            <Label htmlFor="feedback-body">{t('body')}</Label>
            <Textarea
              id="feedback-body"
              data-testid="feedback-body"
              dir="auto"
              value={body}
              disabled={sending}
              aria-invalid={length > MAX_BODY || undefined}
              onChange={(e) => {
                edited();
                setBody(e.target.value);
              }}
              className="max-h-[40dvh] min-h-32"
            />
            {length > MAX_BODY * 0.9 && (
              <p className={length > MAX_BODY ? 'text-xs text-destructive' : 'text-xs text-muted-foreground'}>
                {t('count', { n: formatNumber(length, locale), max: formatNumber(MAX_BODY, locale) })}
              </p>
            )}
          </div>

          <div className="grid justify-items-start gap-2">
            <input
              ref={fileInput}
              type="file"
              multiple
              hidden
              accept="image/png,image/jpeg,image/webp"
              data-testid="feedback-files"
              onChange={(e) => {
                const files = [...(e.target.files ?? [])];
                e.target.value = ''; // the same file can be picked again
                if (files.length) void addFiles(files);
              }}
            />
            <Button
              type="button"
              variant="outline"
              data-testid="feedback-add"
              pending={preparing}
              disabled={sending || shots.length >= MAX_SCREENSHOTS}
              onClick={() => fileInput.current?.click()}
            >
              <ImagePlus aria-hidden />
              {t('add')}
            </Button>
            <p className="text-xs text-muted-foreground">{t('hint')}</p>
            {shots.length > 0 && (
              <ul className="flex flex-wrap gap-3">
                {shots.map((shot) => (
                  // rr-block: usage recordings must never contain a screenshot.
                  <li key={shot.previewUrl} data-testid="feedback-preview" className="rr-block relative">
                    {/* eslint-disable-next-line @next/next/no-img-element -- a local blob */}
                    <img src={shot.previewUrl} alt="" className="size-24 rounded-md border border-border object-cover object-top" />
                    <button
                      type="button"
                      aria-label={t('remove')}
                      disabled={sending}
                      onClick={() => remove(shot)}
                      className="absolute end-0 top-0 flex size-8 items-center justify-center rounded-md bg-card text-foreground outline-none hover:bg-accent focus-visible:ring-[3px] focus-visible:ring-ring/50"
                    >
                      <XIcon aria-hidden className="size-4" />
                    </button>
                  </li>
                ))}
              </ul>
            )}
          </div>

          {slow && (
            <p role="status" className="text-sm text-muted-foreground">
              {t('slow')}
            </p>
          )}
          {error && (
            <p role="alert" className="text-sm text-destructive">
              {error}
            </p>
          )}
          <DialogFooter>
            <Button type="submit" data-testid="feedback-send" pending={sending} disabled={preparing || length < 1 || length > MAX_BODY}>
              {t('send')}
            </Button>
          </DialogFooter>
        </form>
      </DialogContent>
    </Dialog>
  );
}
