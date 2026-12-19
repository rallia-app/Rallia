'use client';

import { useEffect, useState, useTransition } from 'react';
import { Loader2, Megaphone, Users } from 'lucide-react';
import { useTranslations } from 'next-intl';

import { Button } from './ui/button';
import { Label } from './ui/label';
import { Textarea } from './ui/textarea';

// Push bodies truncate around this length (see notify_new_message); the full
// message is still stored and shown in the in-app channel.
const PUSH_PREVIEW_LEN = 178;

// Locale-neutral push title and channel branding (notify_new_message +
// 20260724230000_announcement_megaphone_icon).
const PUSH_TITLE = '📣 Rallia';
const CHANNEL_TITLE = '📣 Rallia';

/** Mirrors notify_new_message: rtrim(left(content, 178)) || '…'. */
function pushBody(content: string): { text: string; truncated: boolean } {
  if (content.length <= PUSH_PREVIEW_LEN) return { text: content, truncated: false };
  return { text: `${content.slice(0, PUSH_PREVIEW_LEN).replace(/\s+$/, '')}…`, truncated: true };
}

interface SportOption {
  id: string;
  display_name: string;
}

interface MarketOption {
  id: string;
  name: string;
}

const LANGUAGES = ['en', 'fr'] as const;
type Language = (typeof LANGUAGES)[number];

