import { act, fireEvent, render, screen } from '@testing-library/react';
import { getTrackingPermissionsAsync } from 'expo-tracking-transparency';

import * as Analytics from '#/services/analytics';

import { PreOnboardingScreen } from './PreOnboardingScreen';

const mockComplete = jest.fn();

jest.mock('react-native', () => {
  const web = jest.requireActual('react-native-web');
  return { ...web, Platform: { ...web.Platform, OS: 'ios' } };
});
jest.mock('expo-tracking-transparency', () => ({ getTrackingPermissionsAsync: jest.fn() }));
jest.mock('#/services/analytics', () => ({
  trackingPermissionResult: jest.fn(),
  preOnboardingCompleted: jest.fn(),
}));
jest.mock('#/lib/meta', () => ({ requestATTAndConfigureMeta: jest.fn() }));
jest.mock('#/hooks', () => ({
  useThemeStyles: () => ({ colors: {}, isDark: false }),
  useTranslation: () => ({ t: (key: string) => key }),
}));
jest.mock('#/context', () => ({
  useOverlay: () => ({ isSplashComplete: true, onSportSelectionComplete: mockComplete }),
  useSport: () => ({ setSelectedSportsOrdered: jest.fn() }),
  useLocationMode: () => ({ setLocationMode: jest.fn() }),
  useLocale: () => ({ locale: 'en-US', setLocale: jest.fn() }),
}));
jest.mock('@rallia/shared-translations', () => ({ locales: [], localeConfigs: {} }));
jest.mock('@rallia/shared-services', () => ({
  SportService: { getAllSports: jest.fn(async () => ({ data: null, error: null })) },
  Logger: { error: jest.fn() },
  makeFallbackSportId: (name: string) => name,
}));
jest.mock('@rallia/shared-utils', () => ({ mediumHaptic: jest.fn(), selectionHaptic: jest.fn() }));
jest.mock('@rallia/shared-components', () => ({
  Text: ({ children }: { children: React.ReactNode }) => <span>{children}</span>,
  Button: ({ children }: { children: React.ReactNode }) => <button>{children}</button>,
  SelectableChip: () => null,
}));
jest.mock('react-native-safe-area-context', () => ({
  useSafeAreaInsets: () => ({ top: 0, bottom: 0 }),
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

const TENNIS = { id: 'tennis', name: 'tennis', display_name: 'Tennis' };

jest.mock('./SportStep', () => ({
  SportStep: ({
    value,
    onChange,
    onContinue,
  }: {
    value: unknown[];
    onChange: (sports: unknown[]) => void;
    onContinue: (sports: unknown[]) => void;
  }) => (
    <>
      <button onClick={() => onChange([TENNIS])}>pick tennis</button>
      <button onClick={() => onContinue(value)}>sport done</button>
    </>
  ),
}));
jest.mock('./PostalCodeStep', () => ({
  PostalCodeStep: ({ onContinue }: { onContinue: () => void }) => (
    <button onClick={onContinue}>postal code done</button>
  ),
}));

const press = (label: string) => act(async () => void fireEvent.click(screen.getByText(label)));

it.each(['denied', 'granted'])(
  'asks the sport and the postal code first when tracking is already %s',
  async status => {
    jest.clearAllMocks();
    (getTrackingPermissionsAsync as jest.Mock).mockResolvedValue({ status });
    render(<PreOnboardingScreen />);
    await act(async () => {});
    expect(mockComplete).not.toHaveBeenCalled();

    await press('pick tennis');
    await press('sport done');
    expect(mockComplete).not.toHaveBeenCalled();

    await press('postal code done');
    expect(mockComplete).toHaveBeenCalledTimes(1);
    expect(mockComplete).toHaveBeenCalledWith([TENNIS]);
    expect(Analytics.preOnboardingCompleted).toHaveBeenCalledWith({ sport_count: 1 });
  }
);
