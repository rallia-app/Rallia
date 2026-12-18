import { useLocales } from 'expo-localization';
import type { DistanceUnit } from '@rallia/shared-utils';

const MILE_REGIONS = new Set(['US', 'GB', 'LR', 'MM']);

/** Distance unit from the phone's measurement setting (miles in the US and UK). */
export function useDistanceUnit(): DistanceUnit {
  const [locale] = useLocales();
  const system = locale?.measurementSystem;
  if (system) return system === 'metric' ? 'km' : 'mi';
  return MILE_REGIONS.has(locale?.regionCode ?? '') ? 'mi' : 'km';
}
