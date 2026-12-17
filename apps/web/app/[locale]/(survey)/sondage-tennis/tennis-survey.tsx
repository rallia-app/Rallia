'use client';

import { useEffect, useRef, useState } from 'react';
import { useTranslations } from 'next-intl';
import { Check } from 'lucide-react';

import { Button } from '@/components/ui/button';
import { Checkbox } from '@/components/ui/checkbox';
import { Input } from '@/components/ui/input';
import { Label } from '@/components/ui/label';
import { Progress } from '@/components/ui/progress';
import { Textarea } from '@/components/ui/textarea';
import { OptionButton } from '@/components/web-onboarding/wizard-primitives';
import { Link } from '@/i18n/navigation';
import {
  BEST_OPTIONS,
  DIFFICULTIES,
  FOUND_VIA,
  FREQUENCIES,
  INTEREST,
  KIDS,
  LESSON_TYPES,
  LEVELS,
  NO_LESSON_REASONS,
  PRICE_BUCKETS,
  SPEND,
  START_INTEREST,
  TENNIS_SURVEY_SLUG,
  YES_NO,
  pruneAnswers,
  screensFor,
  type ScreenId,
  type SurveyAnswers,
} from '@/lib/tennis-survey/definition';
import { cn } from '@/lib/utils';

export interface SurveyAttribution {
  source?: string;
  utm?: { source?: string; medium?: string; campaign?: string; term?: string; content?: string };
}

type Screen = 'intro' | ScreenId | 'done';
type Answers = Partial<SurveyAnswers>;
type PriceBucket = (typeof PRICE_BUCKETS)[number];
type PriceKey = 'priceSemi' | 'priceGroup';
type PriceDraft = Record<PriceKey, { fair?: PriceBucket; tooHigh?: PriceBucket }>;
type MultiKey = 'lessonTypes' | 'difficulties';
type SingleKey =
  | 'played'
  | 'startInterest'
  | 'level'
  | 'frequency'
  | 'paidLessons'
  | 'spend'
  | 'foundVia'
  | 'noLessonReason'
  | 'kids'
  | 'groupInterest'
  | 'bestOption'
  | 'notify';

const SINGLE: Record<SingleKey, readonly string[]> = {
  played: YES_NO,
  startInterest: START_INTEREST,
  level: LEVELS,
  frequency: FREQUENCIES,
  paidLessons: YES_NO,
  spend: SPEND,
  foundVia: FOUND_VIA,
  noLessonReason: NO_LESSON_REASONS,
  kids: KIDS,
  groupInterest: INTEREST,
  bestOption: BEST_OPTIONS,
  notify: YES_NO,
};
const MULTI: Record<MultiKey, readonly string[]> = {
  lessonTypes: LESSON_TYPES,
  difficulties: DIFFICULTIES,
};

const DRAFT_KEY = `rallia.tennisSurvey.${TENNIS_SURVEY_SLUG}`;
/** Long enough to see the choice land before the next question slides in. */
const AUTO_ADVANCE_MS = 220;
const EMAIL_RE = /^[^\s@]+@[^\s@]+\.[^\s@]+$/;
const FSA_RE = /^[A-Z]\d[A-Z]$/;

interface Draft {
  screen: Screen;
  answers: Answers;
  prices: PriceDraft;
  fsaInput: string;
  email: string;
  consent: boolean;
  callOk: boolean;
  comment: string;
  startedAt: number | null;
}

function readDraft(): Draft | null {
  try {
    const raw = window.localStorage.getItem(DRAFT_KEY);
    return raw ? (JSON.parse(raw) as Draft) : null;
  } catch {
    return null;
  }
}

function writeDraft(draft: Draft): void {
  try {
    window.localStorage.setItem(DRAFT_KEY, JSON.stringify(draft));
  } catch {
    // Private mode or blocked storage: the survey still works, just without resume.
  }
}

function isSingle(screen: Screen): screen is SingleKey {
  return screen in SINGLE;
}

function isMulti(screen: Screen): screen is MultiKey {
  return screen in MULTI;
}

function nextScreen(answers: Answers, from: ScreenId): Screen {
  const list = screensFor(answers);
  return list[list.indexOf(from) + 1] ?? 'comment';
}

