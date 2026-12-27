import { Metadata } from 'next';
import { getTranslations, setRequestLocale } from 'next-intl/server';
import { Calendar, CircleDollarSign, Clock, MapPin, Swords, User, Users } from 'lucide-react';
import { getStorageImageUrl } from '@rallia/shared-utils';

import { getRelativeDateLabel, formatDuration } from '../../play/_components/utils';

import { MatchLandingClient } from './_components/match-landing-client';

import { PrivateGameNotice } from '@/components/private-game-notice';
import { getSharedMatch } from '@/lib/match/get-match';
import { privateMatchMetadata } from '@/lib/match/private-match-metadata';
import { cn } from '@/lib/utils';
import { Badge } from '@/components/ui/badge';
import { Button } from '@/components/ui/button';
import { Card, CardContent } from '@/components/ui/card';
import { Link } from '@/i18n/navigation';

// Invite links get hammered by link-preview bots; the ISR window serves them
// from the cache instead of a function invocation. 10 min keeps participant
// slots reasonably fresh while capping billed ISR writes.
export const revalidate = 600;

// No ids at build time — each match page is generated on first request and
// then served from the ISR cache (this is what opts the route into caching).
export function generateStaticParams() {
  return [];
}

type Props = {
  params: Promise<{ id: string; locale: string }>;
};

export async function generateMetadata({ params }: Props): Promise<Metadata> {
  const { id, locale } = await params;
  const shared = await getSharedMatch(id);
  const t = await getTranslations({ locale, namespace: 'matchPage' });

  if (!shared) {
    return { title: t('notFound'), robots: { index: false, follow: false } };
  }
  if (shared.isPrivate) return privateMatchMetadata(locale);
  const { match } = shared;

  const rawSport = match.sport?.name ?? '';
  const sportName = rawSport.charAt(0).toUpperCase() + rawSport.slice(1);
  const { facility } = match;
  const location = facility ? `${facility.name}, ${facility.city}` : '';
  const dateObj = new Date(`${match.match_date}T${match.start_time}`);
  const date = dateObj.toLocaleDateString(locale, {
    weekday: 'short',
    month: 'short',
    day: 'numeric',
  });
  const time = dateObj.toLocaleTimeString(locale, { timeStyle: 'short' });

  const total = match.format === 'doubles' ? 4 : 2;
  const joinedCount = match.participants?.filter(p => p.status === 'joined').length ?? 0;
  const spotsLeft = Math.max(0, total - joinedCount);

  const title = t('ogTitle', { sport: sportName });

  const descParts = [`📅 ${date} ${t('at')} ${time}`];
  if (location) descParts.push(`📍 ${location}`);
  if (match.format) descParts.push(t(`format.${match.format}`));
  descParts.push(spotsLeft === 0 ? t('ogMatchFull') : t('ogSpotsLeft', { count: spotsLeft }));
  const description = descParts.join(' · ');

  return {
    title,
    description,
    robots: { index: false, follow: false },
    openGraph: {
      title,
      description,
      type: 'website',
    },
    twitter: {
      card: 'summary_large_image',
      title,
      description,
    },
    // apple-itunes-app meta is rendered by SmartAppBanner in the marketing
    // layout — it reads ph_did + UTM cookies client-side so app-argument
    // carries first-touch attribution into the installed app.
  };
}

