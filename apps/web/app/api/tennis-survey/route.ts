import { z } from 'zod';
import { NextRequest, NextResponse, after } from 'next/server';

import { captureServerEvent, isLikelyBot } from '@/lib/posthog-server';
import { createServiceRoleClient } from '@/lib/supabase/server';
import {
  AnswersSchema,
  TENNIS_SURVEY_SLUG,
  TENNIS_SURVEY_VERSION,
  pruneAnswers,
} from '@/lib/tennis-survey/definition';

const shortText = z.string().trim().min(1).max(200);

const SubmissionSchema = z
  .object({
    locale: z.string().max(10).default('fr-CA'),
    answers: AnswersSchema,
    email: z.string().trim().email().max(254).optional(),
    contactConsent: z.boolean().default(false),
    callOk: z.boolean().default(false),
    comment: z.string().trim().max(4000).optional(),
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
    durationSeconds: z.number().int().min(0).max(86_400).optional(),
    /** Honeypot: humans never see it, so a value means a bot filled the form. */
    website: z.string().max(200).optional(),
  })
  .refine(b => !b.email || b.contactConsent, { path: ['contactConsent'] })
  .refine(b => !b.callOk || b.email, { path: ['callOk'] });

/** Records one completed response to the web tennis study. */
export async function POST(request: NextRequest) {
  const json: unknown = await request.json().catch(() => null);
  const parsed = SubmissionSchema.safeParse(json);
  if (!parsed.success) {
    return NextResponse.json({ error: 'INVALID_BODY' }, { status: 400 });
  }
  const body = parsed.data;

  if (body.website) {
    return NextResponse.json({ id: crypto.randomUUID() });
  }

  const userAgent = request.headers.get('user-agent') ?? '';
  const ip = request.headers.get('x-forwarded-for')?.split(',')[0]?.trim() ?? null;
  const answers = pruneAnswers(body.answers);
  const email = body.email || null;

  const supabase = createServiceRoleClient();
  const { data, error } = await supabase
    .from('tennis_survey_response')
    .insert({
      survey_slug: TENNIS_SURVEY_SLUG,
      survey_version: TENNIS_SURVEY_VERSION,
      answers,
      email,
      contact_consent: email ? body.contactConsent : false,
      call_ok: email ? body.callOk : false,
      comment: body.comment || null,
      source: body.source ?? null,
      utm: body.utm ?? null,
      referrer_host: body.referrerHost ?? null,
      locale: body.locale,
      ip_address: ip,
      user_agent: userAgent || null,
      duration_seconds: body.durationSeconds ?? null,
    })
    .select('id')
    .single();

  if (error || !data) {
    console.error('[tennis-survey] insert failed:', error);
    return NextResponse.json({ error: 'INSERT_FAILED' }, { status: 500 });
  }

  after(async () => {
    if (isLikelyBot(userAgent)) return;
    await captureServerEvent('tennis_survey_submitted', {
      survey: TENNIS_SURVEY_SLUG,
      source: body.source ?? null,
      played: answers.played ?? null,
      group_interest: answers.groupInterest ?? null,
      left_email: Boolean(email),
      call_ok: Boolean(email && body.callOk),
      duration_seconds: body.durationSeconds ?? null,
    });
  });

  return NextResponse.json({ id: data.id });
}
