export interface DeletionResult {
  result: 'deleted' | 'pending' | 'confirm';
  plan?: unknown;
}

export function confirmationToken(body: unknown): string | null {
  const token = (body as { token?: unknown } | null)?.token;
  return typeof token === 'string' && token ? token : null;
}

/** What the app is told. The refusal without a token is the one installed versions know. */
export function deletionAnswer(
  data: DeletionResult,
  token: string | null,
  blockers: unknown
): { body: Record<string, unknown>; status: number } {
  if (data.result === 'deleted')
    return { body: { success: true, mode: 'anonymized' }, status: 200 };
  if (data.result === 'pending') return { body: { success: true, mode: 'pending' }, status: 200 };
  if (token) {
    return {
      body: { error: 'The plan changed', code: 'plan_changed', plan: data.plan },
      status: 409,
    };
  }
  return {
    body: {
      error: 'Account is linked to an active tournament or league',
      code: 'lt_records',
      reason: 'active_events',
      blockers,
    },
    status: 409,
  };
}
