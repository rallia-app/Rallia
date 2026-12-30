import { createHash } from 'node:crypto';

/**
 * Meta Conversions API, server side of the Pixel's Lead event. Same event_id
 * as the browser event, so Meta deduplicates. Best-effort: a failure must
 * never affect the signup response.
 */
const PIXEL_ID = process.env.NEXT_PUBLIC_META_PIXEL_ID;
const ACCESS_TOKEN = process.env.META_CAPI_ACCESS_TOKEN;
const GRAPH_VERSION = 'v23.0';
// Set only while checking delivery in Events Manager > Test events.
const TEST_EVENT_CODE = process.env.META_CAPI_TEST_EVENT_CODE;

function sha256(value: string): string {
  return createHash('sha256').update(value.trim().toLowerCase()).digest('hex');
}

// Meta's documented fbc format when the _fbc cookie is missing: fb.1.<ms>.<fbclid>, unhashed.
function fbcFromFbclid(fbclid: string): string {
  return `fb.1.${Date.now()}.${fbclid}`;
}

export async function sendMetaLead(input: {
  eventId: string;
  email: string;
  firstName: string;
  postalCode: string;
  city: string;
  sourceUrl: string | null;
  ip: string | null;
  userAgent: string;
  fbp: string | null;
  fbc: string | null;
  fbclid: string | null;
}): Promise<void> {
  if (!PIXEL_ID || !ACCESS_TOKEN) return;
  const fbc = input.fbc ?? (input.fbclid ? fbcFromFbclid(input.fbclid) : null);
  try {
    const res = await fetch(`https://graph.facebook.com/${GRAPH_VERSION}/${PIXEL_ID}/events`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({
        access_token: ACCESS_TOKEN,
        ...(TEST_EVENT_CODE ? { test_event_code: TEST_EVENT_CODE } : {}),
        data: [
          {
            event_name: 'Lead',
            event_time: Math.floor(Date.now() / 1000),
            event_id: input.eventId,
            action_source: 'website',
            ...(input.sourceUrl ? { event_source_url: input.sourceUrl } : {}),
            user_data: {
              em: [sha256(input.email)],
              fn: [sha256(input.firstName)],
              zp: [sha256(input.postalCode)],
              country: [sha256('us')],
              external_id: [sha256(input.eventId)],
              ...(input.ip ? { client_ip_address: input.ip } : {}),
              ...(input.userAgent ? { client_user_agent: input.userAgent } : {}),
              ...(input.fbp ? { fbp: input.fbp } : {}),
              ...(fbc ? { fbc } : {}),
            },
            custom_data: { content_name: input.city },
          },
        ],
      }),
      signal: AbortSignal.timeout(5000),
    });
    if (!res.ok) {
      console.error('[meta-capi] Lead rejected:', res.status, await res.text().catch(() => ''));
    }
  } catch (err) {
    console.error('[meta-capi] Lead failed:', err);
  }
}
