import type { Metadata } from 'next';
import { getTranslations } from 'next-intl/server';

/** Link preview of a private game: the same words for every game, and nothing about it. */
export async function privateMatchMetadata(locale: string): Promise<Metadata> {
  const t = await getTranslations({ locale, namespace: 'privateGame' });
  const title = t('title');
  const description = t('description');
  return {
    title,
    description,
    robots: { index: false, follow: false },
    openGraph: { title, description, type: 'website' },
    twitter: { card: 'summary_large_image', title, description },
  };
}
