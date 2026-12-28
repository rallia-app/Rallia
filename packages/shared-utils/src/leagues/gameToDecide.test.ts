import { gameToDecide } from './gameToDecide';

describe('gameToDecide', () => {
  it('names the game behind a contested score or an undecidable pairing', () => {
    expect(gameToDecide('tournament_dispute_escalated', { tournamentMatchId: 'tm' })).toBe('tm');
    expect(
      gameToDecide('tournament_action_required', { tournamentMatchId: 'tm', reason: null })
    ).toBe('tm');
    expect(gameToDecide('session_score_contested', { sessionMatchId: 'sm' })).toBe('sm');
  });

  it('leaves the other notices alone', () => {
    // The opponent's ping and the draw reminders share the type.
    expect(gameToDecide('tournament_action_required', { tournamentMatchId: 'tm' })).toBeUndefined();
    expect(gameToDecide('tournament_action_required', { gate: 'draw' })).toBeUndefined();
    expect(gameToDecide('tournament_match_ready', { tournamentMatchId: 'tm' })).toBeUndefined();
    expect(gameToDecide('session_score_contested', null)).toBeUndefined();
  });
});
