import type { Locale } from '@rallia/shared-translations';

import type { SuspensionNotice } from '#/context/AuthContext';
import type { TranslationKey, TranslationOptions } from '#/hooks/useTranslation';
import { formatDateTimeShort } from '#/utils/dateFormatting';

type Translate = (key: TranslationKey, options?: TranslationOptions) => string;

/** What a suspended player reads when their session ends: reason, end date, how to reach us. */
export function suspensionMessage(
  suspension: SuspensionNotice,
  t: Translate,
  locale: Locale
): string {
  if (suspension === 'details_by_email') {
    return `${t('accountSuspended.emailed')}\n\n${t('accountSuspended.contact')}`;
  }
  const { reasonCode, message, endsAt } = suspension;
  return [
    t('accountSuspended.reason', { reason: t(`accountSuspended.reasons.${reasonCode}`) }),
    message,
    endsAt && t('accountSuspended.until', { date: formatDateTimeShort(endsAt, locale) }),
    t('accountSuspended.contact'),
  ]
    .filter(Boolean)
    .join('\n\n');
}
