/**
 * The pairing an organizer must decide, for a notice that asks for a decision.
 * `tournament_action_required` also carries the opponent's "waiting for you"
 * ping, which has no `reason` and leaves nothing to decide.
 */
export function gameToDecide(
  type: string | null | undefined,
  payload: Record<string, unknown> | null | undefined
): string | undefined {
  if (!payload) return undefined;
  const id =
    type === 'session_score_contested'
      ? payload.sessionMatchId
      : type === 'tournament_dispute_escalated' ||
          (type === 'tournament_action_required' && 'reason' in payload)
        ? payload.tournamentMatchId
        : undefined;
  return typeof id === 'string' && id ? id : undefined;
}
