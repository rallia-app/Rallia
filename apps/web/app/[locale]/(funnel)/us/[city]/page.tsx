import type { Metadata } from 'next';
import type { Locale } from '@rallia/shared-translations';
import { getTranslations, setRequestLocale } from 'next-intl/server';
import { headers } from 'next/headers';
import { notFound } from 'next/navigation';
import { after } from 'next/server';

import { UsTestCta, UsTestStickyCta } from './us-test-cta';

import { Badge } from '@/components/ui/badge';
import { captureServerEvent, isLikelyBot } from '@/lib/posthog-server';
import { buildPageMetadata } from '@/lib/seo';
import { US_TEST_CITY_CONFIG, isUsTestCity } from '@/lib/us-test/cities';
import { clickDistinctId, metaClickKey } from '@/lib/us-test/click-key';

type SearchParams = Record<string, string | string[] | undefined>;

type Props = {
  params: Promise<{ locale: Locale; city: string }>;
  searchParams: Promise<SearchParams>;
};

function firstString(value: string | string[] | undefined): string | undefined {
  const v = Array.isArray(value) ? value[0] : value;
  return typeof v === 'string' && v.length > 0 ? v : undefined;
}

export async function generateMetadata({ params }: Props): Promise<Metadata> {
  const { locale, city } = await params;
  if (!isUsTestCity(city)) return {};
  return buildPageMetadata({ locale, path: `/us/${city}`, namespace: 'seo.usTest', noindex: true });
}

export default async function UsTestLandingPage({ params, searchParams }: Props) {
  const { locale, city } = await params;
  if (!isUsTestCity(city)) notFound();
  setRequestLocale(locale);

  const query = await searchParams;
  const config = US_TEST_CITY_CONFIG[city];
  const t = await getTranslations('usTest.landing');
  const firstCourt = config.courts[0].name.split(' at ')[0];

  // Cookieless denominator: consent-gated client analytics would undercount views.
  const userAgent = (await headers()).get('user-agent') ?? '';
  const clickKey = metaClickKey(firstString(query.fbclid));
  after(async () => {
    if (isLikelyBot(userAgent)) return;
    await captureServerEvent(
      'us_test_landing_viewed',
      {
        city,
        utm_source: firstString(query.utm_source) ?? null,
        utm_medium: firstString(query.utm_medium) ?? null,
        utm_campaign: firstString(query.utm_campaign) ?? null,
        utm_term: firstString(query.utm_term) ?? null,
        utm_content: firstString(query.utm_content) ?? null,
        click_key: clickKey,
      },
      { distinctId: clickDistinctId(clickKey) }
    );
  });

  return (
    <div className="mx-auto flex w-full max-w-md flex-col">
      <section className="relative overflow-hidden bg-[var(--primary-600)] px-6 pb-8 pt-10 text-white dark:bg-[var(--primary-950)]">
        <div
          aria-hidden
          className="pointer-events-none absolute inset-x-[8%] bottom-4 top-5 rounded-sm border-2 border-white/20"
        />
        <div
          aria-hidden
          className="pointer-events-none absolute inset-x-[8%] top-1/2 border-t-2 border-white/20"
        />
        <div
          aria-hidden
          className="pointer-events-none absolute bottom-[30%] left-1/2 top-[30%] border-l-2 border-white/20"
        />
        <div className="relative space-y-4">
          <div className="flex flex-wrap items-center gap-2">
            <Badge variant="outline" className="border-white/40 bg-white/15 text-white">
              {t('earlyAccessBadge')}
            </Badge>
            <p className="text-xs font-medium uppercase tracking-wider text-white/80">
              {t('kicker', { city: config.name })}
            </p>
          </div>
          <h1 className="text-[27px] leading-tight text-white">{t('title')}</h1>
          <p className="text-[15px] leading-relaxed text-white/90">{t('body')}</p>
          <p className="text-sm leading-relaxed text-white/80">{t('tail')}</p>
          <p className="rounded-xl bg-white/15 px-3.5 py-2.5 text-sm font-medium leading-relaxed text-white">
            {t('earlyAccess', { city: config.name })}
          </p>
          <UsTestCta
            city={city}
            placement="hero"
            id="us-test-cta-hero"
            label={t('cta')}
            className="bg-white text-[var(--primary-600)] hover:bg-white/90 dark:text-[var(--primary-950)]"
          />
        </div>
      </section>

      <section className="space-y-3 px-6 pt-6">
        <h2 className="text-lg">{t('howTitle')}</h2>
        <ol className="space-y-3">
          {[t('how1'), t('how2'), t('how3')].map((line, i) => (
            <li key={i} className="flex items-start gap-3">
              <span className="font-stat flex size-7 shrink-0 items-center justify-center rounded-full bg-primary/10 text-sm text-primary">
                {i + 1}
              </span>
              <p className="text-sm text-muted-foreground">{line}</p>
            </li>
          ))}
        </ol>
      </section>

      <section className="px-6 pt-6">
        <div className="rounded-2xl border bg-card p-4">
          <div className="flex items-center justify-between">
            <span className="text-xs text-muted-foreground">{t('sampleLabel')}</span>
            <span className="rounded-full bg-primary/10 px-2 py-0.5 text-[11px] font-medium text-primary">
              {t('sampleFormat')}
            </span>
          </div>
          <p className="mt-2 font-semibold">{t('sampleLine1')}</p>
          <p className="text-xs text-muted-foreground">{t('sampleLine2', { court: firstCourt })}</p>
        </div>
      </section>

      <section className="grid grid-cols-2 gap-3 px-6 pt-6">
        {(['trust1', 'trust2'] as const).map(key => (
          <div key={key} className="rounded-2xl border bg-card p-3.5">
            <p className="text-sm font-semibold">{t(`${key}Title`)}</p>
            <p className="mt-1 text-xs text-muted-foreground">{t(`${key}Body`)}</p>
          </div>
        ))}
      </section>

      <section className="space-y-3 px-6 pt-6">
        <h2 className="text-lg">{t('courtsTitle', { hood: config.hood })}</h2>
        <ul className="space-y-2">
          {config.courts.map(court => (
            <li key={court.name} className="rounded-xl border px-3.5 py-2.5">
              <p className="text-sm font-semibold">{court.name}</p>
              <p className="text-xs text-muted-foreground">
                {t(court.lights ? 'courtsMetaLights' : 'courtsMetaNoLights', {
                  count: court.courts,
                })}
              </p>
            </li>
          ))}
        </ul>
      </section>

      <section className="space-y-3 px-6 pb-4 pt-8">
        <UsTestCta city={city} placement="foot" id="us-test-cta-foot" label={t('cta')} />
        <p className="text-[11.5px] leading-relaxed text-muted-foreground">{t('fine')}</p>
      </section>
      <UsTestStickyCta
        city={city}
        label={t('cta')}
        watchIds={['us-test-cta-hero', 'us-test-cta-foot']}
      />
    </div>
  );
}
