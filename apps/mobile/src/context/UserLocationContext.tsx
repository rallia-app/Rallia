/**
 * UserLocationContext
 *
 * Manages the user's home/postal code location.
 * Stores in AsyncStorage for persistence before sign-up.
 * Also keeps a change that could not be sent to the server (see useHomeLocationSync).
 */

import React, {
  createContext,
  useContext,
  useState,
  useEffect,
  useCallback,
  type ReactNode,
} from 'react';
import AsyncStorage from '@react-native-async-storage/async-storage';
import type { UnsentHomeLocation } from '@rallia/shared-hooks';

// =============================================================================
// CONSTANTS
// =============================================================================

const USER_HOME_LOCATION_KEY = '@rallia/user-home-location';
const UNSENT_HOME_LOCATION_KEY = '@rallia/unsent-home-location';

// =============================================================================
// TYPES
// =============================================================================

export interface UserHomeLocation {
  /** Normalized postal code (uppercase, proper spacing) */
  postalCode: string;
  /** Country code */
  country: 'CA' | 'US';
  /** Human-readable formatted address from Google */
  formattedAddress: string;
  /** Latitude of postal code centroid */
  latitude: number;
  /** Longitude of postal code centroid */
  longitude: number;
}

interface UserLocationContextValue {
  /** The user's saved home location, or null if not set */
  homeLocation: UserHomeLocation | null;
  /** Whether the location is being loaded from storage */
  isLoading: boolean;
  /** Save a new home location */
  setHomeLocation: (location: UserHomeLocation) => Promise<void>;
  /** Clear the stored home location */
  clearHomeLocation: () => Promise<void>;
  /** Check if a home location has been set */
  hasHomeLocation: boolean;
  /** A change made without a connection, still to be sent to the server */
  unsentLocation: UnsentHomeLocation | null;
  /** Keep a change that could not reach the server */
  keepUnsentLocation: (change: UnsentHomeLocation) => Promise<void>;
  /** Forget the unsent change. With `sent`, only if it is still that one. */
  clearUnsentLocation: (sent?: UnsentHomeLocation) => Promise<void>;
}

// =============================================================================
// CONTEXT
// =============================================================================

const UserLocationContext = createContext<UserLocationContextValue | undefined>(undefined);

// =============================================================================
// PROVIDER
// =============================================================================

interface UserLocationProviderProps {
  children: ReactNode;
}

export function UserLocationProvider({ children }: UserLocationProviderProps) {
  const [homeLocation, setHomeLocationState] = useState<UserHomeLocation | null>(null);
  const [unsentLocation, setUnsentLocation] = useState<UnsentHomeLocation | null>(null);
  const [isLoading, setIsLoading] = useState(true);

  // Load saved location on mount
  useEffect(() => {
    const loadLocation = async () => {
      try {
        const [storedLocation, storedUnsent] = await Promise.all([
          AsyncStorage.getItem(USER_HOME_LOCATION_KEY),
          AsyncStorage.getItem(UNSENT_HOME_LOCATION_KEY),
        ]);
        if (storedUnsent) {
          setUnsentLocation(JSON.parse(storedUnsent) as UnsentHomeLocation);
        }
        if (storedLocation) {
          const parsed = JSON.parse(storedLocation) as UserHomeLocation;
          setHomeLocationState(parsed);
        }
      } catch (error) {
        console.error('[UserLocationContext] Failed to load location:', error);
      } finally {
        setIsLoading(false);
      }
    };

    loadLocation();
  }, []);

  /**
   * Save a new home location to AsyncStorage
   */
  const setHomeLocation = useCallback(async (location: UserHomeLocation): Promise<void> => {
    try {
      await AsyncStorage.setItem(USER_HOME_LOCATION_KEY, JSON.stringify(location));
      setHomeLocationState(location);
    } catch (error) {
      console.error('[UserLocationContext] Failed to save location:', error);
      throw error;
    }
  }, []);

  /**
   * Clear the stored home location
   */
  const clearHomeLocation = useCallback(async (): Promise<void> => {
    try {
      await AsyncStorage.removeItem(USER_HOME_LOCATION_KEY);
      setHomeLocationState(null);
    } catch (error) {
      console.error('[UserLocationContext] Failed to clear location:', error);
      throw error;
    }
  }, []);

  const keepUnsentLocation = useCallback(async (change: UnsentHomeLocation): Promise<void> => {
    await AsyncStorage.setItem(UNSENT_HOME_LOCATION_KEY, JSON.stringify(change));
    setUnsentLocation(change);
  }, []);

  const clearUnsentLocation = useCallback(
    async (sent = unsentLocation): Promise<void> => {
      if (!unsentLocation || sent !== unsentLocation) return;
      await AsyncStorage.removeItem(UNSENT_HOME_LOCATION_KEY);
      setUnsentLocation(null);
    },
    [unsentLocation]
  );

  const value: UserLocationContextValue = {
    homeLocation,
    isLoading,
    setHomeLocation,
    clearHomeLocation,
    hasHomeLocation: homeLocation !== null,
    unsentLocation,
    keepUnsentLocation,
    clearUnsentLocation,
  };

  return <UserLocationContext.Provider value={value}>{children}</UserLocationContext.Provider>;
}

// =============================================================================
// HOOK
// =============================================================================

export function useUserHomeLocation(): UserLocationContextValue {
  const context = useContext(UserLocationContext);

  if (context === undefined) {
    throw new Error('useUserHomeLocation must be used within a UserLocationProvider');
  }

  return context;
}

export { UserLocationContext };
export default UserLocationProvider;
