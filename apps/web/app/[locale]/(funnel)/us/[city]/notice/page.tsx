import type { Metadata } from 'next';
import type { Locale } from '@rallia/shared-translations';
import { getTranslations, setRequestLocale } from 'next-intl/server';
import { notFound } from 'next/navigation';

import { Link } from '@/i18n/navigation';
import { buildPageMetadata } from '@/lib/seo';
import { US_TEST_CITY_CONFIG, isUsTestCity } from '@/lib/us-test/cities';

const PRIVACY_EMAIL = 'contact@rallia.ca';
const SECTIONS = ['collect', 'email', 'use', 'ads', 'choices'] as const;

type Props = { params: Promise<{ locale: Locale; city: string }> };

export async function generateMetadata({ params }: Props): Promise<Metadata> {
  const { locale, city } = await params;
  if (!isUsTestCity(city)) return {};
  return buildPageMetadata({
    locale,
    path: `/us/${city}/notice`,
    namespace: 'seo.usTestNotice',
    noindex: true,
  });
}

export default async function UsTestNoticePage({ params }: Props) {
  const { locale, city } = await params;
  if (!isUsTestCity(city)) notFound();
  setRequestLocale(locale);

  const t = await getTranslations('usTest.notice');
  const name = US_TEST_CITY_CONFIG[city].name;

  return (
    <article className="mx-auto w-full max-w-md space-y-6 px-6 py-6">
      <header className="space-y-2">
        <h1 className="text-2xl">{t('title')}</h1>
        <p className="text-sm text-muted-foreground">{t('lead', { city: name })}</p>
      </header>
      {SECTIONS.map(key => (
        <section key={key} className="space-y-1.5">
          <h2 className="text-base font-semibold">{t(`${key}Title`)}</h2>
          <p className="text-sm leading-relaxed text-muted-foreground">
            {t(`${key}Body`, { city: name, email: PRIVACY_EMAIL })}
          </p>
        </section>
      ))}
      <Link href="/privacy" className="block text-sm underline underline-offset-2">
        {t('fullPolicy')}
      </Link>
    </article>
  );
}
