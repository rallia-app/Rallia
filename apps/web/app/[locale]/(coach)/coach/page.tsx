import type { Metadata } from 'next';
import { CalendarPlus, MapPin, Wallet } from 'lucide-react';
import { getLocale, getTranslations } from 'next-intl/server';
import { getCoachProfile } from '@rallia/shared-services';

import { MarketingSignOutButton } from '@/components/marketing-sign-out-button';
import { Alert, AlertDescription, AlertTitle } from '@/components/ui/alert';
import { Badge } from '@/components/ui/badge';
import { Button } from '@/components/ui/button';
import { Card, CardContent, CardDescription, CardHeader, CardTitle } from '@/components/ui/card';
import { Link, redirect } from '@/i18n/navigation';
import { createClient } from '@/lib/supabase/server';

export async function generateMetadata(): Promise<Metadata> {
  const t = await getTranslations('coachPortal');
  return { title: `${t('landing.title')} - Rallia`, description: t('landing.subtitle') };
}

export default async function CoachHomePage() {
  const locale = await getLocale();
  const t = await getTranslations('coachPortal');
  const supabase = await createClient();
  const {
    data: { user },
  } = await supabase.auth.getUser();

  if (!user) {
    const points = [
      { icon: CalendarPlus, key: 'post' },
      { icon: MapPin, key: 'reach' },
      { icon: Wallet, key: 'paid' },
    ] as const;
    return (
      <div className="flex flex-col gap-8 pt-6">
        <div className="flex flex-col gap-3">
          <h1 className="text-3xl font-bold sm:text-4xl">{t('landing.title')}</h1>
          <p className="text-lg text-muted-foreground">{t('landing.subtitle')}</p>
        </div>
        <div className="grid gap-3">
          {points.map(({ icon: Icon, key }) => (
            <Card key={key}>
              <CardContent className="flex items-start gap-3 p-4">
                <Icon className="mt-0.5 size-5 shrink-0 text-primary" />
                <div>
                  <p className="m-0 font-medium">{t(`landing.points.${key}.title`)}</p>
                  <p className="m-0 text-sm text-muted-foreground">
                    {t(`landing.points.${key}.body`)}
                  </p>
                </div>
              </CardContent>
            </Card>
          ))}
        </div>
        <div className="flex flex-col gap-2 sm:flex-row">
          <Button asChild size="lg">
            <Link href="/coach/sign-in">{t('landing.cta')}</Link>
          </Button>
        </div>
        <p className="text-sm text-muted-foreground">{t('landing.reviewNotice')}</p>
      </div>
    );
  }

  const coach = await getCoachProfile(supabase, user.id);
  if (!coach) {
    redirect({ href: '/coach/apply', locale });
    return null;
  }

  return (
    <div className="flex flex-col gap-6 pt-6">
      <div className="flex items-center justify-between gap-3">
        <h1 className="text-2xl font-bold">{t('dashboard.title')}</h1>
        <Badge variant={coach.status === 'approved' ? 'default' : 'secondary'}>
          {t(`status.${coach.status}.badge`)}
        </Badge>
      </div>

      <Alert variant={coach.status === 'suspended' ? 'destructive' : 'default'}>
        <AlertTitle>{t(`status.${coach.status}.title`)}</AlertTitle>
        <AlertDescription>
          <p className="m-0">{t(`status.${coach.status}.body`)}</p>
          {coach.review_note && (coach.status === 'rejected' || coach.status === 'suspended') && (
            <p className="m-0 mt-2 whitespace-pre-line font-medium">{coach.review_note}</p>
          )}
        </AlertDescription>
      </Alert>

      <Card>
        <CardHeader>
          <CardTitle>{coach.headline}</CardTitle>
          <CardDescription>{coach.city}</CardDescription>
        </CardHeader>
        <CardContent className="flex flex-col gap-4">
          <p className="m-0 whitespace-pre-line text-sm">{coach.bio}</p>
          {coach.status !== 'suspended' && (
            <div>
              <Button asChild variant={coach.status === 'rejected' ? 'default' : 'outline'}>
                <Link href="/coach/apply">
                  {coach.status === 'rejected' ? t('status.rejected.cta') : t('dashboard.edit')}
                </Link>
              </Button>
            </div>
          )}
        </CardContent>
      </Card>

      <MarketingSignOutButton className="self-start" />
    </div>
  );
}
