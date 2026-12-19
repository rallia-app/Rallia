'use client';

import { useEffect } from 'react';
import { usePathname } from 'next/navigation';

import { useHasMarketingConsent } from './consent-provider';

import {
  META_PIXEL_ID,
  grantMetaPixel,
  loadMetaPixel,
  revokeMetaPixel,
  trackMetaPageView,
} from '@/lib/meta-pixel';

/**
 * Meta Pixel, mounted only on the US city test funnel. Ad measurement is
 * marketing tracking, so it loads after marketing consent and is revoked if
 * that consent is withdrawn.
 */
export function ConsentedMetaPixel() {
  const allowed = useHasMarketingConsent();
  const pathname = usePathname();

  useEffect(() => {
    if (!allowed || !META_PIXEL_ID) return;
    loadMetaPixel(META_PIXEL_ID);
    grantMetaPixel();
    return () => revokeMetaPixel();
  }, [allowed]);

  useEffect(() => {
    if (!allowed || !META_PIXEL_ID) return;
    trackMetaPageView();
  }, [allowed, pathname]);

  return null;
}
