import { act, fireEvent, render, screen } from '@testing-library/react';
import { getTrackingPermissionsAsync } from 'expo-tracking-transparency';

import * as Analytics from '#/services/analytics';
import { requestATTAndConfigureMeta } from '#/lib/meta';

import { TrackingPermissionStep } from './TrackingPermissionStep';

jest.mock('expo-tracking-transparency', () => ({ getTrackingPermissionsAsync: jest.fn() }));
jest.mock('#/services/analytics', () => ({ trackingPermissionResult: jest.fn() }));
jest.mock('#/lib/meta', () => ({ requestATTAndConfigureMeta: jest.fn() }));
jest.mock('#/hooks', () => ({
  useThemeStyles: () => ({ colors: {}, isDark: false }),
  useTranslation: () => ({ t: (key: string) => key }),
}));
jest.mock('@rallia/shared-utils', () => ({ mediumHaptic: jest.fn() }));
jest.mock('@rallia/shared-components', () => ({
  Text: ({ children }: { children: React.ReactNode }) => <span>{children}</span>,
  Button: ({ children, onPress }: { children: React.ReactNode; onPress: () => void }) => (
    <button onClick={onPress}>{children}</button>
  ),
}));
jest.mock('expo-linear-gradient', () => ({ LinearGradient: () => null }));
jest.mock('@expo/vector-icons', () => ({ Ionicons: () => null }));
jest.mock('react-native-reanimated', () => {
  const entering = { delay: () => entering, springify: () => entering };
  return {
    __esModule: true,
    default: { View: ({ children }: { children: React.ReactNode }) => <div>{children}</div> },
    FadeInDown: entering,
    FadeInUp: entering,
  };
});

const getStatus = getTrackingPermissionsAsync as jest.Mock;
const requestATT = requestATTAndConfigureMeta as jest.Mock;

const settle = () => act(async () => {});

function setup(isActive: boolean) {
  const onContinue = jest.fn();
  const view = render(<TrackingPermissionStep onContinue={onContinue} isActive={isActive} />);
  return {
    onContinue,
    show: (active: boolean, handler: (granted: boolean) => void = onContinue) =>
      view.rerender(<TrackingPermissionStep onContinue={handler} isActive={active} />),
  };
}

beforeEach(() => {
  jest.clearAllMocks();
});

describe.each([
  ['refused', 'denied', false],
  ['allowed', 'granted', true],
])('tracking already %s', (_label, status, granted) => {
  beforeEach(() => {
    getStatus.mockResolvedValue({ status });
  });

  it('does nothing while the step is hidden', async () => {
    const { onContinue } = setup(false);
    await settle();

    expect(onContinue).not.toHaveBeenCalled();
    expect(Analytics.trackingPermissionResult).not.toHaveBeenCalled();
  });

  it('moves on by itself once the player reaches the step', async () => {
    const { onContinue, show } = setup(false);
    await settle();
    show(true);
    await settle();

    expect(onContinue).toHaveBeenCalledTimes(1);
    expect(onContinue).toHaveBeenCalledWith(granted);
    expect(Analytics.trackingPermissionResult).toHaveBeenCalledWith({
      granted,
      skipped: true,
      source: 'pre_onboarding',
    });
    expect(requestATT).not.toHaveBeenCalled();
    expect(screen.queryByText('preOnboarding.trackingPermission.title')).toBeNull();
  });

  it('moves on only once when the player goes back and forward', async () => {
    const { onContinue, show } = setup(true);
    await settle();
    show(false);
    await settle();
    show(true);
    await settle();

    expect(onContinue).toHaveBeenCalledTimes(1);
  });
});

it('stays put when the player goes back before iOS answers', async () => {
  let answer: (value: { status: string }) => void = () => {};
  getStatus.mockReturnValueOnce(new Promise(resolve => (answer = resolve)));
  const { onContinue, show } = setup(true);
  show(false);
  await act(async () => answer({ status: 'denied' }));

  expect(onContinue).not.toHaveBeenCalled();
});

describe('tracking never answered', () => {
  beforeEach(() => {
    getStatus.mockResolvedValue({ status: 'undetermined' });
  });

  it("waits for the player, then asks Apple's question", async () => {
    requestATT.mockResolvedValue('granted');
    const { onContinue } = setup(true);
    await settle();
    expect(screen.queryByText('preOnboarding.trackingPermission.title')).not.toBeNull();
    expect(onContinue).not.toHaveBeenCalled();
    expect(requestATT).not.toHaveBeenCalled();

    fireEvent.click(screen.getByText('preOnboarding.trackingPermission.enable'));
    await settle();

    expect(requestATT).toHaveBeenCalledTimes(1);
    expect(onContinue).toHaveBeenCalledTimes(1);
    expect(onContinue).toHaveBeenCalledWith(true);
  });

  it('does not move on again after the player answered', async () => {
    requestATT.mockResolvedValue('denied');
    const { onContinue, show } = setup(true);
    await settle();
    fireEvent.click(screen.getByText('preOnboarding.trackingPermission.enable'));
    await settle();

    getStatus.mockResolvedValue({ status: 'denied' });
    const nextHandler = jest.fn();
    show(true, nextHandler);
    await settle();

    expect(onContinue).toHaveBeenCalledTimes(1);
    expect(nextHandler).not.toHaveBeenCalled();
  });
});
