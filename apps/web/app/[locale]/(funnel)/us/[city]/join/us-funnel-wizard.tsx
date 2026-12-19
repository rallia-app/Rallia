'use client';

import { useEffect, useRef, useState } from 'react';
import { useTranslations } from 'next-intl';

import { Alert, AlertDescription } from '@/components/ui/alert';
import { Button } from '@/components/ui/button';
import { Input } from '@/components/ui/input';
import { Label } from '@/components/ui/label';
import { Textarea } from '@/components/ui/textarea';
import { OptionButton, Stepper } from '@/components/web-onboarding/wizard-primitives';
import { Link, useRouter } from '@/i18n/navigation';
import {
  usTestInviteCopied,
  usTestNotifyAnswered,
  usTestQuestionAnswered,
  usTestRegistered,
  usTestRevealViewed,
  usTestSignupCompleted,
  usTestStepCompleted,
  usTestStepViewed,
  type UsTestStep,
} from '@/lib/analytics';
import { trackMetaLead } from '@/lib/meta-pixel';
import {
  US_TEST_FORMATS,
  US_TEST_INVITE_CAMPAIGN,
  US_TEST_LEVELS,
  US_TEST_SLOTS,
  type UsTestCityConfig,
  type UsTestFormat,
  type UsTestLevel,
  type UsTestSlot,
} from '@/lib/us-test/cities';
import { cn } from '@/lib/utils';

export interface UsFunnelAttribution {
  utm?: { source?: string; medium?: string; campaign?: string; term?: string; content?: string };
  referrerHost?: string;
  fbclid?: string;
}

type Step = UsTestStep | 'finding' | 'reveal' | 'done';

const FORM_STEPS: UsTestStep[] = ['format', 'level', 'where', 'when', 'account'];
const FINDING_MS = 1600;
/** Long enough to see the choice land before the next step slides in. */
const AUTO_ADVANCE_MS = 220;

function cellKey(day: number, slot: UsTestSlot): string {
  return `${day}${slot}`;
}

/** Monday-first short weekday names in the visitor's locale. */
function weekdayLabels(locale: string): string[] {
  const fmt = new Intl.DateTimeFormat(locale, { weekday: 'short' });
  return Array.from({ length: 7 }, (_, i) => fmt.format(new Date(Date.UTC(2024, 0, 1 + i, 12))));
}

