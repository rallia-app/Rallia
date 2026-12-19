import type { Metadata } from 'next';
import type { Locale } from '@rallia/shared-translations';
import { getTranslations, setRequestLocale } from 'next-intl/server';
import { notFound } from 'next/navigation';

import { UsFunnelWizard, type UsFunnelAttribution } from './us-funnel-wizard';

import { getLandingContext } from '@/lib/landing-attribution';
import { US_TEST_CITY_CONFIG, isUsTestCity } from '@/lib/us-test/cities';
import { validFbclid } from '@/lib/us-test/click-key';

type SearchParams = Record<string, string | string[] | undefined>;

type Props = {
  params: Promise<{ locale: Locale; city: string }>;
  searchParams: Promise<SearchParams>;
};

export async function generateMetadata({ params }: Props): Promise<Metadata> {
  const { locale } = await params;
  const t = await getTranslations({ locale, namespace: 'seo.usTest' });
  return { title: t('title'), robots: { index: false, follow: false } };
}

export default async function UsTestJoinPage({ params, searchParams }: Props) {
  const { locale, city } = await params;
  if (!isUsTestCity(city)) notFound();
  setRequestLocale(locale);

  const query = await searchParams;
  const { utm } = await getLandingContext(query);
  const fbclid = validFbclid(Array.isArray(query.fbclid) ? query.fbclid[0] : query.fbclid);

  const attribution: UsFunnelAttribution = {
    ...(utm
      ? {
          utm: {
            ...(utm.utm_source ? { source: utm.utm_source } : {}),
            ...(utm.utm_medium ? { medium: utm.utm_medium } : {}),
            ...(utm.utm_campaign ? { campaign: utm.utm_campaign } : {}),
            ...(utm.utm_term ? { term: utm.utm_term } : {}),
            ...(utm.utm_content ? { content: utm.utm_content } : {}),
          },
          ...(utm.referrer_host ? { referrerHost: utm.referrer_host } : {}),
        }
      : {}),
    ...(fbclid ? { fbclid } : {}),
  };

  return (
    <div className="mx-auto w-full max-w-md">
      <UsFunnelWizard
        locale={locale}
        cityConfig={US_TEST_CITY_CONFIG[city]}
        attribution={attribution}
      />
    </div>
  );
}
