import { act, renderHook } from '@testing-library/react';
import { Alert } from 'react-native';
import { SheetManager } from 'react-native-actions-sheet';
import type { AccountDeletionPlan } from '@rallia/shared-utils';

import { openOrStartPayoutSetup } from '#/features/eventPayments/payoutSetup';

import { useDeleteAccount } from './useDeleteAccount';

const mockLoadPlan = jest.fn();
const mockConfirm = jest.fn();
const mockSignOut = jest.fn();
const mockToast = { success: jest.fn(), error: jest.fn() };

jest.mock('react-native', () => ({ Alert: { alert: jest.fn() } }));
jest.mock('react-native-actions-sheet', () => ({ SheetManager: { show: jest.fn() } }));
jest.mock('#/features/eventPayments/payoutSetup', () => ({ openOrStartPayoutSetup: jest.fn() }));
jest.mock('#/navigation/hooks', () => ({ useAppNavigation: () => ({ reset: jest.fn() }) }));
jest.mock('#/hooks', () => ({
  useAuth: () => ({ signOut: mockSignOut }),
  useTranslation: () => ({ t: (key: string) => key }),
}));
jest.mock('@rallia/shared-components', () => ({ useToast: () => mockToast }));
jest.mock('@rallia/shared-hooks', () => ({
  useAccountDeletion: () => ({ loadPlan: mockLoadPlan, confirmDeletion: mockConfirm }),
}));
jest.mock('@rallia/shared-services', () => ({
  isAuthSessionUnavailable: (e: Error) => e.name === 'AuthSessionUnavailableError',
  Logger: { info: jest.fn(), warn: jest.fn(), error: jest.fn() },
}));
jest.mock('@rallia/shared-utils', () => ({
  accountDeletionLines: (plan: AccountDeletionPlan) => plan.events,
  warningHaptic: jest.fn(),
}));

const alert = Alert.alert as jest.Mock;
const showSheet = SheetManager.show as jest.Mock;
const plan = (token: string, events: unknown[] = []) =>
  ({ token, events }) as unknown as AccountDeletionPlan;

/** Presses a button of the last alert, the way the person does. */
const press = (label: string) =>
  act(async () => {
    const buttons = alert.mock.lastCall?.[2] as { text: string; onPress?: () => void }[];
    buttons.find(b => b.text === label)?.onPress?.();
  });
const sheet = () => showSheet.mock.lastCall?.[1].payload;
const DELETE = 'settings.deleteAccountConfirmButton';

async function start() {
  const { result } = renderHook(() => useDeleteAccount());
  act(() => result.current.askToDelete());
  await press(DELETE);
  return result;
}

beforeEach(() => jest.clearAllMocks());

it('nothing to warn about: the usual two questions, then gone', async () => {
  mockLoadPlan.mockResolvedValue(plan('t1'));
  mockConfirm.mockResolvedValue({ result: 'deleted' });
  const hook = await start();
  expect(showSheet).not.toHaveBeenCalled();
  expect(alert.mock.lastCall?.[0]).toBe('settings.deleteAccountFinalTitle');
  expect(mockConfirm).not.toHaveBeenCalled();

  await press(DELETE);
  await press(DELETE);
  expect(mockConfirm).toHaveBeenCalledTimes(1);
  expect(mockConfirm).toHaveBeenCalledWith('t1');
  expect(mockSignOut).toHaveBeenCalledTimes(1);
  expect(mockToast.success).toHaveBeenCalledWith('settings.deleteAccountSuccess');

  act(() => hook.current.askToDelete());
  expect(alert).toHaveBeenCalledTimes(2);
});

it('events or money: shown first, and shown again if they changed meanwhile', async () => {
  mockLoadPlan.mockResolvedValue(plan('t1', ['event']));
  mockConfirm
    .mockResolvedValueOnce({ result: 'changed', plan: plan('t2', ['event', 'refund']) })
    .mockResolvedValueOnce({ result: 'pending' });
  await start();
  expect(sheet().plan.token).toBe('t1');
  expect(mockConfirm).not.toHaveBeenCalled();

  await act(async () => sheet().onConfirm());
  expect(sheet()).toMatchObject({ plan: { token: 't2' }, changed: true });
  expect(mockSignOut).not.toHaveBeenCalled();

  await act(async () => sheet().onConfirm());
  expect(mockConfirm).toHaveBeenLastCalledWith('t2');
  expect(mockSignOut).toHaveBeenCalled();
  expect(mockToast.success).toHaveBeenCalledWith('settings.deleteAccountPlan.pending');
});

it('payout setup, finished or failed, comes back to the question', async () => {
  mockLoadPlan.mockResolvedValue(plan('t1', ['owed']));
  await start();
  (openOrStartPayoutSetup as jest.Mock).mockRejectedValueOnce(new Error('Stripe'));
  await act(async () => sheet().onSetUpPayouts());
  expect(mockToast.error).toHaveBeenCalledWith('settings.deleteAccountPlan.payoutError');
  expect(showSheet).toHaveBeenCalledTimes(2);
  expect(mockConfirm).not.toHaveBeenCalled();
});

it('a failure keeps the account and the session, and can be tried again', async () => {
  mockLoadPlan.mockResolvedValue(plan('t1'));
  mockConfirm.mockRejectedValue(new Error('down'));
  const hook = await start();
  await press(DELETE);
  expect(mockToast.error).toHaveBeenCalledWith('errors.unknown');
  expect(mockSignOut).not.toHaveBeenCalled();
  expect(hook.current.isDeleting).toBe(false);

  mockLoadPlan.mockRejectedValue(
    Object.assign(new Error('x'), { name: 'AuthSessionUnavailableError' })
  );
  act(() => hook.current.askToDelete());
  await press(DELETE);
  expect(alert.mock.lastCall?.[0]).toBe('settings.deleteAccountSessionExpiredTitle');
});
