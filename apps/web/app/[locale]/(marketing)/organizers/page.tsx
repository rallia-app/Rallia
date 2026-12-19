import type { Metadata } from 'next';
import { getTranslations, setRequestLocale } from 'next-intl/server';
import type { Locale } from '@rallia/shared-translations';
import {
  CalendarClock,
  Check,
  ClipboardList,
  CreditCard,
  HandHeart,
  ListOrdered,
  MessagesSquare,
  Repeat,
  Shuffle,
  Sparkles,
  Trophy,
  Users,
} from 'lucide-react';

import { OrganizerDemoForm } from './organizer-demo-form';
import { TEASER_VIDEO, TUTORIAL_VIDEOS } from './_data/videos';

import {
  Accordion,
  AccordionContent,
  AccordionItem,
  AccordionTrigger,
} from '@/components/ui/accordion';
import { Button } from '@/components/ui/button';
import type { DemoAttribution } from '@/lib/organizer-demo/options';
import { buildPageMetadata } from '@/lib/seo';

type SearchParams = Record<string, string | string[] | undefined>;

type Props = {
  params: Promise<{ locale: Locale }>;
  searchParams: Promise<SearchParams>;
};

const UTM_KEYS = ['source', 'medium', 'campaign', 'term', 'content'] as const;

const PAIN_POINTS = [
  { key: 'registrations', Icon: ClipboardList },
  { key: 'scheduling', Icon: CalendarClock },
  { key: 'standings', Icon: ListOrdered },
  { key: 'communication', Icon: MessagesSquare },
] as const;

const FEATURES = [
  { key: 'registration', Icon: Users },
  { key: 'draws', Icon: Shuffle },
  { key: 'scheduling', Icon: MessagesSquare },
  { key: 'scores', Icon: Trophy },
  { key: 'leagues', Icon: Repeat },
  { key: 'payments', Icon: CreditCard },
] as const;

const HELP_POINTS = ['setup', 'players', 'support'] as const;
const FAQ_KEYS = ['sports', 'players', 'free', 'formats'] as const;

function first(value: string | string[] | undefined): string | undefined {
  const v = Array.isArray(value) ? value[0] : value;
  const trimmed = v?.trim().slice(0, 200);
  return trimmed || undefined;
}

export async function generateMetadata({ params }: Props): Promise<Metadata> {
  const { locale } = await params;
  return buildPageMetadata({ locale, path: '/organizers', namespace: 'organizers.seo' });
}