export default async function MatchPage({ params }: Props) {
  const { id, locale } = await params;
  setRequestLocale(locale);

  // Attribution, click logging and the Android Play Store redirect all moved
  // into MatchLandingClient so this page renders visitor-agnostic (cacheable).
  const shared = await getSharedMatch(id);
  const t = await getTranslations({ locale, namespace: 'matchPage' });
  const tGames = await getTranslations({ locale, namespace: 'gamesPage' });

  if (!shared) {
    return (
      <div className="flex flex-col items-center justify-center gap-4 py-24 w-full">
        <h1 className="text-2xl font-bold">{t('notFound')}</h1>
        <p className="text-muted-foreground">{t('notFoundDescription')}</p>
      </div>
    );
  }

  if (shared.isPrivate) {
    const tPrivate = await getTranslations({ locale, namespace: 'privateGame' });
    return (
      <Card className="mx-auto w-full max-w-md">
        <CardContent className="flex flex-col items-center gap-6 pt-6">
          <PrivateGameNotice />
          <Button asChild size="lg" className="w-full font-semibold">
            <Link href={`/join/match/${id}`}>{tPrivate('signIn')}</Link>
          </Button>
          <p className="text-center text-sm text-muted-foreground">{tPrivate('appHint')}</p>
          <MatchLandingClient
            matchId={id}
            appStoreLabel={t('appStore')}
            playStoreLabel={t('googlePlay')}
            redirectAndroid={false}
          />
        </CardContent>
      </Card>
    );
  }
  const { match } = shared;

  // ---------- Derived values (mirrors PublicMatchCard logic) ----------
  const dateLabel = getRelativeDateLabel(
    match.match_date,
    locale,
    tGames('today'),
    tGames('tomorrow')
  );
  const dateTime = new Date(`${match.match_date}T${match.start_time}`);
  const time = dateTime.toLocaleTimeString(locale, { timeStyle: 'short' });
  const duration = match.end_time ? formatDuration(match.start_time, match.end_time) : null;

  const facilityName = match.facility?.name;
  const location = facilityName || match.location_name || tGames('locationTBD');
  const city = match.facility?.city;
  const courtName = match.court?.name;

  const total = match.format === 'doubles' ? 4 : 2;
  const joined = match.participants?.filter(p => p.status === 'joined') ?? [];
  const joinedCount = joined.length;
  const spotsLeft = Math.max(0, total - joinedCount);
  const isFull = spotsLeft === 0;

  const costLabel = match.is_court_free
    ? tGames('free')
    : match.estimated_cost
      ? tGames('costPerPlayer', { amount: (match.estimated_cost / total).toFixed(2) })
      : null;

  const badges: Array<{
    key: string;
    label: string;
    variant: 'default' | 'secondary' | 'outline';
  }> = [];
  if (match.format) {
    badges.push({
      key: 'format',
      label: match.format === 'doubles' ? tGames('doubles') : tGames('singles'),
      variant: 'outline',
    });
  }
  if (match.player_expectation && match.player_expectation !== 'both') {
    badges.push({
      key: 'expectation',
      label: match.player_expectation === 'competitive' ? tGames('competitive') : tGames('casual'),
      variant: 'outline',
    });
  }
  if (match.court_status === 'reserved') {
    badges.push({ key: 'court', label: tGames('courtBooked'), variant: 'secondary' });
  }
  if (match.min_rating_score) {
    badges.push({ key: 'rating', label: match.min_rating_score.label, variant: 'secondary' });
  }
  if (costLabel) {
    badges.push({ key: 'cost', label: costLabel, variant: 'outline' });
  }

  // Player slots
  const sorted = [...joined].sort((a, b) => (b.is_host ? 1 : 0) - (a.is_host ? 1 : 0));
  const slots: Array<{ filled: boolean; participant?: (typeof sorted)[number] }> = [];
  for (let i = 0; i < total; i++) {
    slots.push({ filled: !!sorted[i], participant: sorted[i] });
  }

  return (
    <div className="flex flex-col gap-8 py-12 w-full max-w-3xl mx-auto">
      <div className="text-center space-y-2">
        <h1 className="text-3xl font-bold tracking-tight">{t('title')}</h1>
        <p className="text-muted-foreground">{t('subtitle')}</p>
      </div>
      <div className="grid grid-cols-1 md:grid-cols-2 items-stretch gap-8">
        {/* Match card — mirrors PublicMatchCard visual design */}
        <div className="relative flex flex-col overflow-hidden rounded-xl border bg-card shadow-lg">
          {/* Accent strip */}
          <div className="h-1 w-full bg-gradient-to-r from-primary to-primary/60" />

          <div className="flex flex-col gap-4 p-5">
            {/* Header: Sport + Spots */}
            <div className="flex items-center justify-between">
              <div className="flex items-center gap-2">
                {match.sport && (
                  <Badge variant="default" className="capitalize text-xs font-semibold">
                    {match.sport.name}
                  </Badge>
                )}
              </div>
              <span
                className={cn(
                  'text-xs font-semibold px-2 py-0.5 rounded-full',
                  isFull
                    ? 'bg-destructive/10 text-destructive'
                    : spotsLeft === 1
                      ? 'bg-amber-500/10 text-amber-600 dark:text-amber-400'
                      : 'bg-emerald-500/10 text-emerald-600 dark:text-emerald-400'
                )}
              >
                {isFull ? tGames('matchFull') : tGames('spotsLeft', { count: spotsLeft })}
              </span>
            </div>

            {/* Date & Time row */}
            <div className="flex items-center gap-4">
              <div className="flex items-center gap-1.5 text-sm font-semibold">
                <Calendar className="size-4 text-primary" />
                <span>{dateLabel}</span>
              </div>
              <div className="flex items-center gap-1.5 text-sm text-muted-foreground">
                <Clock className="size-3.5" />
                <span>
                  {time}
                  {duration && <span className="text-muted-foreground/60"> · {duration}</span>}
                </span>
              </div>
            </div>

            {/* Location */}
            <div className="flex items-start gap-1.5 text-sm text-muted-foreground">
              <MapPin className="size-4 shrink-0 mt-0.5" />
              <div className="min-w-0">
                <span className="font-medium text-foreground truncate block">{location}</span>
                {(city || courtName) && (
                  <span className="text-xs truncate block">
                    {[courtName, city].filter(Boolean).join(' · ')}
                  </span>
                )}
              </div>
            </div>

            {/* Players */}
            <div className="flex items-center justify-between">
              <div className="flex items-center -space-x-1.5">
                {slots.map((slot, i) => {
                  const avatarUrl = getStorageImageUrl(
                    slot.participant?.player?.profile?.profile_picture_url,
                    { width: 96, height: 96, quality: 70 }
                  );
                  const displayName = slot.participant?.player?.profile?.display_name;
                  return (
                    <div key={i} className="relative" style={{ zIndex: i }}>
                      <div
                        className={cn(
                          'size-9 rounded-full flex items-center justify-center overflow-hidden',
                          'bg-card',
                          slot.filled
                            ? 'ring-2 ring-primary/20'
                            : 'border-2 border-dashed border-muted-foreground/25'
                        )}
                      >
                        {slot.filled ? (
                          avatarUrl ? (
                            <img
                              src={avatarUrl}
                              alt={displayName || ''}
                              className="size-full object-cover"
                            />
                          ) : (
                            <User className="size-4 text-primary" />
                          )
                        ) : (
                          <span className="text-sm text-muted-foreground/40">+</span>
                        )}
                      </div>
                    </div>
                  );
                })}
              </div>
              <div className="flex items-center gap-1 text-xs text-muted-foreground">
                <Users className="size-3.5" />
                <span>
                  {joinedCount}/{total}
                </span>
              </div>
            </div>

            {/* Badges */}
            {badges.length > 0 && (
              <div className="flex flex-wrap gap-2">
                {badges.map(badge => (
                  <Badge
                    key={badge.key}
                    variant={badge.variant}
                    className="text-xs px-2.5 py-1 font-medium"
                  >
                    {badge.key === 'expectation' && <Swords className="size-3.5 mr-1" />}
                    {badge.key === 'cost' && <CircleDollarSign className="size-3.5 mr-1" />}
                    {badge.label}
                  </Badge>
                ))}
              </div>
            )}

            {/* Notes */}
            {match.notes && (
              <p className="text-sm text-muted-foreground border-t pt-4">{match.notes}</p>
            )}
          </div>
        </div>

        {/* Download CTA */}
        <section className="cta-gradient p-6 rounded-2xl shadow-luma animate-fade-in flex h-full">
          <div className="flex flex-col items-center justify-center gap-5 text-center flex-1">
            <h2 className="text-xl font-bold">{t('downloadTitle')}</h2>
            <p className="text-sm text-muted-foreground">{t('downloadDescription')}</p>

            <MatchLandingClient
              matchId={id}
              appStoreLabel={t('appStore')}
              playStoreLabel={t('googlePlay')}
            />
          </div>
        </section>
      </div>
    </div>
  );
}