export function UsFunnelWizard({
  locale,
  cityConfig,
  attribution,
}: {
  locale: string;
  cityConfig: UsTestCityConfig;
  attribution: UsFunnelAttribution;
}) {
  const t = useTranslations('usTest.wizard');
  const router = useRouter();
  const tLevels = useTranslations('onboarding.ratingStep.ntrpDescriptions');
  const city = cityConfig.slug;
  const cell = { city };

  const [step, setStep] = useState<Step>('format');
  const [format, setFormat] = useState<UsTestFormat | null>(null);
  const [level, setLevel] = useState<UsTestLevel | null>(null);
  const [zip, setZip] = useState('');
  const [avail, setAvail] = useState<string[]>([]);
  const [firstName, setFirstName] = useState('');
  const [email, setEmail] = useState('');
  const [website, setWebsite] = useState('');
  const [error, setError] = useState<string | null>(null);
  const [submitting, setSubmitting] = useState(false);
  const [signupId, setSignupId] = useState<string | null>(null);
  const [position, setPosition] = useState(1);
  const [notify, setNotify] = useState<boolean | null>(null);
  const [answer, setAnswer] = useState('');
  const [copied, setCopied] = useState(false);
  const inviteRef = useRef<HTMLInputElement>(null);
  const submittedRef = useRef(false);
  const advanceTimer = useRef<number | null>(null);

  useEffect(() => {
    usTestRegistered(cell);
    // Each form step is a history entry, so the phone's back gesture steps back instead of leaving.
    window.history.replaceState({ ...window.history.state, usStep: 'format' }, '');
    const onPop = (e: PopStateEvent) => {
      const prev = (e.state as { usStep?: string } | null)?.usStep;
      if (submittedRef.current) {
        router.replace(`/us/${city}`);
        return;
      }
      if (prev && (FORM_STEPS as string[]).includes(prev)) {
        setError(null);
        setStep(prev as UsTestStep);
      }
    };
    window.addEventListener('popstate', onPop);
    return () => {
      window.removeEventListener('popstate', onPop);
      if (advanceTimer.current) window.clearTimeout(advanceTimer.current);
    };
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, []);

  useEffect(() => {
    if ((FORM_STEPS as string[]).includes(step)) {
      usTestStepViewed({ ...cell, step: step as UsTestStep });
    }
    window.scrollTo({ top: 0 });
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [step]);

  const days = weekdayLabels(locale);
  const stepIndex = FORM_STEPS.indexOf(step as UsTestStep);
  const displayZip = zip || cityConfig.defaultZip;
  const inviteUrl =
    typeof window === 'undefined' || !signupId
      ? ''
      : `${window.location.origin}/us/${city}?utm_source=invite&utm_medium=share&utm_campaign=${US_TEST_INVITE_CAMPAIGN}&utm_content=${signupId.slice(0, 8)}`;

  function go(next: UsTestStep) {
    window.history.pushState({ ...window.history.state, usStep: next }, '');
    setStep(next);
  }

  function goBack() {
    setError(null);
    if (stepIndex > 0) window.history.back();
  }

  function advanceLater(fn: () => void) {
    if (advanceTimer.current) window.clearTimeout(advanceTimer.current);
    advanceTimer.current = window.setTimeout(fn, AUTO_ADVANCE_MS);
  }

  function pickFormat(f: UsTestFormat) {
    setFormat(f);
    usTestStepCompleted({ ...cell, step: 'format', format: f });
    advanceLater(() => go('level'));
  }

  function pickLevel(lv: UsTestLevel) {
    setLevel(lv);
    setError(null);
    usTestStepCompleted({ ...cell, step: 'level', level: lv });
    advanceLater(() => go('where'));
  }

  function toggleCell(key: string) {
    setAvail(prev => (prev.includes(key) ? prev.filter(k => k !== key) : [...prev, key]));
    setError(null);
  }

  function next() {
    setError(null);
    if (step === 'where' && !/^\d{5}$/.test(zip)) return setError(t('where.error'));
    if (step === 'when' && avail.length === 0) return setError(t('when.error'));

    usTestStepCompleted({
      ...cell,
      step: step as UsTestStep,
      ...(step === 'when' ? { slots: avail.length } : {}),
    });
    go(FORM_STEPS[stepIndex + 1]);
  }

  async function submit() {
    setError(null);
    if (!firstName.trim()) return setError(t('account.errorName'));
    if (!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email.trim()))
      return setError(t('account.errorEmail', { city: cityConfig.name }));
    if (!format) return setStep('format');
    if (!level) return setStep('level');

    setSubmitting(true);
    try {
      const availability = avail.map(key => ({
        day: Number(key[0]),
        slot: key.slice(1) as UsTestSlot,
      }));
      const res = await fetch('/api/us-test/signup', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({
          city,
          locale,
          format,
          level,
          postalCode: zip,
          availability,
          firstName: firstName.trim(),
          email: email.trim(),
          utm: attribution.utm,
          referrerHost: attribution.referrerHost,
          fbclid: attribution.fbclid,
          website,
        }),
      });
      if (!res.ok) throw new Error(`HTTP ${res.status}`);
      const data = (await res.json()) as { id: string; position: number };
      submittedRef.current = true;
      setSignupId(data.id);
      setPosition(data.position);
      usTestStepCompleted({ ...cell, step: 'account' });
      trackMetaLead(data.id, city);
      usTestSignupCompleted({
        ...cell,
        format,
        level,
        slots: availability.length,
        position: data.position,
      });
      setStep('finding');
      const reduced = window.matchMedia('(prefers-reduced-motion: reduce)').matches;
      window.setTimeout(
        () => {
          setStep('reveal');
          usTestRevealViewed({ ...cell, position: data.position });
        },
        reduced ? 0 : FINDING_MS
      );
    } catch {
      setError(t('account.errorSubmit'));
    } finally {
      setSubmitting(false);
    }
  }

  function patch(body: Record<string, unknown>) {
    if (!signupId) return;
    void fetch(`/api/us-test/signup/${signupId}`, {
      method: 'PATCH',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify(body),
    }).catch(() => undefined);
  }

  function answerNotify(value: boolean) {
    setNotify(value);
    setError(null);
    patch({ notify: value });
    usTestNotifyAnswered({ ...cell, answer: value ? 'yes' : 'no' });
  }

  const canShare = typeof navigator !== 'undefined' && typeof navigator.share === 'function';

  async function shareInvite() {
    if (canShare) {
      try {
        await navigator.share({
          text: t('reveal.shareText', { city: cityConfig.name }),
          url: inviteUrl,
        });
      } catch {
        return; // dismissed the share sheet
      }
    } else {
      try {
        await navigator.clipboard.writeText(inviteUrl);
      } catch {
        inviteRef.current?.select();
      }
    }
    setCopied(true);
    patch({ inviteCopied: true });
    usTestInviteCopied(cell);
  }

  function finish() {
    if (notify === null) return setError(t('reveal.errorNotify'));
    const text = answer.trim();
    if (text) {
      patch({ answer: text });
      usTestQuestionAnswered({ ...cell, length: text.length });
    }
    setStep('done');
  }

  const courtsSentence = cityConfig.courts.map(c => c.name).join(', ');

  const stepHeader =
    stepIndex >= 0 ? (
      <Stepper
        totalSteps={FORM_STEPS.length}
        currentIndex={stepIndex}
        currentLabel={t(`steps.${step as UsTestStep}`)}
        counterLabel={t('stepOf', { current: stepIndex + 1, total: FORM_STEPS.length })}
      />
    ) : null;

  const footer = (
    opts: { submitLabel?: string; nearField?: boolean; hidePrimary?: boolean } = {}
  ) => (
    <div className={cn('space-y-2', opts.nearField ? 'pt-1' : 'mt-auto pt-4')}>
      {error ? (
        <p role="alert" className="text-sm text-destructive">
          {error}
        </p>
      ) : null}
      {opts.hidePrimary ? null : (
        <Button
          type="submit"
          size="lg"
          className="h-12 w-full rounded-xl text-base font-semibold"
          disabled={submitting}
        >
          {opts.submitLabel ?? t('continue')}
        </Button>
      )}
      {stepIndex > 0 ? (
        <Button type="button" variant="ghost" className="w-full" onClick={goBack}>
          {t('back')}
        </Button>
      ) : null}
    </div>
  );

  return (
    <form
      noValidate
      onSubmit={e => {
        e.preventDefault();
        if (step === 'account') void submit();
        else if (step === 'reveal') finish();
        else if ((FORM_STEPS as string[]).includes(step)) next();
      }}
      className="flex min-h-[70svh] flex-col gap-5 px-6 py-4"
    >
      {stepHeader}
      <div
        key={step}
        className="flex flex-1 flex-col gap-5 duration-200 ease-out animate-in fade-in slide-in-from-right-3 motion-reduce:animate-none"
      >
        {step === 'format' ? (
          <>
            <div>
              <h1 className="text-2xl">{t('format.title')}</h1>
              <p className="mt-1 text-sm text-muted-foreground">{t('format.lead')}</p>
            </div>
            <div className="grid grid-cols-3 gap-2">
              {US_TEST_FORMATS.map(f => (
                <OptionButton key={f} selected={format === f} onClick={() => pickFormat(f)}>
                  {t(`format.${f}`)}
                </OptionButton>
              ))}
            </div>
          </>
        ) : null}

        {step === 'level' ? (
          <>
            <div>
              <h1 className="text-2xl">{t('level.title')}</h1>
              <p className="mt-1 text-sm text-muted-foreground">{t('level.lead')}</p>
            </div>
            <div className="space-y-1.5">
              {US_TEST_LEVELS.map(lv => (
                <button
                  key={lv}
                  type="button"
                  aria-pressed={level === lv}
                  aria-label={lv}
                  onClick={() => pickLevel(lv)}
                  className={cn(
                    'flex w-full items-center gap-3 rounded-xl border px-3 py-2.5 text-left transition-colors active:scale-[0.99]',
                    level === lv
                      ? 'border-primary bg-primary/10'
                      : 'border-border hover:border-primary/40 hover:bg-primary/5'
                  )}
                >
                  <span className="font-stat min-w-10 text-2xl text-primary">{lv}</span>
                  <span className="text-xs leading-snug text-muted-foreground">
                    {tLevels(lv.replace('.', '_'))}
                  </span>
                </button>
              ))}
            </div>
            {footer({ hidePrimary: true })}
          </>
        ) : null}

        {step === 'where' ? (
          <>
            <div>
              <h1 className="text-2xl">{t('where.title')}</h1>
              <p className="mt-1 text-sm text-muted-foreground">{t('where.lead')}</p>
            </div>
            <div className="space-y-2">
              <Label htmlFor="us-test-zip">{t('where.zipLabel')}</Label>
              <Input
                id="us-test-zip"
                name="postal-code"
                inputMode="numeric"
                pattern="[0-9]*"
                autoComplete="postal-code"
                enterKeyHint="next"
                autoFocus
                maxLength={5}
                placeholder={t('where.zipPlaceholder', { zip: cityConfig.defaultZip })}
                className="h-12 rounded-xl text-lg tracking-wider"
                value={zip}
                onChange={e => {
                  setZip(e.target.value.replace(/\D/g, ''));
                  setError(null);
                }}
              />
            </div>
            <p className="rounded-xl bg-muted/50 px-3 py-2.5 text-xs text-muted-foreground">
              {t('where.near', { zip: cityConfig.defaultZip, courts: courtsSentence })}
            </p>
            {footer({ nearField: true })}
          </>
        ) : null}

        {step === 'when' ? (
          <>
            <div>
              <h1 className="text-2xl">{t('when.title')}</h1>
              <p className="mt-1 text-sm text-muted-foreground">{t('when.lead')}</p>
            </div>
            <div className="grid grid-cols-[44px_repeat(7,1fr)] gap-1 text-center text-[11px]">
              <span />
              {days.map(d => (
                <span key={d} className="py-0.5 font-medium text-muted-foreground">
                  {d}
                </span>
              ))}
              {US_TEST_SLOTS.map(slot => {
                const slotLabel = t(
                  `when.${slot === 'am' ? 'morning' : slot === 'pm' ? 'day' : 'evening'}`
                );
                return (
                  <div key={slot} className="contents">
                    <span className="self-center text-left text-muted-foreground">{slotLabel}</span>
                    {days.map((d, i) => {
                      const key = cellKey(i, slot);
                      const on = avail.includes(key);
                      return (
                        <button
                          key={key}
                          type="button"
                          aria-pressed={on}
                          aria-label={`${d} ${slotLabel}`}
                          onClick={() => toggleCell(key)}
                          className={cn(
                            'h-11 rounded-lg border transition-colors active:scale-95',
                            on
                              ? 'border-primary bg-primary'
                              : 'border-border bg-background hover:bg-primary/5'
                          )}
                        />
                      );
                    })}
                  </div>
                );
              })}
            </div>
            <p className="text-xs text-muted-foreground">
              {avail.length === 1
                ? t('when.countOne')
                : t('when.countOther', { count: avail.length })}
            </p>
            {footer()}
          </>
        ) : null}

        {step === 'account' ? (
          <>
            <div>
              <h1 className="text-2xl">{t('account.title')}</h1>
              <p className="mt-1 text-sm text-muted-foreground">
                {t('account.lead', { city: cityConfig.name })}
              </p>
            </div>
            <Alert role="note" className="rounded-xl border-primary/30 bg-primary/5 px-3.5 py-3">
              <AlertDescription className="font-medium">
                {t('account.earlyAccess', { city: cityConfig.name })}
              </AlertDescription>
            </Alert>
            <div className="space-y-2">
              <Label htmlFor="us-test-name">{t('account.nameLabel')}</Label>
              <Input
                id="us-test-name"
                name="given-name"
                autoComplete="given-name"
                autoCapitalize="words"
                enterKeyHint="next"
                autoFocus
                className="h-12 rounded-xl"
                placeholder={t('account.namePlaceholder')}
                value={firstName}
                onChange={e => {
                  setFirstName(e.target.value);
                  setError(null);
                }}
              />
            </div>
            <div className="space-y-2">
              <Label htmlFor="us-test-email">{t('account.emailLabel')}</Label>
              <Input
                id="us-test-email"
                name="email"
                type="email"
                inputMode="email"
                autoComplete="email"
                autoCapitalize="none"
                autoCorrect="off"
                spellCheck={false}
                enterKeyHint="go"
                className="h-12 rounded-xl"
                placeholder={t('account.emailPlaceholder')}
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
            <p className="text-[11.5px] leading-relaxed text-muted-foreground">
              {t('account.consentPrefix')}
              <Link href="/terms" target="_blank" className="underline underline-offset-2">
                {t('account.consentTerms')}
              </Link>
              {t('account.consentAnd')}
              <Link href="/privacy" target="_blank" className="underline underline-offset-2">
                {t('account.consentPrivacy')}
              </Link>
              {t('account.consentSuffix')}
            </p>
            <Link
              href={`/us/${cityConfig.slug}/notice`}
              target="_blank"
              className="-mt-2 self-start text-[11.5px] text-muted-foreground underline underline-offset-2"
            >
              {t('account.noticeLink')}
            </Link>
            {footer({ submitLabel: t('account.submit'), nearField: true })}
          </>
        ) : null}

        {step === 'finding' ? (
          <div className="flex flex-1 flex-col items-center justify-center gap-4 py-16 text-center">
            <div
              aria-hidden
              className="size-14 animate-spin rounded-full border-4 border-primary/20 border-t-primary motion-reduce:animate-none"
            />
            <h2 className="text-xl">
              {t('finding.title', { level: level ?? '4.0', zip: displayZip })}
            </h2>
            <p className="text-sm text-muted-foreground">
              {t('finding.body', { hood: cityConfig.hood })}
            </p>
          </div>
        ) : null}

        {step === 'reveal' ? (
          <>
            <div>
              <h1 className="text-2xl">{t('reveal.title', { city: cityConfig.name })}</h1>
              <p className="mt-2 text-sm text-muted-foreground">
                {firstName
                  ? t('reveal.leadNamed', { name: firstName, city: cityConfig.name })
                  : t('reveal.lead', { city: cityConfig.name })}
              </p>
            </div>
            <div className="flex items-baseline gap-2 rounded-xl border bg-muted/40 px-4 py-3">
              <span className="font-stat text-3xl leading-none text-primary">#{position}</span>
              <span className="text-sm text-muted-foreground">
                {t('reveal.position', { city: cityConfig.name, level: level ?? '4.0' })}
              </span>
            </div>

            <div className="space-y-2">
              <h2 className="text-base">{t('reveal.courtsTitle', { hood: cityConfig.hood })}</h2>
              <ul className="space-y-2">
                {cityConfig.courts.map(court => (
                  <li key={court.name} className="rounded-xl border px-3.5 py-2.5">
                    <p className="text-sm font-semibold">{court.name}</p>
                  </li>
                ))}
              </ul>
            </div>

            <div className="space-y-2">
              <h2 className="text-base">{t('reveal.notifyTitle', { city: cityConfig.name })}</h2>
              <Button
                type="button"
                size="lg"
                aria-pressed={notify === true}
                className="h-12 w-full rounded-xl text-base font-semibold"
                onClick={() => answerNotify(true)}
              >
                {notify === true ? t('reveal.notifyYesDone') : t('reveal.notifyYes')}
              </Button>
              <Button
                type="button"
                variant="outline"
                size="lg"
                aria-pressed={notify === false}
                className="h-12 w-full rounded-xl text-base"
                onClick={() => answerNotify(false)}
              >
                {notify === false ? t('reveal.notifyNoDone') : t('reveal.notifyNo')}
              </Button>
            </div>

            <div className="space-y-2">
              <h2 className="text-base">{t('reveal.inviteTitle')}</h2>
              <p className="text-xs text-muted-foreground">
                {t('reveal.inviteBody', { city: cityConfig.name })}
              </p>
              <div className="flex gap-2">
                <Input
                  ref={inviteRef}
                  id="us-test-invite"
                  readOnly
                  value={inviteUrl}
                  className="text-xs text-muted-foreground"
                  aria-label={t('reveal.inviteTitle')}
                />
                <Button
                  type="button"
                  variant="outline"
                  onClick={() => void shareInvite()}
                  className="h-10 shrink-0"
                >
                  {copied ? t('reveal.copied') : canShare ? t('reveal.share') : t('reveal.copy')}
                </Button>
              </div>
            </div>

            <div className="space-y-2">
              <h2 className="text-base">{t('reveal.questionTitle')}</h2>
              <Label htmlFor="us-test-answer" className="font-normal text-muted-foreground">
                {t('reveal.questionLabel')}
              </Label>
              <Textarea
                id="us-test-answer"
                rows={3}
                placeholder={t('reveal.questionPlaceholder')}
                value={answer}
                onChange={e => setAnswer(e.target.value)}
              />
            </div>

            <div className="space-y-2 pt-2">
              {error ? (
                <p role="alert" className="text-sm text-destructive">
                  {error}
                </p>
              ) : null}
              <Button
                type="submit"
                size="lg"
                className="h-12 w-full rounded-xl text-base font-semibold"
              >
                {t('reveal.done')}
              </Button>
            </div>
          </>
        ) : null}

        {step === 'done' ? (
          <div className="flex flex-1 flex-col items-center justify-center gap-3 py-16 text-center">
            <h1 className="text-2xl">{t(notify ? 'done.title' : 'done.titleNoNotify')}</h1>
            <p className="text-sm text-muted-foreground">
              {t(notify ? 'done.body' : 'done.bodyNoNotify', { city: cityConfig.name })}
            </p>
          </div>
        ) : null}
      </div>
    </form>
  );
}
