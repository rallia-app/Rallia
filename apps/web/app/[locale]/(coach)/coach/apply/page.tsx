import type { Metadata } from 'next';
import { getLocale, getTranslations } from 'next-intl/server';
import { getCoachProfile } from '@rallia/shared-services';

import { CoachApplicationForm } from '@/components/coach/coach-application-form';
import { redirect } from '@/i18n/navigation';
import { createClient } from '@/lib/supabase/server';

export async function generateMetadata(): Promise<Metadata> {
  const t = await getTranslations('coachPortal');
  return { title: `${t('apply.title')} - Rallia`, robots: { index: false, follow: false } };
}

export default async function CoachApplyPage() {
  const locale = await getLocale();
  const t = await getTranslations('coachPortal');
  const supabase = await createClient();
  const {
    data: { user },
  } = await supabase.auth.getUser();
  if (!user) {
    redirect({ href: '/coach/sign-in', locale });
    return null;
  }

  const [coach, { data: profile }, { data: sports }] = await Promise.all([
    getCoachProfile(supabase, user.id),
    supabase.from('profile').select('first_name, last_name').eq('id', user.id).maybeSingle(),
    supabase.from('sport').select('id, display_name').eq('is_active', true).order('display_name'),
  ]);

  if (coach?.status === 'suspended') {
    redirect({ href: '/coach', locale });
    return null;
  }

  const isEdit = !!coach && coach.status !== 'rejected';

  return (
    <div className="flex flex-col gap-6 pt-6">
      <div className="flex flex-col gap-2">
        <h1 className="text-2xl font-bold">{isEdit ? t('apply.editTitle') : t('apply.title')}</h1>
        {!isEdit && <p className="m-0 text-muted-foreground">{t('apply.subtitle')}</p>}
      </div>
      <CoachApplicationForm
        sports={(sports ?? []).map(s => ({ id: s.id, label: s.display_name }))}
        isEdit={isEdit}
        initial={{
          firstName: profile?.first_name ?? '',
          lastName: profile?.last_name ?? '',
          headline: coach?.headline ?? '',
          bio: coach?.bio ?? '',
          sportIds: coach?.sport_ids ?? [],
          city: coach?.city ?? '',
          languages: coach?.languages ?? [locale.startsWith('fr') ? 'fr' : 'en'],
          yearsExperience: coach?.years_experience ?? null,
          certifications: coach?.certifications ?? '',
          websiteUrl: coach?.website_url ?? '',
        }}
      />
    </div>
  );
}
