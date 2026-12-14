/**
 * Meta Pixel for the US city test funnel. Loaded only by ConsentedMetaPixel
 * (marketing consent, funnel pages), so every call here no-ops until then.
 */

type Fbq = ((...args: unknown[]) => void) & {
  callMethod?: (...args: unknown[]) => void;
  queue: unknown[];
  loaded: boolean;
  version: string;
  push: Fbq;
};

declare global {
  interface Window {
    fbq?: Fbq;
    _fbq?: Fbq;
  }
}

export const META_PIXEL_ID = process.env.NEXT_PUBLIC_META_PIXEL_ID ?? '';

/** Meta's standard base snippet, minus the inline PageView. */
export function loadMetaPixel(pixelId: string): void {
  if (typeof window === 'undefined' || window.fbq) return;
  const fbq = function (...args: unknown[]) {
    if (fbq.callMethod) fbq.callMethod(...args);
    else fbq.queue.push(args);
  } as Fbq;
  fbq.push = fbq;
  fbq.loaded = true;
  fbq.version = '2.0';
  fbq.queue = [];
  window.fbq = fbq;
  window._fbq = fbq;
  const script = document.createElement('script');
  script.async = true;
  script.src = 'https://connect.facebook.net/en_US/fbevents.js';
  document.head.appendChild(script);
  fbq('init', pixelId);
}

export function trackMetaPageView(): void {
  window.fbq?.('track', 'PageView');
}

export function revokeMetaPixel(): void {
  window.fbq?.('consent', 'revoke');
}

export function grantMetaPixel(): void {
  window.fbq?.('consent', 'grant');
}

/** eventID matches the server-side Lead so Meta counts one conversion. */
export function trackMetaLead(signupId: string, city: string): void {
  if (typeof window === 'undefined') return;
  window.fbq?.('track', 'Lead', { content_name: city }, { eventID: signupId });
}
