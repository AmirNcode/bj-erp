'use client';

import { useEffect, useRef, useState } from 'react';
import { useLocale, useTranslations } from 'next-intl';
import { TriangleAlert } from 'lucide-react';
import { Button } from '@/components/ui/button';
import { fxRefresh, fxStatus } from '@/lib/actions/erp';
import { showRate } from '@/lib/erp/currencyForm';
import { formatErpTime } from '@/lib/erp/format';
import type { ErpError, FxStatus } from '@/lib/erp/types';

const POLL_MS = 5_000;
const GIVE_UP_MS = 3 * 60_000;
const STALE_MS = 36 * 60 * 60_000;

/** The market reading behind Market currencies, with "Update now". Mounted for builders only. */
export function MarketRateLine({ canEdit, onDone }: { canEdit: boolean; onDone: () => void }) {
  const t = useTranslations('erp');
  const locale = useLocale() === 'fa' ? 'fa' : 'en';
  // `at`: when the status arrived, the "now" its age is measured from.
  const [state, setState] = useState<{ status: FxStatus; at: number } | null>(null);
  const [message, setMessage] = useState<string | null>(null);
  const [waiting, setWaiting] = useState(false);
  const alive = useRef(false);
  const timer = useRef<ReturnType<typeof setTimeout> | undefined>(undefined);
  const show = (status: FxStatus) => setState({ status, at: Date.now() });

  useEffect(() => {
    alive.current = true;
    fxStatus().then(
      (r) => {
        if (!alive.current) return;
        if (r.ok) show(r.data);
        else setMessage(t('errors.unknown'));
      },
      () => { if (alive.current) setMessage(t('errors.unknown')); },
    );
    return () => {
      alive.current = false;
      clearTimeout(timer.current);
    };
    // eslint-disable-next-line react-hooks/exhaustive-deps -- once per mount
  }, []);

  function finish() {
    setWaiting(false);
    onDone();
  }

  function poll(until: number) {
    timer.current = setTimeout(async () => {
      // A failed call is not an answer: ask again until the time is up.
      const r = await fxStatus().catch(() => null);
      if (!alive.current) return;
      if (r?.ok) {
        show(r.data);
        if (!r.data.busy) return finish();
      }
      if (Date.now() >= until) {
        setMessage(t('settings.marketNoAnswer'));
        setWaiting(false);
        return;
      }
      poll(until);
    }, POLL_MS);
  }

  const refusal = (e: ErpError) =>
    e.reason === 'fx_busy' || e.reason === 'fx_no_job' ? t(`errors.${e.reason}`)
      : t(e.code === 'forbidden' || e.code === 'read_only' ? `errors.${e.code}` : 'errors.unknown');

  async function update() {
    setMessage(null);
    setWaiting(true);
    const until = Date.now() + GIVE_UP_MS;
    const r = await fxRefresh().catch(() => null);
    if (!alive.current) return;
    if (!r?.ok) {
      setMessage(r ? refusal(r) : t('errors.unknown'));
      setWaiting(false);
      return;
    }
    show(r.data);
    if (!r.data.busy) return finish();
    poll(until);
  }

  if (!state) return message ? <p role="alert" className="text-sm text-destructive">{message}</p> : null;

  const { status, at } = state;
  // Isolated left to right, so Farsi text around them cannot reorder a date or a number.
  const ltr = (s: string) => `\u2066${s}\u2069`;
  const when = (iso: string | null) => (iso ? ltr(formatErpTime(iso, locale).slice(0, -3)) : '');
  const stale = !!status.ok_at && at - Date.parse(status.ok_at) > STALE_MS;
  const failed = status.reason
    // The stale note already says the last good rate is still in use.
    ? t(status.rial && !stale ? 'settings.marketFailed' : 'settings.marketFailedFirst', {
      when: when(status.tried_at), reason: t(`settings.fx_${status.reason}`),
    })
    : null;

  return (
    <div className="flex flex-col gap-2">
      <div className="flex flex-wrap items-center gap-x-4 gap-y-2">
        <p className="min-w-0 text-sm tabular-nums">
          {status.rial
            ? t('settings.marketLine', { rate: ltr(showRate(status.rial, locale)), when: when(status.ok_at) })
            : t('settings.marketNone')}
        </p>
        <Button variant="outline" size="sm" className="max-md:h-11" pending={waiting}
          disabled={!canEdit || !status.job} onClick={update}>
          {t('settings.updateNow')}
        </Button>
      </div>
      {!status.job && <p className="text-sm text-muted-foreground">{t('settings.marketJobOff')}</p>}
      {stale ? (
        <div role="note" className="flex max-w-prose gap-2 rounded-md border border-warning/30 bg-warning-foreground px-3 py-2.5 text-sm text-warning-tag-foreground">
          <TriangleAlert aria-hidden="true" className="mt-0.5 size-4 shrink-0" />
          <div className="flex flex-col gap-1">
            <p>{t('settings.marketStale')}</p>
            {failed && <p>{failed}</p>}
          </div>
        </div>
      ) : failed && <p className="max-w-prose text-sm text-muted-foreground">{failed}</p>}
      {message && <p role="alert" className="text-sm text-destructive">{message}</p>}
    </div>
  );
}
