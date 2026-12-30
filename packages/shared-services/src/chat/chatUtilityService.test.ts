/**
 * Chat utility service tests.
 *
 * getTotalUnreadCount powers the chat tab badge and must hit the dedicated
 * get_total_unread_count RPC (not the full conversation list), and degrade to
 * 0 instead of throwing. getUnreadConversationsCount must ask for one sport.
 */

jest.mock('../supabase', () => ({
  supabase: { from: jest.fn(), rpc: jest.fn() },
}));

import type { ConversationPreview } from './chatTypes';
import {
  getConversationDisplayName,
  getTotalUnreadCount,
  getUnreadConversationsCount,
} from './chatUtilityService';
import { supabase } from '../supabase';

const mockRpc = supabase.rpc as jest.Mock;
const mockFrom = supabase.from as jest.Mock;

beforeEach(() => {
  mockRpc.mockReset();
  mockFrom.mockReset();
});

describe('getTotalUnreadCount', () => {
  it('calls the dedicated RPC with the player id and returns the count', async () => {
    mockRpc.mockResolvedValue({ data: 7, error: null });

    await expect(getTotalUnreadCount('player-1')).resolves.toBe(7);

    expect(mockRpc).toHaveBeenCalledTimes(1);
    expect(mockRpc).toHaveBeenCalledWith('get_total_unread_count', { p_player_id: 'player-1' });
    expect(mockFrom).not.toHaveBeenCalled();
  });

  it('returns 0 when the RPC returns null', async () => {
    mockRpc.mockResolvedValue({ data: null, error: null });

    await expect(getTotalUnreadCount('player-1')).resolves.toBe(0);
  });

  it('returns 0 and does not throw when the RPC errors', async () => {
    const consoleError = jest.spyOn(console, 'error').mockImplementation(() => {});
    mockRpc.mockResolvedValue({ data: null, error: { message: 'boom' } });

    await expect(getTotalUnreadCount('player-1')).resolves.toBe(0);
    expect(consoleError).toHaveBeenCalled();
    consoleError.mockRestore();
  });
});

describe('getConversationDisplayName', () => {
  const t = (key: string) => key;
  const direct = (other: unknown) =>
    ({ conversation_type: 'direct', other_participant: other }) as unknown as ConversationPreview;

  it('names a one-to-one chat after the other person', () => {
    expect(
      getConversationDisplayName(direct({ first_name: 'Ana', last_name: 'Roy' }), t, 'en-US')
    ).toBe('Ana Roy');
  });

  it('never calls a one-to-one chat a group when the other account is gone', () => {
    expect(getConversationDisplayName(direct(null), t, 'en-US')).toBe('common.formerPlayer');
  });
});

describe('getUnreadConversationsCount', () => {
  it('asks for the selected sport only', async () => {
    mockRpc.mockResolvedValue({ data: 2, error: null });

    await expect(getUnreadConversationsCount('player-1', 'sport-1')).resolves.toBe(2);

    expect(mockRpc).toHaveBeenCalledWith('get_unread_conversations_count_for_sport', {
      p_player_id: 'player-1',
      p_sport_id: 'sport-1',
    });
  });
});
