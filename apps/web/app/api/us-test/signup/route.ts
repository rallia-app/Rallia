import { z } from 'zod';
import { NextRequest, NextResponse, after } from 'next/server';

import { CONSENT_COOKIE_NAME } from '@/lib/consent';
import { sendMetaLead } from '@/lib/meta-capi';
import { captureServerEvent, isLikelyBot } from '@/lib/posthog-server';
import { createServiceRoleClient } from '@/lib/supabase/server';
import { clickDistinctId, metaClickKey, validFbclid } from '@/lib/us-test/click-key';
import {
  US_TEST_CITIES,
  US_TEST_FORMATS,
  US_TEST_LEVELS,
  US_TEST_SLOTS,
} from '@/lib/us-test/cities';

const utmValue = z.string().trim().min(1).max(200);

const SignupSchema = z.object({
  city: z.enum(US_TEST_CITIES),
  locale: z.string().max(10).default('en-US'),
  format: z.enum(US_TEST_FORMATS),
  level: z.enum(US_TEST_LEVELS),
  postalCode: z.string().regex(/^\d{5}$/),
  availability: z
    .array(z.object({ day: z.number().int().min(0).max(6), slot: z.enum(US_TEST_SLOTS) }))
    .min(1)
    .max(21),
  firstName: z.string().trim().min(1).max(80),
  email: z.string().trim().email().max(254),
  utm: z
    .object({
      source: utmValue.optional(),
      medium: utmValue.optional(),
      campaign: utmValue.optional(),
      term: utmValue.optional(),
      content: utmValue.optional(),
    })
    .optional(),
  referrerHost: z.string().trim().max(200).optional(),
  fbclid: z.string().trim().max(500).optional(),
  /** Honeypot: humans never see it, so a value means a bot filled the form. */
  website: z.string().max(200).optional(),
});

/**
 * Records a completed painted-door signup for the US city test and returns
 * the visitor's position on their city's list at their level. Re-submitting the
 * same email in the same city updates the row instead of adding one.
 */
export async function POST(request: NextRequest) {
  const json: unknown = await request.json().catch(() => null);
  const parsed = SignupSchema.safeParse(json);
  if (!parsed.success) {
    return NextResponse.json({ error: 'INVALID_BODY' }, { status: 400 });
  }
  const body = parsed.data;

  if (body.website) {
    return NextResponse.json({ id: crypto.randomUUID(), position: 1 });
  }

  const fbclid = validFbclid(body.fbclid);
  const utm = body.utm || fbclid ? { ...body.utm, ...(fbclid ? { fbclid } : {}) } : null;
  const userAgent = request.headers.get('user-agent') ?? '';
  const ip = request.headers.get('x-forwarded-for')?.split(',')[0]?.trim() ?? null;

  const supabase = createServiceRoleClient();
  const { data, error } = await supabase
    .from('us_market_signup')
    .upsert(
      {
        city: body.city,
        locale: body.locale,
        format: body.format,
        level: Number(body.level),
        postal_code: body.postalCode,
        availability: body.availability,
        first_name: body.firstName,
        email: body.email,
        utm,
        referrer_host: body.referrerHost ?? null,
        ip_address: ip,
        user_agent: userAgent || null,
      },
      { onConflict: 'city,email_normalized' }
    )
    .select('id, city, level, created_at')
    .single();

  if (error || !data) {
    console.error('[us-test/signup] insert failed:', error);
    return NextResponse.json({ error: 'INSERT_FAILED' }, { status: 500 });
  }

  const { count } = await supabase
    .from('us_market_signup')
    .select('id', { count: 'exact', head: true })
    .eq('city', data.city)
    .eq('level', data.level)
    .lte('created_at', data.created_at);
  const position = Math.max(1, count ?? 1);

  // Consent cookie is "am" style: second char 'm' = marketing granted. GPC overrides it.
  const marketingConsent =
    request.headers.get('sec-gpc') !== '1' &&
    request.cookies.get(CONSENT_COOKIE_NAME)?.value?.[1] === 'm';

  after(async () => {
    if (isLikelyBot(userAgent)) return;
    if (marketingConsent) {
      await sendMetaLead({
        eventId: data.id,
        email: body.email,
        firstName: body.firstName,
        postalCode: body.postalCode,
        city: body.city,
        sourceUrl: request.headers.get('referer'),
        ip,
        userAgent,
        fbp: request.cookies.get('_fbp')?.value ?? null,
        fbc: request.cookies.get('_fbc')?.value ?? null,
        fbclid,
      });
    }
    const clickKey = metaClickKey(fbclid);
    await captureServerEvent(
      'us_test_signup_recorded',
      {
        city: body.city,
        format: body.format,
        level: body.level,
        slots: body.availability.length,
        position,
        utm_content: body.utm?.content ?? null,
        click_key: clickKey,
      },
      { distinctId: clickDistinctId(clickKey) }
    );
  });

  return NextResponse.json({ id: data.id, position });
}
