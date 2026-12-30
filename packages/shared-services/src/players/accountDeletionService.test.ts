import { supabase } from '../supabase';

import { deleteAccount, getAccountDeletionPlan } from './accountDeletionService';

jest.mock('../supabase', () => ({
  supabase: {
    auth: { getSession: jest.fn() },
    rpc: jest.fn(),
    functions: { invoke: jest.fn() },
  },
}));

const session = supabase.auth.getSession as jest.Mock;
const rpc = supabase.rpc as unknown as jest.Mock;
const invoke = supabase.functions.invoke as jest.Mock;
const refused = (status: number, body: unknown) => ({
  data: null,
  error: { message: 'non-2xx', context: { status, json: () => Promise.resolve(body) } },
});

beforeEach(() => {
  jest.resetAllMocks();
  session.mockResolvedValue({ data: { session: { access_token: 'a' } }, error: null });
});

it('sends the token of the plan the person saw', async () => {
  invoke.mockResolvedValue({ data: { success: true, mode: 'anonymized' }, error: null });
  await expect(deleteAccount('t1')).resolves.toEqual({ result: 'deleted' });
  expect(invoke).toHaveBeenCalledWith('delete-account', { body: { token: 't1' } });
});

it('tells a deletion that still waits for a payment', async () => {
  invoke.mockResolvedValue({ data: { success: true, mode: 'pending' }, error: null });
  await expect(deleteAccount('t1')).resolves.toEqual({ result: 'pending' });
});

it('hands back the new plan when something changed', async () => {
  invoke.mockResolvedValue(refused(409, { code: 'plan_changed', plan: { token: 't2' } }));
  await expect(deleteAccount('t1')).resolves.toEqual({ result: 'changed', plan: { token: 't2' } });
});

it('asks for a new sign-in on a dead session, before or during the call', async () => {
  invoke.mockResolvedValue(refused(401, {}));
  await expect(deleteAccount('t1')).rejects.toMatchObject({ name: 'AuthSessionUnavailableError' });
  session.mockResolvedValue({ data: { session: null }, error: null });
  await expect(deleteAccount('t1')).rejects.toMatchObject({ name: 'AuthSessionUnavailableError' });
  await expect(getAccountDeletionPlan()).rejects.toMatchObject({
    name: 'AuthSessionUnavailableError',
  });
  expect(invoke).toHaveBeenCalledTimes(1);
  expect(rpc).not.toHaveBeenCalled();
});

it('never reports a failure as a deletion', async () => {
  invoke.mockResolvedValue(refused(500, { error: 'boom' }));
  await expect(deleteAccount('t1')).rejects.toThrow('boom');
  rpc.mockResolvedValue({ data: null, error: { message: 'no plan' } });
  await expect(getAccountDeletionPlan()).rejects.toThrow('no plan');
});
