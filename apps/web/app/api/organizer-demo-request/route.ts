import { z } from 'zod';
import { NextRequest, NextResponse, after } from 'next/server';

import { captureServerEvent, isLikelyBot } from '@/lib/posthog-server';
import { createServiceRoleClient } from '@/lib/supabase/server';
import {
  FORMATS,
  ORGANIZER_TYPES,
  PAID_EVENTS,
  PLAYER_COUNTS,
  SPORTS,
} from '@/lib/organizer-demo/options';
import { notifyDemoRequest } from '@/lib/organizer-demo/notify';

const shortText = z.string().trim().min(1).max(200);
const optionalText = (max: number) =>
  z
    .string()
    .trim()
    .max(max)
    .optional()
    .transform(v => v || null);

const RequestSchema = z.object({
  locale: z.string().max(10).default('fr-CA'),
  fullName: z.string().trim().min(1).max(120),
  email: z.string().trim().email().max(254),
  phone: optionalText(40),
  organization: optionalText(160),
  city: optionalText(120),
  organizerType: z.enum(ORGANIZER_TYPES),
  formats: z.array(z.enum(FORMATS)).min(1).max(FORMATS.length),
  sports: z.array(z.enum(SPORTS)).min(1).max(SPORTS.length),
  playerCount: z.enum(PLAYER_COUNTS).optional(),
  paidEvents: z.enum(PAID_EVENTS).optional(),
  currentTools: optionalText(500),
  message: optionalText(4000),
  contactConsent: z.literal(true),
  source: shortText.optional(),
  utm: z
    .object({
      source: shortText.optional(),
      medium: shortText.optional(),
      campaign: shortText.optional(),
      term: shortText.optional(),
      content: shortText.optional(),
    })
    .optional(),
  referrerHost: shortText.optional(),
  /** Honeypot: humans never see it, so a value means a bot filled the form. */
  website: z.string().max(200).optional(),
});

/** Records a demo request from the organizer page. */
export async function POST(request: NextRequest) {
  const json: unknown = await request.json().catch(() => null);
  const parsed = RequestSchema.safeParse(json);
  if (!parsed.success) {
    return NextResponse.json({ error: 'INVALID_BODY' }, { status: 400 });
  }
  const body = parsed.data;

  if (body.website) {
    return NextResponse.json({ id: crypto.randomUUID() });
  }

  const userAgent = request.headers.get('user-agent') ?? '';
  const ip = request.headers.get('x-forwarded-for')?.split(',')[0]?.trim() ?? null;

  const supabase = createServiceRoleClient();
  const { data, error } = await supabase
    .from('organizer_demo_request')
    .insert({
      full_name: body.fullName,
      email: body.email,
      phone: body.phone,
      organization: body.organization,
      city: body.city,
      organizer_type: body.organizerType,
      formats: [...new Set(body.formats)],
      sports: [...new Set(body.sports)],
      player_count: body.playerCount ?? null,
      paid_events: body.paidEvents ?? null,
      current_tools: body.currentTools,
      message: body.message,
      contact_consent: body.contactConsent,
      source: body.source ?? null,
      utm: body.utm ?? null,
      referrer_host: body.referrerHost ?? null,
      locale: body.locale,
      ip_address: ip,
      user_agent: userAgent || null,
    })
    .select('id')
    .single();

  if (error || !data) {
    console.error('[organizer-demo-request] insert failed:', error);
    return NextResponse.json({ error: 'INSERT_FAILED' }, { status: 500 });
  }

  after(async () => {
    try {
      await notifyDemoRequest({
        id: data.id,
        fullName: body.fullName,
        email: body.email,
        phone: body.phone,
        organization: body.organization,
        city: body.city,
        organizerType: body.organizerType,
        formats: [...new Set(body.formats)],
        sports: [...new Set(body.sports)],
        playerCount: body.playerCount,
        paidEvents: body.paidEvents,
        currentTools: body.currentTools,
        message: body.message,
        locale: body.locale,
        source: body.source,
        utmCampaign: body.utm?.campaign,
      });
    } catch (err) {
      console.error('[organizer-demo-request] notification threw:', err);
    }
    if (isLikelyBot(userAgent)) return;
    await captureServerEvent('organizer_demo_requested', {
      organizer_type: body.organizerType,
      formats: body.formats.join(','),
      sports: body.sports.join(','),
      player_count: body.playerCount ?? null,
      paid_events: body.paidEvents ?? null,
      source: body.source ?? null,
      utm_campaign: body.utm?.campaign ?? null,
    });
  });

  return NextResponse.json({ id: data.id });
}
