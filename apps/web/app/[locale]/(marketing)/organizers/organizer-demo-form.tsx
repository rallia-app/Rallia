'use client';

import { useState } from 'react';
import { useTranslations } from 'next-intl';
import { CircleCheck } from 'lucide-react';

import { Button } from '@/components/ui/button';
import { Checkbox } from '@/components/ui/checkbox';
import { Input } from '@/components/ui/input';
import { Label } from '@/components/ui/label';
import { Textarea } from '@/components/ui/textarea';
import { OptionButton } from '@/components/web-onboarding/wizard-primitives';
import {
  FORMATS,
  ORGANIZER_TYPES,
  PAID_EVENTS,
  PLAYER_COUNTS,
  SPORTS,
  type DemoAttribution,
  type Format,
  type OrganizerType,
  type PaidEvents,
  type PlayerCount,
  type Sport,
} from '@/lib/organizer-demo/options';

const EMAIL_RE = /^[^\s@]+@[^\s@]+\.[^\s@]+$/;

type ErrorKey =
  | 'fullName'
  | 'email'
  | 'city'
  | 'organizerType'
  | 'formats'
  | 'sports'
  | 'consent'
  | 'submit';

function toggle<T>(list: T[], value: T): T[] {
  return list.includes(value) ? list.filter(v => v !== value) : [...list, value];
}

function FieldError({ message }: { message?: string }) {
  if (!message) return null;
  return <p className="text-sm text-destructive">{message}</p>;
}

