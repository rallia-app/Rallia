import type { Metadata } from 'next';
import type { Locale } from '@rallia/shared-translations';
import { getTranslations, setRequestLocale } from 'next-intl/server';

import { TennisSurvey, type SurveyAttribution } from './tennis-survey';

type SearchParams = Record<string, string | string[] | undefined>;

type Props = {
  params: Promise<{ locale: Locale }>;
  searchParams: Promise<SearchParams>;
};

const UTM_KEYS = ['source', 'medium', 'campaign', 'term', 'content'] as const;

function first(value: string | string[] | undefined): string | undefined {
  const v = Array.isArray(value) ? value[0] : value;
  const trimmed = v?.trim().slice(0, 200);
  return trimmed || undefined;
}

export async function generateMetadata({ params }: Props): Promise<Metadata> {
  const { locale } = await params;
  const t = await getTranslations({ locale, namespace: 'tennisSurvey.seo' });
  return {
    title: t('title'),
    description: t('description'),
    openGraph: { title: t('title'), description: t('description') },
    robots: { index: false, follow: false },
  };
}

export default async function TennisSurveyPage({ params, searchParams }: Props) {
  const { locale } = await params;
  setRequestLocale(locale);
  const query = await searchParams;

  const utm: NonNullable<SurveyAttribution['utm']> = {};
  for (const key of UTM_KEYS) {
    const value = first(query[`utm_${key}`]);
    if (value) utm[key] = value;
  }
  const source = first(query.source) ?? utm.source;

  return (
    <div className="mx-auto w-full max-w-md">
      <TennisSurvey
        locale={locale}
        attribution={{
          ...(source ? { source } : {}),
          ...(Object.keys(utm).length > 0 ? { utm } : {}),
        }}
      />
    </div>
  );
}