export function AdminAnnouncementComposer({
  sports,
  markets,
}: {
  sports: SportOption[];
  markets: MarketOption[];
}) {
  const t = useTranslations('admin.announcements');

  const [content, setContent] = useState('');
  const [language, setLanguage] = useState<Language | null>(null);
  const [sportId, setSportId] = useState<string | null>(null);
  const [marketId, setMarketId] = useState<string | null>(null);
  const [audienceCount, setAudienceCount] = useState<number | null>(null);
  const [confirming, setConfirming] = useState(false);
  const [feedback, setFeedback] = useState<{ type: 'success' | 'error'; message: string } | null>(
    null
  );
  const [isPending, startTransition] = useTransition();

  const trimmed = content.trim();
  const canSubmit = trimmed !== '';

  useEffect(() => {
    let cancelled = false;
    const params = new URLSearchParams();
    if (language) params.set('language', language);
    if (sportId) params.set('sportId', sportId);
    if (marketId) params.set('marketId', marketId);
    fetch(`/api/admin/announcements?${params.toString()}`)
      .then(res => (res.ok ? (res.json() as Promise<{ count?: unknown }>) : null))
      .then(body => {
        if (!cancelled) setAudienceCount(typeof body?.count === 'number' ? body.count : null);
      })
      .catch(() => {
        if (!cancelled) setAudienceCount(null);
      });
    return () => {
      cancelled = true;
    };
  }, [language, sportId, marketId]);

  const chooseAudience = (next: {
    language?: Language | null;
    sportId?: string | null;
    marketId?: string | null;
  }) => {
    if (next.language !== undefined) setLanguage(next.language);
    if (next.sportId !== undefined) setSportId(next.sportId);
    if (next.marketId !== undefined) setMarketId(next.marketId);
    setConfirming(false);
  };

  const errorMessage = (code: string) => {
    switch (code) {
      case 'EMPTY_CONTENT':
      case 'NOT_AUTHORIZED':
      case 'CHANNEL_NOT_FOUND':
      case 'INVALID_LANGUAGE':
      case 'INVALID_SPORT':
      case 'INVALID_MARKET':
        return t(`errors.${code}`);
      default:
        return t('errors.generic');
    }
  };

  const send = () => {
    setFeedback(null);
    startTransition(async () => {
      const response = await fetch('/api/admin/announcements', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ content: trimmed, language, sportId, marketId }),
      });

      if (response.ok) {
        setContent('');
        setConfirming(false);
        setFeedback({ type: 'success', message: t('feedback.success') });
        return;
      }

      const body = await response.json().catch(() => ({}));
      setConfirming(false);
      setFeedback({ type: 'error', message: errorMessage(body?.error ?? '') });
    });
  };

  const handleSubmit = (e: React.FormEvent) => {
    e.preventDefault();
    if (!canSubmit) return;
    // Broadcasts to many players, so require an explicit confirm.
    setConfirming(true);
    setFeedback(null);
  };

  const preview = pushBody(trimmed);

  return (
    <div className="grid gap-8 lg:grid-cols-2 lg:items-start">
      <form onSubmit={handleSubmit} className="flex flex-col gap-5">
        <div className="flex flex-col gap-1.5">
          <Label htmlFor="announcement-content">{t('form.messageLabel')}</Label>
          <Textarea
            id="announcement-content"
            value={content}
            onChange={e => {
              setContent(e.target.value);
              setConfirming(false);
            }}
            placeholder={t('form.messagePlaceholder')}
            rows={5}
            className="resize-y"
          />
          <div className="flex items-center justify-between text-xs text-muted-foreground">
            <span>{t('form.pushHint')}</span>
            <span className={trimmed.length > PUSH_PREVIEW_LEN ? 'text-amber-600' : undefined}>
              {t('form.charCount', { count: trimmed.length })}
            </span>
          </div>
        </div>

        <div className="flex flex-col gap-4 rounded-md border p-4">
          <div className="flex flex-col gap-2">
            <Label>{t('form.languageLabel')}</Label>
            <div className="flex flex-wrap gap-2">
              <Button
                type="button"
                size="sm"
                className="h-7"
                variant={language === null ? 'default' : 'outline'}
                onClick={() => chooseAudience({ language: null })}
              >
                {t('form.languageAll')}
              </Button>
              {LANGUAGES.map(l => (
                <Button
                  key={l}
                  type="button"
                  size="sm"
                  className="h-7"
                  variant={language === l ? 'default' : 'outline'}
                  onClick={() => chooseAudience({ language: l })}
                >
                  {t(`form.language_${l}`)}
                </Button>
              ))}
            </div>
            <p className="text-xs text-muted-foreground">{t('form.languageHint')}</p>
          </div>

          {sports.length > 0 && (
            <div className="flex flex-col gap-2">
              <Label>{t('form.sportLabel')}</Label>
              <div className="flex flex-wrap gap-2">
                <Button
                  type="button"
                  size="sm"
                  className="h-7"
                  variant={sportId === null ? 'default' : 'outline'}
                  onClick={() => chooseAudience({ sportId: null })}
                >
                  {t('form.sportAll')}
                </Button>
                {sports.map(s => (
                  <Button
                    key={s.id}
                    type="button"
                    size="sm"
                    className="h-7"
                    variant={sportId === s.id ? 'default' : 'outline'}
                    onClick={() => chooseAudience({ sportId: s.id })}
                  >
                    {s.display_name}
                  </Button>
                ))}
              </div>
            </div>
          )}

          {markets.length > 0 && (
            <div className="flex flex-col gap-2">
              <Label>{t('form.marketLabel')}</Label>
              <div className="flex flex-wrap gap-2">
                <Button
                  type="button"
                  size="sm"
                  className="h-7"
                  variant={marketId === null ? 'default' : 'outline'}
                  onClick={() => chooseAudience({ marketId: null })}
                >
                  {t('form.marketAll')}
                </Button>
                {markets.map(m => (
                  <Button
                    key={m.id}
                    type="button"
                    size="sm"
                    className="h-7"
                    variant={marketId === m.id ? 'default' : 'outline'}
                    onClick={() => chooseAudience({ marketId: m.id })}
                  >
                    {m.name}
                  </Button>
                ))}
              </div>
              <p className="text-xs text-muted-foreground">{t('form.marketHint')}</p>
            </div>
          )}

          <span className="flex items-center gap-2 text-sm font-medium">
            <Users className="size-4 text-muted-foreground" />
            {audienceCount === null
              ? t('form.audienceUnknown')
              : t('form.audienceCount', { count: audienceCount })}
          </span>
        </div>

        {feedback && (
          <p
            className={
              feedback.type === 'success'
                ? 'text-sm font-medium text-emerald-600'
                : 'text-sm font-medium text-destructive'
            }
          >
            {feedback.message}
          </p>
        )}

        {confirming ? (
          <div className="flex flex-col gap-3 rounded-md border border-amber-300 bg-amber-50 p-4 dark:border-amber-900 dark:bg-amber-950/30">
            <p className="text-sm text-amber-800 dark:text-amber-200">
              {audienceCount === null
                ? t('form.confirmWarningUnknown')
                : t('form.confirmWarning', { count: audienceCount })}
            </p>
            <div className="flex gap-2">
              <Button type="button" onClick={send} disabled={isPending}>
                {isPending ? (
                  <Loader2 className="size-4 animate-spin" />
                ) : (
                  <Megaphone className="size-4" />
                )}
                {t('form.confirm')}
              </Button>
              <Button
                type="button"
                variant="outline"
                onClick={() => setConfirming(false)}
                disabled={isPending}
              >
                {t('form.cancel')}
              </Button>
            </div>
          </div>
        ) : (
          <div>
            <Button type="submit" disabled={!canSubmit || isPending}>
              <Megaphone className="size-4" />
              {t('form.submit')}
            </Button>
          </div>
        )}
      </form>

      {/* Live preview of the push notification + in-app channel message */}
      <div className="flex flex-col gap-3 lg:sticky lg:top-6">
        <h3 className="text-sm font-medium">{t('preview.heading')}</h3>

        {!canSubmit ? (
          <div className="flex min-h-48 items-center justify-center rounded-lg border bg-card p-6 text-center text-sm text-muted-foreground">
            {t('preview.empty')}
          </div>
        ) : (
          <div className="space-y-5 rounded-lg border bg-card p-5">
            {/* Push notification */}
            <div className="space-y-2">
              <div className="flex items-center justify-between">
                <p className="text-xs font-semibold uppercase tracking-wider text-muted-foreground">
                  {t('preview.pushLabel')}
                </p>
                {preview.truncated && (
                  <span className="rounded bg-amber-100 px-1.5 py-0.5 text-[11px] font-medium text-amber-800 dark:bg-amber-950/50 dark:text-amber-300">
                    {t('preview.truncatedBadge', { limit: PUSH_PREVIEW_LEN })}
                  </span>
                )}
              </div>
              <div className="rounded-2xl border bg-muted/40 p-3 shadow-sm">
                <div className="flex items-center gap-3">
                  <div className="flex size-9 shrink-0 items-center justify-center rounded-lg bg-primary text-sm font-bold text-primary-foreground">
                    R
                  </div>
                  <div className="flex min-w-0 flex-1 items-baseline justify-between gap-2">
                    <p className="truncate text-sm font-semibold">{PUSH_TITLE}</p>
                    <span className="shrink-0 text-xs text-muted-foreground">
                      {t('preview.now')}
                    </span>
                  </div>
                </div>
                <p className="mt-1.5 whitespace-pre-wrap break-words pl-12 text-sm text-foreground/90">
                  {preview.text}
                </p>
              </div>
            </div>

            {/* In-app channel message */}
            <div className="space-y-2">
              <p className="text-xs font-semibold uppercase tracking-wider text-muted-foreground">
                {t('preview.inAppLabel')}
              </p>
              <div className="rounded-lg border">
                <div className="flex items-center gap-2 border-b px-3 py-2">
                  <span className="text-sm font-medium">{CHANNEL_TITLE}</span>
                </div>
                <div className="p-3">
                  <div className="max-w-[85%] rounded-2xl rounded-tl-sm bg-muted px-3 py-2">
                    <p className="mb-0.5 text-xs font-semibold text-primary">Rallia</p>
                    <p className="whitespace-pre-wrap break-words text-sm">{trimmed}</p>
                  </div>
                </div>
              </div>
            </div>
          </div>
        )}
      </div>
    </div>
  );
}