export function OrganizerDemoForm({
  locale,
  attribution,
}: {
  locale: string;
  attribution: DemoAttribution;
}) {
  const t = useTranslations('organizers.demo');

  const [fullName, setFullName] = useState('');
  const [email, setEmail] = useState('');
  const [phone, setPhone] = useState('');
  const [organization, setOrganization] = useState('');
  const [city, setCity] = useState('');
  const [organizerType, setOrganizerType] = useState<OrganizerType | null>(null);
  const [formats, setFormats] = useState<Format[]>([]);
  const [sports, setSports] = useState<Sport[]>([]);
  const [playerCount, setPlayerCount] = useState<PlayerCount | null>(null);
  const [paidEvents, setPaidEvents] = useState<PaidEvents | null>(null);
  const [currentTools, setCurrentTools] = useState('');
  const [message, setMessage] = useState('');
  const [consent, setConsent] = useState(false);
  const [website, setWebsite] = useState('');

  const [errors, setErrors] = useState<Partial<Record<ErrorKey, string>>>({});
  const [submitting, setSubmitting] = useState(false);
  const [done, setDone] = useState(false);

  function validate(): boolean {
    const next: Partial<Record<ErrorKey, string>> = {};
    if (!fullName.trim()) next.fullName = t('errors.fullName');
    if (!EMAIL_RE.test(email.trim())) next.email = t('errors.email');
    if (!city.trim()) next.city = t('errors.city');
    if (!organizerType) next.organizerType = t('errors.organizerType');
    if (formats.length === 0) next.formats = t('errors.formats');
    if (sports.length === 0) next.sports = t('errors.sports');
    if (!consent) next.consent = t('errors.consent');
    setErrors(next);
    return Object.keys(next).length === 0;
  }

  async function onSubmit(event: React.FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (submitting || !validate()) return;
    setSubmitting(true);
    let ok = false;
    try {
      const res = await fetch('/api/organizer-demo-request', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({
          locale,
          fullName: fullName.trim(),
          email: email.trim(),
          phone: phone.trim(),
          organization: organization.trim(),
          city: city.trim(),
          organizerType,
          formats,
          sports,
          ...(playerCount ? { playerCount } : {}),
          ...(paidEvents ? { paidEvents } : {}),
          currentTools: currentTools.trim(),
          message: message.trim(),
          contactConsent: consent,
          ...(attribution.source ? { source: attribution.source } : {}),
          ...(attribution.utm ? { utm: attribution.utm } : {}),
          ...(document.referrer ? { referrerHost: hostOf(document.referrer) } : {}),
          website,
        }),
      });
      ok = res.ok;
    } catch {
      ok = false;
    }
    setSubmitting(false);
    if (ok) setDone(true);
    else setErrors({ submit: t('errors.submit') });
  }

  if (done) {
    return (
      <div
        role="status"
        className="flex max-w-2xl flex-col items-start gap-3 rounded-xl border border-primary/40 bg-primary/5 p-8"
      >
        <CircleCheck className="size-8 text-primary" aria-hidden />
        <h3 className="text-2xl font-semibold">{t('done.heading')}</h3>
        <p className="text-muted-foreground leading-relaxed">{t('done.body')}</p>
      </div>
    );
  }

  return (
    <form
      noValidate
      onSubmit={e => void onSubmit(e)}
      className="flex w-full max-w-3xl flex-col gap-8 rounded-xl border border-border bg-card p-6 md:p-8"
    >
      <div className="grid gap-5 md:grid-cols-2">
        <div className="flex flex-col gap-2">
          <Label htmlFor="demo-name">{t('fields.fullName')}</Label>
          <Input
            id="demo-name"
            autoComplete="name"
            value={fullName}
            onChange={e => setFullName(e.target.value)}
            aria-invalid={Boolean(errors.fullName)}
            maxLength={120}
          />
          <FieldError message={errors.fullName} />
        </div>
        <div className="flex flex-col gap-2">
          <Label htmlFor="demo-email">{t('fields.email')}</Label>
          <Input
            id="demo-email"
            type="email"
            inputMode="email"
            autoComplete="email"
            value={email}
            onChange={e => setEmail(e.target.value)}
            aria-invalid={Boolean(errors.email)}
            maxLength={254}
          />
          <FieldError message={errors.email} />
        </div>
        <div className="flex flex-col gap-2">
          <Label htmlFor="demo-phone">{t('fields.phone')}</Label>
          <Input
            id="demo-phone"
            type="tel"
            autoComplete="tel"
            value={phone}
            onChange={e => setPhone(e.target.value)}
            maxLength={40}
          />
        </div>
        <div className="flex flex-col gap-2">
          <Label htmlFor="demo-city">{t('fields.city')}</Label>
          <Input
            id="demo-city"
            autoComplete="address-level2"
            value={city}
            onChange={e => setCity(e.target.value)}
            aria-invalid={Boolean(errors.city)}
            maxLength={120}
          />
          <FieldError message={errors.city} />
        </div>
        <div className="flex flex-col gap-2 md:col-span-2">
          <Label htmlFor="demo-org">{t('fields.organization')}</Label>
          <Input
            id="demo-org"
            autoComplete="organization"
            value={organization}
            onChange={e => setOrganization(e.target.value)}
            maxLength={160}
          />
        </div>
      </div>

      <fieldset className="flex flex-col gap-3">
        <legend className="mb-3 text-sm font-medium">{t('fields.organizerType')}</legend>
        <div className="grid grid-cols-2 gap-2 sm:grid-cols-3">
          {ORGANIZER_TYPES.map(value => (
            <OptionButton
              key={value}
              selected={organizerType === value}
              onClick={() => setOrganizerType(value)}
            >
              {t(`options.organizerType.${value}`)}
            </OptionButton>
          ))}
        </div>
        <FieldError message={errors.organizerType} />
      </fieldset>

      <div className="grid gap-8 md:grid-cols-2">
        <fieldset className="flex flex-col gap-3">
          <legend className="mb-3 text-sm font-medium">{t('fields.formats')}</legend>
          <div className="grid grid-cols-2 gap-2">
            {FORMATS.map(value => (
              <OptionButton
                key={value}
                selected={formats.includes(value)}
                onClick={() => setFormats(prev => toggle(prev, value))}
              >
                {t(`options.formats.${value}`)}
              </OptionButton>
            ))}
          </div>
          <FieldError message={errors.formats} />
        </fieldset>
        <fieldset className="flex flex-col gap-3">
          <legend className="mb-3 text-sm font-medium">{t('fields.sports')}</legend>
          <div className="grid grid-cols-3 gap-2">
            {SPORTS.map(value => (
              <OptionButton
                key={value}
                selected={sports.includes(value)}
                onClick={() => setSports(prev => toggle(prev, value))}
              >
                {t(`options.sports.${value}`)}
              </OptionButton>
            ))}
          </div>
          <FieldError message={errors.sports} />
        </fieldset>
      </div>

      <fieldset className="flex flex-col gap-3">
        <legend className="mb-3 text-sm font-medium">{t('fields.playerCount')}</legend>
        <div className="grid grid-cols-2 gap-2 sm:grid-cols-4">
          {PLAYER_COUNTS.map(value => (
            <OptionButton
              key={value}
              selected={playerCount === value}
              onClick={() => setPlayerCount(value)}
            >
              {t(`options.playerCount.${value}`)}
            </OptionButton>
          ))}
        </div>
      </fieldset>

      <fieldset className="flex flex-col gap-3">
        <legend className="mb-3 text-sm font-medium">{t('fields.paidEvents')}</legend>
        <div className="grid grid-cols-2 gap-2 sm:grid-cols-4">
          {PAID_EVENTS.map(value => (
            <OptionButton
              key={value}
              selected={paidEvents === value}
              onClick={() => setPaidEvents(value)}
            >
              {t(`options.paidEvents.${value}`)}
            </OptionButton>
          ))}
        </div>
      </fieldset>

      <div className="flex flex-col gap-2">
        <Label htmlFor="demo-tools">{t('fields.currentTools')}</Label>
        <Input
          id="demo-tools"
          placeholder={t('fields.currentToolsPlaceholder')}
          value={currentTools}
          onChange={e => setCurrentTools(e.target.value)}
          maxLength={500}
        />
      </div>

      <div className="flex flex-col gap-2">
        <Label htmlFor="demo-message">{t('fields.message')}</Label>
        <Textarea
          id="demo-message"
          rows={4}
          value={message}
          onChange={e => setMessage(e.target.value)}
          maxLength={4000}
        />
      </div>

      {/* Honeypot: hidden from people, filled by bots. */}
      <div aria-hidden className="absolute -left-[9999px] h-0 w-0 overflow-hidden">
        <label htmlFor="demo-website">Website</label>
        <input
          id="demo-website"
          tabIndex={-1}
          autoComplete="off"
          value={website}
          onChange={e => setWebsite(e.target.value)}
        />
      </div>

      <div className="flex flex-col gap-2">
        <div className="flex items-start gap-3">
          <Checkbox
            id="demo-consent"
            checked={consent}
            onCheckedChange={v => setConsent(v === true)}
            aria-invalid={Boolean(errors.consent)}
            className="mt-0.5"
          />
          <Label htmlFor="demo-consent" className="font-normal leading-snug">
            {t('fields.consent')}
          </Label>
        </div>
        <FieldError message={errors.consent} />
      </div>

      <div className="flex flex-col gap-3">
        <Button
          type="submit"
          size="lg"
          disabled={submitting}
          className="w-full sm:w-auto sm:self-start"
        >
          {submitting ? t('submitting') : t('submit')}
        </Button>
        <FieldError message={errors.submit} />
      </div>
    </form>
  );
}

function hostOf(url: string): string | undefined {
  try {
    return new URL(url).host.slice(0, 200) || undefined;
  } catch {
    return undefined;
  }
}
