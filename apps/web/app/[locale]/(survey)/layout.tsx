import type { Locale } from 'next-intl';
import { getTranslations, setRequestLocale } from 'next-intl/server';

import ThemeLogo from '@/components/theme-logo';
import { Link } from '@/i18n/navigation';

/** Bare chrome for studies: no app banner or nav to pull respondents away. */
export default async function SurveyLayout({
  children,
  params,
}: {
  children: React.ReactNode;
  params: Promise<{ locale: Locale }>;
}) {
  const { locale } = await params;
  setRequestLocale(locale);
  const t = await getTranslations('tennisSurvey.footer');

  return (
    <>
      <header className="flex w-full items-center justify-center px-6 py-4">
        <ThemeLogo width={96} height={32} />
      </header>
      <main className="flex w-full grow flex-col">{children}</main>
      <footer className="flex w-full items-center justify-center gap-6 px-6 py-8 text-xs text-muted-foreground">
        <Link href="/privacy" className="hover:text-foreground">
          {t('privacy')}
        </Link>
      </footer>
    </>
  );
}
