import { supabase } from '../supabase';

import { exportPlayers, fetchAdminUsers } from './adminService';
import { logDataExport } from './auditService';

jest.mock('../supabase', () => ({ supabase: { rpc: jest.fn(), from: jest.fn() } }));

const rpc = supabase.rpc as jest.Mock;
const from = supabase.from as jest.Mock;

function table(result: { data?: unknown; error?: unknown; count?: number }) {
  const chain: Record<string, unknown> = {
    then: (resolve: (value: unknown) => unknown) => Promise.resolve(result).then(resolve),
  };
  for (const name of ['select', 'update', 'eq', 'order', 'limit', 'single', 'maybeSingle']) {
    chain[name] = () => chain;
  }
  return chain;
}

beforeEach(() => {
  jest.resetAllMocks();
  jest.spyOn(console, 'error').mockImplementation(() => {});
});

describe('exportPlayers', () => {
  it('asks the server for the rows, so that the export is recorded', async () => {
    rpc.mockResolvedValue({ data: [{ id: 'p1' }], error: null });
    await expect(exportPlayers(['p1'], 'csv')).resolves.toEqual([{ id: 'p1' }]);
    expect(rpc).toHaveBeenCalledWith('admin_export_players', {
      p_player_ids: ['p1'],
      p_format: 'csv',
    });
  });

  it('gives nothing when the server refuses', async () => {
    rpc.mockResolvedValue({ data: null, error: { code: '42501' } });
    await expect(exportPlayers(['p1'], 'csv')).rejects.toEqual({ code: '42501' });
  });
});

describe('logDataExport', () => {
  it('returns null when the export could not be recorded', async () => {
    rpc.mockResolvedValue({ data: null, error: { message: 'no' } });
    await expect(logDataExport('a1', 'activity_log', 3)).resolves.toBeNull();
  });
});

describe('fetchAdminUsers', () => {
  it('reads one page and never the whole list', async () => {
    rpc.mockResolvedValue({ data: [{ id: 'p1', total_count: 41 }], error: null });
    from.mockImplementation(() => table({ data: null, error: null, count: 0 }));
    const page = await fetchAdminUsers({ offset: 20, limit: 20, filters: { searchQuery: ' a ' } });
    expect(rpc.mock.calls.map(call => call[0])).toEqual(['admin_players']);
    expect(rpc.mock.calls[0][1]).toMatchObject({ p_limit: 20, p_offset: 20, p_search: 'a' });
    expect(page).toMatchObject({ totalCount: 41, hasMore: true, nextOffset: 40 });
  });
});
