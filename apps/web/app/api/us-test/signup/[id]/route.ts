import { z } from 'zod';
import { NextRequest, NextResponse } from 'next/server';

import { createServiceRoleClient } from '@/lib/supabase/server';
import {
  US_TEST_FEATURES,
  US_TEST_FIND_METHODS,
  US_TEST_FREQUENCIES,
  US_TEST_ORGANIZER,
} from '@/lib/us-test/cities';

const IdSchema = z.string().uuid();
const FeatureKey = z.enum(US_TEST_FEATURES);

const FeaturesSchema = z.object({
  order: z.array(FeatureKey).length(US_TEST_FEATURES.length),
  enabled: z.array(FeatureKey).max(US_TEST_FEATURES.length),
  ms: z.number().int().min(0).max(86_400_000),
  skipped: z.boolean(),
});

const RevealSchema = z
  .object({
    notify: z.boolean().optional(),
    answer: z.string().trim().max(1000).optional(),
    inviteCopied: z.literal(true).optional(),
    features: FeaturesSchema.optional(),
    playFrequency: z.enum(US_TEST_FREQUENCIES).optional(),
    organizer: z.enum(US_TEST_ORGANIZER).optional(),
    findMethods: z
      .array(z.enum(US_TEST_FIND_METHODS))
      .min(1)
      .max(US_TEST_FIND_METHODS.length)
      .optional(),
  })
  .refine(
    b =>
      b.notify !== undefined ||
      b.answer !== undefined ||
      b.inviteCopied ||
      b.features ||
      b.playFrequency ||
      b.organizer ||
      b.findMethods,
    { message: 'EMPTY' }
  );

/** Fills the post-signup answers on an existing signup. Only these columns move. */
export async function PATCH(request: NextRequest, { params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  if (!IdSchema.safeParse(id).success) {
    return NextResponse.json({ error: 'INVALID_ID' }, { status: 400 });
  }

  const json: unknown = await request.json().catch(() => null);
  const parsed = RevealSchema.safeParse(json);
  if (!parsed.success) {
    return NextResponse.json({ error: 'INVALID_BODY' }, { status: 400 });
  }
  const body = parsed.data;

  const supabase = createServiceRoleClient();
  const { data, error } = await supabase
    .from('us_market_signup')
    .update({
      ...(body.notify !== undefined ? { notify: body.notify } : {}),
      ...(body.answer !== undefined ? { answer: body.answer || null } : {}),
      ...(body.inviteCopied ? { invite_copied_at: new Date().toISOString() } : {}),
      ...(body.features ? { features: body.features } : {}),
      ...(body.playFrequency ? { play_frequency: body.playFrequency } : {}),
      ...(body.organizer ? { organizer: body.organizer } : {}),
      ...(body.findMethods ? { find_methods: [...new Set(body.findMethods)] } : {}),
    })
    .eq('id', id)
    .select('id')
    .maybeSingle();

  if (error) {
    console.error('[us-test/signup] update failed:', error);
    return NextResponse.json({ error: 'UPDATE_FAILED' }, { status: 500 });
  }
  if (!data) {
    return NextResponse.json({ error: 'NOT_FOUND' }, { status: 404 });
  }
  return NextResponse.json({ ok: true });
}
