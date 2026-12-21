import type { Locale } from 'next-intl';
import { getTranslations, setRequestLocale } from 'next-intl/server';

import { ConsentedMetaPixel } from '@/components/consent/consented-meta-pixel';
import { CookiePreferencesTrigger } from '@/components/consent/cookie-preferences-trigger';
import ThemeLogo from '@/components/theme-logo';
import { Link } from '@/i18n/navigation';

/**
 * Bare chrome for the US city test. No smart app banner, no store badges,
 * no link back to the main site: the test must never route a visitor to the App
 * Store for an app they cannot use in their city.
 */
export default async function FunnelLayout({
  children,
  params,
}: {
  children: React.ReactNode;
  params: Promise<{ locale: Locale }>;
}) {
  const { locale } = await params;
  setRequestLocale(locale);
  const t = await getTranslations('usTest.footer');

  return (
    <>
      <ConsentedMetaPixel />
      <header className="flex w-full items-center justify-center px-6 py-4">
        <ThemeLogo width={96} height={32} />
      </header>
      <main className="flex w-full grow flex-col">{children}</main>
      <footer className="flex w-full items-center justify-center gap-6 px-6 py-8 text-xs text-muted-foreground">
        <Link href="/privacy" className="hover:text-foreground">
          {t('privacy')}
        </Link>
        <Link href="/terms" className="hover:text-foreground">
          {t('terms')}
        </Link>
        <CookiePreferencesTrigger className="hover:text-foreground" label={t('privacyChoices')} />
      </footer>
    </>
  );
}
