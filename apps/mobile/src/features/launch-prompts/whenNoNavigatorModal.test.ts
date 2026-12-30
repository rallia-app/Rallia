/** A sheet waits for the check-in or a launch prompt to close. */
let route = 'Home';
const listeners = new Set<() => void>();
const goTo = (name: string) => {
  route = name;
  [...listeners].forEach(listener => listener());
};

jest.mock('#/navigation/navigationRef', () => ({
  navigationRef: {
    isReady: () => true,
    getCurrentRoute: () => ({ name: route }),
    addListener: (_event: string, listener: () => void) => {
      listeners.add(listener);
      return () => listeners.delete(listener);
    },
  },
}));
jest.mock('./registry', () => ({
  isLaunchPromptActive: () => route === 'NotificationPermission',
}));

import { whenNoNavigatorModal } from './whenNoNavigatorModal';

beforeEach(() => {
  jest.useFakeTimers();
  listeners.clear();
  route = 'Home';
});
afterEach(() => jest.useRealTimers());

it('opens at once when nothing is on top', () => {
  const open = jest.fn();
  whenNoNavigatorModal(open);
  expect(open).toHaveBeenCalledTimes(1);
});

it.each(['NotificationPermission', 'WeeklyCheckIn'])('waits for %s to close', page => {
  const open = jest.fn();
  route = page;
  whenNoNavigatorModal(open);
  jest.runAllTimers();
  expect(open).not.toHaveBeenCalled();

  goTo('Home');
  expect(open).not.toHaveBeenCalled();
  jest.runAllTimers();
  expect(open).toHaveBeenCalledTimes(1);

  goTo('Chat');
  jest.runAllTimers();
  expect(open).toHaveBeenCalledTimes(1);
  expect(listeners.size).toBe(0);
});

it('keeps waiting when another page follows', () => {
  const open = jest.fn();
  route = 'NotificationPermission';
  whenNoNavigatorModal(open);
  goTo('Home');
  goTo('WeeklyCheckIn');
  jest.runAllTimers();
  expect(open).not.toHaveBeenCalled();

  goTo('Home');
  jest.runAllTimers();
  expect(open).toHaveBeenCalledTimes(1);
});
