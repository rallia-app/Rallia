/**
 * The location primer, presented the first time an onboarded player opens a
 * screen where distance matters (public games directory, Courts tab), while
 * the OS permission was never asked.
 */
import * as Location from 'expo-location';

import { navigationRef } from '#/navigation/navigationRef';
import type { LocationPermissionSource } from '#/services/analytics';

export const LOCATION_PERMISSION_ROUTE = 'LocationPermission';

export async function isLocationPermissionUnasked(): Promise<boolean> {
  const { status, canAskAgain } = await Location.getForegroundPermissionsAsync();
  return status === Location.PermissionStatus.UNDETERMINED && canAskAgain !== false;
}

/** No-op when the primer is already on screen. */
export function presentLocationPrimer(source: LocationPermissionSource): void {
  if (!navigationRef.isReady()) return;
  if (navigationRef.getCurrentRoute()?.name === LOCATION_PERMISSION_ROUTE) return;
  navigationRef.navigate(LOCATION_PERMISSION_ROUTE, { source });
}
