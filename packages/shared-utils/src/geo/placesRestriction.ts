/** Geographic scope for address autocomplete. */
export type PlacesRestrictionScope = 'gma' | 'worldwide';

export interface LatLng {
  latitude: number;
  longitude: number;
}

/** Greater Montreal Area (CMM) box: the fallback when no player location is known. */
const GMA_LOCATION_RESTRICTION = {
  rectangle: {
    low: { latitude: 45.25, longitude: -74.2 },
    high: { latitude: 45.75, longitude: -73.1 },
  },
};

// About 65 km north-south and 70 km east-west at the latitudes we serve.
const NEAR_HALF_SPAN_LAT = 0.6;
const NEAR_HALF_SPAN_LNG = 0.8;

/**
 * Google Places (New) autocomplete restriction fields.
 * 'gma' restricts to a box around `near` (Canada and the US), or to Greater Montreal without one.
 */
export function buildPlacesRestriction(
  scope: PlacesRestrictionScope,
  near?: LatLng | null
): Record<string, unknown> {
  if (scope === 'worldwide') return {};
  if (near && Number.isFinite(near.latitude) && Number.isFinite(near.longitude)) {
    return {
      includedRegionCodes: ['ca', 'us'],
      locationRestriction: {
        rectangle: {
          low: {
            latitude: near.latitude - NEAR_HALF_SPAN_LAT,
            longitude: near.longitude - NEAR_HALF_SPAN_LNG,
          },
          high: {
            latitude: near.latitude + NEAR_HALF_SPAN_LAT,
            longitude: near.longitude + NEAR_HALF_SPAN_LNG,
          },
        },
      },
    };
  }
  return { includedRegionCodes: ['ca'], locationRestriction: GMA_LOCATION_RESTRICTION };
}