export function TennisSurvey({
  locale,
  attribution,
}: {
  locale: string;
  attribution: SurveyAttribution;
}) {
  const t = useTranslations('tennisSurvey');

  const [screen, setScreen] = useState<Screen>('intro');
  const [answers, setAnswers] = useState<Answers>({});
  const [prices, setPrices] = useState<PriceDraft>({ priceSemi: {}, priceGroup: {} });
  const [fsaInput, setFsaInput] = useState('');
  const [email, setEmail] = useState('');
  const [consent, setConsent] = useState(false);
  const [callOk, setCallOk] = useState(false);
  const [comment, setComment] = useState('');
  const [website, setWebsite] = useState('');
  const [startedAt, setStartedAt] = useState<number | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [submitting, setSubmitting] = useState(false);
  const [copied, setCopied] = useState(false);
  // State, not a ref: saving must wait for the render that carries the restored draft.
  const [restored, setRestored] = useState(false);
  const advanceTimer = useRef<number | null>(null);

  useEffect(() => {
    if (!restored) return;
    writeDraft(
      screen === 'done'
        ? {
            screen,
            answers: {},
            prices: { priceSemi: {}, priceGroup: {} },
            fsaInput: '',
            email: '',
            consent: false,
            callOk: false,
            comment: '',
            startedAt: null,
          }
        : { screen, answers, prices, fsaInput, email, consent, callOk, comment, startedAt }
    );
  }, [restored, screen, answers, prices, fsaInput, email, consent, callOk, comment, startedAt]);

  useEffect(() => {
    const draft = readDraft();
    const initial: Screen = draft?.screen ?? 'intro';
    if (draft) {
      setAnswers(draft.answers ?? {});
      setPrices(draft.prices ?? { priceSemi: {}, priceGroup: {} });
      setFsaInput(draft.fsaInput ?? '');
      setEmail(draft.email ?? '');
      setConsent(Boolean(draft.consent));
      setCallOk(Boolean(draft.callOk));
      setComment(draft.comment ?? '');
      setStartedAt(draft.startedAt ?? null);
      setScreen(initial);
    }
    setRestored(true);
    // Each question is a history entry, so the phone's back gesture steps back instead of leaving.
    window.history.replaceState({ ...window.history.state, tsScreen: initial, tsDepth: 0 }, '');
    const onPop = (e: PopStateEvent) => {
      const prev = (e.state as { tsScreen?: Screen } | null)?.tsScreen;
      if (!prev) return;
      setError(null);
      setScreen(cur => (cur === 'done' ? cur : prev));
    };
    window.addEventListener('popstate', onPop);
    return () => {
      window.removeEventListener('popstate', onPop);
      if (advanceTimer.current) window.clearTimeout(advanceTimer.current);
    };
  }, []);

  useEffect(() => {
    window.scrollTo({ top: 0 });
  }, [screen]);

  const screens = screensFor(answers);
  const index = screens.indexOf(screen as ScreenId);
  const progress =
    screen === 'done' ? 100 : index < 0 ? 0 : Math.round((index / screens.length) * 100);

  function go(next: Screen) {
    setError(null);
    const depth = ((window.history.state as { tsDepth?: number } | null)?.tsDepth ?? 0) + 1;
    window.history.pushState({ ...window.history.state, tsScreen: next, tsDepth: depth }, '');
    setScreen(next);
  }

  function goBack() {
    setError(null);
    const depth = (window.history.state as { tsDepth?: number } | null)?.tsDepth ?? 0;
    if (depth > 0) {
      window.history.back();
      return;
    }
    // Resumed from a saved draft: no history to pop, so walk the question list.
    const prev: Screen = index > 0 ? screens[index - 1] : 'intro';
    window.history.replaceState({ ...window.history.state, tsScreen: prev, tsDepth: 0 }, '');
    setScreen(prev);
  }

  function advanceLater(next: Screen) {
    if (advanceTimer.current) window.clearTimeout(advanceTimer.current);
    advanceTimer.current = window.setTimeout(() => go(next), AUTO_ADVANCE_MS);
  }

  function start() {
    if (!startedAt) setStartedAt(Date.now());
    go('played');
  }

  function pick(key: SingleKey, value: string) {
    const nextAnswers = { ...answers, [key]: value };
    if (key === 'played' && value === 'yes' && nextAnswers.level === 'new')
      delete nextAnswers.level;
    setAnswers(nextAnswers);
    setError(null);
    advanceLater(nextScreen(nextAnswers, key));
  }

  function toggle(key: MultiKey, value: string) {
    setError(null);
    setAnswers(prev => {
      const current = (prev[key] ?? []) as string[];
      let next: string[];
      if (current.includes(value)) next = current.filter(v => v !== value);
      else if (value === 'none') next = ['none'];
      else next = [...current.filter(v => v !== 'none'), value];
      return { ...prev, [key]: next };
    });
  }

  function setPrice(key: PriceKey, field: 'fair' | 'tooHigh', value: PriceBucket) {
    setError(null);
    setPrices(prev => ({ ...prev, [key]: { ...prev[key], [field]: value } }));
  }

  function skipArea() {
    const nextAnswers = { ...answers, fsa: null };
    setAnswers(nextAnswers);
    setFsaInput('');
    go(nextScreen(nextAnswers, 'area'));
  }

  function declineContact() {
    const nextAnswers: Answers = { ...answers, notify: 'no' };
    setAnswers(nextAnswers);
    setEmail('');
    setConsent(false);
    setCallOk(false);
    go('comment');
  }

  function continueFrom(current: ScreenId) {
    setError(null);
    if (current === 'area') {
      const fsa = fsaInput.trim().toUpperCase();
      if (!FSA_RE.test(fsa)) return setError(t('errors.fsa'));
      const nextAnswers = { ...answers, fsa };
      setAnswers(nextAnswers);
      return go(nextScreen(nextAnswers, current));
    }
    if (isMulti(current)) {
      if (!(answers[current]?.length ?? 0)) return setError(t('errors.pickOne'));
      return go(nextScreen(answers, current));
    }
    if (current === 'priceSemi' || current === 'priceGroup') {
      const { fair, tooHigh } = prices[current];
      if (!fair || !tooHigh) return setError(t('errors.priceBoth'));
      if (PRICE_BUCKETS.indexOf(tooHigh) < PRICE_BUCKETS.indexOf(fair)) {
        return setError(t('errors.priceOrder'));
      }
      const nextAnswers = { ...answers, [current]: { fair, tooHigh } };
      setAnswers(nextAnswers);
      return go(nextScreen(nextAnswers, current));
    }
    if (current === 'contact') {
      if (!EMAIL_RE.test(email.trim())) return setError(t('errors.email'));
      if (!consent) return setError(t('errors.consent'));
      return go('comment');
    }
    if (current === 'comment') return void submit();
    if (isSingle(current)) {
      if (!answers[current]) return setError(t('errors.pickOne'));
      return go(nextScreen(answers, current));
    }
  }

  async function submit() {
    setError(null);
    setSubmitting(true);
    const leftEmail = answers.notify === 'yes' && EMAIL_RE.test(email.trim());
    try {
      const res = await fetch('/api/tennis-survey', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({
          locale,
          answers: pruneAnswers(answers),
          ...(leftEmail ? { email: email.trim(), contactConsent: consent, callOk } : {}),
          ...(comment.trim() ? { comment: comment.trim() } : {}),
          ...(attribution.source ? { source: attribution.source } : {}),
          ...(attribution.utm ? { utm: attribution.utm } : {}),
          ...(startedAt ? { durationSeconds: Math.round((Date.now() - startedAt) / 1000) } : {}),
          website,
        }),
      });
      if (!res.ok) throw new Error(`HTTP ${res.status}`);
      setSubmitting(false);
      go('done');
    } catch {
      setSubmitting(false);
      setError(t('errors.submit'));
    }
  }

  const canShare = typeof navigator !== 'undefined' && typeof navigator.share === 'function';

  async function share() {
    const url = `${window.location.origin}/${locale}/sondage-tennis?source=share`;
    if (canShare) {
      try {
        await navigator.share({ text: t('done.shareText'), url });
      } catch {
        return; // dismissed the share sheet
      }
    } else {
      try {
        await navigator.clipboard.writeText(url);
      } catch {
        return;
      }
    }
    setCopied(true);
  }

  const heading = (id: string, values?: Record<string, string>) => (
    <div>
      <h1 className="text-2xl leading-tight">{t(`q.${id}.title`, values)}</h1>
      {t.has(`q.${id}.lead`) ? (
        <p className="mt-1.5 text-sm text-muted-foreground">{t(`q.${id}.lead`)}</p>
      ) : null}
    </div>
  );

  const footer = (opts: { primary?: string | null; nearField?: boolean } = {}) => (
    <div className={cn('space-y-2', opts.nearField ? 'pt-1' : 'mt-auto pt-4')}>
      {error ? (
        <p role="alert" className="text-sm text-destructive">
          {error}
        </p>
      ) : null}
      {opts.primary === null ? null : (
        <Button
          type="submit"
          size="lg"
          className="h-12 w-full rounded-xl text-base font-semibold"
          disabled={submitting}
        >
          {opts.primary ?? t('nav.continue')}
        </Button>
      )}
      <Button type="button" variant="ghost" className="w-full" onClick={goBack}>
        {t('nav.back')}
      </Button>
    </div>
  );

  function renderSingle(key: SingleKey) {
    const options =
      key === 'level' && answers.played !== 'no' ? LEVELS.filter(l => l !== 'new') : SINGLE[key];
    return (
      <>
        {heading(key)}
        <div className="space-y-2">
          {options.map(option => {
            const label = t(`q.${key}.options.${option}`);
            const hintKey = `q.${key}.hints.${option}`;
            return (
              <OptionButton
                key={option}
                align="start"
                ariaLabel={label}
                selected={answers[key] === option}
                onClick={() => pick(key, option)}
              >
                {t.has(hintKey) ? (
                  <span className="flex flex-col gap-0.5">
                    <span className="text-foreground">{label}</span>
                    <span className="text-xs font-normal leading-snug text-muted-foreground">
                      {t(hintKey)}
                    </span>
                  </span>
                ) : (
                  label
                )}
              </OptionButton>
            );
          })}
        </div>
        {footer({ primary: null })}
      </>
    );
  }

  function renderMulti(key: MultiKey) {
    const selected = (answers[key] ?? []) as string[];
    return (
      <>
        {heading(key)}
        <div className="space-y-2">
          {MULTI[key].map(option => {
            const label = t(`q.${key}.options.${option}`);
            const on = selected.includes(option);
            return (
              <OptionButton
                key={option}
                align="start"
                ariaLabel={label}
                selected={on}
                onClick={() => toggle(key, option)}
              >
                <span className="flex-1">{label}</span>
                <Check
                  aria-hidden
                  className={cn(
                    'ml-3 size-4 shrink-0 text-primary',
                    on ? 'opacity-100' : 'opacity-0'
                  )}
                />
              </OptionButton>
            );
          })}
        </div>
        {footer()}
      </>
    );
  }

  function renderPrice(key: PriceKey) {
    return (
      <>
        {heading(key)}
        {(['fair', 'tooHigh'] as const).map(field => (
          <fieldset key={field} className="space-y-2">
            <legend className="mb-2 text-sm font-semibold">{t(`q.price.${field}`)}</legend>
            <div className="grid grid-cols-5 gap-1.5">
              {PRICE_BUCKETS.map(bucket => (
                <OptionButton
                  key={bucket}
                  compact
                  selected={prices[key][field] === bucket}
                  onClick={() => setPrice(key, field, bucket)}
                >
                  {t(`q.price.buckets.${bucket}`)}
                </OptionButton>
              ))}
            </div>
          </fieldset>
        ))}
        {footer()}
      </>
    );
  }

  let body: React.ReactNode = null;

  if (screen === 'intro') {
    body = (
      <>
        <div className="space-y-3 pt-4">
          <p className="text-xs font-semibold uppercase tracking-wider text-primary">
            {t('intro.kicker')}
          </p>
          <h1 className="text-3xl leading-tight">{t('intro.title')}</h1>
          <p className="text-base text-muted-foreground">{t('intro.body')}</p>
        </div>
        <ul className="space-y-2.5">
          {(['point1', 'point2', 'point3'] as const).map(point => (
            <li key={point} className="flex items-start gap-3 text-sm">
              <Check aria-hidden className="mt-0.5 size-4 shrink-0 text-primary" />
              <span>{t(`intro.${point}`)}</span>
            </li>
          ))}
        </ul>
        <div className="mt-auto pt-4">
          <Button
            type="submit"
            size="lg"
            className="h-12 w-full rounded-xl text-base font-semibold"
          >
            {t('intro.start')}
          </Button>
        </div>
      </>
    );
  } else if (screen === 'done') {
    body = (
      <div className="flex flex-1 flex-col items-center justify-center gap-4 py-12 text-center">
        <div className="flex size-14 items-center justify-center rounded-full bg-primary/10 text-primary">
          <Check aria-hidden className="size-7" />
        </div>
        <h1 className="text-2xl">{t('done.title')}</h1>
        <p className="text-sm text-muted-foreground">{t('done.body')}</p>
        <Button
          type="button"
          variant="outline"
          size="lg"
          className="mt-2 h-12 w-full rounded-xl text-base"
          onClick={() => void share()}
        >
          {copied ? t('done.copied') : canShare ? t('done.share') : t('done.copy')}
        </Button>
      </div>
    );
  } else if (screen === 'area') {
    body = (
      <>
        {heading('area')}
        <div className="space-y-2">
          <Label htmlFor="survey-fsa">{t('q.area.label')}</Label>
          <Input
            id="survey-fsa"
            autoComplete="off"
            autoCapitalize="characters"
            autoCorrect="off"
            spellCheck={false}
            enterKeyHint="next"
            maxLength={3}
            placeholder={t('q.area.placeholder')}
            className="h-12 rounded-xl text-lg uppercase tracking-[0.3em]"
            value={fsaInput}
            onChange={e => {
              setFsaInput(e.target.value.replace(/[^a-zA-Z0-9]/g, '').toUpperCase());
              setError(null);
            }}
          />
        </div>
        <button
          type="button"
          onClick={skipArea}
          className="self-start text-sm text-muted-foreground underline underline-offset-2 hover:text-foreground"
        >
          {t('q.area.skip')}
        </button>
        {footer({ nearField: true })}
      </>
    );
  } else if (screen === 'contact') {
    body = (
      <>
        {heading('contact')}
        <div className="space-y-2">
          <Label htmlFor="survey-email">{t('q.contact.emailLabel')}</Label>
          <Input
            id="survey-email"
            name="email"
            type="email"
            inputMode="email"
            autoComplete="email"
            autoCapitalize="none"
            autoCorrect="off"
            spellCheck={false}
            className="h-12 rounded-xl"
            placeholder={t('q.contact.emailPlaceholder')}
            value={email}
            onChange={e => {
              setEmail(e.target.value);
              setError(null);
            }}
          />
        </div>
        <input
          type="text"
          name="website"
          tabIndex={-1}
          autoComplete="off"
          aria-hidden="true"
          className="hidden"
          value={website}
          onChange={e => setWebsite(e.target.value)}
        />
        {(
          [
            ['consent', consent, setConsent],
            ['call', callOk, setCallOk],
          ] as const
        ).map(([id, checked, set]) => (
          <label
            key={id}
            htmlFor={`survey-${id}`}
            className={cn(
              'flex cursor-pointer items-start gap-3 rounded-xl border p-3.5 transition-colors',
              checked ? 'border-primary/40 bg-primary/5' : 'border-border hover:border-primary/30'
            )}
          >
            <Checkbox
              id={`survey-${id}`}
              checked={checked}
              onCheckedChange={value => {
                set(value === true);
                setError(null);
              }}
              className="mt-0.5"
            />
            <span className="text-sm leading-relaxed text-muted-foreground">
              {t(`q.contact.${id}`)}
              {id === 'consent' ? (
                <>
                  {' '}
                  <Link
                    href="/privacy"
                    target="_blank"
                    className="font-medium text-primary underline underline-offset-2"
                  >
                    {t('q.contact.privacy')}
                  </Link>
                </>
              ) : null}
            </span>
          </label>
        ))}
        <button
          type="button"
          onClick={declineContact}
          className="self-start text-sm text-muted-foreground underline underline-offset-2 hover:text-foreground"
        >
          {t('q.contact.decline')}
        </button>
        {footer({ nearField: true })}
      </>
    );
  } else if (screen === 'comment') {
    body = (
      <>
        {heading('comment')}
        <Textarea
          id="survey-comment"
          rows={5}
          className="text-base md:text-sm"
          aria-label={t('q.comment.title')}
          placeholder={t('q.comment.placeholder')}
          value={comment}
          onChange={e => setComment(e.target.value)}
        />
        {footer({ primary: submitting ? t('nav.sending') : t('nav.submit'), nearField: true })}
      </>
    );
  } else if (screen === 'priceSemi' || screen === 'priceGroup') {
    body = renderPrice(screen);
  } else if (isMulti(screen)) {
    body = renderMulti(screen);
  } else if (isSingle(screen)) {
    body = renderSingle(screen);
  }

  return (
    <form
      noValidate
      onSubmit={e => {
        e.preventDefault();
        if (screen === 'intro') start();
        else if (screen !== 'done') continueFrom(screen);
      }}
      className="flex min-h-[70svh] flex-col gap-5 px-5 py-4"
    >
      {screen !== 'intro' && screen !== 'done' ? (
        <Progress value={progress} className="h-1.5" aria-label={t('nav.progress')} />
      ) : null}
      <div
        key={screen}
        className="flex flex-1 flex-col gap-5 duration-200 ease-out animate-in fade-in slide-in-from-right-3 motion-reduce:animate-none"
      >
        {body}
      </div>
    </form>
  );
}
