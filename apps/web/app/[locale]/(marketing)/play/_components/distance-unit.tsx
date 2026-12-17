'use client';

import { createContext, useCallback, useContext } from 'react';
import { formatDistance, type DistanceUnit } from '@rallia/shared-utils';

import { displayableKm } from './utils';

const MILES_COUNTRIES = new Set(['US', 'GB', 'LR', 'MM']);

export function distanceUnitForCountry(countryCode: string | null | undefined): DistanceUnit {
  return countryCode && MILES_COUNTRIES.has(countryCode.toUpperCase()) ? 'mi' : 'km';
}

const DistanceUnitContext = createContext<DistanceUnit>('km');

export const DistanceUnitProvider = DistanceUnitContext.Provider;

/** Formats a distance in km as "1.2 km" or "0.8 mi"; null when unknown or implausible. */
export function useFormatDistanceKm() {
  const unit = useContext(DistanceUnitContext);
  return useCallback(
    (km: number | null | undefined) => {
      const shown = displayableKm(km);
      return shown == null ? null : formatDistance(shown * 1000, unit);
    },
    [unit]
  );
}
