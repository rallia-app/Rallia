import { createHash } from 'node:crypto';

const FBCLID_RE = /^[\w-]{1,500}$/;

export function validFbclid(value: string | undefined | null): string | null {
  return value && FBCLID_RE.test(value) ? value : null;
}

// Stable, non-reversible key for one ad click: dedupes reloads and joins landing to signup.
export function metaClickKey(fbclid: string | undefined | null): string | null {
  const valid = validFbclid(fbclid);
  if (!valid) return null;
  return createHash('sha256').update(valid).digest('hex').slice(0, 32);
}

export function clickDistinctId(clickKey: string | null): string | undefined {
  return clickKey ? `click_${clickKey}` : undefined;
}
