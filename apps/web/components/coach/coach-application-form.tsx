'use client';

import { Loader2 } from 'lucide-react';
import { useTranslations } from 'next-intl';
import { useState } from 'react';

import { Alert, AlertDescription } from '@/components/ui/alert';
import { Button } from '@/components/ui/button';
import { Input } from '@/components/ui/input';
import { Label } from '@/components/ui/label';
import { Textarea } from '@/components/ui/textarea';
import { ToggleGroup, ToggleGroupItem } from '@/components/ui/toggle-group';
import { useRouter } from '@/i18n/navigation';

const LANGUAGES = ['en', 'fr', 'es'] as const;

export const COACH_LIMITS = {
  headline: { min: 3, max: 80 },
  bio: { min: 20, max: 2000 },
  city: { min: 2, max: 80 },
  certifications: { max: 500 },
  website: { max: 300 },
} as const;

type FormValues = {
  firstName: string;
  lastName: string;
  headline: string;
  bio: string;
  sportIds: string[];
  city: string;
  languages: string[];
  yearsExperience: number | null;
  certifications: string;
  websiteUrl: string;
};

type FieldError = Partial<Record<keyof FormValues, string>>;

export function CoachApplicationForm({
  sports,
  initial,
  isEdit,
}: {
  sports: { id: string; label: string }[];
  initial: FormValues;
  isEdit: boolean;
}) {
  const t = useTranslations('coachPortal.apply');
  const router = useRouter();
  const [values, setValues] = useState<FormValues>(initial);
  const [errors, setErrors] = useState<FieldError>({});
  const [apiError, setApiError] = useState<string | null>(null);
  const [submitting, setSubmitting] = useState(false);

  const set = <K extends keyof FormValues>(key: K, value: FormValues[K]) =>
    setValues(v => ({ ...v, [key]: value }));

  const validate = (): FieldError => {
    const e: FieldError = {};
    const len = (s: string) => s.trim().length;
    if (!len(values.firstName)) e.firstName = t('errors.required');
    if (!len(values.lastName)) e.lastName = t('errors.required');
    if (len(values.headline) < COACH_LIMITS.headline.min) e.headline = t('errors.headline');
    if (len(values.bio) < COACH_LIMITS.bio.min) e.bio = t('errors.bio');
    if (values.sportIds.length === 0) e.sportIds = t('errors.sports');
    if (len(values.city) < COACH_LIMITS.city.min) e.city = t('errors.required');
    if (
      values.yearsExperience !== null &&
      (values.yearsExperience < 0 || values.yearsExperience > 80)
    ) {
      e.yearsExperience = t('errors.years');
    }
    return e;
  };

  const handleSubmit = async (event: React.FormEvent) => {
    event.preventDefault();
    setApiError(null);
    const e = validate();
    setErrors(e);
    if (Object.keys(e).length > 0) return;

    setSubmitting(true);
    const res = await fetch('/api/coach/application', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({
        ...values,
        certifications: values.certifications.trim() || null,
        websiteUrl: values.websiteUrl.trim() || null,
      }),
    }).catch(() => null);
    if (!res?.ok) {
      const body = res ? await res.json().catch(() => ({})) : {};
      const code = typeof body.error === 'string' ? body.error : 'UNKNOWN';
      setApiError(t.has(`errors.api.${code}`) ? t(`errors.api.${code}`) : t('errors.api.UNKNOWN'));
      setSubmitting(false);
      return;
    }
    router.push('/coach');
    router.refresh();
  };

  return (
    <form onSubmit={handleSubmit} className="flex flex-col gap-5" noValidate>
      <div className="grid gap-4 sm:grid-cols-2">
        <Field id="firstName" label={t('fields.firstName')} error={errors.firstName}>
          <Input
            id="firstName"
            autoComplete="given-name"
            value={values.firstName}
            onChange={e => set('firstName', e.target.value)}
          />
        </Field>
        <Field id="lastName" label={t('fields.lastName')} error={errors.lastName}>
          <Input
            id="lastName"
            autoComplete="family-name"
            value={values.lastName}
            onChange={e => set('lastName', e.target.value)}
          />
        </Field>
      </div>

      <Field id="headline" label={t('fields.headline')} error={errors.headline}>
        <Input
          id="headline"
          maxLength={COACH_LIMITS.headline.max}
          placeholder={t('fields.headlinePlaceholder')}
          value={values.headline}
          onChange={e => set('headline', e.target.value)}
        />
      </Field>

      <Field id="bio" label={t('fields.bio')} hint={t('fields.bioHint')} error={errors.bio}>
        <Textarea
          id="bio"
          rows={6}
          maxLength={COACH_LIMITS.bio.max}
          placeholder={t('fields.bioPlaceholder')}
          value={values.bio}
          onChange={e => set('bio', e.target.value)}
        />
      </Field>

      <Field id="sports" label={t('fields.sports')} error={errors.sportIds}>
        <ToggleGroup
          type="multiple"
          variant="outline"
          className="flex-wrap justify-start"
          value={values.sportIds}
          onValueChange={v => set('sportIds', v)}
        >
          {sports.map(s => (
            <ToggleGroupItem key={s.id} value={s.id}>
              {s.label}
            </ToggleGroupItem>
          ))}
        </ToggleGroup>
      </Field>

      <div className="grid gap-4 sm:grid-cols-2">
        <Field id="city" label={t('fields.city')} error={errors.city}>
          <Input
            id="city"
            autoComplete="address-level2"
            maxLength={COACH_LIMITS.city.max}
            value={values.city}
            onChange={e => set('city', e.target.value)}
          />
        </Field>
        <Field id="years" label={t('fields.years')} error={errors.yearsExperience}>
          <Input
            id="years"
            type="number"
            inputMode="numeric"
            min={0}
            max={80}
            value={values.yearsExperience ?? ''}
            onChange={e =>
              set('yearsExperience', e.target.value === '' ? null : Number(e.target.value))
            }
          />
        </Field>
      </div>

      <Field id="languages" label={t('fields.languages')}>
        <ToggleGroup
          type="multiple"
          variant="outline"
          className="flex-wrap justify-start"
          value={values.languages}
          onValueChange={v => set('languages', v)}
        >
          {LANGUAGES.map(l => (
            <ToggleGroupItem key={l} value={l}>
              {t(`languages.${l}`)}
            </ToggleGroupItem>
          ))}
        </ToggleGroup>
      </Field>

      <Field id="certifications" label={t('fields.certifications')}>
        <Input
          id="certifications"
          maxLength={COACH_LIMITS.certifications.max}
          placeholder={t('fields.certificationsPlaceholder')}
          value={values.certifications}
          onChange={e => set('certifications', e.target.value)}
        />
      </Field>

      <Field id="website" label={t('fields.website')}>
        <Input
          id="website"
          type="url"
          maxLength={COACH_LIMITS.website.max}
          placeholder={t('fields.websitePlaceholder')}
          value={values.websiteUrl}
          onChange={e => set('websiteUrl', e.target.value)}
        />
      </Field>

      {apiError && (
        <Alert variant="destructive">
          <AlertDescription>{apiError}</AlertDescription>
        </Alert>
      )}

      <Button type="submit" size="lg" disabled={submitting} className="self-start">
        {submitting && <Loader2 className="size-4 animate-spin" />}
        {isEdit ? t('save') : t('submit')}
      </Button>
    </form>
  );
}

function Field({
  id,
  label,
  hint,
  error,
  children,
}: {
  id: string;
  label: string;
  hint?: string;
  error?: string;
  children: React.ReactNode;
}) {
  return (
    <div className="flex flex-col gap-2">
      <Label htmlFor={id}>{label}</Label>
      {children}
      {hint && !error && <p className="m-0 text-xs text-muted-foreground">{hint}</p>}
      {error && <p className="m-0 text-xs text-destructive">{error}</p>}
    </div>
  );
}
