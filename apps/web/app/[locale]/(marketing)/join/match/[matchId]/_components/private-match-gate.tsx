'use client';

import { Loader2, UserX } from 'lucide-react';
import { useTranslations } from 'next-intl';
import { useCallback, useTransition } from 'react';

import { PrivateGameNotice } from '@/components/private-game-notice';
import { Button } from '@/components/ui/button';
import { Card, CardContent } from '@/components/ui/card';
import { AuthStep, OnboardingError } from '@/components/web-onboarding/onboarding-steps';
import { useWebOnboarding } from '@/components/web-onboarding/use-web-onboarding';
import { AppStoreBadges, StepHeader } from '@/components/web-onboarding/wizard-primitives';
import { useRouter } from '@/i18n/navigation';

type PrivateMatchGateProps = {
  matchId: string;
  locale: string;
  isSignedIn: boolean;
  viewerEmail: string | null;
};

/** Sign-in in front of a private game. The server decides again after each account change. */
export function PrivateMatchGate({
  matchId,
  locale,
  isSignedIn,
  viewerEmail,
}: PrivateMatchGateProps) {
  const t = useTranslations('privateGame');
  const tJoin = useTranslations('webJoin');
  const router = useRouter();
  const [isRefreshing, startRefresh] = useTransition();

  const refresh = useCallback(() => startRefresh(() => router.refresh()), [router]);

  const resolveAuthenticatedStep = useCallback(() => {
    if (!isSignedIn) refresh();
    return Promise.resolve({ step: 'auth' });
  }, [isSignedIn, refresh]);

  const controller = useWebOnboarding({
    sportId: null,
    returnPath: `/${locale}/join/match/${matchId}`,
    locale,
    t: tJoin,
    resolveAuthenticatedStep,
    onSubmitProfile: () => Promise.resolve(),
  });

  const { supabase } = controller;
  const { setEmail } = controller.auth;
  const switchAccount = useCallback(async () => {
    await supabase.auth.signOut({ scope: 'local' });
    setEmail('');
    refresh();
  }, [supabase, setEmail, refresh]);

  return (
    <div className="mx-auto flex w-full max-w-md animate-fade-in flex-col gap-8 py-8">
      <PrivateGameNotice />
      <OnboardingError message={controller.errorMessage} />

      {isRefreshing || (!isSignedIn && !controller.isReady) ? (
        <Card>
          <CardContent className="flex justify-center py-14">
            <Loader2 className="size-7 animate-spin text-primary" />
          </CardContent>
        </Card>
      ) : isSignedIn ? (
        <Card>
          <CardContent className="flex flex-col items-center gap-5 pt-6">
            <StepHeader
              icon={UserX}
              title={t('noAccessTitle')}
              description={t('noAccessDescription', { email: viewerEmail ?? '' })}
            />
            <Button
              type="button"
              variant="outline"
              size="lg"
              className="w-full font-semibold"
              onClick={() => void switchAccount()}
            >
              {t('switchAccount')}
            </Button>
            <AppStoreBadges placement="join_dialog" matchId={matchId} />
          </CardContent>
        </Card>
      ) : (
        <AuthStep
          controller={controller}
          t={tJoin}
          title={t('signInTitle')}
          description={t('signInDescription')}
        />
      )}
    </div>
  );
}