export default async function OrganizersPage({ params, searchParams }: Props) {
  const { locale } = await params;
  setRequestLocale(locale);
  const t = await getTranslations({ locale, namespace: 'organizers' });
  const query = await searchParams;

  const utm: NonNullable<DemoAttribution['utm']> = {};
  for (const key of UTM_KEYS) {
    const value = first(query[`utm_${key}`]);
    if (value) utm[key] = value;
  }
  const source = first(query.source) ?? utm.source;
  const attribution: DemoAttribution = {
    ...(source ? { source } : {}),
    ...(Object.keys(utm).length > 0 ? { utm } : {}),
  };

  const heroVideo = TEASER_VIDEO ?? TUTORIAL_VIDEOS[0];

  return (
    <div className="w-full flex flex-col gap-20 md:gap-24">
      {/* Hero */}
      <section className="grid gap-10 lg:grid-cols-2 lg:items-center">
        <div className="flex flex-col gap-5">
          <span className="text-sm font-semibold uppercase tracking-wide text-primary">
            {t('hero.eyebrow')}
          </span>
          <h1 className="text-4xl md:text-5xl font-bold leading-tight">{t('hero.heading')}</h1>
          <p className="text-lg md:text-xl text-muted-foreground leading-relaxed">
            {t('hero.subheading')}
          </p>
          <div className="flex flex-col gap-3 sm:flex-row">
            <Button asChild size="lg">
              <a href="#demo">{t('hero.ctaPrimary')}</a>
            </Button>
            <Button asChild size="lg" variant="outline">
              <a href="#videos">{t('hero.ctaSecondary')}</a>
            </Button>
          </div>
          <p className="flex items-center gap-2 text-sm font-medium text-muted-foreground">
            <Sparkles className="size-4 text-primary" aria-hidden />
            {t('hero.free')}
          </p>
        </div>
        <video
          className="w-full rounded-2xl border border-border bg-muted shadow-sm"
          src={heroVideo.src}
          poster={heroVideo.poster}
          controls
          muted
          playsInline
          preload="metadata"
          aria-label={TEASER_VIDEO ? t('videos.teaserLabel') : t('videos.items.createTournament')}
        />
      </section>

      {/* Pain points */}
      <section className="flex flex-col gap-8">
        <div className="flex max-w-2xl flex-col gap-3">
          <h2 className="text-3xl md:text-4xl font-bold">{t('pain.heading')}</h2>
          <p className="text-lg text-muted-foreground">{t('pain.intro')}</p>
        </div>
        <ul className="grid list-none gap-4 p-0 sm:grid-cols-2">
          {PAIN_POINTS.map(({ key, Icon }) => (
            <li key={key} className="flex gap-4 rounded-xl border border-border bg-card p-6">
              <Icon className="mt-1 size-6 shrink-0 text-muted-foreground" aria-hidden />
              <div className="flex flex-col gap-1">
                <h3 className="text-lg font-semibold">{t(`pain.items.${key}.title`)}</h3>
                <p className="text-muted-foreground leading-relaxed">
                  {t(`pain.items.${key}.body`)}
                </p>
              </div>
            </li>
          ))}
        </ul>
      </section>

      {/* Solution */}
      <section className="flex flex-col gap-8">
        <div className="flex max-w-2xl flex-col gap-3">
          <h2 className="text-3xl md:text-4xl font-bold">{t('solution.heading')}</h2>
          <p className="text-lg text-muted-foreground">{t('solution.intro')}</p>
        </div>
        <ul className="grid list-none gap-4 p-0 sm:grid-cols-2 lg:grid-cols-3">
          {FEATURES.map(({ key, Icon }) => (
            <li
              key={key}
              className="flex flex-col gap-3 rounded-xl border border-border bg-card p-6"
            >
              <span className="flex size-10 items-center justify-center rounded-full bg-primary/10">
                <Icon className="size-5 text-primary" aria-hidden />
              </span>
              <h3 className="text-lg font-semibold">{t(`solution.items.${key}.title`)}</h3>
              <p className="text-muted-foreground leading-relaxed">
                {t(`solution.items.${key}.body`)}
              </p>
            </li>
          ))}
        </ul>
      </section>

      {/* Tutorials */}
      <section id="videos" className="flex scroll-mt-24 flex-col gap-8">
        <div className="flex max-w-2xl flex-col gap-3">
          <h2 className="text-3xl md:text-4xl font-bold">{t('videos.heading')}</h2>
          <p className="text-lg text-muted-foreground">{t('videos.intro')}</p>
        </div>
        <ul className="grid list-none gap-6 p-0 md:grid-cols-2">
          {TUTORIAL_VIDEOS.map(video => (
            <li key={video.key} className="flex flex-col gap-3">
              <video
                className="w-full rounded-xl border border-border bg-muted"
                src={video.src}
                poster={video.poster}
                controls
                playsInline
                preload="none"
                aria-label={t(`videos.items.${video.key}`)}
              />
              <h3 className="text-base font-semibold">{t(`videos.items.${video.key}`)}</h3>
            </li>
          ))}
        </ul>
      </section>

      {/* Pricing */}
      <section className="flex flex-col gap-8">
        <h2 className="text-3xl md:text-4xl font-bold">{t('pricing.heading')}</h2>
        <div className="grid gap-4 md:grid-cols-2">
          {(['volunteer', 'paid'] as const).map(tier => (
            <div
              key={tier}
              className="flex flex-col gap-3 rounded-xl border border-border bg-card p-6 data-[highlight=true]:border-primary"
              data-highlight={tier === 'volunteer'}
            >
              <h3 className="text-lg font-semibold">{t(`pricing.${tier}.title`)}</h3>
              <p className="text-3xl font-bold text-primary">{t(`pricing.${tier}.price`)}</p>
              <p className="text-muted-foreground leading-relaxed">{t(`pricing.${tier}.body`)}</p>
            </div>
          ))}
        </div>
      </section>

      {/* Free hands-on help */}
      <section className="flex flex-col gap-6 rounded-2xl bg-primary/5 p-8 md:flex-row md:items-center md:gap-10 md:p-10">
        <HandHeart className="size-12 shrink-0 text-primary" aria-hidden />
        <div className="flex flex-col gap-4">
          <h2 className="text-2xl md:text-3xl font-bold">{t('help.heading')}</h2>
          <p className="text-lg text-muted-foreground leading-relaxed">{t('help.body')}</p>
          <ul className="flex list-none flex-col gap-2 p-0">
            {HELP_POINTS.map(key => (
              <li key={key} className="flex items-start gap-2">
                <Check className="mt-1 size-4 shrink-0 text-primary" aria-hidden />
                <span>{t(`help.points.${key}`)}</span>
              </li>
            ))}
          </ul>
        </div>
      </section>

      {/* Demo request */}
      <section id="demo" className="flex scroll-mt-24 flex-col gap-8">
        <div className="flex max-w-2xl flex-col gap-3">
          <h2 className="text-3xl md:text-4xl font-bold">{t('demo.heading')}</h2>
          <p className="text-lg text-muted-foreground">{t('demo.intro')}</p>
        </div>
        <OrganizerDemoForm locale={locale} attribution={attribution} />
      </section>

      {/* FAQ */}
      <section className="flex flex-col gap-6">
        <h2 className="text-3xl md:text-4xl font-bold">{t('faq.heading')}</h2>
        <Accordion type="single" collapsible className="w-full max-w-3xl">
          {FAQ_KEYS.map(key => (
            <AccordionItem key={key} value={key}>
              <AccordionTrigger className="text-left">{t(`faq.items.${key}.q`)}</AccordionTrigger>
              <AccordionContent>{t(`faq.items.${key}.a`)}</AccordionContent>
            </AccordionItem>
          ))}
        </Accordion>
      </section>
    </div>
  );
}
