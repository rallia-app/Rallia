jest.mock('../supabase', () => ({ supabase: { rpc: jest.fn() } }));

import { supabase } from '../supabase';

import { contestEventScore, listContestableScores } from './scoreContest';

const mockRpc = supabase.rpc as jest.Mock;

describe('contesting a score entered without a planned game', () => {
  it.each([
    ['tournament', 'tournament_contestable_scores', { p_tournament_id: 'e1' }],
    ['session', 'session_contestable_scores', { p_session_id: 'e1' }],
  ] as const)('lists the contestable scores of a %s', async (kind, rpc, args) => {
    mockRpc.mockResolvedValueOnce({ data: [{ id: 'm1', score: '6-4' }], error: null });
    await expect(listContestableScores(kind, 'e1')).resolves.toEqual([{ id: 'm1', score: '6-4' }]);
    expect(mockRpc).toHaveBeenLastCalledWith(rpc, args);
  });

  it.each([
    ['tournament', 'tournament_contest_score', { p_tournament_match_id: 'm1' }],
    ['session', 'session_contest_score', { p_session_match_id: 'm1' }],
  ] as const)('contests a %s score and passes a refusal on', async (kind, rpc, args) => {
    mockRpc.mockResolvedValueOnce({ data: {}, error: null });
    await contestEventScore(kind, 'm1');
    expect(mockRpc).toHaveBeenLastCalledWith(rpc, args);

    mockRpc.mockResolvedValueOnce({ data: null, error: { message: 'CONTEST_WINDOW_CLOSED' } });
    await expect(contestEventScore(kind, 'm1')).rejects.toThrow('CONTEST_WINDOW_CLOSED');
  });
});
