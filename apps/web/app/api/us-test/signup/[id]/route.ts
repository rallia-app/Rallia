import { z } from 'zod';
import { NextRequest, NextResponse } from 'next/server';

import { createServiceRoleClient } from '@/lib/supabase/server';

const IdSchema = z.string().uuid();

const RevealSchema = z
  .object({
    notify: z.boolean().optional(),
    answer: z.string().trim().max(1000).optional(),
    inviteCopied: z.literal(true).optional(),
  })
  .refine(b => b.notify !== undefined || b.answer !== undefined || b.inviteCopied, {
    message: 'EMPTY',
  });

/** Fills the post-reveal answers on an existing signup. Only these three columns move. */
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
