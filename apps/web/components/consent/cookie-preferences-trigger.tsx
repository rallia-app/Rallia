'use client';

import { useTranslations } from 'next-intl';

import { useConsent } from './consent-provider';

/**
 * Footer link that re-opens the cookie preferences dialog. Required by
 * Quebec Law 25 (choices revisitable at any time) and labelled "Your privacy
 * choices" as California's opt-out link for sharing.
 */
export function CookiePreferencesTrigger({
  className,
  label,
}: {
  className?: string;
  /** Overrides the default label, e.g. for pages that address the reader with "tu". */
  label?: string;
}) {
  const t = useTranslations('cookieConsent');
  const { openPreferences } = useConsent();
  return (
    <button
      type="button"
      onClick={openPreferences}
      className={
        className ??
        'text-left text-gray-600 dark:text-gray-400 hover:text-foreground transition-colors'
      }
    >
      {label ?? t('privacyChoices')}
    </button>
  );
}
