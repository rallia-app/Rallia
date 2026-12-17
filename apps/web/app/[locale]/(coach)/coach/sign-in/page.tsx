import type { Metadata } from 'next';
import { getLocale, getTranslations } from 'next-intl/server';

import { OrganizationSignInForm } from '@/components/organization-sign-in-form';
import { redirect } from '@/i18n/navigation';
import { createClient } from '@/lib/supabase/server';

export async function generateMetadata(): Promise<Metadata> {
  const t = await getTranslations('coachPortal');
  return { title: `${t('signIn.title')} - Rallia`, robots: { index: false, follow: false } };
}

type Props = { searchParams: Promise<{ error?: string }> };

export default async function CoachSignInPage({ searchParams }: Props) {
  const params = await searchParams;
  const locale = await getLocale();
  const t = await getTranslations('coachPortal');

  const supabase = await createClient();
  const {
    data: { user },
  } = await supabase.auth.getUser();
  if (user) {
    redirect({ href: '/coach', locale });
  }

  return (
    <div className="mx-auto max-w-sm pt-8">
      <OrganizationSignInForm
        variant="plain"
        initialError={params.error}
        successPath="/coach"
        next="/coach"
        title={t('signIn.title')}
        description={t('signIn.description')}
      />
    </div>
  );
}
