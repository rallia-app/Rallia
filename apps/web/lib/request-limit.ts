import { createHmac } from 'node:crypto';

import { createServiceRoleClient } from '@/lib/supabase/server';
import { NextResponse, type NextRequest } from 'next/server';

interface Limit {
  bucket: string;
  max: number;
  windowSeconds: number;
  /** Counts every visitor together. */
  shared?: boolean;
}

const HOUR = 60 * 60;

export const PLACES_LIMITS: Limit[] = [
  { bucket: 'places', max: 150, windowSeconds: 10 * 60 },
  { bucket: 'places_day', max: 600, windowSeconds: 24 * HOUR },
];

export const DONATION_LIMITS: Limit[] = [
  { bucket: 'donations', max: 10, windowSeconds: HOUR },
  { bucket: 'donations_all', max: 60, windowSeconds: HOUR, shared: true },
];

/** The network address; an IPv6 visitor owns a whole /64, so only that part counts. */
export function visitorAddress(headers: Headers): string {
  const address =
    headers.get('x-real-ip')?.trim() || headers.get('x-forwarded-for')?.split(',')[0]?.trim() || '';
  if (!address.includes(':') || address.includes('.')) return address || 'unknown';
  const [start, end = ''] = address.toLowerCase().split('::');
  const head = start ? start.split(':') : [];
  const tail = end ? end.split(':') : [];
  const missing = address.includes('::') ? 8 - head.length - tail.length : 0;
  return [...head, ...Array<string>(Math.max(missing, 0)).fill('0'), ...tail]
    .slice(0, 4)
    .map(part => part.replace(/^0+(?=.)/, ''))
    .join(':');
}

/** Null when the request may go on, else the refusal to return. Only a keyed hash of the address is stored. */
export async function refuseOverLimit(
  request: NextRequest,
  limits: Limit[]
): Promise<NextResponse | null> {
  try {
    const supabase = createServiceRoleClient();
    const visitor = createHmac('sha256', process.env.SUPABASE_SERVICE_ROLE_KEY!)
      .update(visitorAddress(request.headers))
      .digest('hex')
      .slice(0, 32);

    for (const { bucket, max, windowSeconds, shared } of limits) {
      const { data: allowed, error } = await supabase.rpc('take_request_slot', {
        p_bucket: bucket,
        p_visitor: shared ? 'all' : visitor,
        p_limit: max,
        p_window_seconds: windowSeconds,
      });
      if (error) throw error;
      if (!allowed) {
        return NextResponse.json(
          { error: 'Too many requests' },
          { status: 429, headers: { 'Retry-After': String(windowSeconds) } }
        );
      }
    }
  } catch (error) {
    // The page keeps working when the counter does not answer.
    console.error('Request limit check failed:', error);
  }
  return null;
}
