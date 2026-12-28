import { createClient } from '@supabase/supabase-js';

import { Logger } from '../logger';

import { getNetworkInvitePreview } from './networkInvitePreview';

function clientAnswering(status: number, body: unknown) {
  const requests: URL[] = [];
  const client = createClient('https://db.test', 'key', {
    auth: { persistSession: false },
    global: {
      fetch: async input => {
        requests.push(new URL(String(input)));
        return {
          ok: status < 400,
          status,
          statusText: '',
          headers: new Map(),
          text: async () => JSON.stringify(body),
        } as unknown as Response;
      },
    },
  });
  return { client, requests };
}

describe('getNetworkInvitePreview', () => {
  it('looks the code up through network_type, a table and not a column', async () => {
    const { client, requests } = clientAnswering(200, [{ name: 'Park regulars' }]);
    await expect(getNetworkInvitePreview(client, 'community', 'abcd2345')).resolves.toEqual({
      name: 'Park regulars',
    });
    const query = requests[0].searchParams;
    expect(query.get('invite_code')).toBe('eq.ABCD2345');
    expect(query.get('network_type')).toBeNull();
    expect(query.get('network_type.name')).toBe('eq.community');
    expect(query.get('archived_at')).toBe('is.null');
  });

  it('asks for the name only', async () => {
    const { client, requests } = clientAnswering(200, [{ name: 'Park regulars' }]);
    await getNetworkInvitePreview(client, 'community', 'ABCD2345');
    expect(requests[0].searchParams.get('select')).toBe('name,network_type!inner()');
  });

  it('returns nothing for an unknown code', async () => {
    const { client } = clientAnswering(200, []);
    await expect(getNetworkInvitePreview(client, 'community', 'NOPE2345')).resolves.toBeNull();
  });

  it('reports a broken lookup instead of staying silent', async () => {
    const logged = jest.spyOn(Logger, 'error').mockImplementation(() => undefined);
    const { client } = clientAnswering(400, { message: 'column does not exist' });
    await expect(getNetworkInvitePreview(client, 'community', 'ABCD2345')).resolves.toBeNull();
    expect(logged).toHaveBeenCalledTimes(1);
  });
});
